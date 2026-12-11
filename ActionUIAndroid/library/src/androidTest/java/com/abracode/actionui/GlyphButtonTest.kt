package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.click
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIModel
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A Button or Menu in the default style whose label is a glyph alone draws as iOS draws one: compact, at body size,
 * with no Material button box around it, while a tap near it still reaches it (Views/Button.kt GlyphButton). A menu
 * Picker keeps its arrow beside a long value (Helpers/LabeledControlRow.kt).
 */
@RunWith(AndroidJUnit4::class)
class GlyphButtonTest {
    @get:Rule
    val rule = createComposeRule()

    private var taps = 0

    @After
    fun tearDown() {
        ActionUIModel.unregisterActionHandler("glyph.tap")
    }

    private fun render(json: String, window: String, width: Int = 300) {
        ActionUIModel.registerActionHandler("glyph.tap") { _, _, _, _, _ -> taps += 1 }
        rule.setContent { Box(Modifier.width(width.dp)) { ActionUI.Render(json, windowUUID = window) } }
        rule.waitForIdle()
    }

    @Test
    fun aDefaultGlyphButtonIsCompactAndANearbyTapReachesIt() {
        render("""{"type": "Button", "id": 1, "properties": {"systemImage": "magnifyingglass", "actionID": "glyph.tap",
            "accessibilityLabel": "Search"}}""", "glyph-button")
        val node = rule.onNode(hasClickAction() and hasContentDescription("Search"))
        val bounds = node.getUnclippedBoundsInRoot()
        val width = bounds.right - bounds.left
        // A Material TextButton is at least 58 dp wide; the glyph alone is about 20.
        assertTrue("the button is as wide as its glyph, not a 58 dp box: $width", width < 32.dp)
        // 8 dp past its trailing edge, inside Android's 48 dp touch target.
        node.performTouchInput { click(Offset(this.width + 8.dp.toPx(), centerY)) }
        rule.waitForIdle()
        assertEquals(1, taps)
    }

    @Test
    fun anExplicitStyleKeepsTheMaterialButton() {
        render("""{"type": "Button", "id": 1, "properties": {"systemImage": "magnifyingglass", "buttonStyle": "bordered",
            "actionID": "glyph.tap", "accessibilityLabel": "Search"}}""", "glyph-button-bordered")
        val bounds = rule.onNode(hasClickAction() and hasContentDescription("Search")).getUnclippedBoundsInRoot()
        assertTrue("a bordered button keeps Material's minimum width", bounds.right - bounds.left >= 58.dp)
    }

    @Test
    fun aMenuWithAnImageLabelIsCompactAndOpens() {
        render("""{"type": "Menu", "id": 1, "properties": {"title": "Menu", "accessibilityLabel": "Menu"},
            "label": {"type": "Image", "properties": {"systemName": "line.3.horizontal"}},
            "children": [{"type": "Button", "id": 3, "properties": {"title": "First"}}]}""", "glyph-menu")
        // The only clickable before the menu opens is its trigger.
        val node = rule.onNode(hasClickAction())
        val bounds = node.getUnclippedBoundsInRoot()
        assertTrue("the trigger is as wide as its glyph", bounds.right - bounds.left < 32.dp)
        node.performClick()
        rule.waitForIdle()
        rule.onNode(hasText("First")).assertExists()
    }

    @Test
    fun aMenuPickerKeepsItsArrowBesideALongValue() {
        val long = "Siesta Key, Big Sarasota Pass, Florida, United States"
        render("""{"type": "Picker", "id": 1, "properties": {"title": "Station", "labelsHidden": true, "pickerStyle": "menu",
            "options": [{"title": "$long", "tag": "a"}]}}""", "glyph-picker", width = 160)
        val picker = rule.onNode(hasClickAction() and hasText(long)).getUnclippedBoundsInRoot()
        val text = rule.onNode(hasText(long), useUnmergedTree = true).getUnclippedBoundsInRoot()
        // The value wraps and leaves room for the 24 dp arrow at the trailing end.
        assertTrue("the value leaves room for the arrow: ${text.right} vs ${picker.right}", text.right <= picker.right - 24.dp)
    }

    @Test
    fun aLabeledMenuPickerKeepsItsTitleBesideALongValue() {
        val long = "Siesta Key, Big Sarasota Pass, Florida, United States"
        render("""{"type": "Picker", "id": 1, "properties": {"title": "Station", "pickerStyle": "menu",
            "options": [{"title": "$long", "tag": "a"}]}}""", "glyph-picker-titled", width = 200)
        val title = rule.onNode(hasText("Station"), useUnmergedTree = true).getUnclippedBoundsInRoot()
        val text = rule.onNode(hasText(long), useUnmergedTree = true).getUnclippedBoundsInRoot()
        // The title keeps its word on one line (not squeezed to one letter per line) and the value wraps after it.
        assertTrue("the title keeps its width: $title", title.right - title.left >= 40.dp)
        assertTrue("the title is one line: $title", title.bottom - title.top < 32.dp)
        assertTrue("the value follows the title: $text vs $title", text.left >= title.right)
    }
}
