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
import org.junit.Assert.assertTrue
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

    /** A Group template root of two children carrying a popover: each child is a row of its own in a List or a Section. */
    private val groupRow = """{ "type": "Group", "properties": { "popoverActionID": "row.popover" }, "children": [
          { "type": "Text", "properties": { "text": "First $1" } },
          { "type": "Text", "properties": { "text": "Second $1" } } ],
        "popover": { "type": "Text", "properties": { "text": "About $1" } } }"""

    private fun showContainer(container: String) {
        rule.setContent {
            Box(Modifier.size(400.dp, 600.dp)) {
                ActionUI.Render("""{ "type": "VStack", "id": 1, "children": [ $container ] }""", windowUUID = window)
            }
        }
        rule.waitForIdle()
        setRows(rows)
    }

    /**
     * A Group row of several children shows its popover on none of them, as iOS does for a Group of several
     * children (GroupOncePerGroupTest): a tap on either child opens nothing and fires nothing.
     */
    private fun assertGroupRowShowsNoPopover() {
        rule.onNodeWithText("Second b").performClick()
        rule.waitForIdle()
        rule.onNodeWithText("First a").performClick()
        rule.waitForIdle()
        assertEquals(0, count("About a"))
        assertEquals(0, count("About b"))
        assertEquals(emptyList<Pair<Int, Int>>(), firedFor("row.popover"))
    }

    @Test
    fun aGroupRowOfSeveralChildrenShowsNoPopoverInAList() {
        showContainer("""{ "type": "List", "id": 2, "template": $groupRow }""")
        assertGroupRowShowsNoPopover()
    }

    @Test
    fun aGroupRowOfSeveralChildrenShowsNoPopoverInAFormSection() {
        showContainer("""{ "type": "Form", "id": 9, "children": [ { "type": "Section", "id": 2, "template": $groupRow } ] }""")
        assertGroupRowShowsNoPopover()
    }

    @Test
    fun aGroupRowOfSeveralChildrenInAVStackKeepsItsChildrenApartAndShowsNoPopover() {
        showContainer("""{ "type": "VStack", "id": 2, "template": $groupRow }""")
        // The popover's anchor around the whole Group drew its children on top of each other.
        val first = rule.onNodeWithText("First a").fetchSemanticsNode().boundsInRoot
        val second = rule.onNodeWithText("Second a").fetchSemanticsNode().boundsInRoot
        assertTrue("the Group's children overlap: $first, $second", second.top >= first.bottom)
        assertGroupRowShowsNoPopover()
    }

    @Test
    fun aGroupRowsWrappingModifiersGoOnEachChildInAVStack() {
        // contextMenu, swipeActions and safeAreaInset wrap the view in a Box, as the popover does: on a Group of
        // several children they go on each child, as in a stack's children, so the children stay apart.
        val wrappers = mapOf(
            "Menu" to """ "contextMenu": [ { "type": "Button", "properties": { "title": "Menu" } } ], """,
            "Swipe" to """ "swipeActions": [ { "type": "Button", "properties": { "title": "Swipe" } } ], """,
            "Inset" to """ "safeAreaInset": { "type": "Text", "properties": { "text": "Inset" } }, """,
        )
        val stacks = wrappers.entries.mapIndexed { index, (name, wrapper) ->
            """{ "type": "VStack", "id": ${20 + index}, "template": { "type": "Group", $wrapper "children": [
                { "type": "Text", "properties": { "text": "$name first $1" } }, { "type": "Text", "properties": { "text": "$name second $1" } } ] } }"""
        }
        rule.setContent {
            Box(Modifier.size(400.dp, 800.dp)) {
                ActionUI.Render("""{ "type": "VStack", "id": 1, "children": [ ${stacks.joinToString(", ")} ] }""", windowUUID = window)
            }
        }
        rule.waitForIdle()
        rule.runOnIdle { wrappers.keys.indices.forEach { ActionUIModel.setElementRows(window, 20 + it, listOf(listOf("a"))) } }
        rule.waitForIdle()
        val overlapping = wrappers.keys.mapNotNull { name ->
            val first = rule.onNodeWithText("$name first a").fetchSemanticsNode().boundsInRoot
            val second = rule.onNodeWithText("$name second a").fetchSemanticsNode().boundsInRoot
            if (second.top < first.bottom) "$name: $first, $second" else null
        }
        assertEquals("the Group's children overlap", emptyList<String>(), overlapping)
    }

    @Test
    fun aGroupRowOfOneChildInAVStackShowsItsPopover() {
        showContainer("""{ "type": "VStack", "id": 2, "template": { "type": "Group", "properties": { "popoverActionID": "row.popover" },
            "children": [ { "type": "Text", "properties": { "text": "Only $1" } } ],
            "popover": { "type": "Text", "properties": { "text": "About $1" } } } }""")
        rule.onNodeWithText("Only b").performClick()
        rule.waitForIdle()
        assertEquals(1, count("About b"))
        assertEquals(listOf(2 to 1), firedFor("row.popover"))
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
