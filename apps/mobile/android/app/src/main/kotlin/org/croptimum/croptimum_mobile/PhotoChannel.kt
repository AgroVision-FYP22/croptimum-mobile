package org.croptimum.croptimum_mobile

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Build
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Lets the farmer pick a photo and hands its bytes to the agents. It works with
 * and without the Pest bundle. Only the last picked photo is kept, under a
 * random reference, so Dart never sees where the photo is stored.
 */
class PhotoChannel(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "croptimum/photo")
    private val worker = Executors.newSingleThreadExecutor()
    private var picker: MethodChannel.Result? = null
    private var photo: Pair<String, Uri>? = null

    init {
        channel.setMethodCallHandler(::handle)
    }

    /** The photo picked under [reference], or null if it is not the last one. */
    fun find(reference: String?): Uri? = photo?.takeIf { it.first == reference }?.second

    private fun handle(call: MethodCall, reply: MethodChannel.Result) {
        when (call.method) {
            "pick" -> pick(reply)
            "read" -> read(call.argument("reference"), reply)
            else -> reply.notImplemented()
        }
    }

    private fun pick(reply: MethodChannel.Result) {
        if (picker != null) {
            reply.error("busy", "A photo is already being picked", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).setType("image/*")
            .addCategory(Intent.CATEGORY_OPENABLE)
            .putExtra(Intent.EXTRA_LOCAL_ONLY, true)
        picker = reply
        try {
            activity.startActivityForResult(intent, REQUEST)
        } catch (e: RuntimeException) {
            picker = null
            reply.error("unavailable", "Photo picker unavailable", null)
        }
    }

    private fun read(reference: String?, reply: MethodChannel.Result) {
        val uri = find(reference)
        if (uri == null) {
            reply.error("unavailable", "Select a photo again", null)
            return
        }
        worker.execute {
            try {
                val bytes = photoBytes(uri)
                activity.runOnUiThread { reply.success(bytes) }
            } catch (e: Exception) {
                fail(reply, e)
            } catch (e: OutOfMemoryError) {
                fail(reply, e)
            }
        }
    }

    private fun fail(reply: MethodChannel.Result, error: Throwable) {
        // The message can hold the photo's address, so only the kind is logged.
        Log.w("CroptimumPhoto", "Photo not read: ${error.javaClass.simpleName}")
        activity.runOnUiThread { reply.error("unavailable", "The photo cannot be read", null) }
    }

    /** The file as it is, or a smaller JPEG when it is over the vision limits. */
    private fun photoBytes(uri: Uri): ByteArray {
        val resolver = activity.contentResolver
        val original = (resolver.openInputStream(uri) ?: throw IOException()).use {
            it.readAtMost(PhotoLimits.MAX_BYTES)
        }
        if (original != null) {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(original, 0, original.size, bounds)
            if (!PhotoLimits.tooManyPixels(bounds.outWidth, bounds.outHeight)) return original
        }
        if (Build.VERSION.SDK_INT < 28) throw IOException("Photo too large")
        // ImageDecoder also turns the photo the way its EXIF data says.
        val bitmap = ImageDecoder.decodeBitmap(ImageDecoder.createSource(resolver, uri)) { decoder, info, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            val (width, height) = PhotoLimits.fit(info.size.width, info.size.height)
            decoder.setTargetSize(width, height)
        }
        return try {
            ByteArrayOutputStream().also {
                if (!bitmap.compress(Bitmap.CompressFormat.JPEG, 95, it)) throw IOException()
            }.toByteArray()
        } finally {
            bitmap.recycle()
        }
    }

    /** True when the result was this channel's. */
    fun onActivityResult(request: Int, result: Int, data: Intent?): Boolean {
        if (request != REQUEST) return false
        val reply = picker ?: return true
        picker = null
        val uri = data?.data
        if (result != Activity.RESULT_OK || uri == null || uri.scheme != "content") {
            reply.success(null)
        } else {
            val reference = UUID.randomUUID().toString()
            photo = reference to uri
            reply.success(reference)
        }
        return true
    }

    fun close() {
        channel.setMethodCallHandler(null)
        picker?.success(null)
        picker = null
        worker.shutdown()
    }

    private companion object {
        const val REQUEST = 7184
    }
}

/** All bytes, or null when there are more than [limit]. */
internal fun InputStream.readAtMost(limit: Int): ByteArray? {
    val out = ByteArrayOutputStream()
    val buffer = ByteArray(64 * 1024)
    while (true) {
        val count = read(buffer)
        if (count < 0) return out.toByteArray()
        if (out.size() + count > limit) return null
        out.write(buffer, 0, count)
    }
}
