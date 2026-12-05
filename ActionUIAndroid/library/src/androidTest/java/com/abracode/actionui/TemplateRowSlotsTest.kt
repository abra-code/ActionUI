package com.abracode.actionui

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
 * A template row shows its data in every slot of the template, not only in properties, children and
 * content: a Menu's label view and an overlay included, as Web, Linux and Windows show them
 * (Helpers/TemplateHelper.kt substituteElement). The Menu sits inside the row's VStack: the root of a
 * template row draws no decorations on Android (it builds through BuildView, not BuildViewWithModifiers).
 */
@RunWith(AndroidJUnit4::class)
class TemplateRowSlotsTest {
    @get:Rule
    val rule = createComposeRule()

    @Test
    fun aMenuLabelAndAnOverlayInATemplateRowShowTheRowsData() {
        rule.setContent {
            ActionUI.Render(
                """{"type": "List", "id": 1, "template": {"type": "VStack", "children": [{"type": "Menu",
                    "label": {"type": "Text", "properties": {"text": "Open $1"}},
                    "overlay": {"type": "Text", "properties": {"text": "Badge $2"}},
                    "children": [{"type": "Button", "properties": {"title": "Rename $1"}}]}]}}""",
                windowUUID = "template-row-slots",
            )
        }
        rule.runOnIdle {
            ActionUIModel.setElementRows("template-row-slots", viewID = 1, rows = listOf(listOf("Mercury", "7")))
        }
        rule.waitForIdle()
        rule.onNode(hasText("Badge 7"), useUnmergedTree = true).assertExists()
        assertEquals(0, rule.onAllNodes(hasText("$1", substring = true), useUnmergedTree = true).fetchSemanticsNodes().size)
        rule.onNode(hasClickAction() and hasText("Open Mercury")).performClick()
        rule.waitForIdle()
        rule.onNode(hasText("Rename Mercury")).assertExists()
    }
}
