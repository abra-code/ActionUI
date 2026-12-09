package com.abracode.actionui

import android.view.View
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.ActionUIViewConstruction
import kotlinx.serialization.json.JsonNull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A sheet or popover takes the foregroundStyle of the views around the element that presents it, and not that
 * element's own, as on iOS (measured on iOS 27.2: SwiftUI attaches the modal outside the element's own modifiers).
 * With no style around it, a button in it takes the accent color.
 */
@RunWith(AndroidJUnit4::class)
class ModalForegroundTest {
    @get:Rule
    val rule = createComposeRule()

    private val red = Color(0xFFFF0000)
    private var primary = Color.Unspecified

    private val inside = """{"type": "VStack", "id": 20, "children": [
        {"type": "Text", "id": 21, "properties": {"text": "Text inside"}},
        {"type": "Button", "id": 22, "properties": {"title": "Button inside", "actionID": "b"}}]}"""

    private fun open(json: String, window: String) {
        rule.setContent {
            primary = MaterialTheme.colorScheme.primary
            Box(Modifier.size(300.dp, 300.dp)) { ActionUI.Render(json, windowUUID = window) }
        }
        rule.waitForIdle()
        rule.onNodeWithText("Anchor").performClick()
        rule.waitForIdle()
    }

    private fun colorsOf(text: String): Set<Color> {
        val pixels = rule.onNodeWithText(text).captureToImage().toPixelMap()
        val colors = HashSet<Color>()
        for (x in 0 until pixels.width) for (y in 0 until pixels.height) colors.add(pixels[x, y])
        return colors
    }

    @Test
    fun aSheetTakesTheStyleAroundItsCarrier() {
        open("""{"type": "VStack", "id": 1, "properties": {"foregroundStyle": "#FF0000"}, "children": [
            {"type": "Button", "id": 2, "properties": {"title": "Anchor", "actionID": "a"}, "sheet": $inside}]}""",
            "modal-fg-sheet")
        assertTrue("the text is red", colorsOf("Text inside").contains(red))
        assertTrue("the button is red", colorsOf("Button inside").contains(red))
    }

    @Test
    fun aPopoverTakesTheStyleAroundItsCarrier() {
        open("""{"type": "VStack", "id": 1, "properties": {"foregroundStyle": "#FF0000"}, "children": [
            {"type": "Button", "id": 2, "properties": {"title": "Anchor", "actionID": "a"}, "popover": $inside}]}""",
            "modal-fg-popover")
        assertTrue("the text is red", colorsOf("Text inside").contains(red))
        assertTrue("the button is red", colorsOf("Button inside").contains(red))
    }

    @Test
    fun aSheetDoesNotTakeItsCarriersOwnStyle() {
        open("""{"type": "Button", "id": 2, "properties": {"title": "Anchor", "actionID": "a", "foregroundStyle": "#FF0000"},
            "sheet": $inside}""", "modal-fg-own-sheet")
        assertFalse("the text is not red", colorsOf("Text inside").contains(red))
        val button = colorsOf("Button inside")
        assertFalse("the button is not red", button.contains(red))
        assertTrue("the button is in the accent color", button.contains(primary))
    }

    @Test
    fun aPopoverDoesNotTakeItsCarriersOwnStyle() {
        open("""{"type": "Button", "id": 2, "properties": {"title": "Anchor", "actionID": "a", "foregroundStyle": "#FF0000"},
            "popover": $inside}""", "modal-fg-own-popover")
        assertFalse("the text is not red", colorsOf("Text inside").contains(red))
        val button = colorsOf("Button inside")
        assertFalse("the button is not red", button.contains(red))
        assertTrue("the button is in the accent color", button.contains(primary))
    }

    private var remembers = 0
    private var factories = 0
    private var releases = 0

    private inner class Probe : ActionUIViewConstruction {
        @Composable
        override fun BuildView(element: ActionUIElement, modifier: Modifier) {
            remember { remembers += 1; remembers }
            AndroidView(modifier = modifier, factory = { context -> factories += 1; View(context) }, onRelease = { releases += 1 })
        }
    }

    @Test
    fun anOpenSheetFollowsARuntimeStyleAroundItsCarrierAndKeepsItsComposition() {
        ActionUIRegistry.register("ModalForegroundProbe", Probe())
        val window = "modal-fg-runtime-${System.nanoTime()}"
        open("""{"type": "VStack", "id": 1, "children": [
            {"type": "Button", "id": 2, "properties": {"title": "Anchor", "actionID": "a"}, "sheet":
                {"type": "VStack", "id": 20, "children": [
                    {"type": "Text", "id": 21, "properties": {"text": "Text inside"}},
                    {"type": "ModalForegroundProbe", "id": 23, "properties": {"frame": {"width": 40, "height": 20}}}]}}]}""",
            window)
        assertFalse("the text is not red before", colorsOf("Text inside").contains(red))
        for (style in listOf("#FF0000", null, "#FF0000")) {
            rule.runOnIdle { ActionUIModel.setElementProperty(window, 1, "foregroundStyle", style ?: JsonNull) }
            rule.waitForIdle()
        }
        assertTrue("the text is red after the write", colorsOf("Text inside").contains(red))
        assertEquals("the sheet content is remembered once", 1, remembers)
        assertEquals("the sheet content's view is made once", 1, factories)
        assertEquals("the sheet content's view is not released", 0, releases)
    }
}
