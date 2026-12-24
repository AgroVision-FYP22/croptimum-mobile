package org.croptimum.croptimum_mobile

import android.app.ActivityManager
import android.content.Context
import android.content.pm.ApplicationInfo
import android.os.Handler
import android.os.Looper
import android.os.Debug
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.locks.ReentrantLock

internal class SlmChannel(private val application: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "croptimum/slm")
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val model = File(application.noBackupFilesDir, MODEL_FILE)
    private val probeFile = File(application.cacheDir, "planner-prefix-probe.bin")
    private val checkpointDir = File(application.noBackupFilesDir, "role-checkpoints")
    private val testCheckpointDir = File(application.cacheDir, "role-checkpoint-test")
    private val installationIdentity = application.packageManager
        .getPackageInfo(application.packageName, 0).lastUpdateTime
    private val debugBuild = application.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0
    private val handle = if (libraryAvailable) nativeCreate() else 0L
    private var busy = false
    private var closed = false
    private val cancelled = AtomicBoolean(false)
    // Accessed only by the worker.
    private var loaded = false
    private var modelHash: String? = null
    private var checkpointTestMode = false
    // Role residency (worker only). Sequence 0 is the working sequence; roles
    // own fixed sequence ids and stay resident next to it in one unified cache.
    private var context = ContextPlan.SINGLE
    private val sequences get() = context.sequences
    private val residentRoles = linkedSetOf<String>()
    // Which cache identity each resident role was built under (worker only).
    private val residentIdentities = mutableMapOf<String, String>()
    private val adapters = RoleAdapters(
        sizeOf = { adapterFile(it).takeIf(File::isFile)?.length() },
        hashOf = { sha256(adapterFile(it)) },
        attach = { role, scale ->
            nativeLoadAdapter(
                handle, roleSequences.getValue(role), adapterFile(role).path.toByteArray(), scale.toFloat(),
            )
        },
        apply = { role -> nativeSelectAdapter(handle, role?.let(roleSequences::getValue) ?: 0) },
        checkCancelled = { check(!cancelled.get()) { "Inference cancelled" } },
    )
    private val verifiedFile = File(application.noBackupFilesDir, "residency-verified.json")

    init {
        channel.setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "modelPath" -> return result.success(model.path.takeIf { handle != 0L })
            "probeExists" -> {
                if (!debugBuild) return result.error("unavailable", "Debug probe unavailable", null)
                return result.success(probeFile.isFile)
            }
            "processMemory" -> return result.success(memorySample())
            "cancel" -> {
                if (handle != 0L && busy) {
                    cancelled.set(true)
                    nativeSetCancelled(handle, true)
                }
                return result.success(null)
            }
            "probeSave", "probeRestore", "probeGenerate", "probeCorrupt",
            "multiConfigure", "multiPrefill", "multiPositions", "multiEvict",
            "multiGenerate", "multiRelease", "multiMemory", "multiTrim", "multiCopy",
            "checkpointTestEnable", "checkpointTestExists",
            "checkpointTestClear", "checkpointTestDamage", "residencyVerify" -> {
                if (!debugBuild) return result.error("unavailable", "Debug probe unavailable", null)
            }
            "load", "prepare", "generate", "reset", "unload",
            "residencyInfo", "retainRole", "releaseRole", "persistedCheckpoint" -> Unit
            else -> return result.notImplemented()
        }
        if (handle == 0L || closed) return result.error("unavailable", "Local runtime unavailable", null)
        if (busy) return result.error("busy", "Local runtime is busy", null)
        busy = true
        cancelled.set(false)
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

    /**
     * Load the model with the context [call] asks for. If the phone has too
     * little memory for resident roles, or the allocation fails, load the
     * single-role context instead and keep the reason.
     */
    private fun loadContext(call: MethodCall) {
        var wanted = if (call.argument<Boolean>("residency") == true) ContextPlan.RESIDENT else ContextPlan.SINGLE
        // The debug probe also measures other sizes.
        if (debugBuild) call.argument<Int>("contextTokens")?.let { wanted = wanted.copy(tokens = it) }
        val checked = !debugBuild || call.argument<Boolean>("skipMemoryCheck") != true
        context = if (checked) ContextPlan.choose(wanted, freeBytes()) else wanted
        try {
            nativeLoad(handle, model.path.toByteArray(), context.tokens, context.sequences)
        } catch (error: IllegalStateException) {
            if (context.sequences == 1 || cancelled.get()) throw error
            context = ContextPlan.SINGLE.copy(limitation = "resident_context_allocation_failed")
            nativeLoad(handle, model.path.toByteArray(), context.tokens, context.sequences)
        }
    }

    /** What the system can give before it counts as low on memory. */
    private fun freeBytes(): Long {
        val info = ActivityManager.MemoryInfo()
        application.getSystemService(ActivityManager::class.java).getMemoryInfo(info)
        return if (info.lowMemory) 0 else info.availMem - info.threshold
    }

    private fun perform(call: MethodCall): Any? {
        if (call.method == "load") {
            check(model.length() == MODEL_BYTES) { "Local model file is missing or incomplete" }
            // Read the request before any native state changes.
            val requested = call.argument<Map<String, Map<*, *>>>("adapters").orEmpty()
                .mapValues { AdapterSpec.from(it.value) }
            loaded = false
            modelHash = sha256(model)
            residentRoles.clear()
            nativeUnload(handle)  // its memory counts as free for the new context
            loadContext(call)
            try {
                adapters.load(requested)
            } catch (error: Exception) {
                adapters.clear()
                nativeUnload(handle)
                throw error
            }
            loaded = true
            return null
        }
        if (call.method == "unload") {
            nativeUnload(handle)
            adapters.clear()
            loaded = false
            residentRoles.clear()
            modelHash = null
            return null
        }
        check(loaded) { "Local model has not been loaded" }
        // The debug probes decode without a role, so without an adapter.
        if (call.method.startsWith("probe") || call.method.startsWith("multi")) adapters.select(null)
        return when (call.method) {
            "checkpointTestEnable" -> {
                checkpointTestMode = true
                null
            }
            "checkpointTestExists" -> File(testCheckpointDir, "planner.json").isFile
            "checkpointTestClear" -> {
                roleSequences.keys.flatMap { role ->
                    listOf("$role.state", "$role.state.pos", "$role.json")
                }.forEach {
                    check(!File(testCheckpointDir, it).exists() || File(testCheckpointDir, it).delete())
                }
                null
            }
            "checkpointTestDamage" -> {
                val file = File(testCheckpointDir, "planner.state")
                check(file.isFile && file.length() > 1)
                java.io.RandomAccessFile(file, "rw").use {
                    it.seek(file.length() - 1)
                    val previous = it.readUnsignedByte()
                    it.seek(file.length() - 1)
                    it.writeByte(previous xor 1)
                }
                null
            }
            "multiConfigure" -> nativeMultiConfigure(
                handle, requireNotNull(call.argument<Int>("capacity")),
                call.argument<Int>("sequenceLimit") ?: 3,
            )
            "multiPrefill" -> {
                nativeMultiPrefill(
                    handle, requireNotNull(call.argument<Int>("sequence")),
                    requireNotNull(call.argument<IntArray>("tokens")),
                )
                null
            }
            "multiPositions" -> nativeMultiPositions(handle, requireNotNull(call.argument<Int>("sequence")))
            "multiEvict" -> nativeMultiEvict(handle, requireNotNull(call.argument<Int>("sequence")))
            "multiTrim" -> nativeMultiTrim(
                handle, requireNotNull(call.argument<Int>("sequence")),
                requireNotNull(call.argument<Int>("prefix")),
            )
            "multiCopy" -> {
                nativeMultiCopy(
                    handle, requireNotNull(call.argument<Int>("source")),
                    requireNotNull(call.argument<Int>("target")),
                )
                null
            }
            "multiGenerate" -> nativeMultiGenerate(
                handle, requireNotNull(call.argument<Int>("sequence")),
                requireNotNull(call.argument<IntArray>("tokens")),
                requireNotNull(call.argument<Int>("prefix")),
                requireNotNull(call.argument<Boolean>("resident")),
                requireNotNull(call.argument<Int>("limit")),
            )
            "multiRelease" -> {
                nativeMultiRelease(handle)
                null
            }
            "multiMemory" -> memorySample()
            "residencyInfo" -> mapOf(
                "sequenceCapacity" to sequences,
                "contextTokens" to context.tokens,
                "limitation" to context.limitation,
                "supportsSequenceCopy" to (sequences > 1),
                "stateVerified" to residencyVerified(),
                "identity" to configurationIdentity(),
                "identities" to roleSequences.keys.associateWith(::identity),
                "adapterBytes" to adapters.bytes,
                "residentRoles" to residentRoles.toList(),
            )
            "residencyVerify" -> {
                check(sequences > 1) { "Residency context is not loaded" }
                verifiedFile.writeText(
                    JSONObject().put("identity", configurationIdentity())
                        .put("note", call.argument<String>("note") ?: "").toString(),
                )
                null
            }
            "retainRole" -> retainRole(
                requireNotNull(call.argument<String>("role")),
                requireNotNull(call.argument<IntArray>("tokens")),
            )
            "releaseRole" -> {
                releaseRole(requireNotNull(call.argument<String>("role")))
                null
            }
            "persistedCheckpoint" -> persistedCheckpoint(requireNotNull(call.argument<String>("role")))
            "probeCorrupt" -> {
                probeFile.outputStream().use { it.write(byteArrayOf(0, 1, 2, 3)) }
                null
            }
            "probeSave" -> {
                val tokens = requireNotNull(call.argument<IntArray>("tokens"))
                nativePrefillFixedPrefix(handle, tokens, 0)
                nativeSaveFixedPrefix(handle, tokens, probeFile.path.toByteArray(), 0)
            }
            "probeRestore" -> nativeRestoreFixedPrefix(
                handle, requireNotNull(call.argument<IntArray>("tokens")),
                probeFile.path.toByteArray(), 0,
            )
            "probeGenerate" -> nativeProbeGenerate(
                handle, requireNotNull(call.argument<IntArray>("tokens")),
                requireNotNull(call.argument<Int>("prefix")),
                requireNotNull(call.argument<Boolean>("restored")),
                requireNotNull(call.argument<Int>("limit")),
            )
            "prepare" -> nativePrepare(
                handle,
                requireNotNull(call.argument<ByteArray>("instructions")),
                call.argument<List<ByteArray>>("examples").orEmpty().toTypedArray(),
                requireNotNull(call.argument<ByteArray>("input")),
            )
            "generate" -> {
                val metrics = LongArray(6)
                val tokens = requireNotNull(call.argument<IntArray>("tokens"))
                val prefix = call.argument<IntArray>("fixedPrefix")
                val role = call.argument<String>("role")
                val path = call.argument<String>("path")
                val started = System.nanoTime()
                // Before any prefill, checkpoint included.
                adapters.select(role, call.argument<Map<*, *>>("adapter")?.let(AdapterSpec::from))
                // Cache-path calls cut prefill at the fixed-prefix boundary so
                // every path uses the same batches; the legacy path is unchanged.
                val split = if (path != null && prefix != null && prefix.size < tokens.size &&
                    prefix.indices.all { prefix[it] == tokens[it] }) prefix.size else 0
                var source = -1
                var checkpoint = when (path) {
                    null -> prepareCheckpoint(role, prefix, tokens)
                    "prefill" ->
                        if (call.argument<Boolean>("persist") == true)
                            prepareCheckpoint(role, prefix, tokens, requireTokens = true)
                        else CheckpointUse(0, "prefill")
                    "restore" -> prepareCheckpoint(role, prefix, tokens, requireTokens = true)
                    "resident" -> {
                        val sequence = roleSequences[role]
                        if (role != null && sequence != null && sequences > 1 && role in residentRoles &&
                            residentIdentities[role] == identity(role) &&
                            prefix != null && prefix.isNotEmpty() && prefix.size < tokens.size &&
                            prefix.indices.all { prefix[it] == tokens[it] }) {
                            source = sequence
                            CheckpointUse(prefix.size, "resident")
                        } else {
                            CheckpointUse(0, "fallback")
                        }
                    }
                    else -> throw IllegalArgumentException("Unknown cache path")
                }
                var cacheUs = (System.nanoTime() - started) / 1000
                val limit = requireNotNull(call.argument<Int>("limit"))
                val json = call.argument<Boolean>("json") == true
                val grammar = call.argument<ByteArray>("grammar")
                val generationStarted = System.nanoTime()
                val output = try {
                    nativeGenerate(handle, tokens, limit, json, grammar, metrics, checkpoint.reusedTokens, 0, source, split)
                } catch (error: Exception) {
                    if (checkpoint.reusedTokens == 0 || cancelled.get()) throw error
                    cacheUs += (System.nanoTime() - generationStarted) / 1000
                    nativeReset(handle)
                    if (source >= 0) {
                        // The resident state could not be used; drop it so the
                        // backend never reports a state it cannot honour.
                        nativeMultiEvict(handle, source)
                        residentRoles.remove(role)
                    } else {
                        val directory = if (checkpointTestMode) testCheckpointDir else checkpointDir
                        File(directory, "$role.json").delete()
                    }
                    checkpoint = CheckpointUse(0, "fallback")
                    nativeGenerate(handle, tokens, limit, json, grammar, metrics, 0, 0, -1, split)
                }
                mapOf(
                    "output" to output, "metrics" to metrics,
                    "cachePath" to checkpoint.path,
                    "reusedTokens" to checkpoint.reusedTokens,
                    "cacheUs" to cacheUs,
                )
            }
            else -> {
                nativeReset(handle)
                null
            }
        }
    }

    private data class CheckpointUse(val reusedTokens: Int, val path: String)

    private fun sha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().buffered().use { stream ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                check(!cancelled.get()) { "Inference cancelled" }
                val count = stream.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    /** Everything a cached state of any role depends on, except its adapter. */
    private fun runtimeIdentity() = "${modelHash}:llama-09c1410642fa0395ca234571980093bc5c7f2ef5:" +
        "ctx${context.tokens}:batch128:seq$sequences${if (sequences > 1) ":unified" else ""}:" +
        "${Build.SUPPORTED_ABIS.joinToString(",")}:$installationIdentity:v2"

    /**
     * Identity of [role]'s cached states. The same tokens give a different
     * state under another adapter, and the saved state does not record it.
     */
    private fun identity(role: String) = "${runtimeIdentity()}:adapter=${adapters.identity(role)}"

    /** Identity of the whole setup, for the residency verification marker. */
    private fun configurationIdentity() = "${runtimeIdentity()}:adapters=${adapters.identity()}"

    private fun adapterFile(role: String) = File(model.parentFile, "$role-adapter.gguf")

    private fun prefixHash(prefix: IntArray) = MessageDigest.getInstance("SHA-256")
        .digest(prefix.joinToString(",").toByteArray(Charsets.UTF_8))
        .joinToString("") { "%02x".format(it) }

    private fun checkpointDirectory() = if (checkpointTestMode) testCheckpointDir else checkpointDir

    private fun residencyVerified(): Boolean = sequences > 1 && verifiedFile.isFile &&
        runCatching { JSONObject(verifiedFile.readText()).getString("identity") == configurationIdentity() }
            .getOrDefault(false)

    /** Cheap integrity facts of a stored checkpoint; byte checks run on restore. */
    private fun persistedCheckpoint(role: String): Map<String, Any>? {
        if (role !in roleSequences) return null
        val directory = checkpointDirectory()
        val file = File(directory, "$role.state")
        val metadata = File(directory, "$role.json")
        if (!file.isFile || !File("$file.pos").isFile || !metadata.isFile) return null
        return try {
            val info = JSONObject(metadata.readText())
            val tokens = info.optJSONArray("tokens") ?: return null
            if (info.getString("identity") != identity(role) ||
                info.getLong("bytes") != file.length() || tokens.length() < 1) return null
            mapOf(
                "tokens" to IntArray(tokens.length()) { tokens.getInt(it) },
                "identity" to identity(role),
            )
        } catch (_: Exception) {
            null
        }
    }

    /** Full validation of a stored checkpoint against [prefix]. */
    private fun checkpointValid(role: String, prefix: IntArray, requireTokens: Boolean): Boolean {
        val directory = checkpointDirectory()
        val file = File(directory, "$role.state")
        val positions = File(directory, "$role.state.pos")
        val metadata = File(directory, "$role.json")
        if (!file.isFile || !positions.isFile || !metadata.isFile) return false
        val info = JSONObject(metadata.readText())
        return info.getString("identity") == identity(role) &&
            info.getString("prefixHash") == prefixHash(prefix) &&
            (!requireTokens || info.has("tokens")) &&
            info.getLong("bytes") == file.length() &&
            info.getString("stateHash") == sha256(file) &&
            info.getString("positionsHash") == sha256(positions)
    }

    private fun prepareCheckpoint(
        role: String?, prefix: IntArray?, tokens: IntArray, requireTokens: Boolean = false,
    ): CheckpointUse {
        if (role !in roleSequences ||
            prefix == null || prefix.isEmpty() || prefix.size >= tokens.size ||
            !prefix.indices.all { prefix[it] == tokens[it] }) {
            return CheckpointUse(0, "disabled")
        }
        val directory = checkpointDirectory()
        val file = File(directory, "$role.state")
        val positions = File(directory, "$role.state.pos")
        val metadata = File(directory, "$role.json")
        val temporary = File(directory, "$role.tmp")
        val temporaryPositions = File(directory, "$role.tmp.pos")
        val temporaryMetadata = File(directory, "$role.json.tmp")
        if (!checkpointLock.tryLock()) return CheckpointUse(0, "busy")
        try {
            if (file.isFile && positions.isFile && metadata.isFile) {
                if (checkpointValid(role!!, prefix, requireTokens) &&
                    nativeRestoreFixedPrefix(handle, prefix, file.path.toByteArray(), 0) > 0) {
                    return CheckpointUse(prefix.size, "restored")
                }
                nativeReset(handle)
                metadata.delete()
                return CheckpointUse(0, "incompatible")
            }
            check(directory.isDirectory || directory.mkdirs()) { "Cannot create checkpoint directory" }
            checkPrefixState(role!!, prefix.size, nativePrefillFixedPrefix(handle, prefix, 0))
            val size = nativeSaveFixedPrefix(handle, prefix, temporary.path.toByteArray(), 0)
            check(size > 0 && size == temporary.length() && temporaryPositions.isFile) {
                "Checkpoint save failed"
            }
            val info = JSONObject()
                .put("identity", identity(role))
                .put("prefixHash", prefixHash(prefix))
                .put("bytes", size)
                .put("stateHash", sha256(temporary))
                .put("positionsHash", sha256(temporaryPositions))
                .put("tokens", JSONArray(prefix.toList()))
            temporaryMetadata.writeText(info.toString())
            check(temporary.renameTo(file)) { "Cannot install checkpoint" }
            check(temporaryPositions.renameTo(positions)) { "Cannot install checkpoint positions" }
            check(temporaryMetadata.renameTo(metadata)) { "Cannot install checkpoint metadata" }
            return CheckpointUse(prefix.size, "created")
        } catch (error: PrefixTooLargeException) {
            // The prompt must be shortened, so do not hide this behind a prefill.
            nativeReset(handle)
            throw error
        } catch (_: Exception) {
            nativeReset(handle)
            if (!cancelled.get()) metadata.delete()
            return CheckpointUse(0, "fallback")
        } finally {
            try {
                temporary.delete()
                temporaryPositions.delete()
                temporaryMetadata.delete()
            } finally {
                checkpointLock.unlock()
            }
        }
    }

    /**
     * Keep [prefix] resident in the role's own sequence. The state comes from the
     * verified disk checkpoint when one exists, otherwise from a fresh prefill of
     * the prefix alone. Generated suffixes are never trimmed. The finished
     * working sequence is cleared first: the new state is a second copy of the
     * prefix, and the context is not sized for both.
     */
    private fun retainRole(role: String, prefix: IntArray): Boolean {
        val sequence = roleSequences[role]
        if (sequences < 2 || sequence == null || prefix.isEmpty()) return false
        try {
            nativeReset(handle)
            nativeMultiEvict(handle, sequence)
            residentRoles.remove(role)
            adapters.select(role)
            val file = File(checkpointDirectory(), "$role.state")
            val restored = checkpointLock.tryLock() && try {
                file.isFile && checkpointValid(role, prefix, requireTokens = false) &&
                    nativeRestoreFixedPrefix(handle, prefix, file.path.toByteArray(), sequence) > 0
            } finally {
                if (checkpointLock.isHeldByCurrentThread) checkpointLock.unlock()
            }
            if (!restored) {
                checkPrefixState(role, prefix.size, nativePrefillFixedPrefix(handle, prefix, sequence))
            }
            val positions = nativeMultiPositions(handle, sequence)
            if (positions[1] != prefix.size - 1) {
                nativeMultiEvict(handle, sequence)
                return false
            }
            residentRoles.add(role)
            residentIdentities[role] = identity(role)
            return true
        } catch (error: Exception) {
            nativeMultiEvict(handle, sequence)
            residentRoles.remove(role)
            if (cancelled.get() || error is PrefixTooLargeException) throw error
            return false
        }
    }

    private fun releaseRole(role: String) {
        val sequence = roleSequences[role]
        if (sequences < 2 || sequence == null) {
            residentRoles.remove(role)
            return
        }
        check(nativeMultiEvict(handle, sequence)) { "Cannot release role sequence" }
        check(nativeMultiPositions(handle, sequence)[1] == -1) { "Role sequence was not emptied" }
        residentRoles.remove(role)
    }

    private fun memorySample(): Map<String, Any?> {
        val memory = Debug.MemoryInfo()
        Debug.getMemoryInfo(memory)
        val status = File("/proc/self/status").readLines()
        fun statusKiB(name: String): Long? =
            status.firstOrNull { it.startsWith("$name:") }
                ?.substringAfter(':')?.trim()?.substringBefore(' ')?.toLongOrNull()
        return mapOf(
            "pssKiB" to memory.totalPss,
            "privateDirtyKiB" to memory.totalPrivateDirty,
            "rssKiB" to statusKiB("VmRSS"),
            "rssHighWaterKiB" to statusKiB("VmHWM"),
            "anonymousRssKiB" to statusKiB("RssAnon"),
            "fileRssKiB" to statusKiB("RssFile"),
            "swapKiB" to statusKiB("VmSwap"),
        )
    }

    fun close() {
        if (closed) return
        closed = true
        channel.setMethodCallHandler(null)
        if (handle != 0L) {
            cancelled.set(true)
            nativeSetCancelled(handle, true)
            worker.execute { nativeDestroy(handle) }
        }
        worker.shutdown()
    }

    private external fun nativeCreate(): Long
    private external fun nativeSetCancelled(handle: Long, value: Boolean)
    private external fun nativeLoad(handle: Long, path: ByteArray, context: Int, sequences: Int)
    private external fun nativeLoadAdapter(handle: Long, slot: Int, path: ByteArray, scale: Float)
    private external fun nativeSelectAdapter(handle: Long, slot: Int)
    private external fun nativePrepare(handle: Long, instructions: ByteArray, examples: Array<ByteArray>, input: ByteArray): IntArray
    private external fun nativePrefillFixedPrefix(handle: Long, tokens: IntArray, sequence: Int): Long
    private external fun nativeSaveFixedPrefix(handle: Long, tokens: IntArray, path: ByteArray, sequence: Int): Long
    private external fun nativeRestoreFixedPrefix(handle: Long, tokens: IntArray, path: ByteArray, sequence: Int): Long
    private external fun nativeProbeGenerate(handle: Long, tokens: IntArray, prefix: Int, restored: Boolean, limit: Int): IntArray
    private external fun nativeMultiConfigure(handle: Long, capacity: Int, sequenceLimit: Int): IntArray
    private external fun nativeMultiPrefill(handle: Long, sequence: Int, tokens: IntArray)
    private external fun nativeMultiPositions(handle: Long, sequence: Int): IntArray
    private external fun nativeMultiEvict(handle: Long, sequence: Int): Boolean
    private external fun nativeMultiTrim(handle: Long, sequence: Int, prefix: Int): Boolean
    private external fun nativeMultiCopy(handle: Long, source: Int, target: Int)
    private external fun nativeMultiGenerate(handle: Long, sequence: Int, tokens: IntArray, prefix: Int, resident: Boolean, limit: Int): IntArray
    private external fun nativeMultiRelease(handle: Long)
    private external fun nativeGenerate(
        handle: Long, tokens: IntArray, limit: Int, json: Boolean, grammar: ByteArray?, metrics: LongArray, reused: Int,
        sequence: Int, copyFrom: Int, split: Int,
    ): ByteArray
    private external fun nativeReset(handle: Long)
    private external fun nativeUnload(handle: Long)
    private external fun nativeDestroy(handle: Long)

    private companion object {
        // Sequence 0 is the working sequence; each role keeps one resident id.
        val roleSequences = mapOf("planner" to 1, "synthesizer" to 2, "judge" to 3)
        // The same values as `baseModel` in lib/app/local_models.dart.
        const val MODEL_FILE = "Qwen_Qwen3-0.6B-Q4_K_M.gguf"
        const val MODEL_BYTES = 484220320L
        val checkpointLock = ReentrantLock()
        val libraryAvailable = try {
            System.loadLibrary("croptimum_slm")
            true
        } catch (_: UnsatisfiedLinkError) {
            false
        }
    }
}
