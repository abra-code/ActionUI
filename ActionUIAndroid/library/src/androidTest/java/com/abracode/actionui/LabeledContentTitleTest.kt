package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A LabeledContent's title and content share the row as an HStack's children do (measured on iOS,
 * labeledcontent-long-title-shares-row: a long title wraps to about half of a 300-wide row and a flexible
 * content takes the other half, at 154, 146 wide). The title was measured first at the full width and left
 * the content 25, less than its minimum of 50.
 */
@RunWith(AndroidJUnit4::class)
class LabeledContentTitleTest {
    @get:Rule
    val rule = createComposeRule()

    private fun render(json: String) {
        rule.setContent {
            Box(Modifier.size(300.dp, 300.dp).consumeWindowInsets(WindowInsets.safeDrawing)) {
                ActionUI.Render("""{"type": "VStack", "id": 1, "properties": {"spacing": 0}, "children": [$json]}""", windowUUID = "labeled-title")
            }
        }
        rule.waitForIdle()
    }

    private fun bounds(tag: String) = rule.onNodeWithTag(tag, useUnmergedTree = true).getUnclippedBoundsInRoot()

    private fun labeled(title: String, content: String, properties: String = "") =
        """{"type": "LabeledContent", "id": 2, "properties": {"title": "$title"$properties}, "children": [$content]}"""

    private val flexible = """{"type": "Color", "id": 3, "properties": {"color": "red", "accessibilityIdentifier": "content",
        "frame": {"minWidth": 50, "maxWidth": "infinity", "minHeight": 20, "maxHeight": 20}}}"""
    private val fixed = """{"type": "Color", "id": 3, "properties": {"color": "red", "accessibilityIdentifier": "content",
        "frame": {"width": 40, "height": 20}}}"""

    @Test
    fun aLongTitleWrapsAndSharesTheRow() {
        render(labeled("A long title that does not fit on one line beside its content", flexible))
        val content = bounds("content")
        assertEquals(154f, content.left.value, 2f)
        assertEquals(300f, content.right.value, 1f)
    }

    @Test
    fun anEmptyTitleKeepsTheGapBeforeTheContent() {
        render(labeled("", flexible))
        assertEquals(8f, bounds("content").left.value, 1f)
    }

    @Test
    fun hiddenLabelsTakeNoRoom() {
        render(labeled("Title", flexible, """, "labelsHidden": true"""))
        assertEquals(0f, bounds("content").left.value, 1f)
    }

    @Test
    fun contentThatDoesNotFillSitsAtTheTrailingEdge() {
        render(labeled("Title", fixed))
        assertEquals(300f, bounds("content").right.value, 1f)
    }

    // The trailing Spacer has no gap beside it, so it is at least the 8 between the title and the content:
    // a long title that wraps beside content that does not fill stays 8 from it.
    @Test
    fun aLongTitleStaysTheGapFromContentThatDoesNotFill() {
        val title = "A long title that does not fit on one line beside its content"
        render(labeled(title, fixed))
        val content = bounds("content")
        assertEquals(300f, content.right.value, 1f)
        val titleRight = rule.onNodeWithText(title, useUnmergedTree = true).getUnclippedBoundsInRoot().right
        assertEquals(8f, (content.left - titleRight).value, 1f)
    }

    // In an unbounded row (a horizontal ScrollView) the Spacer is its minimum: the title, 8, the content.
    @Test
    fun inAHorizontalScrollViewTheContentIsTheGapAfterTheTitle() {
        rule.setContent {
            Box(Modifier.size(300.dp, 300.dp).consumeWindowInsets(WindowInsets.safeDrawing)) {
                ActionUI.Render("""{"type": "ScrollView", "id": 1, "properties": {"axis": "horizontal"}, "content": {"type": "HStack", "id": 4, "children": [${labeled("Title", fixed)}]}}""", windowUUID = "labeled-title")
            }
        }
        rule.waitForIdle()
        val titleRight = rule.onNodeWithText("Title", useUnmergedTree = true).getUnclippedBoundsInRoot().right
        assertEquals(8f, (bounds("content").left - titleRight).value, 1f)
    }
}
