package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A TextEditor takes the room its frame gives it, as SwiftUI's does: framed 100 tall in a VStack it
 * is 100 tall and as wide as the stack (the frame wrapped it to one line, 56, and Material's default
 * width, 280), and in a VStack in a vertical ScrollView it is as wide as the stack too. The layout
 * parity fixture texteditor-fixed-height-fills-width measures the frame, not the editor in it.
 */
@RunWith(AndroidJUnit4::class)
class TextEditorFrameFillTest {
    @get:Rule
    val rule = createComposeRule()

    private fun editorSize(json: String): Pair<Float, Float> {
        rule.setContent {
            Box(Modifier.size(400.dp, 300.dp).consumeWindowInsets(WindowInsets.safeDrawing)) {
                ActionUI.Render(json, windowUUID = "texteditor-frame-fill")
            }
        }
        rule.waitForIdle()
        val bounds = rule.onNode(hasSetTextAction()).getUnclippedBoundsInRoot()
        return (bounds.right - bounds.left).value to (bounds.bottom - bounds.top).value
    }

    @Test
    fun aFixedHeightFrameGivesTheEditorItsHeightAndTheStackWidth() {
        val json = """{"type": "VStack", "id": 1, "properties": {"spacing": 0, "frame": {"width": 400, "height": 300}}, "children": [
            {"type": "TextEditor", "id": 2, "properties": {"frame": {"height": 100}}}]}"""
        val (width, height) = editorSize(json)
        assertEquals(400f, width, 0.5f)
        assertEquals(100f, height, 0.5f)
    }

    @Test
    fun anEditorInAScrollingStackIsAsWideAsTheStack() {
        val json = """{"type": "ScrollView", "id": 1, "properties": {"frame": {"width": 400, "height": 300}}, "content":
            {"type": "VStack", "id": 2, "children": [{"type": "TextEditor", "id": 3}]}}"""
        val (width, _) = editorSize(json)
        assertEquals(400f, width, 0.5f)
    }
}
