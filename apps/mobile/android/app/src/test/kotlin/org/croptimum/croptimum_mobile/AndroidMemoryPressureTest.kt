package org.croptimum.croptimum_mobile

import android.content.ComponentCallbacks2
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

@Suppress("DEPRECATION")
class AndroidMemoryPressureTest {
    @Test
    fun backgroundTrimLevelsDoNotReportDevicePressure() {
        assertFalse(reportsRunningMemoryPressure(ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN))
        assertFalse(reportsRunningMemoryPressure(ComponentCallbacks2.TRIM_MEMORY_BACKGROUND))
        assertFalse(reportsRunningMemoryPressure(ComponentCallbacks2.TRIM_MEMORY_MODERATE))
        assertFalse(reportsRunningMemoryPressure(ComponentCallbacks2.TRIM_MEMORY_COMPLETE))
    }

    @Test
    fun runningLowAndCriticalLevelsReportDevicePressure() {
        assertFalse(reportsRunningMemoryPressure(ComponentCallbacks2.TRIM_MEMORY_RUNNING_MODERATE))
        assertTrue(reportsRunningMemoryPressure(ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW))
        assertTrue(reportsRunningMemoryPressure(ComponentCallbacks2.TRIM_MEMORY_RUNNING_CRITICAL))
    }
}
