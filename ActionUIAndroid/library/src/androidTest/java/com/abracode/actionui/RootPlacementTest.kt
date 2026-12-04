package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.unit.DpRect
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A window's root is placed as SwiftUI places a window's content: offered the room the host gives
 * (here `fillMaxSize()` in a 400 x 300 box, as the example apps call it) and centered in it. A root that
 * hugs keeps its size in the middle; a frame with a maximum takes the room up to its cap. A host that
 * does not fill (an embedded view) still gets the root's own size. The layout parity fixtures cannot
 * show this: each fixture's root has a fixed frame the size of its box.
 */
@RunWith(AndroidJUnit4::class)
class RootPlacementTest {
    @get:Rule
    val rule = createComposeRule()

    private fun textBounds(json: String, fill: Boolean): DpRect {
        rule.setContent {
            Box(Modifier.size(400.dp, 300.dp).consumeWindowInsets(WindowInsets.safeDrawing)) {
                ActionUI.Render(json, modifier = if (fill) Modifier.fillMaxSize() else Modifier, windowUUID = "root-placement")
            }
        }
        rule.waitForIdle()
        return rule.onNodeWithText("Marker").getUnclippedBoundsInRoot()
    }

    private fun assertCenter(bounds: DpRect, x: Float, y: Float) {
        assertEquals(x, ((bounds.left + bounds.right) / 2).value, 1f)
        assertEquals(y, ((bounds.top + bounds.bottom) / 2).value, 1f)
    }

    @Test
    fun aRootThatHugsIsCenteredInTheWindow() {
        val json = """{"type": "VStack", "id": 1, "children": [{"type": "Text", "id": 2, "properties": {"text": "Marker"}}]}"""
        assertCenter(textBounds(json, fill = true), 200f, 150f)
    }

    @Test
    fun aRootWithAnUnlimitedFrameTakesTheWindow() {
        // The frame takes all the room and puts the stack at its leading edge, centered vertically.
        val json = """{"type": "VStack", "id": 1, "properties": {"frame": {"maxWidth": "infinity", "maxHeight": "infinity", "alignment": "leading"}},
            "children": [{"type": "Text", "id": 2, "properties": {"text": "Marker"}}]}"""
        val bounds = textBounds(json, fill = true)
        assertEquals(0f, bounds.left.value, 1f)
        assertEquals(150f, ((bounds.top + bounds.bottom) / 2).value, 1f)
    }

    @Test
    fun aRootWithACappedFrameTakesItsCapCentered() {
        val json = """{"type": "VStack", "id": 1, "properties": {"frame": {"maxWidth": 200, "alignment": "leading"}},
            "children": [{"type": "Text", "id": 2, "properties": {"text": "Marker"}}]}"""
        val bounds = textBounds(json, fill = true)
        assertEquals(100f, bounds.left.value, 1f)
        assertEquals(150f, ((bounds.top + bounds.bottom) / 2).value, 1f)
    }

    private fun cappedRoot(cap: String) = """{"type": "VStack", "id": 1, "properties": {"frame": {"maxWidth": $cap, "maxHeight": $cap}},
        "children": [{"type": "Text", "id": 2, "properties": {"text": "Marker"}}]}"""

    @Test
    fun aNegativeFrameCapDoesNotCrash() {
        // The frame's own widthIn clamps a negative cap to 0; it must not become a negative minimum here.
        textBounds(cappedRoot("-50"), fill = true)
    }

    @Test
    fun aNaNFrameCapDoesNotCrash() {
        // doubleOrNull reads the string "NaN" as a number.
        textBounds(cappedRoot("\"NaN\""), fill = true)
    }

    @Test
    fun aGroupRootsViewsAreOneUnderAnother() {
        val json = """{"type": "Group", "id": 1, "children": [{"type": "Text", "id": 2, "properties": {"text": "Marker"}},
            {"type": "Text", "id": 3, "properties": {"text": "Second"}}]}"""
        val first = textBounds(json, fill = true)
        val second = rule.onNodeWithText("Second").getUnclippedBoundsInRoot()
        assertEquals(first.bottom.value, second.top.value, 1f)
        // The two as a block are centered in the window.
        assertEquals(150f, ((first.top + second.bottom) / 2).value, 1f)
    }

    @Test
    fun aHostThatDoesNotFillGetsTheRootsOwnSize() {
        // The Box puts a child of its own size at its top leading corner.
        val json = """{"type": "VStack", "id": 1, "children": [{"type": "Text", "id": 2, "properties": {"text": "Marker"}}]}"""
        val bounds = textBounds(json, fill = false)
        assertEquals(0f, bounds.left.value, 1f)
        assertEquals(0f, bounds.top.value, 1f)
    }
}
