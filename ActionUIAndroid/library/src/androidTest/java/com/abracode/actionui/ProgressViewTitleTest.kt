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
import com.abracode.actionui.Views.PROGRESS_INDICATOR_TAG
import com.abracode.actionui.Views.PROGRESS_TITLE_TAG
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

    // The item a screen reader reads: progress information, not hidden (the Material indicator inside is).
    private val isIndicator = SemanticsMatcher.keyIsDefined(SemanticsProperties.ProgressBarRangeInfo) and
        SemanticsMatcher.keyNotDefined(SemanticsProperties.HideFromAccessibility)

    private fun show(child: String) {
        val json = """{"type": "VStack", "id": 1, "properties": {"frame": {"width": 300, "height": 300}}, "children": [$child]}"""
        rule.setContent {
            Box(Modifier.size(300.dp, 300.dp).consumeWindowInsets(WindowInsets.safeDrawing)) {
                ActionUI.Render(json, windowUUID = "progress-view-title")
            }
        }
        rule.waitForIdle()
    }

    private fun indicator(): DpRect = rule.onNodeWithTag(PROGRESS_INDICATOR_TAG, useUnmergedTree = true).getUnclippedBoundsInRoot()
    // The title text is found by its tag: its semantics are cleared (the indicator carries the title).
    private fun title(): DpRect = rule.onNodeWithTag(PROGRESS_TITLE_TAG, useUnmergedTree = true).getUnclippedBoundsInRoot()
    private val DpRect.centerX get() = (left.value + right.value) / 2

    @Test
    fun aSpinnersTitleIsUnderItCentered() {
        show("""{"type": "ProgressView", "id": 2, "properties": {"title": "Indeterminate"}}""")
        val spinner = indicator()
        val title = title()
        assertEquals(spinner.bottom.value + 6f, title.top.value, 1f)
        assertEquals(spinner.centerX, title.centerX, 1f)
    }

    @Test
    fun aRingsTitleIsUnderItCentered() {
        show("""{"type": "ProgressView", "id": 2, "properties": {"title": "Ring", "value": 0.5, "progressViewStyle": "circular"}}""")
        val ring = indicator()
        val title = title()
        assertTrue("title at ${title.top}, ring ends at ${ring.bottom}", title.top >= ring.bottom)
        assertEquals(ring.centerX, title.centerX, 1f)
    }

    @Test
    fun aBarsTitleIsAboveItAtTheLeadingEdge() {
        show("""{"type": "ProgressView", "id": 2, "properties": {"title": "Loading", "value": 0.5}}""")
        val bar = indicator()
        val title = title()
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
        assertEquals(spinner.bottom.value + 6f, title().top.value, 1f)
        rule.runOnIdle { ActionUIModel.setElementValue("progress-view-title", viewID = 2, value = 0.5) }
        rule.waitForIdle()
        val bar = indicator()
        val title = title()
        val barMiddle = (bar.top.value + bar.bottom.value) / 2
        assertTrue("title ends at ${title.bottom}, the bar's middle is at $barMiddle", title.bottom.value <= barMiddle)
        assertEquals(bar.left.value, title.left.value, 1f)
    }

    // Read as one item named after the title, the title not read a second time (Apple, Linux and Windows
    // name the indicator after it); an accessibilityLabel names it instead.
    private fun spoken(): Pair<List<String>, List<String>> {
        val node = rule.onNode(isIndicator).fetchSemanticsNode()
        val description = node.config.getOrElse(SemanticsProperties.ContentDescription) { emptyList() }
        val text = node.config.getOrElse(SemanticsProperties.Text) { emptyList() }.map { it.text }
        return description to text
    }

    @Test
    fun aSpinnerIsReadAsOneItemNamedAfterItsTitle() {
        show("""{"type": "ProgressView", "id": 2, "properties": {"title": "Indeterminate"}}""")
        assertEquals(1, rule.onAllNodes(isIndicator).fetchSemanticsNodes().size)
        assertEquals(listOf("Indeterminate") to emptyList<String>(), spoken())
    }

    @Test
    fun aBarIsReadAsOneItemNamedAfterItsTitle() {
        show("""{"type": "ProgressView", "id": 2, "properties": {"title": "Loading", "value": 0.5}}""")
        assertEquals(1, rule.onAllNodes(isIndicator).fetchSemanticsNodes().size)
        assertEquals(listOf("Loading") to emptyList<String>(), spoken())
        val range = rule.onNode(isIndicator).fetchSemanticsNode().config[SemanticsProperties.ProgressBarRangeInfo]
        assertEquals(0.5f, range.current, 0.001f)
    }

    @Test
    fun anAccessibilityLabelNamesItInsteadOfTheTitle() {
        show("""{"type": "ProgressView", "id": 2, "properties": {"title": "Loading", "value": 0.5, "accessibilityLabel": "Upload"}}""")
        assertEquals(listOf("Upload") to emptyList<String>(), spoken())
    }

    // The common modifiers would set the hint alone in place of the title.
    @Test
    fun aHintIsReadAfterTheTitle() {
        show("""{"type": "ProgressView", "id": 2, "properties": {"title": "Loading", "value": 0.5, "accessibilityHint": "Uploads the file"}}""")
        assertEquals(listOf("Loading. Uploads the file") to emptyList<String>(), spoken())
    }

    // A label of the wrong type is ignored (with a warning), so the title still names the item.
    @Test
    fun anInvalidAccessibilityLabelLeavesTheTitle() {
        show("""{"type": "ProgressView", "id": 2, "properties": {"title": "Loading", "value": 0.5, "accessibilityLabel": 5}}""")
        assertEquals(listOf("Loading") to emptyList<String>(), spoken())
    }

    // labelsHidden hides the title, as SwiftUI's (measured on iOS 27: a titled bar or spinner is then the
    // size of an untitled one); the title still names the item.
    private fun assertTitleHiddenButNamed(child: String) {
        show(child)
        assertEquals(0, rule.onAllNodes(hasTestTag(PROGRESS_TITLE_TAG), useUnmergedTree = true).fetchSemanticsNodes().size)
        assertEquals(listOf("Loading") to emptyList<String>(), spoken())
    }

    @Test
    fun labelsHiddenHidesABarsTitle() = assertTitleHiddenButNamed("""{"type": "ProgressView", "id": 2, "properties": {"title": "Loading", "value": 0.5, "labelsHidden": true}}""")

    @Test
    fun labelsHiddenHidesASpinnersTitle() = assertTitleHiddenButNamed("""{"type": "ProgressView", "id": 2, "properties": {"title": "Loading", "labelsHidden": true}}""")
}
