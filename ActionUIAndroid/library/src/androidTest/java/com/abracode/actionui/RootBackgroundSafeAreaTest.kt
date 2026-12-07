package com.abracode.actionui

import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onRoot
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A window root's color background reaches into the safe area where the root reaches the safe area's edge, as
 * SwiftUI's background(_:) with a color does (Helpers/SafeAreaHelper.kt, RootSafeAreaBackground): a filling root
 * paints under the status bar, a root centered in the window does not. It stopped at the safe area.
 */
@RunWith(AndroidJUnit4::class)
class RootBackgroundSafeAreaTest {
    @get:Rule
    val rule = createComposeRule()

    /** The color of the pixel in the middle of the status bar's band, and that band's height in pixels. */
    private fun statusBarPixel(json: String, windowUUID: String): Pair<Color, Int> {
        var top = 0
        rule.setContent {
            top = WindowInsets.safeDrawing.getTop(LocalDensity.current)
            // As an app's host gives the root the window (ActionUI.Render wraps its content by default).
            ActionUI.Render(json, modifier = Modifier.fillMaxSize(), windowUUID = windowUUID)
        }
        rule.waitForIdle()
        val pixels = rule.onRoot().captureToImage().toPixelMap()
        return pixels[pixels.width / 2, top / 2] to top
    }

    @Test
    fun aFillingRootsColorReachesUnderTheStatusBar() {
        val (color, top) = statusBarPixel("""{"type": "VStack", "properties": {"background": "#FF0000",
            "frame": {"maxWidth": "infinity", "maxHeight": "infinity"}},
            "children": [{"type": "Text", "properties": {"text": "Filling"}}]}""", "root-background-filling")
        assertTrue("the test window has a status bar inset", top > 0)
        assertEquals(Color.Red, color)
    }

    @Test
    fun aCenteredRootsColorStaysOnTheRoot() {
        val (color, top) = statusBarPixel("""{"type": "Text", "properties": {"text": "Centered", "background": "#FF0000"}}""",
            "root-background-centered")
        assertTrue("the test window has a status bar inset", top > 0)
        assertNotEquals(Color.Red, color)
    }
}
