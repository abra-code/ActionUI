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
import com.abracode.actionui.Common.ActionUIModel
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
        // Plain first: the last segment takes what the division leaves (theLastSegmentFillsTheWidthExactly).
        render("""{"type": "ControlGroup", "id": 1, "children": [
            {"type": "Button", "id": 4, "properties": {"title": "Plain", "actionID": "d"}},
            {"type": "Button", "id": 2, "properties": {"title": "Pop", "actionID": "a"},
             "popover": {"type": "Text", "id": 5, "properties": {"text": "p"}}},
            {"type": "Button", "id": 3, "properties": {"title": "Ctx", "actionID": "b"},
             "contextMenu": [{"type": "Button", "id": 6, "properties": {"title": "c", "actionID": "c"}}]}]}""")
        val last = rule.onNode(hasClickAction() and hasText("Ctx")).getUnclippedBoundsInRoot()
        assertEquals(300f, last.right.value, 0.5f)
        val plain = rule.onNode(hasClickAction() and hasText("Plain")).getUnclippedBoundsInRoot()
        val width = plain.right.value - plain.left.value
        // The middle one is an ordinary segment; the last one is as wide give or take the leftover pixels.
        for (title in listOf("Pop", "Ctx")) {
            val bounds = rule.onNode(hasClickAction() and hasText(title)).getUnclippedBoundsInRoot()
            assertEquals(title, width, bounds.right.value - bounds.left.value, if (title == "Pop") 0.5f else 3f)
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

    // The segment look reaches the group's own Button alone: a borderedProminent Button in its overlay
    // is an ordinary filled Material button, not an outlined segment.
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
                     "overlay": {"type": "Button", "id": 3, "properties": {"title": "Inner", "buttonStyle": "borderedProminent", "actionID": "b"}}}]}""",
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

    /** Whether the top end corner of [title]'s segment is square (the outline drawn there), not round. */
    private fun topEndCornerIsSquare(title: String, outline: Color, px: Float): Boolean {
        val bounds = rule.onNode(hasClickAction() and hasText(title)).getUnclippedBoundsInRoot()
        val pixels = rule.onNodeWithTag("root").captureToImage().toPixelMap()
        // The outline's top row, found down the segment's middle (the touch-target room is above it).
        val middle = (((bounds.left.value + bounds.right.value) / 2) * px).toInt()
        val top = (0 until pixels.height).first { pixels[middle, it] == outline }
        // Half a dp in from the top end corner: on the outline when square, outside it when round.
        return pixels[((bounds.right.value - 0.5f) * px).toInt(), top + (0.5f * px).toInt()] == outline
    }

    private fun renderMeasured(json: String, window: String): Pair<Color, Float> {
        var outline = Color.Unspecified
        var px = 0f
        rule.setContent {
            outline = MaterialTheme.colorScheme.outline
            px = with(LocalDensity.current) { 1.dp.toPx() }
            Box(Modifier.size(300.dp, 200.dp).consumeWindowInsets(WindowInsets.safeDrawing).testTag("root")) {
                ActionUI.Render(json, windowUUID = window)
            }
        }
        rule.waitForIdle()
        return outline to px
    }

    // A child that draws nothing takes no segment: a lone Button is the whole pill, both ends round.
    @Test
    fun aChildThatDrawsNothingTakesNoSegmentOrShape() {
        val (outline, px) = renderMeasured("""{"type": "ControlGroup", "id": 1, "properties": {"frame": {"width": 300}}, "children": [
            {"type": "Button", "id": 2, "properties": {"title": "Only", "actionID": "a"}},
            {"type": "EmptyView", "id": 3},
            {"type": "Link", "id": 4, "properties": {"title": "No URL"}}]}""", "control-group-empty-children")
        val only = rule.onNode(hasClickAction() and hasText("Only")).getUnclippedBoundsInRoot()
        assertEquals(0f, only.left.value, 1f)
        assertEquals(300f, only.right.value, 1f)
        assertTrue("the lone segment's end is round", !topEndCornerIsSquare("Only", outline, px))
    }

    // The check above can see a square end: the first of two segments has one.
    @Test
    fun theFirstOfTwoSegmentsHasASquareEnd() {
        val (outline, px) = renderMeasured("""{"type": "ControlGroup", "id": 1, "properties": {"frame": {"width": 300}}, "children": [
            {"type": "Button", "id": 2, "properties": {"title": "First", "actionID": "a"}},
            {"type": "Button", "id": 3, "properties": {"title": "Second", "actionID": "b"}}]}""", "control-group-square-end")
        assertTrue("the first segment's end is square", topEndCornerIsSquare("First", outline, px))
    }

    // Equal segments rarely divide a width in whole pixels: the last one takes the rest, so the row
    // ends exactly at its frame. A width of 300 leaves 2 px over at 1 and at 2.625 px per dp (301 divides
    // evenly at 1 px per dp, so the test could not fail there).
    @Test
    fun theLastSegmentFillsTheWidthExactly() {
        val (_, px) = renderMeasured("""{"type": "ControlGroup", "id": 1, "properties": {"frame": {"width": 300}}, "children": [
            {"type": "Button", "id": 2, "properties": {"title": "A", "actionID": "a"}},
            {"type": "Button", "id": 3, "properties": {"title": "B", "actionID": "b"}},
            {"type": "Button", "id": 4, "properties": {"title": "C", "actionID": "c"}}]}""", "control-group-remainder")
        val last = rule.onNode(hasClickAction() and hasText("C")).getUnclippedBoundsInRoot()
        assertEquals(Math.round(300f * px).toFloat(), Math.round(last.right.value * px).toFloat(), 0.5f)
    }

    // Padding set at runtime is not shown either, as authored padding is not.
    @Test
    fun paddingSetAtRuntimeIsNotShown() {
        val window = "control-group-runtime-padding"
        renderMeasured("""{"type": "ControlGroup", "id": 1, "properties": {"frame": {"width": 300}}, "children": [
            {"type": "Button", "id": 2, "properties": {"title": "A", "actionID": "a"}},
            {"type": "Button", "id": 3, "properties": {"title": "B", "actionID": "b"}}]}""", window)
        val before = rule.onNode(hasClickAction() and hasText("A")).getUnclippedBoundsInRoot()
        rule.runOnIdle { ActionUIModel.setElementProperty(window, 2, "padding", 30.0) }
        rule.waitForIdle()
        val after = rule.onNode(hasClickAction() and hasText("A")).getUnclippedBoundsInRoot()
        assertEquals((before.bottom - before.top).value, (after.bottom - after.top).value, 0.5f)
        assertEquals((before.right - before.left).value, (after.right - after.left).value, 0.5f)
    }

    // A Button with a popover or a context menu is stretched to the row's height, as the others are.
    @Test
    fun aButtonWithAPopoverOrContextMenuTakesTheRowsHeight() {
        render("""{"type": "ControlGroup", "id": 1, "properties": {"frame": {"width": 300}}, "children": [
            {"type": "Button", "id": 2, "properties": {"title": "Pop", "actionID": "a"},
             "popover": {"type": "Text", "id": 5, "properties": {"text": "p"}}},
            {"type": "Button", "id": 3, "properties": {"title": "Ctx", "actionID": "b"},
             "contextMenu": [{"type": "Button", "id": 6, "properties": {"title": "c", "actionID": "c"}}]},
            {"type": "Button", "id": 4, "properties": {"title": "A much longer label that wraps", "actionID": "d"}}]}""")
        val long = rule.onNode(hasClickAction() and hasText("A much longer label that wraps")).getUnclippedBoundsInRoot()
        assertTrue("the long label wraps: ${long.bottom - long.top}", (long.bottom - long.top).value > 50f)
        for (title in listOf("Pop", "Ctx")) {
            val bounds = rule.onNode(hasClickAction() and hasText(title)).getUnclippedBoundsInRoot()
            assertEquals(title, (long.bottom - long.top).value, (bounds.bottom - bounds.top).value, 1f)
        }
    }

    // A Button with a background or an overlay is drawn in a Box with them: it is stretched too.
    @Test
    fun aButtonWithABackgroundOrOverlayTakesTheRowsHeight() {
        render("""{"type": "ControlGroup", "id": 1, "properties": {"frame": {"width": 300}}, "children": [
            {"type": "Button", "id": 2, "properties": {"title": "Bg", "actionID": "a"},
             "background": {"type": "EmptyView", "id": 5}},
            {"type": "Button", "id": 3, "properties": {"title": "Ov", "actionID": "b"},
             "overlay": {"type": "EmptyView", "id": 6}},
            {"type": "Button", "id": 4, "properties": {"title": "A much longer label that wraps", "actionID": "d"}}]}""")
        val long = rule.onNode(hasClickAction() and hasText("A much longer label that wraps")).getUnclippedBoundsInRoot()
        assertTrue("the long label wraps: ${long.bottom - long.top}", (long.bottom - long.top).value > 50f)
        for (title in listOf("Bg", "Ov")) {
            val bounds = rule.onNode(hasClickAction() and hasText(title)).getUnclippedBoundsInRoot()
            assertEquals(title, (long.bottom - long.top).value, (bounds.bottom - bounds.top).value, 1f)
        }
    }
}
