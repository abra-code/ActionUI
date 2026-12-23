package com.abracode.actionui

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIModel
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A screen pushed on a NavigationStack has a back arrow in its top bar, with or without a title and toolbar of its
 * own; the root has none. Only the system back gesture went back.
 */
@RunWith(AndroidJUnit4::class)
class NavigationStackBackButtonTest {
    @get:Rule
    val rule = createComposeRule()

    private val back = hasClickAction() and hasContentDescription("Back")

    private fun render(window: String) {
        rule.setContent {
            ActionUI.Render("""{"type": "NavigationStack", "id": 1,
                "content": {"type": "Text", "id": 2, "properties": {"text": "Root", "navigationTitle": "Home"}},
                "destinations": [
                  {"type": "Text", "id": 10, "properties": {"text": "First", "navigationTitle": "One"}},
                  {"type": "Text", "id": 11, "properties": {"text": "Second"}}]}""", windowUUID = window)
        }
        rule.waitForIdle()
    }

    private fun push(window: String, path: List<Int>) {
        rule.runOnIdle { ActionUIModel.setElementState(window, viewID = 1, key = "navigationPath", value = path) }
        rule.waitForIdle()
    }

    @Test
    fun theRootHasNoBackArrow() {
        render("back-root")
        rule.onNode(back).assertDoesNotExist()
    }

    @Test
    fun theBackArrowReturnsOneScreenAtATimeAndTheHostSeesThePath() {
        render("back-pop")
        push("back-pop", listOf(10, 11))
        rule.onNodeWithText("Second").assertIsDisplayed()
        rule.onNode(back).performClick()
        rule.waitForIdle()
        rule.onNodeWithText("First").assertIsDisplayed()
        assertEquals(listOf(10), ActionUIModel.getElementState("back-pop", 1, "navigationPath"))
        rule.onNode(back).performClick()
        rule.waitForIdle()
        rule.onNodeWithText("Root").assertIsDisplayed()
        rule.onNode(back).assertDoesNotExist()
    }
}
