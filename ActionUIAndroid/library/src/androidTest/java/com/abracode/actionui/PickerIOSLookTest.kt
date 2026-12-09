package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A Picker looks as on iOS: a segmented Picker stretches across the width its stack offers (a
 * UISegmentedControl fills its row), in equal segments, and keeps its own width when nothing stretches
 * it; a menu Picker marks the chosen item.
 */
@RunWith(AndroidJUnit4::class)
class PickerIOSLookTest {
    @get:Rule
    val rule = createComposeRule()

    private fun render(json: String, window: String) {
        rule.setContent {
            Box(Modifier.size(300.dp, 300.dp).consumeWindowInsets(WindowInsets.safeDrawing)) {
                ActionUI.Render(json, windowUUID = window)
            }
        }
        rule.waitForIdle()
    }

    private val segmented = """{"type": "Picker", "id": 2, "properties": {"title": "Units", "pickerStyle": "segmented",
        "labelsHidden": true, "options": [{"title": "Meters", "tag": "m"}, {"title": "Feet", "tag": "ft"}]}}"""

    @Test
    fun aSegmentedPickerFillsItsStacksWidthInEqualSegments() {
        render("""{"type": "VStack", "id": 1, "properties": {"alignment": "leading", "frame": {"width": 300}},
            "children": [$segmented]}""", "picker-segmented-fill")
        val first = rule.onNode(hasClickAction() and hasText("Meters")).getUnclippedBoundsInRoot()
        val last = rule.onNode(hasClickAction() and hasText("Feet")).getUnclippedBoundsInRoot()
        assertEquals(0f, first.left.value, 1f)
        assertEquals(300f, last.right.value, 1f)
        assertEquals(first.right.value - first.left.value, last.right.value - last.left.value, 1f)
    }

    @Test
    fun aSegmentedPickerBesideATextTakesTheRestOfAnHStack() {
        render("""{"type": "HStack", "id": 1, "properties": {"spacing": 0, "frame": {"width": 300}}, "children": [
            {"type": "Text", "id": 3, "properties": {"text": "Units"}}, $segmented]}""", "picker-segmented-hstack")
        val last = rule.onNode(hasClickAction() and hasText("Feet")).getUnclippedBoundsInRoot()
        assertEquals(300f, last.right.value, 1f)
    }

    @Test
    fun aStackHoldingASegmentedPickerSharesAnHStackWithItsSiblings() {
        // The inner stack takes the room its picker does, so it is flexible itself: measured first at its
        // natural size it took the whole row and pushed the Text after it out.
        render("""{"type": "HStack", "id": 1, "properties": {"spacing": 0, "frame": {"width": 300}}, "children": [
            {"type": "HStack", "id": 4, "properties": {"spacing": 0}, "children": [
                {"type": "Text", "id": 3, "properties": {"text": "Units"}}, $segmented]},
            {"type": "Text", "id": 5, "properties": {"text": "End"}}]}""", "picker-segmented-nested")
        val feet = rule.onNode(hasClickAction() and hasText("Feet")).getUnclippedBoundsInRoot()
        val end = rule.onNode(hasText("End")).getUnclippedBoundsInRoot()
        assertEquals(300f, end.right.value, 1f)
        assertEquals(end.left.value, feet.right.value, 1f)
    }

    @Test
    fun aSegmentedPickerFillsItsFrame() {
        render("""{"type": "VStack", "id": 1, "properties": {"alignment": "leading", "frame": {"width": 300}}, "children": [
            {"type": "Picker", "id": 2, "properties": {"pickerStyle": "segmented", "labelsHidden": true, "frame": {"width": 250},
                "options": [{"title": "Meters", "tag": "m"}, {"title": "Feet", "tag": "ft"}]}},
            {"type": "Picker", "id": 3, "properties": {"pickerStyle": "segmented", "labelsHidden": true, "frame": {"maxWidth": 200},
                "options": [{"title": "Cats", "tag": "c"}, {"title": "Dogs", "tag": "d"}]}}]}""", "picker-segmented-frame")
        val meters = rule.onNode(hasClickAction() and hasText("Meters")).getUnclippedBoundsInRoot()
        val feet = rule.onNode(hasClickAction() and hasText("Feet")).getUnclippedBoundsInRoot()
        // The VStack is as wide as its widest child (250) and centered in its 300 frame.
        assertEquals(250f, feet.right.value - meters.left.value, 1f)
        val cats = rule.onNode(hasClickAction() and hasText("Cats")).getUnclippedBoundsInRoot()
        val dogs = rule.onNode(hasClickAction() and hasText("Dogs")).getUnclippedBoundsInRoot()
        assertEquals(meters.left.value, cats.left.value, 1f)
        assertEquals(200f, dogs.right.value - cats.left.value, 1f)
    }

    @Test
    fun aRootSegmentedPickerFillsTheWindowAsARootTextFieldDoes() {
        render(segmented, "picker-segmented-root")
        val last = rule.onNode(hasClickAction() and hasText("Feet")).getUnclippedBoundsInRoot()
        assertEquals(300f, last.right.value, 1f)
    }

    @Test
    fun aSegmentedPickerOfferedNoWidthKeepsItsOwn() {
        // A horizontal ScrollView offers no width to stretch to.
        render("""{"type": "ScrollView", "id": 1, "properties": {"axis": "horizontal"}, "content": $segmented}""", "picker-segmented-own")
        val last = rule.onNode(hasClickAction() and hasText("Feet")).getUnclippedBoundsInRoot()
        assertTrue("right edge ${last.right}", last.right.value < 290f)
    }

    @Test
    fun aMenuPickerMarksTheChosenItem() {
        // The first option is chosen at first; the anchor shows it.
        render("""{"type": "Picker", "id": 2, "properties": {"title": "Station", "labelsHidden": true,
            "options": [{"title": "Alpha", "tag": "a"}, {"title": "Bravo", "tag": "b"}]}}""", "picker-menu-check")
        rule.onNode(hasText("Alpha")).performClick()
        rule.waitForIdle()
        val item = SemanticsMatcher.keyIsDefined(SemanticsProperties.Selected)
        rule.onNode(item and hasText("Alpha")).assert(SemanticsMatcher.expectValue(SemanticsProperties.Selected, true))
        rule.onNode(item and hasText("Bravo")).assert(SemanticsMatcher.expectValue(SemanticsProperties.Selected, false))
    }
}
