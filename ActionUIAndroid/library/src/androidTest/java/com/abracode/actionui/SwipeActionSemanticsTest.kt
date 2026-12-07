package com.abracode.actionui

import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeLeft
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIModel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A swipe action with an icon and a title is read once, as a button: its title, not the title again as
 * the icon's description (Helpers/SwipeActionsHelper.kt).
 */
@RunWith(AndroidJUnit4::class)
class SwipeActionSemanticsTest {
    @get:Rule
    val rule = createComposeRule()

    @Test
    fun aSwipeActionIsReadOnceAsAButton() {
        rule.setContent {
            ActionUI.Render("""{"type": "List", "id": 1, "children": [
                {"type": "Text", "id": 2, "properties": {"text": "Row"},
                 "swipeActions": [{"type": "Button", "id": 3, "properties": {"title": "Delete", "systemImage": "trash", "actionID": "a"}}]}]}""",
                windowUUID = "swipe-action-semantics")
        }
        rule.waitForIdle()
        val node = rule.onNode(hasClickAction() and hasText("Delete")).fetchSemanticsNode()
        assertEquals(listOf("Delete"), node.config.getOrNull(SemanticsProperties.Text).orEmpty().map { it.text })
        assertTrue("${node.config}", node.config.getOrNull(SemanticsProperties.ContentDescription).isNullOrEmpty())
        assertEquals(Role.Button, node.config.getOrNull(SemanticsProperties.Role))
    }

    // A host's change to a swipe action shows, as on Apple, where each is an ActionUIView with its view model: a new
    // title names it, and disabled takes it off the row's actions.
    @Test
    fun aSwipeActionShowsTheHostsChanges() {
        rule.setContent {
            ActionUI.Render("""{"type": "List", "id": 1, "children": [
                {"type": "Text", "id": 2, "properties": {"text": "Row"},
                 "swipeActions": [{"type": "Button", "id": 3, "properties": {"title": "Delete", "systemImage": "trash", "actionID": "a"}}]}]}""",
                windowUUID = "swipe-action-live")
        }
        rule.waitForIdle()
        rule.runOnIdle { ActionUIModel.setElementProperty("swipe-action-live", viewID = 3, propertyName = "title", value = "Archive") }
        rule.waitForIdle()
        assertEquals(1, rule.onAllNodes(hasClickAction() and hasText("Archive")).fetchSemanticsNodes().size)
        assertEquals(0, rule.onAllNodes(hasText("Delete"), useUnmergedTree = true).fetchSemanticsNodes().size)
        val row = { rule.onNode(hasText("Row"), useUnmergedTree = false).fetchSemanticsNode() }
        assertEquals(listOf("Archive"), row().config.getOrNull(SemanticsActions.CustomActions).orEmpty().map { it.label })
        rule.runOnIdle { ActionUIModel.setElementProperty("swipe-action-live", viewID = 3, propertyName = "disabled", value = true) }
        rule.waitForIdle()
        assertTrue(row().config.getOrNull(SemanticsActions.CustomActions).isNullOrEmpty())
    }

    // An icon-only action is named by its accessibilityLabel, as the Button it is on Apple.
    @Test
    fun anIconOnlySwipeActionIsNamedByItsAccessibilityLabel() {
        rule.setContent {
            ActionUI.Render("""{"type": "List", "id": 1, "children": [
                {"type": "Text", "id": 2, "properties": {"text": "Row"},
                 "swipeActions": [{"type": "Button", "id": 3, "properties": {"systemImage": "trash", "accessibilityLabel": "Delete row", "actionID": "a"}}]}]}""",
                windowUUID = "swipe-action-label")
        }
        rule.waitForIdle()
        val node = rule.onNode(hasClickAction() and hasContentDescription("Delete row")).fetchSemanticsNode()
        assertEquals(Role.Button, node.config.getOrNull(SemanticsProperties.Role))
    }

    // While the row is closed its actions are covered: screen readers skip the buttons, and the row, one
    // item, offers them as custom actions (TalkBack's actions menu), as VoiceOver offers "Actions available".
    @Test
    fun aClosedRowOffersItsSwipeActionsAsCustomActions() {
        val fired = mutableListOf<String>()
        for (id in listOf("delete", "flag")) {
            ActionUIModel.registerActionHandler(id) { actionID, windowUUID, _, _, _ ->
                if (windowUUID == "swipe-action-custom") fired += actionID
            }
        }
        try {
            rule.setContent {
                ActionUI.Render("""{"type": "List", "id": 1, "children": [
                    {"type": "Text", "id": 2, "properties": {"text": "Row"},
                     "swipeActions": [
                        {"type": "Button", "id": 3, "properties": {"title": "Delete", "systemImage": "trash", "actionID": "delete"}},
                        {"type": "Button", "id": 4, "properties": {"systemImage": "flag", "accessibilityLabel": "Flag row", "edge": "leading", "actionID": "flag"}}]}]}""",
                    windowUUID = "swipe-action-custom")
            }
            rule.waitForIdle()
            val button = rule.onNode(hasClickAction() and hasText("Delete")).fetchSemanticsNode()
            assertTrue("${button.config}", button.config.contains(SemanticsProperties.HideFromAccessibility))
            val row = rule.onNode(hasText("Row")).fetchSemanticsNode()
            val actions = row.config[SemanticsActions.CustomActions]
            assertEquals(listOf("Flag row", "Delete"), actions.map { it.label })
            rule.runOnIdle { actions.first { it.label == "Delete" }.action() }
            rule.waitForIdle()
            assertEquals(listOf("delete"), fired)
        } finally {
            for (id in listOf("delete", "flag")) ActionUIModel.unregisterActionHandler(id)
        }
    }

    // Swiped open, the buttons are in view and reachable again; the other edge, still under the row, is not.
    @Test
    fun anOpenRowsButtonsAreReachable() {
        rule.setContent {
            ActionUI.Render("""{"type": "List", "id": 1, "children": [
                {"type": "Text", "id": 2, "properties": {"text": "Row"},
                 "swipeActions": [
                    {"type": "Button", "id": 3, "properties": {"title": "Delete", "allowsFullSwipe": false, "actionID": "a"}},
                    {"type": "Button", "id": 4, "properties": {"title": "Pin", "edge": "leading", "actionID": "b"}}]}]}""",
                windowUUID = "swipe-action-open")
        }
        rule.waitForIdle()
        rule.onNode(hasText("Row")).performTouchInput { swipeLeft(startX = centerX, endX = centerX - 400f) }
        rule.waitForIdle()
        val button = rule.onNode(hasClickAction() and hasText("Delete")).fetchSemanticsNode()
        assertFalse("${button.config}", button.config.contains(SemanticsProperties.HideFromAccessibility))
        val pin = rule.onNode(hasClickAction() and hasText("Pin")).fetchSemanticsNode()
        assertTrue("${pin.config}", pin.config.contains(SemanticsProperties.HideFromAccessibility))
    }

    // The row's own accessibilityLabel names the one item that carries its actions (it was left on a
    // non-merging parent that TalkBack never reads).
    @Test
    fun aRowsAccessibilityLabelNamesTheItemWithItsActions() {
        rule.setContent {
            ActionUI.Render("""{"type": "List", "id": 1, "children": [
                {"type": "Text", "id": 2, "properties": {"text": "Row", "accessibilityLabel": "Mail from Ann"},
                 "swipeActions": [{"type": "Button", "id": 3, "properties": {"title": "Delete", "actionID": "a"}}]}]}""",
                windowUUID = "swipe-action-row-label")
        }
        rule.waitForIdle()
        val row = rule.onNode(hasContentDescription("Mail from Ann")).fetchSemanticsNode()
        assertTrue(row.config.isMergingSemanticsOfDescendants)
        assertEquals(listOf("Delete"), row.config[SemanticsActions.CustomActions].map { it.label })
    }

    // A disabled swipe action is neither offered to screen readers nor tappable, as Apple's disabled Button.
    @Test
    fun aDisabledSwipeActionIsNotOffered() {
        rule.setContent {
            ActionUI.Render("""{"type": "List", "id": 1, "children": [
                {"type": "Text", "id": 2, "properties": {"text": "Row"},
                 "swipeActions": [
                    {"type": "Button", "id": 3, "properties": {"title": "Delete", "disabled": true, "actionID": "a"}},
                    {"type": "Button", "id": 4, "properties": {"title": "Flag", "actionID": "b"}}]}]}""",
                windowUUID = "swipe-action-disabled")
        }
        rule.waitForIdle()
        val row = rule.onNode(hasText("Row")).fetchSemanticsNode()
        assertEquals(listOf("Flag"), row.config[SemanticsActions.CustomActions].map { it.label })
        val delete = rule.onNode(hasClickAction() and hasText("Delete")).fetchSemanticsNode()
        assertTrue("${delete.config}", delete.config.contains(SemanticsProperties.Disabled))
    }
    // A full swipe fires the edge's first button, unless it is disabled or hidden: then it fires nothing, as a
    // disabled or hidden Button does nothing on Apple.
    private fun fullSwipeFires(firstButton: String): List<String> {
        val fired = mutableListOf<String>()
        for (id in listOf("first", "second")) {
            ActionUIModel.registerActionHandler(id) { actionID, windowUUID, _, _, _ ->
                if (windowUUID == "swipe-action-full") fired += actionID
            }
        }
        try {
            rule.setContent {
                ActionUI.Render("""{"type": "List", "id": 1, "children": [
                    {"type": "Text", "id": 2, "properties": {"text": "Row"},
                     "swipeActions": [
                        {"type": "Button", "id": 3, "properties": {"title": "First", "actionID": "first"$firstButton}},
                        {"type": "Button", "id": 4, "properties": {"title": "Second", "actionID": "second"}}]}]}""",
                    windowUUID = "swipe-action-full")
            }
            rule.waitForIdle()
            rule.onNode(hasText("Row")).performTouchInput { swipeLeft(startX = right - 1f, endX = left + 1f) }
            rule.waitForIdle()
            return fired.toList()
        } finally {
            for (id in listOf("first", "second")) ActionUIModel.unregisterActionHandler(id)
        }
    }

    @Test
    fun aFullSwipeFiresTheFirstButton() = assertEquals(listOf("first"), fullSwipeFires(""))

    @Test
    fun aFullSwipeDoesNotFireADisabledFirstButton() = assertEquals(emptyList<String>(), fullSwipeFires(""", "disabled": true"""))

    @Test
    fun aFullSwipeDoesNotFireAHiddenFirstButton() = assertEquals(emptyList<String>(), fullSwipeFires(""", "hidden": true"""))
}
