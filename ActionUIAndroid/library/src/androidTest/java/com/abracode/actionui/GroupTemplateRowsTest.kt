package com.abracode.actionui

import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIModel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A Group as the template of a List or a Section makes a row of each of its children for each content row, as
 * SwiftUI's ForEach of a Group does (Views/Group.kt, templateRowSlots); its modifiers apply to each of them. Before,
 * the children were built in one row and drawn on top of each other.
 */
@RunWith(AndroidJUnit4::class)
class GroupTemplateRowsTest {
    @get:Rule
    val rule = createComposeRule()

    private val texts = listOf("A-one", "B-one", "A-two", "B-two")

    private fun top(text: String): Float =
        rule.onAllNodes(hasText(text), useUnmergedTree = true).fetchSemanticsNodes().single().boundsInRoot.top

    private fun render(json: String, windowUUID: String, rowsViewID: Int) {
        rule.setContent { ActionUI.Render(json, windowUUID = windowUUID) }
        rule.waitForIdle()
        rule.runOnIdle { ActionUIModel.setElementRows(windowUUID, viewID = rowsViewID, rows = listOf(listOf("one"), listOf("two"))) }
        rule.waitForIdle()
    }

    private fun assertRowsInOrder() {
        val tops = texts.map(::top)
        for (index in 1 until tops.size) {
            assertTrue("${texts[index]} is a row below ${texts[index - 1]}: $tops", tops[index] >= tops[index - 1] + 40f)
        }
    }

    private val group = """{"type": "Group", "children": [
        {"type": "Text", "properties": {"text": "A-$1"}}, {"type": "Text", "properties": {"text": "B-$1"}}]"""

    @Test
    fun aGroupTemplateInAListMakesARowOfEachChildForEachContentRow() {
        render("""{"type": "List", "id": 1, "template": $group}}""", "group-template-list", rowsViewID = 1)
        assertRowsInOrder()
    }

    @Test
    fun aGroupTemplateInASectionMakesARowOfEachChildForEachContentRow() {
        render("""{"type": "List", "id": 1, "children": [{"type": "Section", "id": 2, "properties": {"header": "Planets"},
            "template": $group}}]}""", "group-template-section", rowsViewID = 2)
        assertRowsInOrder()
    }

    @Test
    fun aGroupTemplateInAFormsDisclosureGroupMakesARowOfEachChildForEachContentRow() {
        render("""{"type": "Form", "children": [{"type": "DisclosureGroup", "id": 2, "properties": {"title": "Planets", "isExpanded": true},
            "template": $group}}]}""", "group-template-form-disclosure", rowsViewID = 2)
        assertRowsInOrder()
    }

    @Test
    fun aGroupTemplateInADisclosureGroupMakesALineOfEachChild() {
        render("""{"type": "VStack", "children": [{"type": "DisclosureGroup", "id": 2, "properties": {"title": "Planets", "isExpanded": true},
            "template": $group}}]}""", "group-template-disclosure", rowsViewID = 2)
        val tops = texts.map(::top)
        for (index in 1 until tops.size) {
            assertTrue("${texts[index]} is below ${texts[index - 1]}: $tops", tops[index] > tops[index - 1])
        }
    }

    @Test
    fun aGroupTemplatesContextMenuIsOnEachChildRowAndFiresForItsContentRow() {
        val fired = mutableListOf<Pair<Int, Int>>()
        ActionUIModel.registerActionHandler("delete") { _, windowUUID, viewID, viewPartID, _ ->
            if (windowUUID == "group-template-menu") fired += viewID to viewPartID
        }
        try {
            render("""{"type": "List", "id": 1, "template": {"type": "Group",
                "contextMenu": [{"type": "Button", "properties": {"title": "Delete", "actionID": "delete"}}],
                "children": [{"type": "Text", "properties": {"text": "A-$1"}}, {"type": "Text", "properties": {"text": "B-$1"}}]}}""",
                "group-template-menu", rowsViewID = 1)
            assertRowsInOrder()
            rule.onNode(hasText("B-two"), useUnmergedTree = true).performTouchInput { longClick() }
            rule.waitForIdle()
            rule.onNode(hasClickAction() and hasText("Delete")).performClick()
            rule.waitForIdle()
            assertEquals("the List's id and the content row of the child row pressed", listOf(1 to 1), fired)
        } finally {
            ActionUIModel.unregisterActionHandler("delete")
        }
    }

    @Test
    fun eitherChildRowSelectsItsContentRow() {
        val selected = mutableListOf<Any?>()
        ActionUIModel.registerActionHandler("select") { _, windowUUID, _, viewPartID, context ->
            if (windowUUID == "group-template-select") selected.add(listOf(viewPartID, context))
        }
        try {
            render("""{"type": "List", "id": 1, "properties": {"actionID": "select"}, "template": $group}}""",
                "group-template-select", rowsViewID = 1)
            rule.onNode(hasText("B-two"), useUnmergedTree = true).performClick()
            rule.waitForIdle()
            // viewPartID 0 and no context, as on Apple: the handler reads the row from the value.
            assertEquals(listOf<Any?>(listOf(0, null)), selected)
            assertEquals(listOf("two"), ActionUIModel.getElementValue("group-template-select", viewID = 1))
        } finally {
            ActionUIModel.unregisterActionHandler("select")
        }
    }
}
