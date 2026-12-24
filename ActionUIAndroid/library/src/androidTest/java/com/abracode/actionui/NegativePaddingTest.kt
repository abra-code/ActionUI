package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.PixelMap
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.Density
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import kotlin.math.abs

/**
 * A negative `padding` gives the content more room than its element takes, as in SwiftUI; it stopped the renderer
 * ("Padding must be non-negative"). The frames are SwiftUI's own, measured on iOS: x, y, width and height of what
 * shows of each color, in a root of 200 by 200.
 */
@RunWith(AndroidJUnit4::class)
class NegativePaddingTest {
    @get:Rule
    val rule = createComposeRule()

    private fun render(json: String): PixelMap {
        rule.setContent {
            CompositionLocalProvider(LocalDensity provides Density(1f)) {
                Box(Modifier.testTag("root")) { ActionUI.Render(json, windowUUID = "negative-padding-${System.nanoTime()}") }
            }
        }
        return rule.onNodeWithTag("root").captureToImage().toPixelMap()
    }

    private fun frames(json: String): Map<String, List<Int>> {
        val map = render(json)
        val found = mutableMapOf<String, List<Int>>()
        for ((name, r, g, b) in listOf(Primary("red", 1f, 0f, 0f), Primary("green", 0f, 1f, 0f), Primary("blue", 0f, 0f, 1f))) {
            // Near the color, not exactly it: right after another test the capture can blend an edge by a hair
            // (0.008), which moved a frame by a pixel.
            val shows = { x: Int, y: Int -> map[x, y].let { abs(it.red - r) < 0.1f && abs(it.green - g) < 0.1f && abs(it.blue - b) < 0.1f } }
            val columns = (0 until map.width).filter { x -> (0 until map.height).any { y -> shows(x, y) } }
            val rows = (0 until map.height).filter { y -> (0 until map.width).any { x -> shows(x, y) } }
            if (columns.isNotEmpty()) {
                found[name] = listOf(columns.first(), rows.first(), columns.last() - columns.first() + 1, rows.last() - rows.first() + 1)
            }
        }
        return found
    }

    private data class Primary(val name: String, val red: Float, val green: Float, val blue: Float)

    /** It takes 20 less each way, and its color reaches 10 past each edge. */
    @Test
    fun everyEdge() = assertEquals(
        mapOf("red" to listOf(70, 50, 60, 40), "green" to listOf(60, 80, 60, 40), "blue" to listOf(70, 110, 60, 40)),
        frames("""
            { "type": "VStack", "id": 1, "properties": {"spacing": 0, "alignment": "leading", "frame": {"width": 200, "height": 200}}, "children": [
              { "type": "Color", "id": 2, "properties": {"color": "#FF0000", "frame": {"width": 60, "height": 40}} },
              { "type": "VStack", "properties": {"spacing": 0, "padding": -10}, "children": [
                { "type": "Color", "id": 3, "properties": {"color": "#00FF00", "frame": {"width": 60, "height": 40}} } ] },
              { "type": "Color", "id": 4, "properties": {"color": "#0000FF", "frame": {"width": 60, "height": 40}} } ] }"""),
    )

    /** Up over the red color by 20, and 10 in. */
    @Test
    fun oneEdge() = assertEquals(
        mapOf("red" to listOf(70, 50, 60, 40), "green" to listOf(80, 70, 40, 40), "blue" to listOf(70, 110, 60, 40)),
        frames("""
            { "type": "VStack", "id": 1, "properties": {"spacing": 0, "alignment": "leading", "frame": {"width": 200, "height": 200}}, "children": [
              { "type": "Color", "id": 2, "properties": {"color": "#FF0000", "frame": {"width": 60, "height": 40}} },
              { "type": "VStack", "properties": {"spacing": 0, "padding": {"top": -20, "leading": 10}}, "children": [
                { "type": "Color", "id": 3, "properties": {"color": "#00FF00", "frame": {"width": 40, "height": 40}} } ] },
              { "type": "Color", "id": 4, "properties": {"color": "#0000FF", "frame": {"width": 60, "height": 40}} } ] }"""),
    )

    /** A color that fills a width of 100 is 140 wide. */
    @Test
    fun aViewThatFillsTakesTheAddedRoom() = assertEquals(
        mapOf("red" to listOf(50, 30, 60, 40), "green" to listOf(40, 70, 140, 60), "blue" to listOf(50, 130, 60, 40)),
        frames("""
            { "type": "VStack", "id": 1, "properties": {"spacing": 0, "alignment": "leading", "frame": {"width": 200, "height": 200}}, "children": [
              { "type": "Color", "id": 2, "properties": {"color": "#FF0000", "frame": {"width": 60, "height": 40}} },
              { "type": "HStack", "properties": {"spacing": 0, "frame": {"width": 100, "height": 60}}, "children": [
                { "type": "VStack", "properties": {"spacing": 0, "padding": {"leading": -10, "trailing": -30}}, "children": [
                  { "type": "Color", "id": 3, "properties": {"color": "#00FF00"} } ] } ] },
              { "type": "Color", "id": 4, "properties": {"color": "#0000FF", "frame": {"width": 60, "height": 40}} } ] }"""),
    )

    /** The padding is inside the frame: a color in a frame of 60 by 40 is 80 by 60. */
    @Test
    fun onTheElementWithTheFrame() = assertEquals(
        mapOf("red" to listOf(70, 40, 60, 30), "green" to listOf(60, 70, 80, 60), "blue" to listOf(70, 120, 60, 40)),
        frames("""
            { "type": "VStack", "id": 1, "properties": {"spacing": 0, "alignment": "leading", "frame": {"width": 200, "height": 200}}, "children": [
              { "type": "Color", "id": 2, "properties": {"color": "#FF0000", "frame": {"width": 60, "height": 40}} },
              { "type": "Color", "id": 3, "properties": {"color": "#00FF00", "frame": {"width": 60, "height": 40}, "padding": -10} },
              { "type": "Color", "id": 4, "properties": {"color": "#0000FF", "frame": {"width": 60, "height": 40}} } ] }"""),
    )

    /** The ScrollView cuts the first and the last color at its own edges. */
    @Test
    fun aLazyVStackThatScrolls() = assertEquals(
        mapOf("red" to listOf(80, 50, 40, 30), "green" to listOf(80, 80, 40, 40), "blue" to listOf(80, 120, 40, 30)),
        frames("""
            { "type": "VStack", "id": 1, "properties": {"spacing": 0, "alignment": "leading", "frame": {"width": 200, "height": 200}}, "children": [
              { "type": "ScrollView", "properties": {"axis": "vertical", "frame": {"width": 100, "height": 100}}, "content":
                { "type": "LazyVStack", "properties": {"spacing": 0, "padding": {"top": -10, "bottom": -10}}, "children": [
                  { "type": "Color", "id": 2, "properties": {"color": "#FF0000", "frame": {"width": 40, "height": 40}} },
                  { "type": "Color", "id": 3, "properties": {"color": "#00FF00", "frame": {"width": 40, "height": 40}} },
                  { "type": "Color", "id": 4, "properties": {"color": "#0000FF", "frame": {"width": 40, "height": 40}} } ] } } ] }"""),
    )

    @Test
    fun aLazyHStackWithEdgesOfBothSigns() = assertEquals(
        mapOf("red" to listOf(50, 75, 30, 40), "green" to listOf(80, 75, 40, 40)),
        frames("""
            { "type": "VStack", "id": 1, "properties": {"spacing": 0, "alignment": "leading", "frame": {"width": 200, "height": 200}}, "children": [
              { "type": "ScrollView", "properties": {"axis": "horizontal", "frame": {"width": 100, "height": 100}}, "content":
                { "type": "LazyHStack", "properties": {"spacing": 0, "padding": {"leading": -10, "trailing": 20, "top": -10}}, "children": [
                  { "type": "Color", "id": 2, "properties": {"color": "#FF0000", "frame": {"width": 40, "height": 40}} },
                  { "type": "Color", "id": 3, "properties": {"color": "#00FF00", "frame": {"width": 40, "height": 40}} } ] } } ] }"""),
    )

    /** Offered no width, the color is still given the 20 of the padding (measured on macOS, in SwiftUI's ImageRenderer). */
    @Test
    fun aFrameOfNoWidth() = assertEquals(
        mapOf("green" to listOf(90, 70, 20, 60)),
        frames("""
            { "type": "VStack", "id": 1, "properties": {"spacing": 0, "frame": {"width": 200, "height": 200}}, "children": [
              { "type": "Color", "id": 3, "properties": {"color": "#00FF00", "frame": {"width": 0, "height": 40}, "padding": -10} } ] }"""),
    )

    /**
     * A stack whose capped child is smaller than the padding takes no room, and its child still shows (measured on
     * macOS, in SwiftUI's ImageRenderer).
     */
    @Test
    fun aStackSmallerThanItsPadding() = assertEquals(
        mapOf("green" to listOf(80, 80, 10, 10)),
        frames("""
            { "type": "VStack", "id": 1, "properties": {"spacing": 0, "frame": {"width": 200, "height": 200}}, "children": [
              { "type": "HStack", "properties": {"padding": -20}, "children": [
                { "type": "Color", "id": 3, "properties": {"color": "#00FF00", "frame": {"maxWidth": 10, "maxHeight": 10}} } ] } ] }"""),
    )

    @Test
    fun aTextAndAHugeNegativePaddingRender() {
        val far = """{ "type": "HStack", "properties": { "padding": -1000000 }, "children": [
            { "type": "Text", "properties": { "text": "a", "padding": -4 } },
            { "type": "LazyVStack", "properties": { "padding": -1000000 }, "children": [{ "type": "Text", "properties": { "text": "b" } }] }] }"""
        render("""{ "type": "VStack", "id": 1, "properties": { "frame": { "width": 200, "height": 200 } }, "children": [$far] }""")
    }
}
