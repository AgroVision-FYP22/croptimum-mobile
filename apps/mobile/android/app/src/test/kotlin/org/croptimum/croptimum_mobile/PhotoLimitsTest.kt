package org.croptimum.croptimum_mobile

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PhotoLimitsTest {
    @Test
    fun `a large photo keeps its shape and fits`() {
        assertEquals(2048 to 1536, PhotoLimits.fit(8000, 6000))
        assertEquals(1536 to 2048, PhotoLimits.fit(6000, 8000))
        assertEquals(2048 to 1, PhotoLimits.fit(30000, 2))
    }

    @Test
    fun `a small photo is not enlarged`() {
        assertEquals(640 to 480, PhotoLimits.fit(640, 480))
    }

    @Test
    fun `the pixel count does not overflow`() {
        assertFalse(PhotoLimits.tooManyPixels(5000, 4000))
        assertTrue(PhotoLimits.tooManyPixels(5001, 4000))
        assertTrue(PhotoLimits.tooManyPixels(100_000, 100_000))
    }

    @Test
    fun `a file at the limit is read whole and one over it is not`() {
        val bytes = ByteArray(200_000) { it.toByte() }
        assertArrayEquals(bytes, bytes.inputStream().readAtMost(200_000))
        assertNull(bytes.inputStream().readAtMost(199_999))
    }
}
