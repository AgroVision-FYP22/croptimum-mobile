package org.croptimum.croptimum_mobile

import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class KvLimitsTest {
    private val mib = 1024L * 1024
    private val needed = ContextPlan.RESIDENT.kvBytes + ContextPlan.MODEL_AND_RESERVE_BYTES

    @Test
    fun theLimitIsForEachPromptAndIncludesExactly150MiB() {
        assertEquals(157_286_400L, MAX_PREFIX_STATE_BYTES)
        for (role in listOf("planner", "synthesizer", "judge")) checkPrefixState(role, 1371, 150 * mib)
    }

    @Test
    fun aLargerStateIsRefusedWithTheRoleTheTokensAndTheSizes() {
        val error = assertThrows(PrefixTooLargeException::class.java) {
            checkPrefixState("judge", 1400, 150 * mib + 1)
        }
        for (part in listOf("judge", "1400 tokens", "157286401", "157286400")) {
            assertTrue(part, error.message!!.contains(part))
        }
    }

    @Test
    fun normalBuildsKeepTheSmallContextWhateverIsFree() {
        assertEquals(ContextPlan.SINGLE, ContextPlan.choose(ContextPlan.SINGLE, 0))
        assertEquals(224 * mib, ContextPlan.SINGLE.kvBytes)
    }

    @Test
    fun residentRolesNeedRoomForTheirWholeContext() {
        assertEquals(560 * mib, ContextPlan.RESIDENT.kvBytes)
        assertEquals(ContextPlan.RESIDENT, ContextPlan.choose(ContextPlan.RESIDENT, needed))
        val small = ContextPlan.choose(ContextPlan.RESIDENT, needed - 1)
        assertEquals("low_memory_for_resident_context", small.limitation)
        assertEquals(ContextPlan.SINGLE, small.copy(limitation = null))
    }

    @Test
    fun theResidentContextHoldsThreeLongPromptsAndAFullTurn() {
        val prompts = listOf(1092, 1092, 878)
        assertTrue(prompts.sum() + 1092 + 400 + 512 <= ContextPlan.RESIDENT.tokens)
    }
}
