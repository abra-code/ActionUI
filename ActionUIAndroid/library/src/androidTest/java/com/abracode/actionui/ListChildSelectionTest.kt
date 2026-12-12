package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.createComposeRule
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
 * A List's children rows are selectable when the List has an actionID, as on Apple, Linux, Windows and the web:
 * a tap makes the child's id, as text, the value and fires the actionID with viewPartID 0 and the id as context.
 */
@RunWith(AndroidJUnit4::class)
class ListChildSelectionTest {
    @get:Rule
    val rule = createComposeRule()

    private val fired = mutableListOf<Pair<String, Pair<Int, Any?>>>()

    @Before
    fun register() {
        for (id in listOf("pick", "press")) {
            ActionUIModel.registerActionHandler(id) { actionID, windowUUID, _, viewPartID, context ->
                if (windowUUID.startsWith("list-child-")) fired.add(actionID to (viewPartID to context))
            }
        }
    }

    @After
    fun unregister() {
        ActionUIModel.unregisterActionHandler("pick")
        ActionUIModel.unregisterActionHandler("press")
    }

    private fun render(json: String, window: String) {
        rule.setContent {
            Box(Modifier.size(300.dp, 400.dp)) { ActionUI.Render(json, windowUUID = window) }
        }
        rule.waitForIdle()
    }

    private fun tap(text: String) {
        rule.onNodeWithText(text, useUnmergedTree = true).performClick()
        rule.waitForIdle()
    }

    private val children = """[
        {"type": "Text", "id": 10, "properties": {"text": "A"}},
        {"type": "Text", "id": 11, "properties": {"text": "B"}}
    ]"""

    @Test
    fun aChildRowSelectsWithAnActionID() {
        render("""{"type": "List", "id": 1, "properties": {"actionID": "pick"}, "children": $children}""", "list-child-pick")
        tap("B")
        assertEquals(listOf("11"), ActionUIModel.getElementValue("list-child-pick", viewID = 1))
        assertEquals(listOf("pick" to (0 to 11)), fired)
        tap("B")
        assertEquals("the same row again fires nothing", 1, fired.size)
    }

    @Test
    fun aChildRowDoesNotSelectWithoutAnActionID() {
        render("""{"type": "List", "id": 1, "children": $children}""", "list-child-none")
        tap("B")
        assertEquals(emptyList<String>(), ActionUIModel.getElementValue("list-child-none", viewID = 1))
    }

    @Test
    fun aSectionsRowsAreTheListsRows() {
        render("""{"type": "List", "id": 1, "properties": {"actionID": "pick"}, "children": [
            {"type": "Section", "id": 20, "properties": {"header": "Fruit"}, "children": [
                {"type": "Text", "id": 21, "properties": {"text": "Apple"}},
                {"type": "Text", "id": 22, "properties": {"text": "Pear"}}
            ]}
        ]}""", "list-child-section")
        tap("Pear")
        assertEquals(listOf("22"), ActionUIModel.getElementValue("list-child-section", viewID = 1))
        assertEquals(listOf("pick" to (0 to 22)), fired)
    }

    @Test
    fun aChildWithoutAnIdIsNotSelectable() {
        // Every child without an id has id 0 here: selecting one by it highlighted them all and sent context 0.
        render("""{"type": "List", "id": 1, "properties": {"actionID": "pick"}, "children": [
            {"type": "Text", "properties": {"text": "P"}},
            {"type": "Text", "properties": {"text": "Q"}}
        ]}""", "list-child-no-id")
        tap("Q")
        assertEquals(emptyList<String>(), ActionUIModel.getElementValue("list-child-no-id", viewID = 1))
        assertEquals(emptyList<Pair<String, Pair<Int, Any?>>>(), fired)
    }

    @Test
    fun aFormInASectionsOverlayDoesNotSelectByTheList() {
        render("""{"type": "List", "id": 1, "properties": {"actionID": "pick"}, "children": [
            {"type": "Section", "id": 20, "properties": {"header": "Head"}, "children": [
                {"type": "Text", "id": 21, "properties": {"text": "Row"}}
            ], "overlay": {"type": "Form", "id": 40, "children": [
                {"type": "Section", "id": 41, "children": [{"type": "Text", "id": 42, "properties": {"text": "Inner"}}]}
            ]}}
        ]}""", "list-child-overlay")
        tap("Inner")
        assertEquals(emptyList<Pair<String, Pair<Int, Any?>>>(), fired.filter { it.second.second == 42 })
    }

    @Test
    fun aButtonInARowKeepsItsTap() {
        render("""{"type": "List", "id": 1, "properties": {"actionID": "pick"}, "children": [
            {"type": "Button", "id": 30, "properties": {"title": "Go", "actionID": "press"}}
        ]}""", "list-child-button")
        tap("Go")
        assertEquals(listOf("press"), fired.map { it.first })
        assertEquals(emptyList<String>(), ActionUIModel.getElementValue("list-child-button", viewID = 1))
    }
}
