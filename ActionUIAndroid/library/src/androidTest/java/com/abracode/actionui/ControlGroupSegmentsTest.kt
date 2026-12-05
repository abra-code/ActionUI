package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A ControlGroup is one row of equal segments across the width it is offered, with no title, as
 * SwiftUI draws it on iOS (measured with a probe); a button with an icon shows the icon alone.
 */
@RunWith(AndroidJUnit4::class)
class ControlGroupSegmentsTest {
    @get:Rule
    val rule = createComposeRule()

    private fun render(json: String) {
        rule.setContent {
            Box(Modifier.size(300.dp, 200.dp).consumeWindowInsets(WindowInsets.safeDrawing).testTag("root")) {
                ActionUI.Render(json, windowUUID = "control-group-segments")
            }
        }
        rule.waitForIdle()
    }

    @Test
    fun theSegmentsShareTheWidthEquallyAndTheTitleIsHidden() {
        render("""{"type": "VStack", "id": 1, "properties": {"spacing": 0, "frame": {"width": 300}}, "children": [
            {"type": "ControlGroup", "id": 2, "properties": {"title": "Actions"}, "children": [
                {"type": "Button", "id": 3, "properties": {"title": "A", "actionID": "a"}},
                {"type": "Button", "id": 4, "properties": {"title": "Much longer", "padding": 16, "actionID": "b"}}]}]}""")
        val first = rule.onNode(hasClickAction() and hasText("A")).getUnclippedBoundsInRoot()
        val second = rule.onNode(hasClickAction() and hasText("Much longer")).getUnclippedBoundsInRoot()
        // Equal segments overlapping by the 1 dp border, spanning the 300 offered (padding not shown).
        assertEquals(0f, first.left.value, 1f)
        assertEquals(300f, second.right.value, 1f)
        assertEquals(first.right.value - first.left.value, second.right.value - second.left.value, 1f)
        assertEquals(first.right.value - 1f, second.left.value, 1f)
        assertEquals(0, rule.onAllNodes(hasText("Actions"), useUnmergedTree = true).fetchSemanticsNodes().size)
    }

    // A label wrapped in a narrow segment makes it taller; every segment takes that height, as on iOS.
    @Test
    fun theSegmentsAreEquallyTall() {
        render("""{"type": "ControlGroup", "id": 1, "properties": {"frame": {"width": 300}}, "children": [
            {"type": "Button", "id": 2, "properties": {"title": "A", "actionID": "a"}},
            {"type": "Button", "id": 3, "properties": {"title": "A much longer label that wraps", "actionID": "b"}},
            {"type": "Menu", "id": 4, "properties": {"title": "M"}, "children": [
                {"type": "Button", "id": 5, "properties": {"title": "Item", "actionID": "c"}}]}]}""")
        val short = rule.onNode(hasClickAction() and hasText("A")).getUnclippedBoundsInRoot()
        val long = rule.onNode(hasClickAction() and hasText("A much longer label that wraps")).getUnclippedBoundsInRoot()
        val menu = rule.onNode(hasClickAction() and hasText("M")).getUnclippedBoundsInRoot()
        assertTrue("the long label wraps: ${long.bottom - long.top}", (long.bottom - long.top).value > 50f)
        assertEquals((long.bottom - long.top).value, (short.bottom - short.top).value, 1f)
        assertEquals((long.bottom - long.top).value, (menu.bottom - menu.top).value, 1f)
        assertEquals(long.top.value, short.top.value, 1f)
    }

    @Test
    fun aButtonWithAnIconShowsTheIconAlone() {
        render("""{"type": "ControlGroup", "id": 1, "children": [
            {"type": "Button", "id": 2, "properties": {"title": "Bold", "systemImage": "bold", "actionID": "a"}},
            {"type": "Button", "id": 3, "properties": {"title": "Plain", "actionID": "b"}}]}""")
        assertEquals(0, rule.onAllNodes(hasText("Bold"), useUnmergedTree = true).fetchSemanticsNodes().size)
        rule.onNode(hasClickAction() and hasContentDescription("Bold")).assertExists()
        rule.onNodeWithText("Plain", useUnmergedTree = true).assertExists()
    }

    // A popover or contextMenu wraps the Button in an anchor Box that passes no minimum width down;
    // the Button still fills its segment, so the pill has no gap.
    @Test
    fun aButtonWithAPopoverOrContextMenuFillsItsSegment() {
        render("""{"type": "ControlGroup", "id": 1, "children": [
            {"type": "Button", "id": 2, "properties": {"title": "Pop", "actionID": "a"},
             "popover": {"type": "Text", "id": 5, "properties": {"text": "p"}}},
            {"type": "Button", "id": 3, "properties": {"title": "Ctx", "actionID": "b"},
             "contextMenu": [{"type": "Button", "id": 6, "properties": {"title": "c", "actionID": "c"}}]},
            {"type": "Button", "id": 4, "properties": {"title": "Plain", "actionID": "d"}}]}""")
        val plain = rule.onNode(hasClickAction() and hasText("Plain")).getUnclippedBoundsInRoot()
        val width = plain.right.value - plain.left.value
        for (title in listOf("Pop", "Ctx")) {
            val bounds = rule.onNode(hasClickAction() and hasText(title)).getUnclippedBoundsInRoot()
            assertEquals(title, width, bounds.right.value - bounds.left.value, 1f)
        }
    }

    // An icon with no Material glyph draws nothing; the segment shows its title instead of going blank.
    @Test
    fun aButtonWhoseIconIsUnknownShowsItsTitle() {
        render("""{"type": "ControlGroup", "id": 1, "children": [
            {"type": "Button", "id": 2, "properties": {"title": "Nope", "materialName:android": "zzz_not_a_symbol", "actionID": "a"}},
            {"type": "Button", "id": 3, "properties": {"title": "Plain", "actionID": "b"}}]}""")
        rule.onNodeWithText("Nope", useUnmergedTree = true).assertExists()
    }

    // The segment look reaches the group's own Button alone: a Button in its overlay is an ordinary
    // filled Material button, not an outlined segment.
    @Test
    fun aButtonInASegmentsOverlayIsAnOrdinaryButton() {
        var primary = Color.Unspecified
        var px = 0f
        rule.setContent {
            primary = MaterialTheme.colorScheme.primary
            px = with(LocalDensity.current) { 1.dp.toPx() }
            Box(Modifier.size(300.dp, 200.dp).consumeWindowInsets(WindowInsets.safeDrawing).testTag("root")) {
                ActionUI.Render("""{"type": "ControlGroup", "id": 1, "children": [
                    {"type": "Button", "id": 2, "properties": {"title": "Outer", "actionID": "a"},
                     "overlay": {"type": "Button", "id": 3, "properties": {"title": "Inner", "actionID": "b"}}}]}""",
                    windowUUID = "control-group-overlay")
            }
        }
        rule.waitForIdle()
        val inner = rule.onNode(hasClickAction() and hasText("Inner")).getUnclippedBoundsInRoot()
        val pixels = rule.onNodeWithTag("root").captureToImage().toPixelMap()
        // Just inside the inner button's leading end, clear of its label: the filled container color.
        val x = ((inner.left.value + 12f) * px).toInt()
        val y = (((inner.top.value + inner.bottom.value) / 2) * px).toInt()
        val color = pixels[x, y]
        assertTrue("inner button at ($x, $y) is $color, primary $primary", color == primary)
    }
}
