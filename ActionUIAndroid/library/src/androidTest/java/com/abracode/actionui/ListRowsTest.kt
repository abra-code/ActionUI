package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIModel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A List's rows are Material list items, as a Form's rows are: content 16 dp in from the leading edge, each row at
 * least 56 dp tall with its content centered in it. Before, the rows were bare, flush with the List's edge and one
 * text line apart (the Shopping List example).
 */
@RunWith(AndroidJUnit4::class)
class ListRowsTest {
    @get:Rule
    val rule = createComposeRule()

    private fun render(json: String, window: String, rows: List<List<String>>? = null) {
        rule.setContent {
            Box(Modifier.size(300.dp, 400.dp).consumeWindowInsets(WindowInsets.safeDrawing)) {
                ActionUI.Render(json, windowUUID = window)
            }
        }
        rule.waitForIdle()
        if (rows != null) {
            rule.runOnIdle { ActionUIModel.setElementRows(window, viewID = 1, rows = rows) }
            rule.waitForIdle()
        }
    }

    private fun bounds(text: String) = rule.onNodeWithText(text, useUnmergedTree = true).getUnclippedBoundsInRoot()

    private fun center(text: String) = bounds(text).let { (it.top.value + it.bottom.value) / 2 }

    private fun assertRows(vararg texts: String) {
        texts.forEach { assertEquals(it, 16f, bounds(it).left.value, 1f) }
        assertEquals(28f, center(texts.first()), 1f)
        texts.toList().zipWithNext().forEach { (a, b) -> assertEquals("$a to $b", 56f, center(b) - center(a), 1f) }
    }

    // The Shopping List: a plain List of one-column rows, selectable.
    @Test
    fun dataRowsAreInsetMaterialRows() {
        render("""{"type": "List", "id": 1, "properties": {"actionID": "pick", "listStyle": "plain"}}""",
            "list-rows-data", rows = listOf(listOf("Milk"), listOf("Bread"), listOf("Eggs")))
        assertRows("Milk", "Bread", "Eggs")
    }

    @Test
    fun templateRowsAreInsetMaterialRows() {
        render("""{"type": "List", "id": 1, "template": {"type": "Text", "properties": {"text": "${'$'}1"}}}""",
            "list-rows-template", rows = listOf(listOf("Milk"), listOf("Bread")))
        assertRows("Milk", "Bread")
    }

    // Children, a Section among them a group of Form rows under its header, an EmptyView no row.
    @Test
    fun childRowsAreInsetMaterialRows() {
        render("""{"type": "List", "id": 1, "children": [
            {"type": "Text", "id": 2, "properties": {"text": "First"}},
            {"type": "EmptyView", "id": 3},
            {"type": "Text", "id": 4, "properties": {"text": "Second"}},
            {"type": "Section", "id": 5, "properties": {"header": "More"}, "children": [
                {"type": "Text", "id": 6, "properties": {"text": "Inside"}}]}]}""", "list-rows-children")
        assertRows("First", "Second")
        assertEquals(16f, bounds("Inside").left.value, 1f)
        assertTrue(center("Inside") - center("Second") > 56f)
    }

    // A row with swipe actions keeps its insets inside the swipe surface, which spans the row: the text is 16 dp in,
    // and the buttons behind the surface reach the row's trailing edge (with the row box around the surface they
    // stopped 16 dp short, the title centered at 242). TemplateRowDecorationsTest swipes such a row.
    @Test
    fun aSwipeRowKeepsItsInsetsInsideTheSurface() {
        render("""{"type": "List", "id": 1, "template": {"type": "Text", "properties": {"text": "${'$'}1"},
            "swipeActions": [{"type": "Button", "properties": {"title": "Delete", "actionID": "delete-${'$'}1"}}]}}""",
            "list-rows-swipe", rows = listOf(listOf("Milk"), listOf("Bread")))
        assertRows("Milk", "Bread")
        val buttons = rule.onAllNodesWithText("Delete", useUnmergedTree = true)
        assertEquals(2, buttons.fetchSemanticsNodes().size)
        // The button is 84 wide with its title centered: at the row's trailing edge the title is centered at 258.
        val title = buttons[0].getUnclippedBoundsInRoot()
        assertEquals(258f, (title.left.value + title.right.value) / 2, 1f)
    }

    // The same in a Section of the List (a Form row group there): the row is 56 tall, not a 56 dp surface in a
    // 72 dp row box, and its buttons reach the row's trailing edge.
    @Test
    fun aSwipeRowInASectionKeepsItsInsetsInsideTheSurface() {
        render("""{"type": "List", "id": 1, "children": [
            {"type": "Section", "id": 2, "children": [
                {"type": "Text", "id": 3, "properties": {"text": "Milk"},
                    "swipeActions": [{"type": "Button", "id": 5, "properties": {"title": "Delete"}}]},
                {"type": "Text", "id": 4, "properties": {"text": "Bread"},
                    "swipeActions": [{"type": "Button", "id": 6, "properties": {"title": "Delete"}}]}]}]}""",
            "list-rows-section-swipe")
        assertEquals(16f, bounds("Milk").left.value, 1f)
        assertEquals(56f, center("Bread") - center("Milk"), 1f)
        val title = rule.onAllNodesWithText("Delete", useUnmergedTree = true)[0].getUnclippedBoundsInRoot()
        assertEquals(258f, (title.left.value + title.right.value) / 2, 1f)
    }

    // A Button item fires its actionID with viewPartID 0 and its actionContext, as on Apple and the web.
    @Test
    fun aButtonItemFiresWithPartZeroAndItsContext() {
        val fired = mutableListOf<Pair<Int, Any?>>()
        ActionUIModel.registerActionHandler("open") { _, windowUUID, _, viewPartID, context ->
            if (windowUUID == "list-rows-button") fired.add(viewPartID to context)
        }
        try {
            render("""{"type": "List", "id": 1, "properties": {"itemType": {"viewType": "Button", "actionID": "open", "actionContext": "rowIndex"}}}""",
                "list-rows-button", rows = listOf(listOf("Milk"), listOf("Bread")))
            rule.onNodeWithText("Bread", useUnmergedTree = true).performClick()
            rule.waitForIdle()
            assertEquals(listOf<Pair<Int, Any?>>(0 to 1), fired)
        } finally {
            ActionUIModel.unregisterActionHandler("open")
        }
    }

    // Data rows are selectable without an actionID, as on Apple: a tap makes the row the value.
    @Test
    fun dataRowsSelectWithoutAnActionID() {
        render("""{"type": "List", "id": 1, "properties": {}}""", "list-rows-no-action",
            rows = listOf(listOf("Milk"), listOf("Bread")))
        rule.onNodeWithText("Bread", useUnmergedTree = true).performClick()
        rule.waitForIdle()
        assertEquals(listOf("Bread"), ActionUIModel.getElementValue("list-rows-no-action", viewID = 1))
    }
}
