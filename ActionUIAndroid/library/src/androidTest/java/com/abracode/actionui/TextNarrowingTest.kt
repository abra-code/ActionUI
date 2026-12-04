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
import androidx.compose.ui.unit.DpRect
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * In an HStack too tight for its children's natural widths, a Text, Button, Label or Link is offered
 * its share in SwiftUI's order and wraps its text to fit, as SwiftUI's does. Measured on iOS (a probe
 * screen in Apple's test app, 300 wide): a long Text beside a Color wraps at about half the row; beside
 * a Spacer it takes nearly all of it; a short Text keeps its width and a long one wraps in the rest;
 * three bordered Buttons too wide for the row share it, their titles on several lines. Fonts differ, so
 * the checks are about where the text ends and whether it wrapped, not SwiftUI's exact numbers.
 */
@RunWith(AndroidJUnit4::class)
class TextNarrowingTest {
    @get:Rule
    val rule = createComposeRule()

    private val long = "The quick brown fox jumps over the dog"

    private fun show(children: String, spacing: Int = 0) {
        // "One line" above the row gives the height of one line of body text.
        val json = """{"type": "VStack", "id": 1, "properties": {"frame": {"width": 300, "height": 400}}, "children": [
            {"type": "Text", "id": 90, "properties": {"text": "One line"}},
            {"type": "HStack", "id": 2, "properties": {"spacing": $spacing}, "children": [$children]}]}"""
        rule.setContent {
            Box(Modifier.size(300.dp, 400.dp).consumeWindowInsets(WindowInsets.safeDrawing)) {
                ActionUI.Render(json, windowUUID = "text-narrowing")
            }
        }
        rule.waitForIdle()
    }

    // The text node itself (unmerged): a Button merges its title into its own node, whose height (at least
    // 40) would pass a "taller than a line" check without wrapping.
    private fun bounds(text: String): DpRect = rule.onNodeWithText(text, useUnmergedTree = true).getUnclippedBoundsInRoot()
    private val DpRect.w get() = (right - left).value
    private val DpRect.h get() = (bottom - top).value

    /** The height of one line of body text, from the Text above the row. */
    private fun oneLine(): Float = bounds("One line").h

    @Test
    fun aLongTextBesideAColorWrapsAtAboutHalfTheRow() {
        show("""{"type": "Text", "id": 3, "properties": {"text": "$long"}},
            {"type": "Color", "id": 4, "properties": {"color": "#FF0000", "frame": {"height": 40}}}""")
        val text = bounds(long)
        val line = oneLine()
        assertEquals(0f, text.left.value, 1f)
        assertTrue("text ends at ${text.right}, its share is 150", text.right.value <= 151f)
        assertTrue("text is ${text.h} tall, one line is $line", text.h > line * 1.5f)
    }

    @Test
    fun aLongTextBesideASpacerTakesNearlyTheWholeRow() {
        show("""{"type": "Text", "id": 3, "properties": {"text": "$long"}}, {"type": "Spacer", "id": 4}""")
        val text = bounds(long)
        assertTrue("text ends at ${text.right}", text.right.value > 200f && text.right.value <= 293f)
    }

    @Test
    fun aShortTextKeepsItsWidthAndALongOneWrapsInTheRest() {
        show("""{"type": "Text", "id": 3, "properties": {"text": "Short"}},
            {"type": "Text", "id": 4, "properties": {"text": "A much longer text that will need to wrap here"}}""", spacing = 8)
        val short = bounds("Short")
        val line = oneLine()
        val longer = bounds("A much longer text that will need to wrap here")
        assertTrue("Short is ${short.h} tall", short.h < line * 1.5f)
        assertEquals(short.right.value + 8f, longer.left.value, 1f)
        assertTrue("the long text ends at ${longer.right}", longer.right.value <= 301f)
        assertTrue("the long text is ${longer.h} tall", longer.h > line * 1.5f)
    }

    // Words stay whole: a title is never narrower than its longest word (Material's buttons have wider
    // padding than iOS's, so the row holds two here where iOS fits three).
    @Test
    fun buttonsTooWideForTheRowShareItAndWrapTheirTitles() {
        show("""{"type": "Button", "id": 3, "properties": {"title": "Select Row #3", "buttonStyle": "bordered"}},
            {"type": "Button", "id": 4, "properties": {"title": "Find Engineer (Role)", "buttonStyle": "bordered"}}""", spacing = 8)
        val line = oneLine()
        val titles = listOf("Select Row #3", "Find Engineer (Role)").map { bounds(it) }
        titles.forEach { assertTrue("a title at ${it.left}..${it.right}", it.left.value >= -1f && it.right.value <= 301f) }
        titles.zipWithNext().forEach { (a, b) -> assertTrue("titles overlap: ${a.right} > ${b.left}", a.right <= b.left) }
        assertTrue("the longer title is ${titles[1].h} tall", titles[1].h > line * 1.5f)
    }

    // The row reads the Text's intrinsic widths, and Compose throws when such a query reaches a lazy list
    // (or another subcomposed layout); an overlay or background never sizes its carrier, so it is not asked.
    @Test
    fun aTextWithAListOverlayWrapsWithoutAskingTheList() {
        show("""{"type": "Text", "id": 3, "properties": {"text": "$long"},
                "overlay": {"type": "List", "id": 5, "children": [{"type": "Text", "id": 6, "properties": {"text": "Row"}}]}},
            {"type": "Color", "id": 4, "properties": {"color": "#FF0000", "frame": {"height": 40}}}""")
        val text = bounds(long)
        assertTrue("text ends at ${text.right}, its share is 150", text.right.value <= 151f)
        assertTrue("text is ${text.h} tall, one line is ${oneLine()}", text.h > oneLine() * 1.5f)
    }

    @Test
    fun aLabelBesideATextFieldKeepsItsWidth() {
        show("""{"type": "Text", "id": 3, "properties": {"text": "Name"}},
            {"type": "TextField", "id": 4, "properties": {"prompt": "Enter"}}""")
        val name = bounds("Name")
        val line = oneLine()
        assertEquals(0f, name.left.value, 1f)
        assertTrue("Name is ${name.h} tall", name.h < line * 1.5f)
    }

    @Test
    fun textsThatFitKeepTheirNaturalWidths() {
        show("""{"type": "Text", "id": 3, "properties": {"text": "Alpha"}}, {"type": "Text", "id": 4, "properties": {"text": "Beta"}}""", spacing = 8)
        val alpha = bounds("Alpha")
        val beta = bounds("Beta")
        assertEquals(alpha.right.value + 8f, beta.left.value, 1f)
        // The row is centered in the 300-wide VStack: both texts are as wide as their words.
        assertTrue("the row is ${beta.right.value - alpha.left.value} wide", beta.right.value - alpha.left.value < 120f)
    }
}
