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
 * An expanded DisclosureGroup lays its content out as a VStack under the label, as SwiftUI does
 * (measured on iOS with a probe fixture, 300 wide: Colors of 50 and 80 at 125 and 110, centered, 8
 * apart, the first 8 under the label row, not indented).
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
        // The label is the row's leading text; the content starts 8 under the row, which is at least the label's height.
        assertEquals(0f, label.left.value, 1f)
        assertTrue("first at ${first.top}, label ends at ${label.bottom}", first.top.value >= label.bottom.value + 8f - 1f)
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
}
