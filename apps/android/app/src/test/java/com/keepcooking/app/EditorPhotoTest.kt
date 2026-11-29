package com.keepcooking.app

import com.keepcooking.app.ui.screens.computeDownscaleDims
import com.keepcooking.app.ui.screens.dataUrlToBytes
import com.keepcooking.app.ui.screens.isPhotoDataUrl
import com.keepcooking.app.ui.screens.jpegDataUrl
import com.keepcooking.app.ui.screens.resolvePhotoUrl
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Editor photo helpers: downscale math, data-URL detection and round-trip. */
class EditorPhotoTest {

    @Test
    fun `downscale caps the longest edge preserving aspect`() {
        assertEquals(1024 to 768, computeDownscaleDims(4000, 3000))
        assertEquals(768 to 1024, computeDownscaleDims(3000, 4000))
        assertEquals(1024 to 1024, computeDownscaleDims(2000, 2000))
    }

    @Test
    fun `downscale leaves small images untouched`() {
        assertEquals(100 to 80, computeDownscaleDims(100, 80))
        assertEquals(1024 to 512, computeDownscaleDims(1024, 512))
    }

    @Test
    fun `downscale guards degenerate input`() {
        assertEquals(1 to 1, computeDownscaleDims(0, 100))
        assertEquals(1 to 1, computeDownscaleDims(-5, -5))
    }

    @Test
    fun `isPhotoDataUrl detects data urls`() {
        assertTrue(isPhotoDataUrl("data:image/jpeg;base64,/9j/"))
        assertTrue(isPhotoDataUrl("  DATA:image/jpeg;base64,xx"))
        assertFalse(isPhotoDataUrl("https://example.com/a.jpg"))
        assertFalse(isPhotoDataUrl("photos/a/thumb.jpg"))
        assertFalse(isPhotoDataUrl(null))
        assertFalse(isPhotoDataUrl("   "))
    }

    @Test
    fun `data url round-trips bytes`() {
        val bytes = byteArrayOf(1, 2, 3, -1, 0, 127)
        val url = jpegDataUrl(bytes)
        assertTrue(url.startsWith("data:image/jpeg;base64,"))
        assertArrayEquals(bytes, dataUrlToBytes(url))
    }

    @Test
    fun `dataUrlToBytes rejects malformed input`() {
        assertNull(dataUrlToBytes(null))
        assertNull(dataUrlToBytes("https://example.com/a.jpg"))
        assertNull(dataUrlToBytes("data:image/jpeg;base64,"))
        assertNull(dataUrlToBytes("data:image/jpeg;base64"))
        assertNull(dataUrlToBytes("data:image/jpeg;base64,!!!not-base64!!!"))
    }

    @Test
    fun `resolvePhotoUrl passes editor data urls straight through`() {
        val url = "data:image/jpeg;base64,/9j/abc"
        assertEquals(url, resolvePhotoUrl(url))
    }
}
