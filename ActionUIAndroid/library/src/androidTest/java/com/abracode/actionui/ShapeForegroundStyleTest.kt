package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A shape with no fill or stroke is filled with the foreground style, as in SwiftUI: an author's
 * foregroundStyle on the shape or on an ancestor colors it (Views/ShapeView.kt).
 */
@RunWith(AndroidJUnit4::class)
class ShapeForegroundStyleTest {
    @get:Rule
    val rule = createComposeRule()

    private fun centerColor(json: String): Color {
        rule.setContent {
            Box(Modifier.size(100.dp, 100.dp).consumeWindowInsets(WindowInsets.safeDrawing).testTag("root")) {
                ActionUI.Render(json, windowUUID = "shape-foreground")
            }
        }
        rule.waitForIdle()
        val pixels = rule.onNodeWithTag("root").captureToImage().toPixelMap()
        return pixels[pixels.width / 2, pixels.height / 2]
    }

    @Test
    fun theShapesOwnForegroundStyleFillsIt() {
        val json = """{"type": "Circle", "id": 1, "properties": {"foregroundStyle": "#0000FF", "frame": {"width": 100, "height": 100}}}"""
        assertEquals(Color.Blue, centerColor(json))
    }

    @Test
    fun anAncestorsForegroundStyleFillsIt() {
        val json = """{"type": "VStack", "id": 1, "properties": {"foregroundStyle": "#FF0000"}, "children": [
            {"type": "Rectangle", "id": 2, "properties": {"frame": {"width": 100, "height": 100}}}]}"""
        assertEquals(Color.Red, centerColor(json))
    }

    @Test
    fun aFillWinsOverTheForegroundStyle() {
        val json = """{"type": "Rectangle", "id": 1, "properties": {"fill": "#00FF00", "foregroundStyle": "#FF0000", "frame": {"width": 100, "height": 100}}}"""
        assertEquals(Color.Green, centerColor(json))
    }
}
