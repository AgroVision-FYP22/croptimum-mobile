package org.croptimum.croptimum_mobile

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

internal class SlmChannel(context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "croptimum/slm")
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val model = File(context.noBackupFilesDir, "LFM2-700M-Q4_K_M.gguf")
    private val handle = if (libraryAvailable) nativeCreate() else 0L
    private var busy = false
    private var closed = false
    // Accessed only by the worker.
    private var loaded = false

    init {
        channel.setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "modelPath" -> return result.success(model.path.takeIf { handle != 0L })
            "cancel" -> {
                if (handle != 0L && busy) nativeSetCancelled(handle, true)
                return result.success(null)
            }
            "load", "prepare", "generate", "reset", "unload" -> Unit
            else -> return result.notImplemented()
        }
        if (handle == 0L || closed) return result.error("unavailable", "Local runtime unavailable", null)
        if (busy) return result.error("busy", "Local runtime is busy", null)
        busy = true
        nativeSetCancelled(handle, false)
        worker.execute {
            try {
                val value = perform(call)
                main.post {
                    busy = false
                    result.success(value)
                }
            } catch (error: Exception) {
                main.post {
                    busy = false
                    result.error("inference", error.message, null)
                }
            }
        }
    }

    private fun perform(call: MethodCall): Any? {
        if (call.method == "load") {
            check(model.length() == MODEL_BYTES) { "Local model file is missing or incomplete" }
            nativeLoad(handle, model.path.toByteArray(), CONTEXT_TOKENS)
            loaded = true
            return null
        }
        if (call.method == "unload") {
            nativeUnload(handle)
            loaded = false
            return null
        }
        check(loaded) { "Local model has not been loaded" }
        return when (call.method) {
            "prepare" -> nativePrepare(
                handle,
                requireNotNull(call.argument<ByteArray>("instructions")),
                requireNotNull(call.argument<ByteArray>("input")),
            )
            "generate" -> {
                val metrics = LongArray(6)
                val output = nativeGenerate(
                    handle,
                    requireNotNull(call.argument<IntArray>("tokens")),
                    requireNotNull(call.argument<Int>("limit")),
                    call.argument<Boolean>("json") == true,
                    call.argument<ByteArray>("grammar"),
                    metrics,
                )
                mapOf("output" to output, "metrics" to metrics)
            }
            else -> {
                nativeReset(handle)
                null
            }
        }
    }

    fun close() {
        if (closed) return
        closed = true
        channel.setMethodCallHandler(null)
        if (handle != 0L) {
            nativeSetCancelled(handle, true)
            worker.execute { nativeDestroy(handle) }
        }
        worker.shutdown()
    }

    private external fun nativeCreate(): Long
    private external fun nativeSetCancelled(handle: Long, value: Boolean)
    private external fun nativeLoad(handle: Long, path: ByteArray, context: Int)
    private external fun nativePrepare(handle: Long, instructions: ByteArray, input: ByteArray): IntArray
    private external fun nativeGenerate(
        handle: Long, tokens: IntArray, limit: Int, json: Boolean, grammar: ByteArray?, metrics: LongArray,
    ): ByteArray
    private external fun nativeReset(handle: Long)
    private external fun nativeUnload(handle: Long)
    private external fun nativeDestroy(handle: Long)

    private companion object {
        const val CONTEXT_TOKENS = 2048
        const val MODEL_BYTES = 468624320L
        val libraryAvailable = try {
            System.loadLibrary("croptimum_slm")
            true
        } catch (_: UnsatisfiedLinkError) {
            false
        }
    }
}
