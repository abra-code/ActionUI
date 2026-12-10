package com.abracode.actionui.Helpers.Chart

import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIJson
import kotlinx.serialization.json.JsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Swift Charts (macOS 27, a scrolling date axis): "fit" holds an annotation's view in the whole
 * scrolled content, so the view of a mark out of the window stays beside its mark and goes with it;
 * only at the content's ends is a view moved in. As ChartScrollLayoutTests in ActionUIRendererShared.
 */
class ChartScrollAnnotationTest {
    private val rows = (0..100).map { listOf(it.toString(), (it % 10).toString()) }

    private val description = ActionUIJson.parseToJsonElement(
        """{"columns": [{"name": "x", "type": "number"}, {"name": "y", "type": "number"}],
            "chartScrollableAxes": "horizontal", "chartXVisibleDomain": {"length": 20}, "chartScrollPosition": {"initialX": 40},
            "content": [{"type": "ForEach", "content": [{"type": "PointMark", "x": {"label": "X", "value": "${'$'}x"},
                                                         "y": {"label": "Y", "value": "${'$'}y"}}]}]}""") as JsonObject

    @Test
    fun aFittedAnnotationGoesWithItsMarkOutOfTheWindow() {
        val spec = ChartDescription.parse(description, null).second
        val geometry = ChartLayout.laidOut(spec, ChartMarkResolver.resolve(spec, rows), 400.0, 300.0,
                                           ChartParityMetrics.metrics, null to null).second
        assertNotNull(geometry.xScroll)
        val (plot, chart) = geometry.annotationBounds
        assertEquals("the content's start", geometry.x.position(number = 0.0), plot.x, 1e-6)
        assertEquals("the content's end", geometry.x.position(number = 100.0), plot.x + plot.width, 1e-6)
        assertEquals("the chart's margins kept", geometry.plot.x - geometry.chart.x, plot.x - chart.x, 1e-6)
        assertEquals("y does not scroll", geometry.plot.y, plot.y, 1e-6)
        assertEquals(geometry.plot.height, plot.height, 1e-6)

        val annotation = ChartAnnotationSpec(position = ChartPosition.top,
                                             overflow = ChartOverflowResolution(ChartOverflowResolution.Strategy.fit,
                                                                                ChartOverflowResolution.Strategy.fit),
                                             content = ActionUIElement(id = 900, type = "Text"), readsRows = false)
        fun placed(value: Double): ChartRect {
            val x = geometry.x.position(number = value)
            return ChartAnnotationPlacement.place(annotation, ChartRect(x - 5, geometry.plot.y + 100, 10.0, 10.0),
                                                  size = ChartSize(60.0, 10.0), plot = plot, chart = chart)
        }
        assertEquals("out of the window: centered on its mark", geometry.x.position(number = 10.0) - 30, placed(10.0).x, 1e-6)
        assertEquals("beside the window's edge: cut off there", geometry.x.position(number = 41.0) - 30, placed(41.0).x, 1e-6)
        assertTrue("the first mark's view would reach past the content's start", chart.x > geometry.x.position(number = 0.0) - 30)
        assertEquals("at the content's start: moved in", chart.x, placed(0.0).x, 1e-6)
    }

    /** A chart of the points above with `extra` keys, laid out with its windows at `scroll`. */
    private fun geometry(extra: String, scroll: Pair<Double?, Double?> = null to null, rows: List<List<String>> = this.rows,
                         content: String = """{"type": "PointMark", "x": {"label": "X", "value": "${'$'}x"}, "y": {"label": "Y", "value": "${'$'}y"}}""",
                         columns: String = """[{"name": "x", "type": "number"}, {"name": "y", "type": "number"}]"""): ChartGeometry {
        val json = ActionUIJson.parseToJsonElement(
            """{"columns": $columns, $extra, "content": [{"type": "ForEach", "content": [$content]}]}""") as JsonObject
        val spec = ChartDescription.parse(json, null).second
        return ChartLayout.laidOut(spec, ChartMarkResolver.resolve(spec, rows), 400.0, 300.0, ChartParityMetrics.metrics, scroll).second
    }

    /**
     * Along a scrolling axis the bounds reach the content's ends, wherever the window is (not only
     * centered in the domain): on a reversed axis, on y where numbers run up, and on bands.
     */
    @Test
    fun theBoundsReachTheContentsEndsOnReversedVerticalAndBandAxes() {
        val reversedX = """"chartScrollableAxes": "horizontal", "chartXVisibleDomain": {"length": 20},
                           "chartXScale": {"domain": {"automatic": {"reversed": true}}}"""
        val vertical = """"chartScrollableAxes": "vertical", "chartYVisibleDomain": {"length": 20}"""
        val reversedY = """$vertical, "chartYScale": {"domain": {"automatic": {"reversed": true}}}"""
        val yRows = (0..100).map { listOf((it % 10).toString(), it.toString()) }
        for ((name, scroll) in listOf("start" to null, "near the start" to 10.0, "end" to 500.0)) {
            for ((label, axisIsX, g) in listOf(
                Triple("reversed x", true, geometry(reversedX, scroll to null)),
                Triple("vertical", false, geometry(vertical, null to scroll, yRows)),
                Triple("reversed y", false, geometry(reversedY, null to scroll, yRows)),
                Triple("bands", true, geometry(""""chartScrollableAxes": "horizontal", "chartXVisibleDomain": {"length": 3}""",
                                               (scroll?.let { it / 20 }) to null, (0 until 10).map { listOf(('A' + it).toString(), (it + 1).toString()) },
                                               """{"type": "BarMark", "x": {"label": "Name", "value": "${'$'}name"}, "y": {"label": "N", "value": "${'$'}n"}}""",
                                               """["name", {"name": "n", "type": "number"}]""")))) {
                val (plot, _) = g.annotationBounds
                val scale = if (axisIsX) g.x else g.y
                val (from, length) = if (axisIsX) plot.x to plot.width else plot.y to plot.height
                assertNotNull("$label at the $name scrolls", if (axisIsX) g.xScroll else g.yScroll)
                assertEquals("$label at the $name: the content's low end", swiftMin(scale.start, scale.end), from, 1e-6)
                assertEquals("$label at the $name: the content's high end", swiftMax(scale.start, scale.end), from + length, 1e-6)
            }
        }
    }
}
