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
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A Section in a Menu or a contextMenu draws its live items: one the host inserts or removes at runtime
 * shows or goes, and an item's changed title shows (Views/Menu.kt, MenuChild). The Section's authored
 * children were drawn, so a removed Button stayed and could still fire.
 */
@RunWith(AndroidJUnit4::class)
class MenuSectionMutationTest {
    @get:Rule
    val rule = createComposeRule()

    private val section = """{"type": "Section", "id": 3, "properties": {"header": "Edit"}, "children": [
        {"type": "Button", "id": 4, "properties": {"title": "Cut"}},
        {"type": "Button", "id": 5, "properties": {"title": "Copy"}}]}"""

    private fun count(text: String) = rule.onAllNodes(hasText(text), useUnmergedTree = true).fetchSemanticsNodes().size

    private fun changeTheSection(window: String) {
        rule.runOnIdle {
            ActionUIModel.removeElement(window, viewID = 5)
            ActionUIModel.insertElement(window, parentID = 3, jsonString = """{"type": "Button", "id": 6, "properties": {"title": "Paste"}}""")
            ActionUIModel.setElementProperty(window, viewID = 4, propertyName = "title", value = "Cut all")
        }
        rule.waitForIdle()
    }

    private fun assertTheLiveItems() {
        assertEquals("removed", 0, count("Copy"))
        assertEquals("inserted", 1, count("Paste"))
        assertEquals("retitled", 1, count("Cut all"))
    }

    @Test
    fun aMenuSectionDrawsItsLiveItems() {
        rule.setContent {
            ActionUI.Render("""{"type": "Menu", "id": 1, "properties": {"title": "Open"}, "children": [$section]}""", windowUUID = "menu-section")
        }
        rule.waitForIdle()
        changeTheSection("menu-section")
        rule.onNode(hasClickAction() and hasText("Open")).performClick()
        rule.waitForIdle()
        assertTheLiveItems()
    }

    @Test
    fun aContextMenuSectionDrawsItsLiveItems() {
        rule.setContent {
            ActionUI.Render("""{"type": "Text", "id": 1, "properties": {"text": "Target"}, "contextMenu": [$section]}""", windowUUID = "context-section")
        }
        rule.waitForIdle()
        changeTheSection("context-section")
        rule.onNode(hasText("Target")).performTouchInput { longClick() }
        rule.waitForIdle()
        assertTheLiveItems()
    }
}
