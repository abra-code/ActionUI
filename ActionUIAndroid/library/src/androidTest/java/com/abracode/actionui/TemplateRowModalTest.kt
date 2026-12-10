package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.isToggleable
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIModel
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A sheet or popover carried by an element in a `template` row presents, with the row's content ("$1" filled
 * in); it stays open while another row changes, closes when the host gives its row other data, stays open when
 * the row's own Toggle writes the row, and its actions name the container and the row (RowModalCarrier.kt).
 */
@RunWith(AndroidJUnit4::class)
class TemplateRowModalTest {
    @get:Rule
    val rule = createComposeRule()

    private val window = "row-modal-${System.nanoTime()}"
    private val fired = mutableListOf<Triple<String, Int, Int>>()
    private val actionIDs = listOf("row.dismissed", "row.popover", "row.toggled")

    @Before
    fun setUp() {
        actionIDs.forEach { id ->
            ActionUIModel.registerActionHandler(id) { actionID, _, viewID, viewPartID, _ ->
                synchronized(fired) { fired.add(Triple(actionID, viewID, viewPartID)) }
            }
        }
    }

    @After
    fun tearDown() {
        actionIDs.forEach { ActionUIModel.unregisterActionHandler(it) }
    }

    private fun firedFor(actionID: String) = synchronized(fired) { fired.filter { it.first == actionID }.map { it.second to it.third } }

    private fun show(template: String, rows: List<List<String>>) {
        rule.setContent {
            Box(Modifier.size(400.dp, 600.dp)) {
                ActionUI.Render("""{ "type": "VStack", "id": 1, "children": [ { "type": "VStack", "id": 2, "template": $template } ] }""", windowUUID = window)
            }
        }
        rule.waitForIdle()
        setRows(rows)
    }

    private fun setRows(rows: List<List<String>>) {
        rule.runOnIdle { ActionUIModel.setElementRows(window, 2, rows) }
        rule.waitForIdle()
    }

    private fun count(text: String) = rule.onAllNodesWithText(text).fetchSemanticsNodes().size

    private val sheetRow = """{ "type": "Button", "properties": { "title": "Open $1", "sheetOnDismissActionID": "row.dismissed" },
        "sheet": { "type": "VStack", "children": [
          { "type": "Text", "properties": { "text": "Sheet for $1" } },
          { "type": "Toggle", "properties": { "title": "Done $1", "isOn": "$2", "actionID": "row.toggled" } } ] } }"""

    private val rows = listOf(listOf("a", "false"), listOf("b", "false"))

    @Test
    fun aRowsButtonOpensItsSheetWithTheRowsContent() {
        show(sheetRow, rows)
        rule.onNodeWithText("Open b").performClick()
        rule.waitForIdle()
        assertEquals(1, count("Sheet for b"))
        assertEquals(0, count("Sheet for a"))
    }

    @Test
    fun aRowsSheetStaysOpenWhileAnotherRowChanges() {
        show(sheetRow, rows)
        rule.onNodeWithText("Open b").performClick()
        rule.waitForIdle()
        setRows(listOf(listOf("z", "false"), listOf("b", "false")))
        assertEquals(1, count("Sheet for b"))
        assertEquals(emptyList<Pair<Int, Int>>(), firedFor("row.dismissed"))
    }

    @Test
    fun aRowsSheetClosesWhenTheHostChangesItsRowAndItsDismissActionNamesTheRow() {
        show(sheetRow, rows)
        rule.onNodeWithText("Open b").performClick()
        rule.waitForIdle()
        setRows(listOf(listOf("a", "false"), listOf("c", "false")))
        assertEquals(0, count("Sheet for b"))
        assertEquals(0, count("Sheet for c"))
        assertEquals(listOf(2 to 1), firedFor("row.dismissed"))
    }

    @Test
    fun aRowBoundToggleInTheRowsSheetKeepsTheSheetOpen() {
        show(sheetRow, rows)
        rule.onNodeWithText("Open b").performClick()
        rule.waitForIdle()
        rule.onNode(isToggleable()).performClick()
        rule.waitForIdle()
        assertEquals(listOf(2 to 1), firedFor("row.toggled"))
        assertEquals(1, count("Sheet for b"))
        assertEquals(emptyList<Pair<Int, Int>>(), firedFor("row.dismissed"))
    }

    @Test
    fun aHostChangeBackToDataTheRowOnceWroteItselfStillClosesTheSheet() {
        show(sheetRow, rows)
        rule.onNodeWithText("Open b").performClick()
        rule.waitForIdle()
        rule.onNode(isToggleable()).performClick()
        rule.waitForIdle()
        // The host gives row 1 other data (the sheet closes), the user opens it again, and the host puts back the
        // data the row's Toggle once wrote: that is the host's change, not the row's own write.
        setRows(listOf(listOf("a", "false"), listOf("c", "false")))
        rule.onNodeWithText("Open c").performClick()
        rule.waitForIdle()
        assertEquals(1, count("Sheet for c"))
        setRows(listOf(listOf("a", "false"), listOf("b", "true")))
        assertEquals(0, count("Sheet for b"))
        assertEquals(0, count("Sheet for c"))
    }

    @Test
    fun aCarrierInsideTheRowOpensItsSheet() {
        show("""{ "type": "HStack", "children": [ { "type": "Text", "properties": { "text": "Row $1" } }, $sheetRow ] }""", rows)
        rule.onNodeWithText("Open b").performClick()
        rule.waitForIdle()
        assertEquals(1, count("Sheet for b"))
        setRows(listOf(listOf("a", "false"), listOf("c", "false")))
        assertEquals(0, count("Sheet for b"))
        assertEquals(listOf(2 to 1), firedFor("row.dismissed"))
    }

    @Test
    fun aListRowsButtonOpensItsSheet() {
        rule.setContent {
            Box(Modifier.size(400.dp, 600.dp)) {
                ActionUI.Render("""{ "type": "VStack", "id": 1, "children": [ { "type": "List", "id": 2, "template": $sheetRow } ] }""", windowUUID = window)
            }
        }
        rule.waitForIdle()
        setRows(rows)
        rule.onNodeWithText("Open b").performClick()
        rule.waitForIdle()
        assertEquals(1, count("Sheet for b"))
        rule.onNode(isToggleable()).performClick()
        rule.waitForIdle()
        assertEquals(1, count("Sheet for b"))
    }

    @Test
    fun aRowsPopoverOpensWithTheRowsContentAndItsActionNamesTheRow() {
        show("""{ "type": "Button", "properties": { "title": "More $1", "popoverActionID": "row.popover" },
            "popover": { "type": "Text", "properties": { "text": "About $1" } } }""", rows)
        rule.onNodeWithText("More b").performClick()
        rule.waitForIdle()
        assertEquals(1, count("About b"))
        assertEquals(listOf(2 to 1), firedFor("row.popover"))
    }

    @Test
    fun aNonButtonRowRootOpensItsPopoverOnTap() {
        show("""{ "type": "Text", "properties": { "text": "Row $1", "popoverActionID": "row.popover" },
            "popover": { "type": "Text", "properties": { "text": "About $1" } } }""", rows)
        rule.onNodeWithText("Row a").performClick()
        rule.waitForIdle()
        assertEquals(1, count("About a"))
        assertEquals(listOf(2 to 0), firedFor("row.popover"))
    }

    @Test
    fun aRowsSheetDoesNotOpenAgainWhenItsRowComesBackAfterRemoval() {
        show(sheetRow, rows)
        rule.onNodeWithText("Open b").performClick()
        rule.waitForIdle()
        setRows(rows.take(1))
        assertEquals(0, count("Sheet for b"))
        setRows(rows)
        assertEquals(0, count("Sheet for b"))
    }
}
