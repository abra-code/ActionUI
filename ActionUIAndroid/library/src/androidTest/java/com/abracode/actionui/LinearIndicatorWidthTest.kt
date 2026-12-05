package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.unit.DpRect
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Views.PROGRESS_INDICATOR_TAG
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A linear ProgressView or Gauge draws its bar across the width it is offered, as SwiftUI's does.
 * Material's bar has a fixed default width (240 dp) of its own, which left it at about half a phone's
 * width. The layout parity fixtures measure only Color views, so the bar is measured here.
 */
@RunWith(AndroidJUnit4::class)
class LinearIndicatorWidthTest {
    @get:Rule
    val rule = createComposeRule()

    private fun indicatorBounds(child: String): DpRect {
        val json = """{"type": "VStack", "id": 1, "properties": {"frame": {"width": 400, "height": 300}}, "children": [$child]}"""
        rule.setContent {
            Box(Modifier.size(400.dp, 300.dp).consumeWindowInsets(WindowInsets.safeDrawing)) {
                ActionUI.Render(json, windowUUID = "linear-indicator-width")
            }
        }
        rule.waitForIdle()
        // A ProgressView's bar by its tag (its column also carries the progress for screen readers); a
        // Gauge's by its progress information.
        val bar = if (child.contains("\"Gauge\"")) SemanticsMatcher.keyIsDefined(SemanticsProperties.ProgressBarRangeInfo)
            else hasTestTag(PROGRESS_INDICATOR_TAG)
        return rule.onNode(bar, useUnmergedTree = true).getUnclippedBoundsInRoot()
    }

    private fun assertFullWidth(bounds: DpRect) {
        assertEquals(0f, bounds.left.value, 1f)
        assertEquals(400f, bounds.right.value, 1f)
    }

    @Test
    fun aDeterminateProgressViewFillsTheWidth() {
        assertFullWidth(indicatorBounds("""{"type": "ProgressView", "id": 2, "properties": {"value": 0.5}}"""))
    }

    @Test
    fun anIndeterminateLinearProgressViewFillsTheWidth() {
        assertFullWidth(indicatorBounds("""{"type": "ProgressView", "id": 2, "properties": {"progressViewStyle": "linear"}}"""))
    }

    @Test
    fun aProgressViewWithATitleFillsTheWidth() {
        assertFullWidth(indicatorBounds("""{"type": "ProgressView", "id": 2, "properties": {"value": 0.5, "title": "Copying"}}"""))
    }

    @Test
    fun aGaugeWithATitleFillsTheWidth() {
        assertFullWidth(indicatorBounds("""{"type": "Gauge", "id": 2, "properties": {"value": 0.5, "title": "Battery"}}"""))
    }

    @Test
    fun anAccessoryLinearGaugeFillsTheWidth() {
        assertFullWidth(indicatorBounds("""{"type": "Gauge", "id": 2, "properties": {"value": 0.5, "style": "accessoryLinear"}}"""))
    }

    @Test
    fun aBarBesideATextTakesTheRestOfTheRow() {
        val bar = indicatorBounds("""{"type": "HStack", "id": 2, "properties": {"spacing": 8}, "children": [
            {"type": "Text", "id": 3, "properties": {"text": "Marker"}},
            {"type": "ProgressView", "id": 4, "properties": {"value": 0.5}}]}""")
        val text = rule.onNodeWithText("Marker").getUnclippedBoundsInRoot()
        assertEquals(0f, text.left.value, 1f)
        assertEquals(text.right.value + 8f, bar.left.value, 1f)
        assertEquals(400f, bar.right.value, 1f)
    }

    // With no value in its JSON a stack does not know the view is a bar: filling there pushed the Text
    // past the row's end once the host set a value.
    @Test
    fun aBarWhoseValueArrivesLaterLeavesItsRowSiblingsInTheRow() {
        val window = "linear-indicator-width"
        indicatorBounds("""{"type": "HStack", "id": 2, "properties": {"spacing": 8}, "children": [
            {"type": "ProgressView", "id": 4, "properties": {}},
            {"type": "Text", "id": 3, "properties": {"text": "Marker"}}]}""")
        rule.runOnIdle { ActionUIModel.setElementValue(window, viewID = 4, value = 0.5) }
        rule.waitForIdle()
        val bar = rule.onNodeWithTag(PROGRESS_INDICATOR_TAG, useUnmergedTree = true).getUnclippedBoundsInRoot()
        val text = rule.onNodeWithText("Marker").getUnclippedBoundsInRoot()
        assertTrue("bar starts at ${bar.left}", bar.left.value >= -1f)
        assertTrue("text ends at ${text.right}", text.right.value <= 401f)
    }

    @Test
    fun aCircularProgressViewKeepsItsOwnSize() {
        val ring = indicatorBounds("""{"type": "ProgressView", "id": 2, "properties": {"value": 0.5, "progressViewStyle": "circular"}}""")
        assertTrue("ring width ${ring.right - ring.left}", (ring.right - ring.left).value < 100f)
    }
}
