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
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.unit.DpRect
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIModel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A ProgressView's title: under a spinner or ring, centered on it, as SwiftUI draws it (measured on iOS:
 * the spinner, about 6 points, then the title, centered); above a bar, at its leading edge.
 */
@RunWith(AndroidJUnit4::class)
class ProgressViewTitleTest {
    @get:Rule
    val rule = createComposeRule()

    private val isIndicator = SemanticsMatcher.keyIsDefined(SemanticsProperties.ProgressBarRangeInfo)

    private fun show(child: String) {
        val json = """{"type": "VStack", "id": 1, "properties": {"frame": {"width": 300, "height": 300}}, "children": [$child]}"""
        rule.setContent {
            Box(Modifier.size(300.dp, 300.dp).consumeWindowInsets(WindowInsets.safeDrawing)) {
                ActionUI.Render(json, windowUUID = "progress-view-title")
            }
        }
        rule.waitForIdle()
    }

    private fun indicator(): DpRect = rule.onNode(isIndicator).getUnclippedBoundsInRoot()
    private fun title(text: String): DpRect = rule.onNodeWithText(text, useUnmergedTree = true).getUnclippedBoundsInRoot()
    private val DpRect.centerX get() = (left.value + right.value) / 2

    @Test
    fun aSpinnersTitleIsUnderItCentered() {
        show("""{"type": "ProgressView", "id": 2, "properties": {"title": "Indeterminate"}}""")
        val spinner = indicator()
        val title = title("Indeterminate")
        assertEquals(spinner.bottom.value + 6f, title.top.value, 1f)
        assertEquals(spinner.centerX, title.centerX, 1f)
    }

    @Test
    fun aRingsTitleIsUnderItCentered() {
        show("""{"type": "ProgressView", "id": 2, "properties": {"title": "Ring", "value": 0.5, "progressViewStyle": "circular"}}""")
        val ring = indicator()
        val title = title("Ring")
        assertTrue("title at ${title.top}, ring ends at ${ring.bottom}", title.top >= ring.bottom)
        assertEquals(ring.centerX, title.centerX, 1f)
    }

    @Test
    fun aBarsTitleIsAboveItAtTheLeadingEdge() {
        show("""{"type": "ProgressView", "id": 2, "properties": {"title": "Loading", "value": 0.5}}""")
        val bar = indicator()
        val title = title("Loading")
        // Material pads the bar's semantics bounds 10 dp above and below its line: compare with its middle.
        val barMiddle = (bar.top.value + bar.bottom.value) / 2
        assertTrue("title ends at ${title.bottom}, the bar's middle is at $barMiddle", title.bottom.value <= barMiddle)
        assertEquals(bar.left.value, title.left.value, 1f)
    }

    // An automatic ProgressView is a spinner until the host gives it a value, then a bar: its title moves
    // from under the spinner to above the bar's leading edge.
    @Test
    fun aTitleFollowsTheShapeWhenTheValueArrives() {
        show("""{"type": "ProgressView", "id": 2, "properties": {"title": "Loading"}}""")
        val spinner = indicator()
        assertEquals(spinner.bottom.value + 6f, title("Loading").top.value, 1f)
        rule.runOnIdle { ActionUIModel.setElementValue("progress-view-title", viewID = 2, value = 0.5) }
        rule.waitForIdle()
        val bar = indicator()
        val title = title("Loading")
        val barMiddle = (bar.top.value + bar.bottom.value) / 2
        assertTrue("title ends at ${title.bottom}, the bar's middle is at $barMiddle", title.bottom.value <= barMiddle)
        assertEquals(bar.left.value, title.left.value, 1f)
    }
}
