package com.abracode.actionui

import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIModel
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A disabled toolbar Button in the app bar is grayed and does nothing, as on Apple, whether disabled in the
 * JSON or at runtime; a disabled NavigationStack also disables the overflow trigger (Helpers/ToolbarHelper.kt,
 * RenderChrome and OverflowMenu). Both were always enabled.
 */
@RunWith(AndroidJUnit4::class)
class ToolbarButtonEnabledTest {
    @get:Rule
    val rule = createComposeRule()

    private fun render(window: String, stackProperties: String = "") {
        rule.setContent {
            ActionUI.Render("""{"type": "NavigationStack", "id": 1, "properties": {$stackProperties}, "content": {"type": "VStack", "id": 2,
                "properties": {"navigationTitle": "Inbox"},
                "children": [{"type": "Text", "id": 3, "properties": {"text": "Body"}}],
                "toolbar": [
                  {"type": "ToolbarItem", "properties": {"placement": "topBarLeading"},
                   "content": {"type": "Button", "id": 4, "properties": {"title": "Cancel", "disabled": true}}},
                  {"type": "ToolbarItem", "properties": {"placement": "topBarTrailing"},
                   "content": {"type": "Button", "id": 5, "properties": {"systemImage": "plus", "accessibilityLabel": "Add"}}},
                  {"type": "ToolbarItem", "properties": {"placement": "secondaryAction"},
                   "content": {"type": "Button", "id": 6, "properties": {"title": "Archive"}}}]}}""", windowUUID = window)
        }
        rule.waitForIdle()
    }

    @Test
    fun aDisabledToolbarButtonIsGrayed() {
        render("toolbar-enabled")
        rule.onNode(hasClickAction() and hasText("Cancel")).assertIsNotEnabled()
        rule.onNode(hasClickAction() and hasContentDescription("Add")).assertIsEnabled()
        rule.onNode(hasClickAction() and hasContentDescription("More")).assertIsEnabled()
    }

    @Test
    fun aRuntimeDisabledToolbarButtonIsGrayed() {
        render("toolbar-runtime")
        rule.runOnIdle {
            ActionUIModel.setElementProperty("toolbar-runtime", viewID = 5, propertyName = "disabled", value = true)
            ActionUIModel.setElementProperty("toolbar-runtime", viewID = 4, propertyName = "disabled", value = false)
        }
        rule.waitForIdle()
        rule.onNode(hasClickAction() and hasContentDescription("Add")).assertIsNotEnabled()
        rule.onNode(hasClickAction() and hasText("Cancel")).assertIsEnabled()
    }

    @Test
    fun aDisabledNavigationStackDisablesItsToolbar() {
        render("toolbar-host", """"disabled": true""")
        rule.onNode(hasClickAction() and hasContentDescription("Add")).assertIsNotEnabled()
        rule.onNode(hasClickAction() and hasContentDescription("More")).assertIsNotEnabled()
    }
}
