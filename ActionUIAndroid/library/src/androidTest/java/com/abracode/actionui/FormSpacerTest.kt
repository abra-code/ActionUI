package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A Spacer in a Form is an empty row, as on iOS (form-spacer-row, form-section-spacer: one row of the
 * minimum row height between its neighbors, in the Form and in a Section). Here a Material settings-list
 * row is 56 dp, so the row after the Spacer is two rows below the one before it.
 */
@RunWith(AndroidJUnit4::class)
class FormSpacerTest {
    @get:Rule
    val rule = createComposeRule()

    private fun render(json: String, window: String) {
        rule.setContent {
            Box(Modifier.size(300.dp, 400.dp).consumeWindowInsets(WindowInsets.safeDrawing)) {
                ActionUI.Render(json, windowUUID = window)
            }
        }
        rule.waitForIdle()
    }

    private fun top(text: String) = rule.onNodeWithText(text, useUnmergedTree = true).getUnclippedBoundsInRoot().top.value

    @Test
    fun aSpacerInAFormIsAnEmptyRow() {
        render("""{"type": "Form", "id": 1, "children": [
            {"type": "Text", "id": 2, "properties": {"text": "Before"}},
            {"type": "Spacer", "id": 3},
            {"type": "Text", "id": 4, "properties": {"text": "After"}}]}""", "form-spacer")
        assertEquals(112f, top("After") - top("Before"), 1f)
    }

    // As a weight in the Section's column it took the Form's remaining height and pushed the row after the
    // Section out of the window.
    @Test
    fun aSpacerInASectionIsAnEmptyRow() {
        render("""{"type": "Form", "id": 1, "children": [
            {"type": "Section", "id": 2, "children": [
                {"type": "Text", "id": 3, "properties": {"text": "Before"}},
                {"type": "Spacer", "id": 4},
                {"type": "Text", "id": 5, "properties": {"text": "Inside"}}]},
            {"type": "Text", "id": 6, "properties": {"text": "After"}}]}""", "form-section-spacer")
        assertEquals(112f, top("Inside") - top("Before"), 1f)
        assertEquals(56f, top("After") - top("Inside"), 1f)
    }

    // Its own frame sizes it, as any row's content: a row 100 tall plus the row's 8 dp above and below.
    @Test
    fun aFramedSpacerInAFormIsARowOfItsFrame() {
        render("""{"type": "Form", "id": 1, "children": [
            {"type": "Text", "id": 2, "properties": {"text": "Before"}},
            {"type": "Spacer", "id": 3, "properties": {"frame": {"height": 100}}},
            {"type": "Text", "id": 4, "properties": {"text": "After"}}]}""", "form-framed-spacer")
        assertEquals(56f + 116f, top("After") - top("Before"), 1f)
    }

    // A Section in a Form's Section is one row; a Spacer in it took the Form's remaining height and pushed the
    // rows after it out of the window.
    @Test
    fun aSpacerInANestedSectionKeepsTheLaterRowsInTheWindow() {
        render("""{"type": "Form", "id": 1, "children": [
            {"type": "Section", "id": 2, "children": [
                {"type": "Section", "id": 3, "children": [
                    {"type": "Text", "id": 4, "properties": {"text": "Before"}},
                    {"type": "Spacer", "id": 5},
                    {"type": "Text", "id": 6, "properties": {"text": "Inside"}}]},
                {"type": "Text", "id": 7, "properties": {"text": "Next"}}]},
            {"type": "Text", "id": 8, "properties": {"text": "After"}}]}""", "form-nested-section-spacer")
        assertEquals(56f, top("After") - top("Next"), 1f)
        assertTrue(top("After") < 200f)
    }
}
