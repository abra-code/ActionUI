package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Toolbar buttons keep Material's colors by default; an explicit style around the view that carries the toolbar
 * colors them as on iOS 27.2 (measured): a foregroundStyle colors text buttons, a tint colors icon-only buttons, and
 * that view's own style does not reach its toolbar.
 */
@RunWith(AndroidJUnit4::class)
class ToolbarStyleTest {
    @get:Rule
    val rule = createComposeRule()

    private val red = Color(0xFFFF0000)
    private val green = Color(0xFF00AA00)
    private var primary = Color.Unspecified

    private fun open(window: String, stackStyle: String = "", screenStyle: String = "") {
        val json = """{"type": "NavigationStack", "id": 1, "properties": {$stackStyle}, "content": {
            "type": "VStack", "id": 2, "properties": {"navigationTitle": "Screen" ${if (screenStyle.isEmpty()) "" else ", $screenStyle"}},
            "toolbar": [{"type": "ToolbarItemGroup", "id": 3, "properties": {"placement": "topBarTrailing"}, "children": [
                {"type": "Button", "id": 4, "properties": {"title": "Cancel", "actionID": "cancel"}},
                {"type": "Button", "id": 5, "properties": {"systemImage": "plus", "accessibilityLabel": "Add", "actionID": "add"}}]}],
            "children": [{"type": "Text", "id": 6, "properties": {"text": "Body"}}]}}"""
        rule.setContent {
            primary = MaterialTheme.colorScheme.primary
            Box(Modifier.size(400.dp, 600.dp)) { ActionUI.Render(json, windowUUID = window) }
        }
        rule.waitForIdle()
    }

    private fun colorsOf(node: SemanticsNodeInteraction): Set<Color> {
        val pixels = node.captureToImage().toPixelMap()
        val colors = HashSet<Color>()
        for (x in 0 until pixels.width) for (y in 0 until pixels.height) colors.add(pixels[x, y])
        return colors
    }

    private fun text() = colorsOf(rule.onNodeWithText("Cancel"))
    private fun icon() = colorsOf(rule.onNodeWithContentDescription("Add"))

    @Test
    fun withNoStyleTheButtonsKeepMaterialsColors() {
        open("toolbar-style-default")
        assertTrue("the text button is in the accent color", text().contains(primary))
        assertFalse("the icon is not red", icon().contains(red))
    }

    @Test
    fun aForegroundStyleAroundTheToolbarColorsTextButtonsOnly() {
        open("toolbar-style-foreground", stackStyle = """"foregroundStyle": "#FF0000"""")
        assertTrue("the text button is red", text().contains(red))
        assertFalse("the icon button is not red", icon().contains(red))
    }

    @Test
    fun aTintAroundTheToolbarColorsIconButtonsOnly() {
        open("toolbar-style-tint", stackStyle = """"tint": "#00AA00"""")
        assertTrue("the icon button is green", icon().contains(green))
        assertFalse("the text button is not green", text().contains(green))
    }

    @Test
    fun aForegroundStyleAroundTheScreenReachesItsContent() {
        // Material's Scaffold sets its own content color; the style around the screen still reaches the page, as on iOS.
        open("toolbar-style-body", stackStyle = """"foregroundStyle": "#FF0000"""")
        assertTrue("the body text is red", colorsOf(rule.onNodeWithText("Body")).contains(red))
    }

    @Test
    fun theScreensOwnStyleDoesNotReachItsToolbar() {
        open("toolbar-style-own", screenStyle = """"foregroundStyle": "#FF0000", "tint": "#00AA00"""")
        assertFalse("the text button is not red", text().contains(red))
        assertFalse("the icon button is not green", icon().contains(green))
        assertTrue("the text button is in the accent color", text().contains(primary))
    }

    @Test
    fun theScreensOwnStyleWinsInItsContent() {
        open("toolbar-style-inner", stackStyle = """"foregroundStyle": "#FF0000"""", screenStyle = """"foregroundStyle": "#0000FF"""")
        val body = colorsOf(rule.onNodeWithText("Body"))
        assertTrue("the body text is blue", body.contains(Color(0xFF0000FF)))
        assertFalse("the body text is not red", body.contains(red))
        assertTrue("the toolbar still takes the style around it", text().contains(red))
    }

    @Test
    fun aDisabledToolbarButtonUnderAStyleStillLooksDisabled() {
        open("toolbar-style-disabled", stackStyle = """"foregroundStyle": "#FF0000", "tint": "#00AA00", "disabled": true""")
        assertFalse("the disabled text button is not full red", text().contains(red))
        assertFalse("the disabled icon button is not full green", icon().contains(green))
    }
}
