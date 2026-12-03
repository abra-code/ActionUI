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
 * A child whose frame minimum is longer than its stack's room overflows the stack, as SwiftUI's
 * does, instead of stopping the renderer: Compose refuses constraints whose minimum is above the
 * maximum, and the stack measured such a child with exactly those (Common/StackLayout.kt).
 */
@RunWith(AndroidJUnit4::class)
class StackMinimumOverflowTest {
    @get:Rule
    val rule = createComposeRule()

    @Test
    fun aMinimumLongerThanTheStackOverflowsIt() {
        val json = """{"type": "HStack", "id": 1, "properties": {"spacing": 0, "frame": {"width": 200, "height": 60}}, "children": [
            {"type": "Color", "id": 2, "properties": {"color": "#FF0000", "frame": {"minWidth": 300, "height": 40}}}]}"""
        rule.setContent {
            Box(Modifier.size(200.dp, 60.dp).consumeWindowInsets(WindowInsets.safeDrawing).testTag("root")) {
                ActionUI.Render(json, windowUUID = "stack-minimum-overflow")
            }
        }
        rule.waitForIdle()
        val pixels = rule.onNodeWithTag("root").captureToImage().toPixelMap()
        // The Color is wider than the stack, so it covers the stack's whole width.
        val middle = pixels.height / 2
        assertEquals(Color.Red, pixels[1, middle])
        assertEquals(Color.Red, pixels[pixels.width - 2, middle])
    }
}
