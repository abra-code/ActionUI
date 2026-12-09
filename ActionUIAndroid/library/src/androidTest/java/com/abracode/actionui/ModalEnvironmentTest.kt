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
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.longClick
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
 * A sheet or popover takes the environment of the views around the element that presents it (foregroundStyle,
 * tint, font, disabled), and not that element's own, as on iOS (measured on iOS 27.2: SwiftUI attaches the modal
 * outside the element's own modifiers). With no style around it, a button in it takes the accent color.
 */
@RunWith(AndroidJUnit4::class)
class ModalEnvironmentTest {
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

    private val green = Color(0xFF00AA00)

    /** Renders [json] and shows the sheet or popover of element 2 from the host, without a tap. */
    private fun show(json: String, window: String, key: String) {
        rule.setContent {
            primary = MaterialTheme.colorScheme.primary
            Box(Modifier.size(300.dp, 300.dp)) { ActionUI.Render(json, windowUUID = window) }
        }
        rule.waitForIdle()
        rule.runOnIdle { ActionUIModel.setElementState(window, 2, key, true) }
        rule.waitForIdle()
    }

    private fun insideButton() = rule.onNode(hasClickAction() and hasText("Button inside"))

    @Test
    fun aSheetTakesTheTintAndFontAroundItsCarrier() {
        show("""{"type": "VStack", "id": 1, "properties": {"tint": "#00AA00", "font": "largeTitle"},
            "children": [{"type": "Button", "id": 2, "properties": {"title": "Anchor", "actionID": "a"}, "sheet": $inside}]}""",
            "modal-env-sheet", "sheetVisible")
        assertTrue("the button takes the tint", colorsOf("Button inside").contains(green))
        val bounds = rule.onNodeWithText("Text inside").getUnclippedBoundsInRoot()
        val height = bounds.bottom - bounds.top
        assertTrue("the text takes the large title font ($height)", height.value > 30f)
    }

    @Test
    fun aSheetDoesNotTakeItsCarriersOwnFont() {
        show("""{"type": "VStack", "id": 1, "children": [{"type": "Button", "id": 2,
            "properties": {"title": "Anchor", "actionID": "a", "font": "largeTitle"}, "sheet": $inside}]}""",
            "modal-env-own-font", "sheetVisible")
        val bounds = rule.onNodeWithText("Text inside").getUnclippedBoundsInRoot()
        val height = bounds.bottom - bounds.top
        assertTrue("the text does not take its carrier's font ($height)", height.value < 30f)
    }

    @Test
    fun aSheetTakesTheDisabledStateAroundItsCarrier() {
        show("""{"type": "VStack", "id": 1, "properties": {"disabled": true},
            "children": [{"type": "Button", "id": 2, "properties": {"title": "Anchor", "actionID": "a"}, "sheet": $inside}]}""",
            "modal-env-disabled", "sheetVisible")
        insideButton().assertIsNotEnabled()
    }

    @Test
    fun aPopoverDoesNotTakeItsCarriersOwnTintOrDisabledState() {
        show("""{"type": "Button", "id": 2, "properties": {"title": "Anchor", "actionID": "a", "tint": "#00AA00", "disabled": true},
            "popover": $inside}""", "modal-env-own-popover", "popoverVisible")
        val button = colorsOf("Button inside")
        assertFalse("the button does not take its carrier's tint", button.contains(green))
        assertTrue("the button is in the accent color", button.contains(primary))
        insideButton().assertIsEnabled()
    }

    // Hidden state and text selection start fresh in a modal (measured on iOS 27.2: a sheet, and an iPad popover,
    // from a hidden view shows and works; an ancestor's textSelection does not reach it).

    @Test
    fun aSheetFromAHiddenAreaIsInteractive() {
        show("""{"type": "VStack", "id": 1, "properties": {"hidden": true}, "children": [
            {"type": "Button", "id": 2, "properties": {"title": "Anchor", "actionID": "a"}, "sheet": $inside}]}""",
            "modal-env-hidden-sheet", "sheetVisible")
        insideButton().assertIsEnabled()
    }

    @Test
    fun aPopoverFromAHiddenCarrierIsInteractive() {
        show("""{"type": "VStack", "id": 1, "children": [{"type": "Button", "id": 2,
            "properties": {"title": "Anchor", "actionID": "a", "hidden": true}, "popover": $inside}]}""",
            "modal-env-hidden-popover", "popoverVisible")
        insideButton().assertIsEnabled()
    }

    @Test
    fun aSheetFromAHiddenAndDisabledAreaKeepsTheDisabledState() {
        show("""{"type": "VStack", "id": 1, "properties": {"hidden": true, "disabled": true}, "children": [
            {"type": "Button", "id": 2, "properties": {"title": "Anchor", "actionID": "a"}, "sheet": $inside}]}""",
            "modal-env-hidden-disabled-sheet", "sheetVisible")
        insideButton().assertIsNotEnabled()
    }

    @Test
    fun anOpenSheetFollowsRuntimeHiddenAndDisabledWritesAroundItsCarrier() {
        val window = "modal-env-runtime-disabled-${System.nanoTime()}"
        show("""{"type": "VStack", "id": 1, "children": [
            {"type": "Button", "id": 2, "properties": {"title": "Anchor", "actionID": "a"}, "sheet": $inside}]}""",
            window, "sheetVisible")
        insideButton().assertIsEnabled()
        rule.runOnIdle { ActionUIModel.setElementProperty(window, 1, "hidden", true) }
        rule.waitForIdle()
        insideButton().assertIsEnabled()
        rule.runOnIdle { ActionUIModel.setElementProperty(window, 1, "disabled", true) }
        rule.waitForIdle()
        insideButton().assertIsNotEnabled()
        rule.runOnIdle { ActionUIModel.setElementProperty(window, 1, "disabled", false) }
        rule.waitForIdle()
        insideButton().assertIsEnabled()
    }

    /** Whether a long press on [text] changes how it looks: selected text is highlighted. */
    private fun selectsOnLongPress(text: String): Boolean {
        val before = rule.onNodeWithText(text).captureToImage().toPixelMap()
        rule.onNodeWithText(text).performTouchInput { longClick() }
        rule.waitForIdle()
        val after = rule.onNodeWithText(text).captureToImage().toPixelMap()
        if (before.width != after.width || before.height != after.height) return true
        for (x in 0 until before.width) for (y in 0 until before.height) if (before[x, y] != after[x, y]) return true
        return false
    }

    @Test
    fun anAncestorsTextSelectionDoesNotReachAPopover() {
        show("""{"type": "VStack", "id": 1, "properties": {"textSelection": "enabled"}, "children": [
            {"type": "Text", "id": 3, "properties": {"text": "Text outside"}},
            {"type": "Button", "id": 2, "properties": {"title": "Anchor", "actionID": "a"}, "popover": $inside}]}""",
            "modal-env-selection-popover", "popoverVisible")
        assertFalse("the popover's text is not selectable", selectsOnLongPress("Text inside"))
    }

    @Test
    fun anAncestorsTextSelectionReachesTheTextInThePage() {
        // The control for the test above: the same long press does select text the setting reaches.
        rule.setContent {
            Box(Modifier.size(300.dp, 300.dp)) {
                ActionUI.Render("""{"type": "VStack", "id": 1, "properties": {"textSelection": "enabled"}, "children": [
                    {"type": "Text", "id": 3, "properties": {"text": "Text outside"}}]}""", windowUUID = "modal-env-selection-page")
            }
        }
        rule.waitForIdle()
        assertTrue("the page's text is selectable", selectsOnLongPress("Text outside"))
    }
}
