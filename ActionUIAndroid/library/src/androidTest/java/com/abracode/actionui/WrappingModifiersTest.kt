package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.swipe
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIModel
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * An element keeps all of its wrapping modifiers, each inside the next as on Apple (safeAreaInset, contextMenu,
 * swipeActions, searchable, popover, innermost first), and its outer properties are applied once
 * (Helpers/ViewModifierHelper.kt, BuildViewModifierChainBody). The first wrapper found was the only one drawn.
 */
@RunWith(AndroidJUnit4::class)
class WrappingModifiersTest {
    @get:Rule
    val rule = createComposeRule()

    private fun render(window: String, json: String) {
        rule.setContent {
            Box(Modifier.size(300.dp, 300.dp).consumeWindowInsets(WindowInsets.safeDrawing)) {
                ActionUI.Render(json, windowUUID = window)
            }
        }
        rule.waitForIdle()
    }

    private val row = """{"type": "Text", "id": 2, "properties": {"text": "Row"},
        "contextMenu": [{"type": "Button", "properties": {"title": "Rename"}}],
        "swipeActions": [{"type": "Button", "properties": {"title": "Delete", "actionID": "wrap-delete"}}]}"""

    @Test
    fun aRowWithAContextMenuKeepsItsSwipeActions() {
        var deleted = 0
        ActionUIModel.registerActionHandler("wrap-delete") { _, windowUUID, _, _, _ -> if (windowUUID == "wrap-swipe") deleted += 1 }
        try {
            render("wrap-swipe", """{"type": "List", "id": 1, "children": [$row]}""")
            // Across the whole row at the text's height: the contextMenu's node is only as wide as the text.
            val y = rule.onNode(hasText("Row"), useUnmergedTree = true).getUnclippedBoundsInRoot().let { (it.top + it.bottom) / 2 }
            rule.onRoot().performTouchInput { val py = y.toPx(); swipe(Offset(right - 1f, py), Offset(left + 1f, py)) }
            rule.waitForIdle()
            assertEquals(1, deleted)
        } finally {
            ActionUIModel.unregisterActionHandler("wrap-delete")
        }
    }

    @Test
    fun aRowWithSwipeActionsKeepsItsContextMenu() {
        render("wrap-context", """{"type": "List", "id": 1, "children": [$row]}""")
        rule.onNode(hasText("Row"), useUnmergedTree = true).performTouchInput { longClick() }
        rule.waitForIdle()
        rule.onNode(hasText("Rename")).assertExists()
    }

    @Test
    fun aContextMenuKeepsTheSafeAreaInset() {
        render("wrap-inset", """{"type": "Text", "id": 1, "properties": {"text": "Content"},
            "contextMenu": [{"type": "Button", "properties": {"title": "Rename"}}],
            "safeAreaInset": {"type": "Text", "id": 2, "properties": {"text": "Bar"}}}""")
        rule.onNode(hasText("Bar"), useUnmergedTree = true).assertExists()
    }

    @Test
    fun theOffsetIsAppliedOnce() {
        render("wrap-offset", """{"type": "VStack", "id": 1, "properties": {"alignment": "leading"}, "children": [
            {"type": "Text", "id": 2, "properties": {"text": "Plain", "offset": {"x": 20}}},
            {"type": "Text", "id": 3, "properties": {"text": "Wrapped", "offset": {"x": 20}},
             "contextMenu": [{"type": "Button", "properties": {"title": "Rename"}}],
             "safeAreaInset": {"type": "EmptyView", "id": 4}}]}""")
        val plain = rule.onNode(hasText("Plain"), useUnmergedTree = true).getUnclippedBoundsInRoot().left
        val wrapped = rule.onNode(hasText("Wrapped"), useUnmergedTree = true).getUnclippedBoundsInRoot().left
        assertEquals(plain.value, wrapped.value, 1f)
    }

    @Test
    fun aHiddenSearchableElementWithAPopoverKeepsItsSearchFieldVisible() {
        // The popover is outside the search field (as on Apple); `hidden` hides the content only (SearchableHelper.kt).
        render("wrap-hidden-search", """{"type": "List", "id": 1, "properties": {"hidden": true, "searchable": {"actionID": "wrap-query"}},
            "popover": {"type": "Text", "id": 3, "properties": {"text": "Pop"}},
            "children": [{"type": "Text", "id": 2, "properties": {"text": "Row"}}]}""")
        val hidden = hasAnyAncestor(SemanticsMatcher.keyIsDefined(SemanticsProperties.HideFromAccessibility))
        assertEquals(1, rule.onAllNodes(hasSetTextAction(), useUnmergedTree = true).fetchSemanticsNodes().size)
        assertEquals(0, rule.onAllNodes(hasSetTextAction() and hidden, useUnmergedTree = true).fetchSemanticsNodes().size)
        // The content stays hidden.
        assertEquals(1, rule.onAllNodes(SemanticsMatcher.keyIsDefined(SemanticsProperties.HideFromAccessibility), useUnmergedTree = true).fetchSemanticsNodes().size)
    }
}
