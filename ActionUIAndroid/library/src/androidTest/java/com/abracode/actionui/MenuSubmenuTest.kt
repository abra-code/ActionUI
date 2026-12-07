package com.abracode.actionui

import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIModel
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A Menu in a Menu is a submenu and a Toggle in a Menu is a check item, as on Apple and Linux (Views/Menu.kt,
 * MenuChild). Both were drawn as plain label items that did nothing.
 */
@RunWith(AndroidJUnit4::class)
class MenuSubmenuTest {
    @get:Rule
    val rule = createComposeRule()

    private fun count(text: String) = rule.onAllNodes(hasText(text), useUnmergedTree = true).fetchSemanticsNodes().size

    private fun tap(text: String) {
        rule.onNode(hasClickAction() and hasText(text)).performClick()
        rule.waitForIdle()
    }

    @Test
    fun aMenuInAMenuOpensItsItemsAndAChosenOneClosesEveryMenu() {
        val fired = mutableListOf<Int>()
        ActionUIModel.registerActionHandler("paste.special") { _, windowUUID, viewID, _, _ ->
            if (windowUUID == "menu-submenu") fired += viewID
        }
        try {
            rule.setContent {
                ActionUI.Render("""{"type": "Menu", "id": 1, "properties": {"title": "Edit"}, "children": [
                    {"type": "Button", "id": 2, "properties": {"title": "Copy"}},
                    {"type": "Menu", "id": 3, "properties": {"title": "More"}, "children": [
                        {"type": "Button", "id": 4, "properties": {"title": "Paste special", "actionID": "paste.special"}}]}]}""",
                    windowUUID = "menu-submenu")
            }
            rule.waitForIdle()
            tap("Edit")
            assertEquals("the submenu's items wait for it", 0, count("Paste special"))
            tap("More")
            assertEquals(1, count("Paste special"))
            tap("Paste special")
            assertEquals(listOf(4), fired)
            assertEquals("the submenu closed", 0, count("Paste special"))
            assertEquals("the menu closed", 0, count("Copy"))
        } finally {
            ActionUIModel.unregisterActionHandler("paste.special")
        }
    }

    @Test
    fun aToggleInAMenuIsACheckItemThatFlipsItsValue() {
        val contexts = mutableListOf<Any?>()
        ActionUIModel.registerActionHandler("wrap") { _, windowUUID, _, _, context ->
            if (windowUUID == "menu-toggle") contexts += context
        }
        try {
            rule.setContent {
                ActionUI.Render("""{"type": "Menu", "id": 1, "properties": {"title": "View"}, "children": [
                    {"type": "Toggle", "id": 2, "properties": {"title": "Wrap lines", "actionID": "wrap"}}]}""",
                    windowUUID = "menu-toggle")
            }
            rule.waitForIdle()
            val checked = { state: ToggleableState ->
                rule.onNode(hasText("Wrap lines") and SemanticsMatcher.expectValue(SemanticsProperties.ToggleableState, state)).assertExists()
            }
            tap("View")
            checked(ToggleableState.Off)
            tap("Wrap lines")
            assertEquals(true, ActionUIModel.getElementValue("menu-toggle", viewID = 2))
            assertEquals(listOf<Any?>(true), contexts)
            assertEquals("choosing it closed the menu", 0, count("Wrap lines"))
            tap("View")
            checked(ToggleableState.On)
            rule.onNode(hasText("Wrap lines") and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Checkbox)).assertExists()
        } finally {
            ActionUIModel.unregisterActionHandler("wrap")
        }
    }

    @Test
    fun anItemTwoSubmenusDeepClosesEveryMenu() {
        rule.setContent {
            ActionUI.Render("""{"type": "Menu", "id": 1, "properties": {"title": "Edit"}, "children": [
                {"type": "Menu", "id": 2, "properties": {"title": "More"}, "children": [
                  {"type": "Button", "id": 3, "properties": {"title": "Copy"}},
                  {"type": "Menu", "id": 4, "properties": {"title": "Deeper"}, "children": [
                    {"type": "Toggle", "id": 5, "properties": {"title": "Deep check"}}]}]}]}""",
                windowUUID = "menu-deep")
        }
        rule.waitForIdle()
        tap("Edit")
        tap("More")
        tap("Deeper")
        tap("Deep check")
        assertEquals(true, ActionUIModel.getElementValue("menu-deep", viewID = 5))
        for (title in listOf("Deep check", "Copy", "More")) assertEquals("$title closed", 0, count(title))
    }

    @Test
    fun aButtonInATemplateRowMenuFiresForTheRow() {
        val fired = mutableListOf<Pair<Int, Int>>()
        ActionUIModel.registerActionHandler("open.row") { _, windowUUID, viewID, viewPartID, _ ->
            if (windowUUID == "menu-template-button") fired += viewID to viewPartID
        }
        try {
            rule.setContent {
                ActionUI.Render("""{"type": "List", "id": 1,
                    "template": {"type": "Menu", "id": 2, "properties": {"title": "Row $1"}, "children": [
                      {"type": "Button", "id": 3, "properties": {"title": "Open $1", "actionID": "open.row"}}]}}""",
                    windowUUID = "menu-template-button")
            }
            rule.runOnIdle { ActionUIModel.setElementRows("menu-template-button", viewID = 1, rows = listOf(listOf("A"), listOf("B"))) }
            rule.waitForIdle()
            tap("Row B")
            tap("Open B")
            assertEquals("the List's id and the row index, as a Button in the row fires", listOf(1 to 1), fired)
        } finally {
            ActionUIModel.unregisterActionHandler("open.row")
        }
    }

    @Test
    fun aToggleInATemplateRowMenuWritesItsRowAndFiresForTheRow() {
        val fired = mutableListOf<Triple<Int, Int, Any?>>()
        ActionUIModel.registerActionHandler("star") { _, windowUUID, viewID, viewPartID, context ->
            if (windowUUID == "menu-template") fired += Triple(viewID, viewPartID, context)
        }
        try {
            rule.setContent {
                ActionUI.Render("""{"type": "List", "id": 1,
                    "template": {"type": "Menu", "id": 2, "properties": {"title": "Row $1"}, "children": [
                      {"type": "Toggle", "id": 3, "properties": {"title": "Star $1", "isOn": "$2", "actionID": "star"}}]}}""",
                    windowUUID = "menu-template")
            }
            rule.runOnIdle {
                ActionUIModel.setElementRows("menu-template", viewID = 1, rows = listOf(listOf("A", "false"), listOf("B", "true")))
            }
            rule.waitForIdle()
            tap("Row A")
            tap("Star A")
            assertEquals(listOf(Triple<Int, Int, Any?>(1, 0, true)), fired)
            assertEquals(listOf(listOf("A", "true"), listOf("B", "true")), ActionUIModel.getElementRows("menu-template", viewID = 1))
            tap("Row B")
            rule.onNode(hasText("Star B") and SemanticsMatcher.expectValue(SemanticsProperties.ToggleableState, ToggleableState.On)).assertExists()
        } finally {
            ActionUIModel.unregisterActionHandler("star")
        }
    }
}
