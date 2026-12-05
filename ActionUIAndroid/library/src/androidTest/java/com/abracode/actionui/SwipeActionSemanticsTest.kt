package com.abracode.actionui

import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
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
}
