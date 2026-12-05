package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A length too large for Compose's Constraints (a Spacer's minLength of a million, a frame of 1e300)
 * lays out, as SwiftUI does, instead of stopping the renderer with "Can't represent a width of ...".
 * The element is as long as Constraints can hold, far past any screen.
 */
@RunWith(AndroidJUnit4::class)
class HugeLengthsTest {
    @get:Rule
    val rule = createComposeRule()

    private fun rendersBeside(child: String, stack: String = "HStack", stackProperties: String = "{}", density: Float? = null) {
        rule.setContent {
            // The emulator runs at 1 px per dp; a phone at 4 makes the same dp four times the pixels.
            val shown = density?.let { Density(it) } ?: LocalDensity.current
            CompositionLocalProvider(LocalDensity provides shown) { Box(Modifier.size(300.dp, 300.dp)) {
                ActionUI.Render("""{"type": "VStack", "id": 1, "children": [
                    {"type": "Text", "id": 2, "properties": {"text": "Beside"}},
                    {"type": "$stack", "id": 3, "properties": $stackProperties, "children": [$child]}]}""", windowUUID = "huge-lengths")
            } }
        }
        rule.waitForIdle()
        rule.onNodeWithText("Beside").assertExists()
    }

    // At the densest phones (4 px per dp) a clamped length must still fit Constraints on both axes.
    @Test fun aHugeFrameAtFourPixelsPerPoint() = rendersBeside(
        """{"type": "Color", "id": 4, "properties": {"color": "red", "frame": {"width": 1e300, "height": 1e300}}}""", density = 4f)
    @Test fun aHugeFiniteFrameAtFourPixelsPerPoint() = rendersBeside(
        """{"type": "Color", "id": 4, "properties": {"color": "red", "frame": {"width": 1e6, "height": 1e6}}}""", density = 4f)

    // A lazy grid as large as its tracks on both axes, at 4 px per dp.
    @Test fun aLazyGridOfHugeTracksAtFourPixelsPerPoint() = rendersBeside(
        """{"type": "LazyVGrid", "id": 4, "properties": {"columns": [{"minimum": 300000}, {"minimum": 300000}]}, "children": [
            {"type": "Color", "id": 5, "properties": {"color": "red", "frame": {"height": 1e6}}}]}""", density = 4f)

    // SwiftUI warns of a negative frame dimension and lays it out as 0 (frame-negative-size).
    @Test fun aNegativeFixedFrame() = rendersBeside("""{"type": "Color", "id": 4, "properties": {"color": "red", "frame": {"width": -10, "height": -10}}}""")
    @Test fun aNegativeFixedWidth() = rendersBeside("""{"type": "Color", "id": 4, "properties": {"color": "red", "frame": {"width": -10}}}""")
    @Test fun aNegativeMinimumFrame() = rendersBeside(
        """{"type": "Color", "id": 4, "properties": {"color": "red", "frame": {"minWidth": -10, "maxWidth": 60, "minHeight": -10, "maxHeight": 30}}}""")
    @Test fun aMinimumAboveTheMaximum() = rendersBeside(
        """{"type": "Color", "id": 4, "properties": {"color": "red", "frame": {"minWidth": 100, "maxWidth": 50}}}""")
    @Test fun aNegativeFrameInANestedStack() = rendersBeside("""{"type": "HStack", "id": 4, "children": [
        {"type": "Color", "id": 5, "properties": {"color": "red", "frame": {"width": -10, "minHeight": -5, "maxHeight": 10}}}]}""")
    // A Grid sizes a column from the frame width of a cell that fills only its row (Views/Grid.kt, frameLength).
    @Test fun aNegativeFrameInAGridCell() = rendersBeside("""{"type": "Grid", "id": 4, "rows": [[
        {"type": "Color", "id": 5, "properties": {"color": "red", "frame": {"width": -10}}},
        {"type": "Color", "id": 6, "properties": {"color": "blue", "frame": {"height": 20}}}]]}""")

    // Each child is capped, but their sum is not: 30 of 8,000 dp is past what Constraints can hold.
    private fun hugeChildren(stack: String, frame: String) = """{"type": "$stack", "id": 4, "children": [""" +
        (5 until 35).joinToString(", ") { """{"type": "Color", "id": $it, "properties": {"color": "red", "frame": $frame}}""" } + "]}"
    @Test fun aNestedHStackOfManyHugeChildren() = rendersBeside(hugeChildren("HStack", """{"width": 1e6, "height": 10}"""))
    @Test fun aNestedVStackOfManyHugeChildren() = rendersBeside(hugeChildren("VStack", """{"width": 10, "height": 1e6}"""), "VStack")
    @Test fun aNestedHStackOfManyHugeMinimums() = rendersBeside(hugeChildren("HStack", """{"minWidth": 1e6, "maxWidth": "infinity", "height": 10}"""))
    @Test fun manyHugeChildrenAtFourPixelsPerPoint() = rendersBeside(hugeChildren("HStack", """{"width": 1e6, "height": 1e6}"""), density = 4f)
    @Test fun aStackOfManyHugeChildren() = rendersBeside(hugeChildren("HStack", """{"width": 1e6, "height": 10}""").removePrefix("""{"type": "HStack", "id": 4, "children": [""").removeSuffix("]}"))
    // A word Compose cannot break is as wide as it is (its minimum intrinsic width).
    @Test fun aVeryLongWord() = rendersBeside("""{"type": "Text", "id": 4, "properties": {"text": "${"W".repeat(100_000)}"}}""")
    @Test fun aVeryLongWordInANestedStack() = rendersBeside(
        """{"type": "HStack", "id": 4, "children": [{"type": "Text", "id": 5, "properties": {"text": "${"W".repeat(100_000)}"}}]}""")
    @Test fun aVeryLongWordAtFourPixelsPerPoint() = rendersBeside("""{"type": "Text", "id": 4, "properties": {"text": "${"W".repeat(100_000)}"}}""", density = 4f)
    @Test fun aVeryLongWordInAHorizontalScrollView() = rendersBeside("""{"type": "ScrollView", "id": 4, "properties": {"axis": "horizontal"}, "content":
        {"type": "HStack", "id": 5, "children": [{"type": "Text", "id": 6, "properties": {"text": "${"W".repeat(100_000)}"}}]}}""")
    @Test fun aHugeFontSize() = rendersBeside("""{"type": "Text", "id": 4, "properties": {"text": "Word", "font": {"size": 1e6}}}""")

    private val longWord = "W".repeat(100_000)
    private fun inAVerticalScrollView(child: String) = """{"type": "ScrollView", "id": 40, "content": {"type": "VStack", "id": 41, "children": [$child]}}"""
    // A fixed frame keeps a Button's title or a Text's line at least its minimum (ModifierResolver.kt, keepMinimumSize).
    @Test fun aVeryLongTitleInAFixedFrame() = rendersBeside("""{"type": "Button", "id": 4, "properties": {"title": "$longWord", "actionID": "a", "frame": {"width": 100}}}""")
    @Test fun aHugeFontInAFixedHeight() = rendersBeside("""{"type": "Text", "id": 4, "properties": {"text": "Word", "font": {"size": 1e6}, "frame": {"height": 20}}}""")
    // Offered no width limit, a ControlGroup's segments are as wide as the widest title.
    @Test fun aVeryLongTitleInAControlGroupInAHorizontalScrollView() = rendersBeside("""{"type": "ScrollView", "id": 4, "properties": {"axis": "horizontal"}, "content":
        {"type": "ControlGroup", "id": 5, "children": [{"type": "Button", "id": 6, "properties": {"title": "$longWord", "actionID": "a"}}, {"type": "Button", "id": 7, "properties": {"title": "B", "actionID": "a"}}]}}""")
    // A stack offered no limit gives a nested one 100,000 px: its text's share is still capped.
    @Test fun aVeryLongWordInANestedStackInAHorizontalScrollView() = rendersBeside("""{"type": "ScrollView", "id": 4, "properties": {"axis": "horizontal"}, "content":
        {"type": "HStack", "id": 5, "children": [{"type": "HStack", "id": 6, "children": [{"type": "Text", "id": 7, "properties": {"text": "$longWord"}}]}]}}""")
    // An HStack in a vertical scroll view is offered 100,000 px across: beside 8,000 dp at a phone's density, more than Constraints can hold.
    @Test fun aVeryLongWordInAVerticalScrollViewAtAPhonesDensity() = rendersBeside(inAVerticalScrollView("""{"type": "HStack", "id": 4, "children": [
        {"type": "Text", "id": 5, "properties": {"text": "$longWord"}}, {"type": "Text", "id": 6, "properties": {"text": "x"}}]}"""), density = 2.625f)
    @Test fun aHugeFrameInAVerticalScrollViewAtFourPixelsPerPoint() = rendersBeside(inAVerticalScrollView("""{"type": "HStack", "id": 4, "children": [
        {"type": "Color", "id": 5, "properties": {"color": "red", "frame": {"width": 1e6, "height": 10}}}]}"""), density = 4f)
    // A text's intrinsic width in a huge font is past the largest size a layout can report (StackLayout.kt, StackSlot).
    @Test fun aFontSizeOf1e300() = rendersBeside("""{"type": "Text", "id": 4, "properties": {"text": "Word", "font": {"size": 1e300}}}""")
    // A text in a large font in a row offered 100,000 px across and less height than its line: the line it is
    // offered must fit Constraints beside that width (Text.kt, atLeastOneLine).
    @Test fun aLargeFontInAHorizontalScrollViewAtFourPixelsPerPoint() = rendersBeside("""{"type": "ScrollView", "id": 4, "properties": {"axis": "horizontal"}, "content":
        {"type": "HStack", "id": 5, "children": [{"type": "Text", "id": 6, "properties": {"text": "Word", "font": {"size": 3000}}}]}}""", density = 4f)
    @Test fun aHugeFontSentenceAtFourPixelsPerPoint() = rendersBeside("""{"type": "Text", "id": 4, "properties": {"text": "Hello wide World", "font": {"size": 1e6}}}""", density = 4f)

    // A Text in a Grid row sizes its column from its intrinsic widths (Views/Grid.kt, sharesWidth): capped so the
    // column fits Constraints.
    private fun inAGridRow(text: String) = """{"type": "Grid", "id": 4, "rows": [[$text,
        {"type": "Color", "id": 6, "properties": {"color": "red", "frame": {"height": 20}}}]]}"""
    @Test fun aVeryLongWordInAGridRow() = rendersBeside(inAGridRow("""{"type": "Text", "id": 5, "properties": {"text": "$longWord"}}"""), "VStack")
    @Test fun aHugeFontSentenceInAGridRowAtFourPixelsPerPoint() = rendersBeside(
        inAGridRow("""{"type": "Text", "id": 5, "properties": {"text": "Hello wide World", "font": {"size": 1e6}}}"""), "VStack", density = 4f)

    @Test fun aSpacerWithAHugeMinLength() = rendersBeside("""{"type": "Spacer", "id": 4, "properties": {"minLength": 1000000}}""")
    @Test fun aSpacerWithAHugeMinLengthInAVStack() = rendersBeside("""{"type": "Spacer", "id": 4, "properties": {"minLength": 1e300}}""", "VStack")
    @Test fun aHugeFixedFrame() = rendersBeside("""{"type": "Color", "id": 4, "properties": {"color": "red", "frame": {"width": 1e300, "height": 1e300}}}""")
    @Test fun aHugeMinimumFrame() = rendersBeside("""{"type": "Color", "id": 4, "properties": {"color": "red", "frame": {"minWidth": 1e300, "minHeight": 1e6, "maxWidth": "infinity"}}}""")
    @Test fun aHugeMaximumFrame() = rendersBeside("""{"type": "Color", "id": 4, "properties": {"color": "red", "frame": {"maxWidth": 1e300, "maxHeight": 1e300}}}""")
    @Test fun aHugeIdealFrame() = rendersBeside("""{"type": "Text", "id": 4, "properties": {"text": "x", "frame": {"idealWidth": 1e300, "minHeight": 0, "maxHeight": 1e300}}}""")
    @Test fun aHugePadding() = rendersBeside("""{"type": "Text", "id": 4, "properties": {"text": "x", "padding": 1e6}}""")
    @Test fun aHugeSpacing() = rendersBeside("""{"type": "Text", "id": 4, "properties": {"text": "x"}}, {"type": "Text", "id": 5, "properties": {"text": "y"}}""",
        stackProperties = """{"spacing": 1e6}""")
    @Test fun aHugeFiniteFixedFrame() = rendersBeside("""{"type": "Color", "id": 4, "properties": {"color": "red", "frame": {"width": 1e6, "height": 1e6}}}""")
    @Test fun anImageWithAHugeFrame() = rendersBeside("""{"type": "Image", "id": 4, "properties": {"systemName": "star.fill", "frame": {"width": 1e6, "height": 1e6}}}""")
    @Test fun aHugeFrameInAScrollView() = rendersBeside("""{"type": "ScrollView", "id": 4, "properties": {"frame": {"width": 200, "height": 200}},
        "content": {"type": "Color", "id": 5, "properties": {"color": "red", "frame": {"width": 1e6, "height": 1e6}}}}""")
    @Test fun aHugeClipShapeCornerRadius() = rendersBeside("""{"type": "Color", "id": 4, "properties": {"color": "red", "frame": {"width": 50, "height": 50},
        "clipShape": {"type": "roundedRectangle", "cornerRadius": 1e300}}}""")
    @Test fun aNestedStackOfHugeCappedChildren() = rendersBeside("""{"type": "HStack", "id": 4, "children": [
        {"type": "Color", "id": 5, "properties": {"color": "red", "frame": {"minWidth": 1e6, "maxWidth": 1e6}}},
        {"type": "Color", "id": 6, "properties": {"color": "blue", "frame": {"width": 1e6}}}]}""")
    @Test fun aCanvasTextWithAHugeFrame() = rendersBeside("""{"type": "Canvas", "id": 4, "properties": {"coordinateMode": "points", "frame": {"width": 100, "height": 100},
        "operations": [{"type": "text", "text": "Hi", "frame": [0, 0, 1e6, 1e6]}]}}""")

    @Test fun aRootWithAToolbarAndAHugeHeight() {
        rule.setContent {
            Box(Modifier.size(300.dp, 300.dp)) {
                ActionUI.Render("""{"type": "VStack", "id": 1, "properties": {"navigationTitle": "Title", "frame": {"height": 1e6}}, "children": [
                    {"type": "Text", "id": 2, "properties": {"text": "Beside"}}]}""", windowUUID = "huge-lengths")
            }
        }
        rule.waitForIdle()
        rule.onNodeWithText("Beside").assertExists()
    }
}
