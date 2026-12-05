package com.abracode.actionui

import androidx.compose.ui.test.click
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeLeft
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIModel
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The root of a template row keeps its modifiers, as each row is a view of its own on Apple: an overlay, a
 * swipe action and a contextMenu, with the row's data in them (Helpers/TemplateHelper.kt, BuildTemplateRow).
 * The row's data in an actionID tells which row a swipe or menu Button acted on (the item reports its own
 * id and part 0, as on Apple, Linux and the web). The root was built without the modifier pipeline, so all
 * of these were dropped.
 */
@RunWith(AndroidJUnit4::class)
class TemplateRowDecorationsTest {
    @get:Rule
    val rule = createComposeRule()

    private val rows = listOf(listOf("Mercury", "7"), listOf("Venus", "9"))

    private fun render(window: String, template: String) {
        rule.setContent { ActionUI.Render("""{"type": "List", "id": 1, "template": $template}""", windowUUID = window) }
        rule.runOnIdle { ActionUIModel.setElementRows(window, viewID = 1, rows = rows) }
        rule.waitForIdle()
    }

    private val actions = rows.map { "act-${it[0]}" }

    /** Runs [block] with handlers for each row's "act-<planet>" registered, and returns the actionIDs fired. */
    private fun firedBy(window: String, block: () -> Unit): List<String> {
        val fired = mutableListOf<String>()
        for (id in actions) {
            ActionUIModel.registerActionHandler(id) { actionID, windowUUID, _, _, _ ->
                if (windowUUID == window) fired += actionID
            }
        }
        try {
            block()
        } finally {
            for (id in actions) ActionUIModel.unregisterActionHandler(id)
        }
        return fired.toList()
    }

    @Test
    fun anOverlayOnTheRowRootShowsTheRowsData() {
        render("template-overlay", """{"type": "Text", "properties": {"text": "Planet $1"},
            "overlay": {"type": "Text", "properties": {"text": "Badge $2"}}}""")
        rule.onNode(hasText("Badge 7"), useUnmergedTree = true).assertExists()
        rule.onNode(hasText("Badge 9"), useUnmergedTree = true).assertExists()
    }

    @Test
    fun aSwipeActionOnTheRowRootFiresForItsRow() {
        val window = "template-swipe"
        render(window, """{"type": "Text", "properties": {"text": "Planet $1"},
            "swipeActions": [{"type": "Button", "properties": {"title": "Delete", "actionID": "act-$1"}}]}""")
        val fired = firedBy(window) {
            rule.onNode(hasText("Planet Venus")).performTouchInput { swipeLeft(startX = right - 1f, endX = left + 1f) }
            rule.waitForIdle()
        }
        assertEquals(listOf("act-Venus"), fired)
    }

    @Test
    fun aRevealedSwipeButtonTappedFiresForItsRow() {
        val window = "template-swipe-tap"
        render(window, """{"type": "Text", "properties": {"text": "Planet $1"},
            "swipeActions": [{"type": "Button", "properties": {"title": "Delete", "actionID": "act-$1"}}]}""")
        val fired = firedBy(window) {
            // A short swipe reveals the button (past half its width, short of a full swipe); a tap fires it.
            rule.onNode(hasText("Planet Venus")).performTouchInput { swipeLeft(startX = right - 1f, endX = right - 1f - 70.dp.toPx()) }
            rule.waitForIdle()
            // Venus is the second row: its button is the lower of the two.
            val button = rule.onAllNodes(hasText("Delete"), useUnmergedTree = true).fetchSemanticsNodes()
                .maxBy { it.boundsInRoot.center.y }.boundsInRoot.center
            rule.onRoot().performTouchInput { click(button) }
            rule.waitForIdle()
        }
        assertEquals(listOf("act-Venus"), fired)
    }

    @Test
    fun aContextMenuOnTheRowRootFiresForItsRow() {
        val window = "template-context"
        render(window, """{"type": "Text", "properties": {"text": "Planet $1"},
            "contextMenu": [{"type": "Button", "properties": {"title": "Rename $1", "actionID": "act-$1"}}]}""")
        val fired = firedBy(window) {
            rule.onNode(hasText("Planet Mercury")).performTouchInput { longClick() }
            rule.waitForIdle()
            rule.onNode(hasText("Rename Mercury")).performClick()
            rule.waitForIdle()
        }
        assertEquals(listOf("act-Mercury"), fired)
    }
}
