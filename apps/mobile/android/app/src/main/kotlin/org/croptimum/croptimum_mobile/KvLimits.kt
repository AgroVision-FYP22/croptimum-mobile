package org.croptimum.croptimum_mobile

/** The state of a role's fixed prompt is larger than the limit for one prompt. */
internal class PrefixTooLargeException(role: String, tokens: Int, bytes: Long) : IllegalStateException(
    "The fixed $role prompt is too long to cache: its $tokens tokens need $bytes bytes, " +
        "above the limit of $MAX_PREFIX_STATE_BYTES bytes for one prompt",
)

/** The limit for the cached state of one role's fixed prompt, not for all roles together. */
internal const val MAX_PREFIX_STATE_BYTES = 150L * 1024 * 1024

/** Throws if the measured state of [role]'s fixed prompt is above the limit. */
internal fun checkPrefixState(role: String, tokens: Int, bytes: Long) {
    if (bytes > MAX_PREFIX_STATE_BYTES) throw PrefixTooLargeException(role, tokens, bytes)
}

/**
 * The size of the native context. llama.cpp allocates and clears the whole KV
 * cache when it creates the context, so every token is paid for from the start,
 * used or not.
 *
 * [limitation] says why the resident roles that were asked for are not there.
 */
internal data class ContextPlan(val tokens: Int, val sequences: Int, val limitation: String? = null) {
    val kvBytes get() = tokens * KV_BYTES_PER_TOKEN

    companion object {
        /** One role at a time, with prefixes on disk: what every normal build uses. */
        val SINGLE = ContextPlan(tokens = 2048, sequences = 1)

        /**
         * Three resident prefixes and the working sequence, for the research
         * modes only. The size covers three prompts of about 1,000 tokens and a
         * working sequence charged in full, as the KV ledger does: about 1,100
         * tokens of prompt, 400 of input and 512 of output.
         */
        val RESIDENT = ContextPlan(tokens = 5120, sequences = 4)

        /** Qwen3-0.6B: 28 layers, keys and values, 8 heads of 128 half floats. */
        const val KV_BYTES_PER_TOKEN = 28L * 2 * 8 * 128 * 2

        /**
         * [wanted] if [freeBytes] holds its cache, the model and a reserve.
         * Otherwise the single-role context with the reason, never a smaller
         * resident one, which would change what an experiment measures.
         */
        fun choose(wanted: ContextPlan, freeBytes: Long): ContextPlan =
            if (wanted.sequences == 1 || freeBytes >= wanted.kvBytes + MODEL_AND_RESERVE_BYTES) wanted
            else SINGLE.copy(limitation = "low_memory_for_resident_context")

        /** Weights, compute buffers and adapters, plus 256 MiB left for the rest of the app. */
        const val MODEL_AND_RESERVE_BYTES = (768L + 256) * 1024 * 1024
    }
}
