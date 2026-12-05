package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A Divider in a frame larger than its line is centered in the frame across its stack's axis, as SwiftUI's is
 * (a frame centers its content unless given an alignment; measured on macOS, 2026-12-04 review). In an HStack
 * the vertical line was drawn at the frame's leading edge.
 */
@RunWith(AndroidJUnit4::class)
class DividerFrameTest {
    @get:Rule
    val rule = createComposeRule()

    private fun render(json: String) {
        rule.setContent {
            Box(Modifier.size(300.dp, 300.dp).consumeWindowInsets(WindowInsets.safeDrawing)) {
                ActionUI.Render(json, windowUUID = "divider-frame")
            }
        }
        rule.waitForIdle()
    }

    /** The middle of the line's pixels of the node tagged "line", along x (or y), as a fraction of its extent. */
    private fun lineCenter(alongX: Boolean): Float {
        val pixels = rule.onNodeWithTag("line").captureToImage().toPixelMap()
        val extent = if (alongX) pixels.width else pixels.height
        // The capture includes what is behind the frame: the line is what differs from the most common color.
        val line = (0 until extent).map { i -> if (alongX) pixels[i, pixels.height / 2] else pixels[pixels.width / 2, i] }
        val background = line.groupingBy { it }.eachCount().maxBy { it.value }.key
        val drawn = line.indices.filter { line[it] != background }
        assertTrue("no line drawn in $extent px", drawn.isNotEmpty())
        assertTrue("the line fills the frame: ${drawn.size} of $extent px", drawn.size < extent / 2)
        return (drawn.first() + drawn.last() + 1) / 2f / extent
    }

    private fun divider(frame: String) =
        """{"type": "Divider", "id": 3, "properties": {"accessibilityIdentifier": "line", "frame": $frame}}"""

    @Test
    fun aVerticalDividerIsCenteredInItsFrame() {
        render("""{"type": "HStack", "id": 1, "children": [${divider("""{"width": 41, "height": 50}""")}]}""")
        assertEquals(0.5f, lineCenter(alongX = true), 0.05f)
    }

    @Test
    fun aVerticalDividerFollowsItsFramesAlignment() {
        render("""{"type": "HStack", "id": 1, "children": [${divider("""{"width": 41, "height": 50, "alignment": "leading"}""")}]}""")
        assertTrue(lineCenter(alongX = true) < 0.1f)
    }

    /** With a safeAreaInset the frame goes on the content beside the bar (Helpers/SafeAreaHelper.kt), centered too. */
    @Test
    fun aVerticalDividerWithASafeAreaInsetIsCenteredInItsFrame() {
        val inset = """{"type": "Color", "id": 4, "properties": {"color": "#FF0000", "frame": {"width": 1, "height": 1}}}"""
        val line = """{"type": "Divider", "id": 3, "properties": {"accessibilityIdentifier": "line", "frame": {"width": 41, "height": 50}}, "safeAreaInset": $inset}"""
        render("""{"type": "HStack", "id": 1, "children": [$line]}""")
        assertEquals(0.5f, lineCenter(alongX = true), 0.05f)
    }

    @Test
    fun aHorizontalDividerIsCenteredInItsFrame() {
        render("""{"type": "VStack", "id": 1, "children": [${divider("""{"width": 50, "height": 41}""")}]}""")
        assertEquals(0.5f, lineCenter(alongX = false), 0.05f)
    }
}
