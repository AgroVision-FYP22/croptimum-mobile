package org.croptimum.croptimum_mobile

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class RoleAdaptersTest {
    private val planner = AdapterSpec("a", 1.0)
    private val judge = AdapterSpec("b", 1.0)
    private val both = mapOf("planner" to planner, "judge" to judge)
    private val files = mutableMapOf("planner" to "a", "judge" to "b")
    private val misfits = mutableSetOf<String>()
    private var cancelled = false

    /** What the native context has applied. */
    private var applied: String? = null
    private val adapters = RoleAdapters(
        sizeOf = { role -> files[role]?.let { 10L } },
        hashOf = { files.getValue(it) },
        attach = { role, _ -> check(role !in misfits) },
        apply = { applied = it },
        checkCancelled = { check(!cancelled) { "cancelled" } },
    )

    @Test
    fun appliesExactlyTheAdapterOfEachRole() {
        adapters.load(both)
        assertEquals(20L, adapters.bytes)
        adapters.select("planner", planner)
        assertEquals("planner", applied)
        adapters.select("synthesizer", null)
        assertEquals(null, applied)
        adapters.select("judge")
        assertEquals("judge", applied)
        adapters.select(null)
        assertEquals(null, applied)
    }

    @Test
    fun aCallWithoutARoleRunsBareWhenNothingIsConfigured() {
        adapters.load(emptyMap())
        applied = "judge"
        adapters.select(null, null)
        assertEquals(null, applied)
        assertEquals("none", adapters.identity(null))
    }

    @Test
    fun refusesACallThatNamesAnotherAdapter() {
        adapters.load(both)
        for (wrong in listOf(null, judge, AdapterSpec("a", 0.5))) {
            assertThrows(IllegalStateException::class.java) { adapters.select("planner", wrong) }
        }
        assertThrows(IllegalStateException::class.java) { adapters.select("synthesizer", planner) }
        assertEquals(null, applied)
    }

    @Test
    fun anUnusableAdapterFailsItsRoleOnly() {
        val breakages = listOf<() -> Unit>(
            { files.remove("planner") },
            { files["planner"] = "damaged" },
            { files["planner"] = "a"; misfits += "planner" },
        )
        for (damage in breakages) {
            damage()
            adapters.load(both)
            assertThrows(IllegalStateException::class.java) { adapters.select("planner", planner) }
            assertThrows(IllegalStateException::class.java) { adapters.select("planner") }
            adapters.select("judge", judge)
            assertEquals("judge", applied)
            assertEquals("none", adapters.identity("planner"))
            assertEquals(10L, adapters.bytes)
        }
    }

    @Test
    fun identityFollowsContentAndScale() {
        adapters.load(emptyMap())
        assertEquals("none", adapters.identity("planner"))
        assertEquals("none", adapters.identity())
        adapters.load(both)
        val first = adapters.identity("planner")
        assertNotEquals(first, adapters.identity("judge"))
        assertEquals("none", adapters.identity("synthesizer"))
        adapters.load(mapOf("planner" to AdapterSpec("a", 0.5)))
        assertNotEquals(first, adapters.identity("planner"))
    }

    @Test
    fun aReloadForgetsEarlierAdapters() {
        adapters.load(both)
        adapters.load(emptyMap())
        assertThrows(IllegalStateException::class.java) { adapters.select("planner", planner) }
        assertEquals(0L, adapters.bytes)
    }

    @Test
    fun cancellationStopsTheLoadAndAnUnknownRoleIsRefused() {
        misfits += "planner"
        cancelled = true
        assertThrows(IllegalStateException::class.java) { adapters.load(both) }
        assertThrows(IllegalArgumentException::class.java) {
            adapters.load(mapOf("weather" to planner))
        }
    }

    @Test
    fun allThreeRolesCanHaveTheirOwnAdapter() {
        val synthesizer = AdapterSpec("c", 1.0)
        files["synthesizer"] = "c"
        adapters.load(both + ("synthesizer" to synthesizer))
        for ((role, spec) in both + ("synthesizer" to synthesizer)) {
            adapters.select(role, spec)
            assertEquals(role, applied)
        }
        assertEquals(3, listOf("planner", "synthesizer", "judge").map(adapters::identity).toSet().size)
        assertEquals(30L, adapters.bytes)
    }
}
