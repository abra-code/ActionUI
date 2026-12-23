package com.abracode.actionui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The placeholder of an AsyncImage keeps its own size at the frame's alignment, as on iOS. A resizable image is
 * handed its whole frame, and the glyph was drawn in the frame's top leading corner, where a round clipShape cut it.
 */
@RunWith(AndroidJUnit4::class)
class AsyncImagePlaceholderTest {
    @get:Rule
    val rule = createComposeRule()

    private val window = "async-image-placeholder-${System.nanoTime()}"

    /** The middle of the red glyph's extent across and down, as fractions of the frame. */
    private fun glyphMiddle(frame: String): Pair<Float, Float> {
        rule.setContent {
            Box(Modifier.background(Color.White).testTag("root")) {
                ActionUI.Render("""{ "type": "AsyncImage", "id": 1, "properties": { "placeholder": "circle.fill",
                    "foregroundStyle": "#FF0000", "frame": $frame } }""", windowUUID = window)
            }
        }
        val map = rule.onNodeWithTag("root").captureToImage().toPixelMap()
        val red = { x: Int, y: Int -> map[x, y].let { it.red > 0.9f && it.green < 0.3f } }
        val xs = (0 until map.width).filter { x -> (0 until map.height).any { y -> red(x, y) } }
        val ys = (0 until map.height).filter { y -> (0 until map.width).any { x -> red(x, y) } }
        assertTrue("the glyph is drawn", xs.isNotEmpty())
        return (xs.first() + xs.last()) / 2f / map.width to (ys.first() + ys.last()) / 2f / map.height
    }

    @Test
    fun aPlaceholderIsCenteredInTheFrame() {
        val (x, y) = glyphMiddle("""{ "width": 120, "height": 120 }""")
        assertEquals(0.5f, x, 0.04f)
        assertEquals(0.5f, y, 0.04f)
    }

    @Test
    fun aPlaceholderTakesTheFramesAlignment() {
        val (x, y) = glyphMiddle("""{ "width": 120, "height": 120, "alignment": "bottomTrailing" }""")
        assertTrue("trailing: $x", x > 0.75f)
        assertTrue("bottom: $y", y > 0.75f)
    }
}
