package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIModel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * An expanded DisclosureGroup lays its content out as a VStack under the label, as SwiftUI does
 * (measured on iOS with a probe fixture, 300 wide: Colors of 50 and 80 at 125 and 110, centered, 8
 * apart, the first right under the 28.5-tall label row, not indented; disclosure-title-row).
 */
@RunWith(AndroidJUnit4::class)
class DisclosureGroupContentTest {
    @get:Rule
    val rule = createComposeRule()

    @Test
    fun theContentIsCenteredUnderTheLabelEightApart() {
        val json = """{"type": "VStack", "id": 1, "properties": {"spacing": 0, "frame": {"width": 300, "height": 300}}, "children": [
            {"type": "DisclosureGroup", "id": 2, "properties": {"title": "Details", "isExpanded": true}, "children": [
                {"type": "Text", "id": 3, "properties": {"text": "First"}},
                {"type": "Text", "id": 4, "properties": {"text": "Second line"}}]},
            {"type": "Color", "id": 5, "properties": {"color": "#0000FF"}}]}"""
        rule.setContent {
            Box(Modifier.size(300.dp, 300.dp).consumeWindowInsets(WindowInsets.safeDrawing)) {
                ActionUI.Render(json, windowUUID = "disclosure-content")
            }
        }
        rule.waitForIdle()
        val label = rule.onNodeWithText("Details", useUnmergedTree = true).getUnclippedBoundsInRoot()
        val first = rule.onNodeWithText("First", useUnmergedTree = true).getUnclippedBoundsInRoot()
        val second = rule.onNodeWithText("Second line", useUnmergedTree = true).getUnclippedBoundsInRoot()
        assertEquals(150f, (first.left.value + first.right.value) / 2, 1f)
        assertEquals(150f, (second.left.value + second.right.value) / 2, 1f)
        assertEquals(first.bottom.value + 8f, second.top.value, 1f)
        // The label is the row's leading text; the content starts right under the title row, 28 dp (iOS's 28.5).
        assertEquals(0f, label.left.value, 1f)
        assertEquals(28f, first.top.value, 1f)
    }

    // The content takes its own height, not the room the group is offered (measured on iOS: a Spacer
    // between two Colors in the content is its minimum, 8, and the group is centered in a 300-tall frame).
    @Test
    fun aSpacerInTheContentTakesItsMinimum() {
        val json = """{"type": "VStack", "id": 1, "properties": {"spacing": 0, "frame": {"width": 300, "height": 300}}, "children": [
            {"type": "DisclosureGroup", "id": 2, "properties": {"title": "Details", "isExpanded": true}, "children": [
                {"type": "Text", "id": 3, "properties": {"text": "First"}},
                {"type": "Spacer", "id": 4},
                {"type": "Text", "id": 5, "properties": {"text": "Second line"}}]},
            {"type": "Text", "id": 6, "properties": {"text": "After"}}]}"""
        rule.setContent {
            Box(Modifier.size(300.dp, 300.dp).consumeWindowInsets(WindowInsets.safeDrawing)) {
                ActionUI.Render(json, windowUUID = "disclosure-content")
            }
        }
        rule.waitForIdle()
        val first = rule.onNodeWithText("First", useUnmergedTree = true).getUnclippedBoundsInRoot()
        val second = rule.onNodeWithText("Second line", useUnmergedTree = true).getUnclippedBoundsInRoot()
        val after = rule.onNodeWithText("After", useUnmergedTree = true).getUnclippedBoundsInRoot()
        assertEquals(first.bottom.value + 8f, second.top.value, 1f)
        assertTrue("After ends at ${after.bottom}", after.bottom.value <= 300f)
    }

    private fun render(json: String, window: String) {
        rule.setContent {
            Box(Modifier.size(300.dp, 400.dp).consumeWindowInsets(WindowInsets.safeDrawing)) {
                ActionUI.Render(json, windowUUID = window)
            }
        }
        rule.waitForIdle()
    }

    private fun bounds(text: String) = rule.onNodeWithText(text, useUnmergedTree = true).getUnclippedBoundsInRoot()

    // In a Form each child is a row of its own, as on iOS: here a Material settings-list row (56 dp, content 16 dp
    // in), the children 20 dp further in than the title, as iOS indents them.
    @Test
    fun inAFormTheTitleAndEachChildAreRows() {
        render("""{"type": "Form", "id": 1, "children": [
            {"type": "DisclosureGroup", "id": 2, "properties": {"title": "Details", "isExpanded": true}, "children": [
                {"type": "Text", "id": 3, "properties": {"text": "First"}},
                {"type": "Text", "id": 4, "properties": {"text": "Second line"}}]}]}""", "disclosure-form")
        val title = bounds("Details")
        val first = bounds("First")
        val second = bounds("Second line")
        assertEquals(16f, title.left.value, 1f)
        assertEquals(36f, first.left.value, 1f)
        assertEquals(36f, second.left.value, 1f)
        // Each row 56 tall, its text centered in it.
        assertEquals(56f, (first.top.value + first.bottom.value) / 2 - (title.top.value + title.bottom.value) / 2, 1f)
        assertEquals(56f, (second.top.value + second.bottom.value) / 2 - (first.top.value + first.bottom.value) / 2, 1f)
    }

    // A nested group in a Form is indented 20 dp more, its own children 20 more again; tapping its title row shows
    // and hides them. A Spacer among the rows is an empty row, as on iOS (disclosure-form-spacer): as a weight it
    // took the Form's remaining room and pushed the row after the group out of the window.
    @Test
    fun inAFormNestedGroupsIndentToggleAndMakeTheirSpacerAnEmptyRow() {
        render("""{"type": "Form", "id": 1, "children": [
            {"type": "DisclosureGroup", "id": 2, "properties": {"title": "Outer", "isExpanded": true}, "children": [
                {"type": "DisclosureGroup", "id": 3, "properties": {"title": "Inner"}, "children": [
                    {"type": "Text", "id": 4, "properties": {"text": "Leaf"}}]},
                {"type": "Spacer", "id": 5},
                {"type": "Text", "id": 6, "properties": {"text": "Sibling"}}]},
            {"type": "Text", "id": 7, "properties": {"text": "After"}}]}""", "disclosure-form-nested")
        assertEquals(36f, bounds("Inner").left.value, 1f)
        assertTrue(rule.onAllNodesWithText("Leaf", useUnmergedTree = true).fetchSemanticsNodes().isEmpty())
        rule.onNodeWithText("Inner").performClick()
        rule.waitForIdle()
        assertEquals(56f, bounds("Leaf").left.value, 1f)
        assertEquals(56f, bounds("Leaf").top.value - bounds("Inner").top.value, 1f)
        // The Spacer is one empty row between Leaf and Sibling; After is the row after Sibling.
        assertEquals(112f, bounds("Sibling").top.value - bounds("Leaf").top.value, 1f)
        assertEquals(56f, bounds("After").top.value - bounds("Sibling").top.value, 1f)
        rule.onNodeWithText("Inner").performClick()
        rule.waitForIdle()
        assertTrue(rule.onAllNodesWithText("Leaf", useUnmergedTree = true).fetchSemanticsNodes().isEmpty())
    }

    // In a List too, the title and each child are rows, as in a Form (a List's rows are Form rows, ListRowsTest).
    @Test
    fun inAListTheTitleAndEachChildAreRows() {
        render("""{"type": "List", "id": 1, "children": [
            {"type": "DisclosureGroup", "id": 2, "properties": {"title": "Details", "isExpanded": true}, "children": [
                {"type": "Text", "id": 3, "properties": {"text": "First"}},
                {"type": "Text", "id": 4, "properties": {"text": "Second line"}}]}]}""", "disclosure-list")
        val title = bounds("Details")
        val first = bounds("First")
        val second = bounds("Second line")
        assertEquals(16f, title.left.value, 1f)
        assertEquals(36f, first.left.value, 1f)
        assertEquals(36f, second.left.value, 1f)
        assertEquals(56f, (first.top.value + first.bottom.value) / 2 - (title.top.value + title.bottom.value) / 2, 1f)
        assertEquals(56f, (second.top.value + second.bottom.value) / 2 - (first.top.value + first.bottom.value) / 2, 1f)
    }

    // Template rows are leading with no spacing, as on Apple (the children are centered, 8 apart).
    @Test
    fun templateRowsAreLeadingWithNoSpacing() {
        render("""{"type": "VStack", "id": 1, "properties": {"spacing": 0, "frame": {"width": 300, "height": 300}}, "children": [
            {"type": "DisclosureGroup", "id": 2, "properties": {"title": "Details", "isExpanded": true},
             "template": {"type": "Text", "properties": {"text": "${'$'}1"}}}]}""", "disclosure-template")
        rule.runOnIdle { ActionUIModel.setElementRows("disclosure-template", viewID = 2, rows = listOf(listOf("Fig"), listOf("Cherry and apple pie"))) }
        rule.waitForIdle()
        val first = bounds("Fig")
        val second = bounds("Cherry and apple pie")
        assertEquals(0f, first.left.value, 1f)
        assertEquals(0f, second.left.value, 1f)
        assertEquals(first.bottom.value, second.top.value, 1f)
    }
}
