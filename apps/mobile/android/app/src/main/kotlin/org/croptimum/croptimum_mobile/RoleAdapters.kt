package org.croptimum.croptimum_mobile

import java.io.IOException

/** A LoRA adapter named by the content of its file and the applied scale. */
internal data class AdapterSpec(val sha256: String, val scale: Double) {
    val identity get() = "$sha256@$scale"

    companion object {
        fun from(value: Map<*, *>) = AdapterSpec(value["sha256"] as String, value["scale"] as Double)
    }
}

/**
 * The adapters loaded with the current model, at most one per role.
 *
 * [select] runs before every operation that decodes. It replaces the whole
 * native set, so whatever an earlier call left behind, after an error, a
 * timeout or a cancellation, never reaches the next one. A role whose
 * requested adapter could not be used fails; it never runs without it.
 *
 * Owned by the inference worker. The functions are the native and file access.
 */
internal class RoleAdapters(
    private val sizeOf: (role: String) -> Long?,
    private val hashOf: (role: String) -> String,
    private val attach: (role: String, scale: Double) -> Unit,
    private val apply: (role: String?) -> Unit,
    private val checkCancelled: () -> Unit,
) {
    private val ready = mutableMapOf<String, AdapterSpec>()
    private val unusable = mutableMapOf<String, String>()

    /** Size of the usable adapter files, close to what their tensors occupy. */
    var bytes = 0L
        private set

    /** Call once after a model load. Only a cancellation is thrown. */
    fun load(requested: Map<String, AdapterSpec>) {
        clear()
        for ((role, spec) in requested) {
            require(role in ADAPTER_ROLES) { "The $role role takes no adapter" }
            val size = sizeOf(role)
            val problem = when {
                size == null -> "missing"
                !(spec.scale > 0 && spec.scale.isFinite()) -> "given an invalid scale"
                else -> try {
                    if (hashOf(role) != spec.sha256) {
                        "corrupt"
                    } else {
                        attach(role, spec.scale)
                        null
                    }
                } catch (_: IOException) {
                    "unreadable"
                } catch (_: IllegalStateException) {
                    checkCancelled()
                    "incompatible with the model"
                }
            }
            if (problem == null) {
                ready[role] = spec
                bytes += size!!
            } else {
                unusable[role] = problem
            }
        }
    }

    /** Forget all adapters. The native side frees them with the model. */
    fun clear() {
        ready.clear()
        unusable.clear()
        bytes = 0
    }

    /** Apply exactly [role]'s adapter, which must be the [expected] one. */
    fun select(role: String?, expected: AdapterSpec?) {
        unusable[role]?.let { error("The $role adapter is $it") }
        check(ready[role] == expected) { "The $role adapter is not the requested one" }
        apply(role.takeIf { expected != null })
    }

    /** Apply [role]'s own adapter, or none if it has none. */
    fun select(role: String?) = select(role, ready[role])

    /** Part of every KV identity of [role]. */
    fun identity(role: String?) = ready[role]?.identity ?: "none"

    /** All roles together, for facts about the whole configuration. */
    fun identity() = ready.entries.sortedBy { it.key }
        .joinToString(",") { "${it.key}=${it.value.identity}" }.ifEmpty { "none" }

    companion object {
        val ADAPTER_ROLES = setOf("planner", "synthesizer", "judge")
    }
}
