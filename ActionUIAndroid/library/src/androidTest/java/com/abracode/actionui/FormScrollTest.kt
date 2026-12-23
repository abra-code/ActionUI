package com.abracode.actionui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotDisplayed
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeUp
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIModel
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** A Form taller than the room it has scrolls to its last row, as on iOS: its rows were cut at the end of the room. */
@RunWith(AndroidJUnit4::class)
class FormScrollTest {
    @get:Rule
    val rule = createComposeRule()

    private fun rows(count: Int) = (1..count).joinToString { """{ "type": "Text", "properties": { "text": "Row $it" } }""" }
    private fun form(count: Int) = """{ "type": "Form", "id": 5, "children": [${rows(count)}] }"""

    @Test
    fun aLongFormScrollsToItsLastRow() {
        rule.setContent { Box(Modifier.height(400.dp)) { ActionUI.Render(form(30), windowUUID = "form-scroll") } }
        rule.onNodeWithText("Row 30").assertIsNotDisplayed()
        rule.onNodeWithText("Row 30").performScrollTo().assertIsDisplayed()
    }

    @Test
    fun aLongFormInASheetScrollsToItsLastRow() {
        rule.setContent {
            ActionUI.Render("""{ "type": "Button", "id": 1, "properties": { "title": "Open" }, "sheet": ${form(40)} }""", windowUUID = "form-sheet")
        }
        rule.runOnIdle { ActionUIModel.setElementState("form-sheet", viewID = 1, key = "sheetVisible", value = true) }
        rule.waitForIdle()
        rule.onNodeWithText("Row 40").performScrollTo().assertIsDisplayed()
    }

    @Test
    fun aFormInsideAnotherScrollerIsDrawnWhole() {
        rule.setContent {
            Column(Modifier.testTag("scroller").height(400.dp).verticalScroll(rememberScrollState())) {
                ActionUI.Render(form(30), windowUUID = "form-nested")
            }
        }
        val last = rule.onNodeWithText("Row 30").getUnclippedBoundsInRoot()
        assertTrue("the last row is below the others: ${last.top}", last.top > (29 * 50).dp)
        // A drag that starts on the Form moves the scroller around it.
        repeat(6) { rule.onNodeWithTag("scroller").performTouchInput { swipeUp() } }
        rule.waitForIdle()
        rule.onNodeWithText("Row 30").assertIsDisplayed()
    }
}
