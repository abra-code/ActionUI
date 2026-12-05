package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.material3.ProvideTextStyle
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A Text is at least one line tall, as SwiftUI's is: in a frame shorter than its line it is one line tall and
 * overflows the frame centered (measured on iOS: a line 20.5 tall in a frame 4 tall starts 8.25 above the frame).
 * Before, it was cut to the frame and drawn from the frame's top.
 */
@RunWith(AndroidJUnit4::class)
class TextShortFrameTest {
    @get:Rule
    val rule = createComposeRule()

    private fun render(json: String, window: String) {
        rule.setContent {
            Box(Modifier.size(300.dp, 400.dp).consumeWindowInsets(WindowInsets.safeDrawing)) {
                ActionUI.Render(json, windowUUID = window)
            }
        }
        rule.waitForIdle()
    }

    private fun bounds(text: String) = rule.onNodeWithText(text, useUnmergedTree = true).getUnclippedBoundsInRoot()

    private fun height(text: String) = bounds(text).let { it.bottom.value - it.top.value }

    private fun center(text: String) = bounds(text).let { (it.top.value + it.bottom.value) / 2 }

    // "Line" unframed gives the line's height; the frame 4 tall starts 100 down, so its center is at 102.
    @Test
    fun aTextInAFrameShorterThanItsLineIsCenteredOnTheFrame() {
        render("""{"type": "VStack", "id": 1, "properties": {"spacing": 0}, "children": [
            {"type": "Color", "id": 2, "properties": {"color": "#0000FF", "frame": {"width": 20, "height": 100}}},
            {"type": "Text", "id": 3, "properties": {"text": "Short", "frame": {"height": 4}}},
            {"type": "Text", "id": 4, "properties": {"text": "Line"}}]}""", "text-short-frame")
        val line = height("Line")
        assertTrue("a line is taller than the frame ($line)", line > 8f)
        assertEquals("one line tall", line, height("Short"), 1f)
        assertEquals("centered on the frame", 102f, center("Short"), 1f)
        assertEquals("the frame takes 4", 104f, bounds("Line").top.value, 1f)
    }

    // A stack in a frame shorter than its Text is as tall as the line and overflows the frame centered.
    @Test
    fun aStackInAFrameShorterThanItsTextIsCenteredOnTheFrame() {
        render("""{"type": "VStack", "id": 1, "properties": {"spacing": 0}, "children": [
            {"type": "Color", "id": 2, "properties": {"color": "#0000FF", "frame": {"width": 20, "height": 100}}},
            {"type": "HStack", "id": 3, "properties": {"spacing": 0, "alignment": "top", "frame": {"height": 4}}, "children": [
                {"type": "Text", "id": 4, "properties": {"text": "Short"}}]},
            {"type": "Text", "id": 5, "properties": {"text": "Line"}}]}""", "text-short-frame-stack")
        assertEquals("one line tall", height("Line"), height("Short"), 1f)
        assertEquals("centered on the frame", 102f, center("Short"), 1f)
    }

    // In a stack whose frame has room for a line or more, Compose's measure applies: the text shows the lines that
    // fit (a line partly in the frame included), not all of them.
    @Test
    fun aStackInAFrameWithRoomForALineKeepsComposesMeasure() {
        render("""{"type": "VStack", "id": 1, "properties": {"spacing": 0}, "children": [
            {"type": "HStack", "id": 2, "properties": {"spacing": 0, "frame": {"height": 40}}, "children": [
                {"type": "Text", "id": 3, "properties": {"text": "One\nTwo\nThree"}}]},
            {"type": "Text", "id": 4, "properties": {"text": "Line"}}]}""", "text-short-frame-room")
        val line = height("Line")
        assertTrue("a line fits in 40 ($line)", line <= 40f)
        val framed = height("One\nTwo\nThree")
        assertTrue("no taller than the frame ($framed, a line $line)", framed <= 40f + 1f)
        assertEquals("the frame takes 40", 40f, bounds("Line").top.value, 1f)
    }

    // A host style may give the size in em (relative to the default size), which has no pixel size of its own.
    @Test
    fun aTextInAnEmSizedStyleLaysOut() {
        rule.setContent {
            ProvideTextStyle(TextStyle(fontSize = 1.5.em)) {
                Box(Modifier.size(300.dp, 400.dp)) {
                    ActionUI.Render("""{"type": "HStack", "id": 1, "properties": {"frame": {"height": 4}}, "children": [
                        {"type": "Text", "id": 2, "properties": {"text": "Em"}}]}""", windowUUID = "text-short-frame-em")
                }
            }
        }
        rule.waitForIdle()
        assertTrue("one line tall", height("Em") > 8f)
    }
}
