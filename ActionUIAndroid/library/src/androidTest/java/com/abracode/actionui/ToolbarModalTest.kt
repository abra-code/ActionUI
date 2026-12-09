package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A toolbar Button that carries its own sheet, full-screen cover or popover opens it on tap, as a Button anywhere
 * else does, and the modal takes the environment around the view that carries the toolbar: an ancestor's style, not
 * that view's own (measured on iOS 27.2: SwiftUI creates toolbar items at the .toolbar modifier, outside the
 * view's own modifiers).
 */
@RunWith(AndroidJUnit4::class)
class ToolbarModalTest {
    @get:Rule
    val rule = createComposeRule()

    private val red = Color(0xFFFF0000)
    private val blue = Color(0xFF0000FF)

    private val inside = """{"type": "VStack", "id": 20, "children": [
        {"type": "Text", "id": 21, "properties": {"text": "Text inside"}}]}"""

    /** A NavigationStack whose screen carries one toolbar Button with [modal] (a key and a subview). */
    private fun screen(modal: String, button: String = """"title": "Info"""", stackStyle: String = "", screenStyle: String = "") =
        """{"type": "NavigationStack", "id": 1, "properties": {$stackStyle}, "content": {
            "type": "VStack", "id": 2, "properties": {"navigationTitle": "Screen" ${if (screenStyle.isEmpty()) "" else ", $screenStyle"}},
            "toolbar": [{"type": "ToolbarItem", "id": 3, "properties": {"placement": "topBarTrailing"},
                "content": {"type": "Button", "id": 4, "properties": {$button, "actionID": "info"}, $modal}}],
            "children": [{"type": "Text", "id": 5, "properties": {"text": "Body"}}]}}"""

    private fun open(json: String, window: String) {
        rule.setContent { Box(Modifier.size(400.dp, 600.dp)) { ActionUI.Render(json, windowUUID = window) } }
        rule.waitForIdle()
    }

    private fun colorsOf(text: String): Set<Color> {
        val pixels = rule.onNodeWithText(text).captureToImage().toPixelMap()
        val colors = HashSet<Color>()
        for (x in 0 until pixels.width) for (y in 0 until pixels.height) colors.add(pixels[x, y])
        return colors
    }

    @Test
    fun aToolbarButtonOpensItsSheet() {
        open(screen(""""sheet": $inside"""), "toolbar-modal-sheet")
        rule.onNodeWithText("Info").performClick()
        rule.waitForIdle()
        rule.onNodeWithText("Text inside").assertExists()
    }

    @Test
    fun aToolbarIconButtonOpensItsFullScreenCover() {
        open(screen(""""fullScreenCover": $inside""", button = """"systemImage": "info.circle", "accessibilityLabel": "Info""""),
            "toolbar-modal-cover")
        rule.onNodeWithContentDescription("Info").performClick()
        rule.waitForIdle()
        rule.onNodeWithText("Text inside").assertExists()
    }

    @Test
    fun aToolbarButtonTogglesItsPopover() {
        open(screen(""""popover": $inside"""), "toolbar-modal-popover")
        rule.onNodeWithText("Info").performClick()
        rule.waitForIdle()
        rule.onNodeWithText("Text inside").assertExists()
    }

    @Test
    fun aToolbarSheetTakesTheStyleAroundTheToolbarCarrier() {
        open(screen(""""sheet": $inside""", stackStyle = """"foregroundStyle": "#FF0000"""",
            screenStyle = """"foregroundStyle": "#0000FF""""), "toolbar-modal-style")
        rule.onNodeWithText("Info").performClick()
        rule.waitForIdle()
        val colors = colorsOf("Text inside")
        assertTrue("the text takes the stack's style", colors.contains(red))
        assertFalse("the text does not take the screen's own style", colors.contains(blue))
    }
}
