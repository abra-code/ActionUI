package com.abracode.actionui

import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Views.MENU_FALLBACK_NAME
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A Menu's trigger shows its `label` view when it has one, else its title, as SwiftUI's Menu does; with
 * neither, Material's dropdown arrow named "Menu" (Views/Menu.kt).
 */
@RunWith(AndroidJUnit4::class)
class MenuTriggerTest {
    @get:Rule
    val rule = createComposeRule()

    private fun render(json: String) {
        rule.setContent { ActionUI.Render(json, windowUUID = "menu-trigger") }
        rule.waitForIdle()
    }

    @Test
    fun aLabelViewIsTheTriggerAndOpensTheMenu() {
        render("""{"type": "Menu", "id": 1, "properties": {"title": "Unused"},
            "label": {"type": "Text", "id": 2, "properties": {"text": "Pick one"}},
            "children": [{"type": "Button", "id": 3, "properties": {"title": "First"}}]}""")
        assertEquals(0, rule.onAllNodes(hasText("Unused"), useUnmergedTree = true).fetchSemanticsNodes().size)
        rule.onNode(hasClickAction() and hasText("Pick one")).performClick()
        rule.waitForIdle()
        rule.onNode(hasText("First")).assertExists()
    }

    @Test
    fun aLabelViewWithAnIdFollowsItsViewModel() {
        render("""{"type": "Menu", "id": 1,
            "label": {"type": "Text", "id": 2, "properties": {"text": "Before"}},
            "children": [{"type": "Button", "id": 3, "properties": {"title": "First"}}]}""")
        rule.runOnIdle { ActionUIModel.setElementValue("menu-trigger", viewID = 2, value = "After") }
        rule.waitForIdle()
        rule.onNode(hasClickAction() and hasText("After")).assertExists()
    }

    @Test
    fun aLabelViewIsTheTriggerOfAControlGroupSegment() {
        render("""{"type": "ControlGroup", "id": 1, "children": [
            {"type": "Button", "id": 2, "properties": {"title": "Other"}},
            {"type": "Menu", "id": 3, "label": {"type": "Text", "id": 4, "properties": {"text": "Pick one"}},
             "children": [{"type": "Button", "id": 5, "properties": {"title": "First"}}]}]}""")
        rule.onNode(hasClickAction() and hasText("Pick one")).performClick()
        rule.waitForIdle()
        rule.onNode(hasText("First")).assertExists()
    }

    // A label of a type nothing registered: the title instead (with a warning), not a blank button.
    @Test
    fun aLabelOfAnUnknownTypeFallsBackToTheTitle() {
        render("""{"type": "Menu", "id": 1, "properties": {"title": "Options"},
            "label": {"type": "NoSuchView", "id": 2},
            "children": [{"type": "Button", "id": 3, "properties": {"title": "First"}}]}""")
        rule.onNode(hasClickAction() and hasText("Options")).assertExists()
    }

    @Test
    fun aTitleIsTheTrigger() {
        render("""{"type": "Menu", "id": 1, "properties": {"title": "Options"},
            "children": [{"type": "Button", "id": 2, "properties": {"title": "First"}}]}""")
        rule.onNode(hasClickAction() and hasText("Options")).assertExists()
    }

    @Test
    fun withNeitherTheTriggerIsAnArrowNamedMenu() {
        render("""{"type": "Menu", "id": 1, "properties": {"title": ""},
            "children": [{"type": "Button", "id": 2, "properties": {"title": "First"}}]}""")
        assertEquals(0, rule.onAllNodes(hasText(MENU_FALLBACK_NAME), useUnmergedTree = true).fetchSemanticsNodes().size)
        rule.onNode(hasClickAction() and hasContentDescription(MENU_FALLBACK_NAME)).assertExists()
    }
}
