package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performMouseInput
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIJson
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Helpers.Chart.ChartColumnType
import com.abracode.actionui.Helpers.Chart.ChartScalar
import com.abracode.actionui.Helpers.Chart.ChartSelectionCodec
import com.abracode.actionui.Helpers.Chart.ChartSelectionMode
import com.abracode.actionui.Helpers.Chart.ChartSelectionPart
import com.abracode.actionui.Helpers.Chart.ChartSelectionSpec
import kotlinx.serialization.json.JsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A replaced description whose scroll keys differ starts at its own initial position, as on Apple,
 * Linux and Windows (Helpers/Chart/ChartLayoutScroll.kt, keptScroll); new rows keep the place the
 * user scrolled to. The window's place is read as the x the mouse selects at the plot's leading edge.
 */
@OptIn(ExperimentalTestApi::class)
@RunWith(AndroidJUnit4::class)
class ChartScrollReplaceTest {
    @get:Rule
    val rule = createComposeRule()

    private val window = "chart-scroll-replace-${System.nanoTime()}"

    /** Points at x 0...100 from the rows API, 20 in view from `initialX`, selecting x by value. */
    private fun description(initialX: Int): JsonObject = ActionUIJson.parseToJsonElement(
        """{"columns": [{"name": "x", "type": "number"}, {"name": "y", "type": "number"}],
            "chartXSelection": "value", "chartScrollableAxes": "horizontal", "chartXVisibleDomain": {"length": 20},
            "chartScrollPosition": {"initialX": $initialX},
            "content": [{"type": "ForEach", "content": [{"type": "PointMark", "x": {"label": "X", "value": "${'$'}x"},
                                                         "y": {"label": "Y", "value": "${'$'}y"}}]}]}""") as JsonObject

    private fun rows(y: (Int) -> String) = (0..100).map { listOf(it.toString(), y(it)) }

    /** The x the mouse selects a few points in from the plot's leading edge. */
    private fun leadingX(): Double {
        // From elsewhere first: a move to where the pointer already is selects nothing new.
        rule.onNodeWithTag("root").performMouseInput {
            moveTo(Offset(20.dp.toPx(), 100.dp.toPx()))
            moveTo(Offset(3.dp.toPx(), 100.dp.toPx()))
        }
        rule.waitForIdle()
        val value = ActionUIModel.getElementValueAsString(window, viewID = 1)
        val selection = ChartSelectionCodec.decode(value, ChartSelectionSpec(x = ChartSelectionMode.value, xType = ChartColumnType.number))
        val part = selection.x as? ChartSelectionPart.value
        val scalar = part?.scalar as? ChartScalar.number ?: throw AssertionError("no selection: $value")
        return scalar.value
    }

    @Test
    fun aReplacedDescriptionStartsAtItsInitialPositionAndNewRowsKeepThePlace() {
        val json = """{"type": "Chart", "id": 1, "properties": {"frame": {"width": 300, "height": 200},
            "chart": ${description(30)}}}"""
        rule.setContent {
            Box(Modifier.size(300.dp, 200.dp).consumeWindowInsets(WindowInsets.safeDrawing).testTag("root")) {
                ActionUI.Render(json, windowUUID = window)
            }
        }
        rule.runOnIdle { ActionUIModel.setElementRows(window, viewID = 1, rows = rows { (it % 10).toString() }) }
        rule.waitForIdle()
        assertEquals(30.0, leadingX(), 2.0)
        // The user scrolls with the mouse wheel.
        rule.onNodeWithTag("root").performMouseInput { scroll(3f) }
        rule.waitForIdle()
        val scrolled = leadingX()
        assertTrue("scrolled to $scrolled", scrolled > 35.0)
        rule.runOnIdle { ActionUIModel.setElementRows(window, viewID = 1, rows = rows { "1" }) }
        rule.waitForIdle()
        assertEquals("new rows keep the place", scrolled, leadingX(), 2.0)
        rule.runOnIdle { ActionUIModel.setElementProperty(window, viewID = 1, propertyName = "chart", value = description(60)) }
        rule.waitForIdle()
        assertEquals("the replaced description starts at its initial position", 60.0, leadingX(), 2.0)
    }
}
