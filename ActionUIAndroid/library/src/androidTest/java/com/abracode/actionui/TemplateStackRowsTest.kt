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
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * A stack's template rows are the stack's own children, as SwiftUI lays out a ForEach in a stack: each row
 * shares the stack's room as a child written out would, and so do the rows of a Group's template in a stack.
 * Measured on macOS (ActionUITests/Views/TemplateStackRowsTests.swift, the same descriptions).
 */
@RunWith(AndroidJUnit4::class)
class TemplateStackRowsTest {
    @get:Rule
    val rule = createComposeRule()

    /** The frames, [x, y, width, height] in dp, of the green and blue rows and the red marker. */
    private fun frames(
        json: String,
        windowUUID: String,
        rows: List<List<String>> = listOf(listOf("#00FF00"), listOf("#0000FF")),
    ): Map<String, List<Double>> {
        rule.setContent {
            Box(Modifier.size(300.dp, 300.dp).consumeWindowInsets(WindowInsets.safeDrawing).testTag("root")) {
                ActionUI.Render(json, windowUUID = windowUUID)
            }
        }
        rule.runOnIdle {
            ActionUIModel.setElementRows(windowUUID, viewID = 2, rows = rows)
        }
        rule.waitForIdle()
        val pixels = rule.onNodeWithTag("root").captureToImage().toPixelMap()
        val scale = pixels.width / 300.0
        val colors = mapOf("green" to Triple(0, 255, 0), "blue" to Triple(0, 0, 255), "red" to Triple(255, 0, 0))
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

    /** A 300 x 300 VStack (spacing 0): `container`, then a red 10 x 10 marker. */
    private fun page(container: String) =
        """{"type": "VStack", "id": 1, "properties": {"spacing": 0, "frame": {"width": 300, "height": 300}}, "children": [$container, {"type": "Color", "id": 9, "properties": {"color": "#FF0000", "frame": {"width": 10, "height": 10}}}]}"""

    private val wideRow = """{"type": "Color", "id": 3, "properties": {"color": "${'$'}1", "frame": {"height": 20}}}"""
    private val tallRow = """{"type": "Color", "id": 3, "properties": {"color": "${'$'}1", "frame": {"width": 20}}}"""

    @Test
    fun anHStacksTemplateRowsShareItsWidth() {
        val frames = frames(page("""{"type": "HStack", "id": 2, "template": $wideRow}"""), "template-stack-rows-hstack")
        assertEquals(listOf(0.0, 135.0, 146.0, 20.0), frames["green"])
        assertEquals(listOf(154.0, 135.0, 146.0, 20.0), frames["blue"])
        assertEquals(listOf(145.0, 155.0, 10.0, 10.0), frames["red"])
    }

    @Test
    fun aVStacksTemplateRowsShareItsHeight() {
        val frames = frames(page("""{"type": "VStack", "id": 2, "template": $tallRow}"""), "template-stack-rows-vstack")
        assertEquals(listOf(140.0, 0.0, 20.0, 145.0), frames["green"])
        assertEquals(listOf(140.0, 145.0, 20.0, 145.0), frames["blue"])
        assertEquals(listOf(145.0, 290.0, 10.0, 10.0), frames["red"])
    }

    @Test
    fun aGroupsTemplateRowsInAnHStackShareItsWidth() {
        val frames = frames(
            page("""{"type": "HStack", "id": 6, "children": [{"type": "Group", "id": 2, "template": $wideRow}]}"""),
            "template-stack-rows-group",
        )
        assertEquals(listOf(0.0, 135.0, 146.0, 20.0), frames["green"])
        assertEquals(listOf(154.0, 135.0, 146.0, 20.0), frames["blue"])
    }

    // A template whose root is a Group: the Group's children are the stack's own, side by side, as SwiftUI lays
    // out a Group in a ForEach in an HStack; one slot for the whole row put them on top of each other.
    @Test
    fun anHStacksTemplateGroupRowKeepsItsChildrenApart() {
        val groupRow = """{"type": "Group", "id": 3, "children": [""" +
            """{"type": "Color", "id": 4, "properties": {"color": "${'$'}1", "frame": {"width": 50, "height": 20}}}, """ +
            """{"type": "Color", "id": 5, "properties": {"color": "${'$'}2", "frame": {"width": 50, "height": 20}}}]}"""
        val frames = frames(
            page("""{"type": "HStack", "id": 2, "template": $groupRow}"""), "template-stack-rows-group-root",
            rows = listOf(listOf("#00FF00", "#0000FF")),
        )
        assertEquals(listOf(96.0, 135.0, 50.0, 20.0), frames["green"])
        assertEquals(listOf(154.0, 135.0, 50.0, 20.0), frames["blue"])
    }

    // In a lazy stack or grid a Group's template rows are items (cells) of their own, with the item spacing
    // between them; one item for the whole Group drew them on top of each other.
    private val itemRow = """{"type": "Color", "id": 3, "properties": {"color": "${'$'}1", "frame": {"width": 50, "height": 20}}}"""

    @Test
    fun aGroupsTemplateRowsInALazyVStackAreItems() {
        val frames = frames(
            page("""{"type": "LazyVStack", "id": 6, "properties": {"spacing": 10}, "children": [{"type": "Group", "id": 2, "template": $itemRow}]}"""),
            "template-stack-rows-lazyvstack",
        )
        assertEquals(listOf(125.0, 120.0, 50.0, 20.0), frames["green"])
        assertEquals(listOf(125.0, 150.0, 50.0, 20.0), frames["blue"])
    }

    @Test
    fun aGroupsTemplateRowsInALazyHStackAreItems() {
        val frames = frames(
            page("""{"type": "LazyHStack", "id": 6, "properties": {"spacing": 10}, "children": [{"type": "Group", "id": 2, "template": $itemRow}]}"""),
            "template-stack-rows-lazyhstack",
        )
        assertEquals(listOf(95.0, 135.0, 50.0, 20.0), frames["green"])
        assertEquals(listOf(155.0, 135.0, 50.0, 20.0), frames["blue"])
    }

    @Test
    fun aGroupsTemplateRowsInALazyVGridAreCells() {
        val frames = frames(
            page(
                """{"type": "LazyVGrid", "id": 6, "properties": {"columns": [{"minimum": 50, "maximum": 50}, {"minimum": 50, "maximum": 50}], "spacing": 10}, """ +
                    """"children": [{"type": "Group", "id": 2, "template": $itemRow}]}""",
            ),
            "template-stack-rows-lazyvgrid",
        )
        assertEquals(listOf(96.0, 135.0, 50.0, 20.0), frames["green"])
        assertEquals(listOf(154.0, 135.0, 50.0, 20.0), frames["blue"])
    }

    @Test
    fun aGroupsTemplateRowsInALazyHGridAreCells() {
        val frames = frames(
            page(
                """{"type": "LazyHGrid", "id": 6, "properties": {"rows": [{"minimum": 20, "maximum": 20}, {"minimum": 20, "maximum": 20}], "spacing": 10, "frame": {"height": 100}}, """ +
                    """"children": [{"type": "Group", "id": 2, "template": $itemRow}]}""",
            ),
            "template-stack-rows-lazyhgrid",
        )
        assertEquals(listOf(125.0, 121.0, 50.0, 20.0), frames["green"])
        assertEquals(listOf(125.0, 149.0, 50.0, 20.0), frames["blue"])
    }

    // A lazy stack's or grid's template row whose root is a Group of two: each child is an item (cell) of its
    // own, with the item spacing between them, as a Group in a ForEach row there; one item (cell) per row drew
    // them on top of each other.
    private val groupRow = """{"type": "Group", "id": 3, "children": [""" +
        """{"type": "Color", "id": 4, "properties": {"color": "${'$'}1", "frame": {"width": 50, "height": 20}}}, """ +
        """{"type": "Color", "id": 5, "properties": {"color": "${'$'}2", "frame": {"width": 50, "height": 20}}}]}"""
    private val groupRows = listOf(listOf("#00FF00", "#0000FF"))

    @Test
    fun aLazyVStacksTemplateGroupRowsChildrenAreItems() {
        val frames = frames(
            page("""{"type": "LazyVStack", "id": 2, "properties": {"spacing": 10}, "template": $groupRow}"""),
            "template-stack-rows-lazyvstack-group-root", rows = groupRows,
        )
        assertEquals(listOf(125.0, 120.0, 50.0, 20.0), frames["green"])
        assertEquals(listOf(125.0, 150.0, 50.0, 20.0), frames["blue"])
    }

    @Test
    fun aLazyHStacksTemplateGroupRowsChildrenAreItems() {
        val frames = frames(
            page("""{"type": "LazyHStack", "id": 2, "properties": {"spacing": 10}, "template": $groupRow}"""),
            "template-stack-rows-lazyhstack-group-root", rows = groupRows,
        )
        assertEquals(listOf(95.0, 135.0, 50.0, 20.0), frames["green"])
        assertEquals(listOf(155.0, 135.0, 50.0, 20.0), frames["blue"])
    }

    @Test
    fun aLazyVGridsTemplateGroupRowsChildrenAreCells() {
        val frames = frames(
            page(
                """{"type": "LazyVGrid", "id": 2, "properties": {"columns": [{"minimum": 50, "maximum": 50}, {"minimum": 50, "maximum": 50}], "spacing": 10}, """ +
                    """"template": $groupRow}""",
            ),
            "template-stack-rows-lazyvgrid-group-root", rows = groupRows,
        )
        assertEquals(listOf(96.0, 135.0, 50.0, 20.0), frames["green"])
        assertEquals(listOf(154.0, 135.0, 50.0, 20.0), frames["blue"])
    }

    // Two rows of two children in three columns: the cells flow on across rows (row 1's first child takes the
    // third cell of the first line), so the green box spans two lines and so does the blue.
    @Test
    fun aLazyVGridsTemplateGroupRowsFlowAcrossRows() {
        val frames = frames(
            page(
                """{"type": "LazyVGrid", "id": 2, "properties": {"columns": [{"minimum": 50, "maximum": 50}, {"minimum": 50, "maximum": 50}, {"minimum": 50, "maximum": 50}], "spacing": 10}, """ +
                    """"template": $groupRow}""",
            ),
            "template-stack-rows-lazyvgrid-group-root-flow",
            rows = listOf(listOf("#00FF00", "#00FF00"), listOf("#0000FF", "#0000FF")),
        )
        assertEquals(listOf(67.0, 120.0, 108.0, 20.0), frames["green"])
        assertEquals(listOf(67.0, 120.0, 166.0, 50.0), frames["blue"])
        assertEquals(listOf(145.0, 170.0, 10.0, 10.0), frames["red"])
    }

    @Test
    fun aLazyHGridsTemplateGroupRowsChildrenAreCells() {
        val frames = frames(
            page(
                """{"type": "LazyHGrid", "id": 2, "properties": {"rows": [{"minimum": 20, "maximum": 20}, {"minimum": 20, "maximum": 20}], "spacing": 10, "frame": {"height": 100}}, """ +
                    """"template": $groupRow}""",
            ),
            "template-stack-rows-lazyhgrid-group-root", rows = groupRows,
        )
        assertEquals(listOf(125.0, 121.0, 50.0, 20.0), frames["green"])
        assertEquals(listOf(125.0, 149.0, 50.0, 20.0), frames["blue"])
    }
}
