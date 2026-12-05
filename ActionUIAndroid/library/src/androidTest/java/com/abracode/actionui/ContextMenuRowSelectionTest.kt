package com.abracode.actionui

import androidx.compose.ui.semantics.SemanticsActions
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
 * A row with a contextMenu in a selectable List still selects on a tap, as on iOS, and a long press opens
 * the menu without also selecting the row (Helpers/ContextMenuHelper.kt). The menu's long-press handler
 * took the tap, so the row could not be selected.
 */
@RunWith(AndroidJUnit4::class)
class ContextMenuRowSelectionTest {
    @get:Rule
    val rule = createComposeRule()

    private fun selections(block: () -> Unit): Int {
        var count = 0
        ActionUIModel.registerActionHandler("select") { _, windowUUID, _, _, _ ->
            if (windowUUID == "context-select") count += 1
        }
        try {
            rule.setContent {
                ActionUI.Render("""{"type": "List", "id": 1, "properties": {"actionID": "select"},
                    "template": {"type": "Text", "properties": {"text": "Planet $1"},
                      "contextMenu": [{"type": "Button", "properties": {"title": "Rename $1"}}]}}""",
                    windowUUID = "context-select")
            }
            rule.runOnIdle { ActionUIModel.setElementRows("context-select", viewID = 1, rows = listOf(listOf("Mercury"), listOf("Venus"))) }
            rule.waitForIdle()
            block()
            rule.waitForIdle()
        } finally {
            ActionUIModel.unregisterActionHandler("select")
        }
        return count
    }

    // Both press on the text itself, inside the contextMenu's area: the row is wider than its text.
    @Test
    fun aTapSelectsARowWithAContextMenu() {
        assertEquals(1, selections { rule.onNode(hasText("Planet Venus"), useUnmergedTree = true).performClick() })
    }

    @Test
    fun aLongPressOpensTheMenuWithoutSelecting() {
        assertEquals(0, selections {
            rule.onNode(hasText("Planet Venus"), useUnmergedTree = true).performTouchInput { longClick() }
            rule.waitForIdle()
            rule.onNode(hasText("Rename Venus")).assertExists()
        })
    }

    // The Button under the press sees the release after its parent's handler: a long press opened the menu
    // and also pressed the Button.
    @Test
    fun aLongPressOnAButtonOpensTheMenuWithoutPressingIt() {
        var presses = 0
        ActionUIModel.registerActionHandler("press") { _, windowUUID, _, _, _ ->
            if (windowUUID == "context-button") presses += 1
        }
        try {
            rule.setContent {
                ActionUI.Render("""{"type": "Button", "properties": {"title": "Press", "actionID": "press"},
                    "contextMenu": [{"type": "Button", "properties": {"title": "Rename"}}]}""", windowUUID = "context-button")
            }
            rule.waitForIdle()
            rule.onNode(hasText("Press"), useUnmergedTree = true).performTouchInput { longClick() }
            rule.waitForIdle()
            rule.onNode(hasText("Rename")).assertExists()
        } finally {
            ActionUIModel.unregisterActionHandler("press")
        }
        assertEquals(0, presses)
    }

    @Test
    fun aScreenReaderLongClickOpensTheMenu() {
        selections {
            val row = rule.onNode(hasText("Planet Mercury"), useUnmergedTree = true).fetchSemanticsNode()
            var node = row
            while (!node.config.contains(SemanticsActions.OnLongClick)) node = requireNotNull(node.parent) { "no long-click action" }
            rule.runOnIdle { assertTrue(node.config[SemanticsActions.OnLongClick].action!!.invoke()) }
            rule.waitForIdle()
            rule.onNode(hasText("Rename Mercury")).assertExists()
        }
    }
    // Outside a row, the view is one screen-reader item: its text and the long click on one node.
    @Test
    fun aViewWithAContextMenuIsOneScreenReaderItem() {
        rule.setContent {
            ActionUI.Render("""{"type": "Text", "id": 1, "properties": {"text": "Target"},
                "contextMenu": [{"type": "Button", "properties": {"title": "Rename"}}]}""", windowUUID = "context-merge")
        }
        rule.waitForIdle()
        val node = rule.onNode(hasText("Target")).fetchSemanticsNode()
        assertTrue("${node.config}", node.config.contains(SemanticsActions.OnLongClick))
    }
}
