package com.abracode.actionui.Helpers.Chart

import com.abracode.actionui.Common.ActionUIJson
import kotlinx.serialization.json.JsonObject
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * What the chart does with each description (Views/Chart.kt): the place the user scrolled to is kept
 * while the scroll keys stay, and a description whose keys differ starts again at its own initial
 * position, as on Apple, Linux and Windows (ChartScrollLayoutTests in ActionUIRendererShared).
 */
class ChartScrollPlaceTest {
    private val rows = (0..100).map { listOf(it.toString(), (it % 10).toString()) }

    private fun points(initialX: Int): JsonObject = ActionUIJson.parseToJsonElement(
        """{"columns": [{"name": "x", "type": "number"}, {"name": "y", "type": "number"}],
            "chartScrollableAxes": "horizontal", "chartXVisibleDomain": {"length": 20}, "chartScrollPosition": {"initialX": $initialX},
            "content": [{"type": "ForEach", "content": [{"type": "PointMark", "x": {"label": "X", "value": "${'$'}x"},
                                                         "y": {"label": "Y", "value": "${'$'}y"}}]}]}""") as JsonObject

    private var keys: ChartScrollSpec? = null
    private var place: Pair<Double?, Double?> = null to null

    /** Lays out `description` over `rows` as the chart does: the place kept or dropped first. Returns the window's leading edge. */
    private fun show(description: JsonObject, rows: List<List<String>>): Double {
        val spec = ChartDescription.parse(description, null).second
        val (kept, described) = keptScroll(place, keys, spec.scroll)
        keys = described
        val geometry = ChartLayout.laidOut(spec, ChartMarkResolver.resolve(spec, rows), 400.0, 300.0,
                                           ChartParityMetrics.metrics, kept).second
        val leading = geometry.xScroll!!.leading
        place = leading to null
        return leading
    }

    @Test
    fun aReplacedDescriptionStartsAtItsInitialPositionAndNewRowsKeepThePlace() {
        assertEquals(30.0, show(points(30), rows), 1e-9)
        place = 45.0 to null  // the user scrolls
        assertEquals("the same description keeps the place", 45.0, show(points(30), rows), 1e-9)
        assertEquals("new rows keep the place", 45.0, show(points(30), rows.map { listOf(it[0], "1") }), 1e-9)
        assertEquals("a replaced description starts at its initial position", 60.0, show(points(60), rows), 1e-9)
        place = 70.0 to null
        assertEquals("and so does the first one again", 30.0, show(points(30), rows), 1e-9)
    }
}
