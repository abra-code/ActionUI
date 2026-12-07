package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIModel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * In a List or a Form each child of a Group is a row of its own, and so is each of a Group's template rows, as
 * on iOS: a List or Form holding Group { red; green } and blue has three rows, 52 points apart (recorded with the
 * layout parity test on the iOS simulator). Android's rows are Material rows (56 dp, owner's decision), so the
 * test checks three rows of one height, evenly spaced, rather than iOS's numbers.
 */
@RunWith(AndroidJUnit4::class)
class ListGroupRowsTest {
    @get:Rule
    val rule = createComposeRule()

    /** The frames, [x, y, width, height] in dp, of the red, green and blue Colors. */
    private fun frames(json: String, windowUUID: String, rows: List<List<String>>? = null): Map<String, List<Double>> {
        rule.setContent {
            Box(Modifier.size(300.dp, 300.dp).consumeWindowInsets(WindowInsets.safeDrawing).testTag("root")) {
                ActionUI.Render(json, windowUUID = windowUUID)
            }
        }
        if (rows != null) rule.runOnIdle { ActionUIModel.setElementRows(windowUUID, viewID = 3, rows = rows) }
        rule.waitForIdle()
        val pixels = rule.onNodeWithTag("root").captureToImage().toPixelMap()
        val scale = pixels.width / 300.0
        val colors = mapOf("red" to Triple(255, 0, 0), "green" to Triple(0, 255, 0), "blue" to Triple(0, 0, 255))
        val bounds = HashMap<String, IntArray>()
        for (y in 0 until pixels.height) {
            for (x in 0 until pixels.width) {
                val color = pixels[x, y]
                if (color.alpha < 0.9f) continue
                val rgb = Triple((color.red * 255).roundToInt(), (color.green * 255).roundToInt(), (color.blue * 255).roundToInt())
                val name = colors.entries.firstOrNull { (_, c) ->
                    abs(c.first - rgb.first) < 16 && abs(c.second - rgb.second) < 16 && abs(c.third - rgb.third) < 16
                }?.key ?: continue
                val box = bounds.getOrPut(name) { intArrayOf(x, y, x, y) }
                box[0] = minOf(box[0], x); box[1] = minOf(box[1], y)
                box[2] = maxOf(box[2], x); box[3] = maxOf(box[3], y)
            }
        }
        val half = { value: Double -> (value * 2).roundToInt() / 2.0 }
        return bounds.mapValues { (_, box) ->
            listOf(half(box[0] / scale), half(box[1] / scale), half((box[2] - box[0] + 1) / scale), half((box[3] - box[1] + 1) / scale))
        }
    }

    private fun color(id: Int, color: String) =
        """{"type": "Color", "id": $id, "properties": {"color": "$color", "frame": {"height": 20}}}"""

    /** A 300 x 300 VStack holding [container] with Group { red; green } (or [group]) and blue. */
    private fun page(container: String, group: String = """{"type": "Group", "id": 3, "children": [${color(4, "#FF0000")}, ${color(5, "#00FF00")}]}""") =
        """{"type": "VStack", "id": 1, "properties": {"spacing": 0, "frame": {"width": 300, "height": 300}}, "children": [""" +
            """{"type": "$container", "id": 2, "children": [$group, ${color(6, "#0000FF")}]}]}"""

    /** Red, green and blue are three rows: each 20 tall, one below the other, evenly spaced by more than 20. */
    private fun assertThreeRows(frames: Map<String, List<Double>>) {
        val red = frames["red"]!!
        val green = frames["green"]!!
        val blue = frames["blue"]!!
        listOf(red, green, blue).forEach { assertEquals(20.0, it[3], 0.5) }
        val step = green[1] - red[1]
        assertTrue("rows should be apart, not on top of each other: $frames", step > 20.0)
        assertEquals(step, blue[1] - green[1], 0.5)
    }

    @Test
    fun aGroupsChildrenAreRowsOfTheirOwnInAList() {
        assertThreeRows(frames(page("List"), "list-group-rows"))
    }

    @Test
    fun aGroupsChildrenAreRowsOfTheirOwnInAForm() {
        assertThreeRows(frames(page("Form"), "form-group-rows"))
    }

    @Test
    fun aGroupsTemplateRowsAreRowsOfTheirOwnInAList() {
        val template = """{"type": "Group", "id": 3, "template": {"type": "Color", "id": 7, "properties": {"color": "${'$'}1", "frame": {"height": 20}}}}"""
        assertThreeRows(frames(page("List", group = template), "list-group-template-rows", rows = listOf(listOf("#FF0000"), listOf("#00FF00"))))
    }
}
