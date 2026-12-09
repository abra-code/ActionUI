package com.abracode.actionui.Helpers.Chart

import com.abracode.actionui.Common.ActionUIJson
import kotlinx.serialization.json.JsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant

/**
 * Swift Charts (iOS 27.2, the Tides chart): an AxisMarks's desiredCount on a scrolling date axis is the
 * count in the window. 5 over a 24-hour window of 3 days ticks every 6 hours, where the whole domain's
 * count would tick about once a day and leave one label in view. The same test is in
 * ChartScrollLayoutTests in ActionUIRendererShared.
 */
class ChartScrollDateTicksTest {
    private val start = 820_000_000.0  // seconds since 2001

    private val rows = (0..72).map { hour ->
        val instant = Instant.ofEpochSecond((978_307_200.0 + start + hour * 3600.0).toLong())
        listOf(instant.toString(), (hour % 10).toString())
    }

    private val description = ActionUIJson.parseToJsonElement(
        """{"columns": [{"name": "when", "type": "date"}, {"name": "h", "type": "number"}],
            "chartScrollableAxes": "horizontal", "chartXVisibleDomain": {"length": 86400},
            "chartXAxis": [{"type": "AxisMarks", "values": {"automatic": {"desiredCount": 5}}}],
            "content": [{"type": "ForEach", "content": [{"type": "LineMark", "x": {"label": "When", "value": "${'$'}when"},
                                                         "y": {"label": "H", "value": "${'$'}h"}}]}]}""") as JsonObject

    @Test
    fun aDesiredCountOnAScrollingDateAxisCountsTheWindow() {
        val spec = ChartDescription.parse(description, null).second
        val (primitives, geometry) = ChartLayout.laidOut(spec, ChartMarkResolver.resolve(spec, rows), 1600.0, 300.0,
                                                         ChartParityMetrics.metrics, null to null)
        assertEquals(86400.0, geometry.xScroll!!.visible, 1e-9)
        val dates = primitives.filterIsInstance<ChartPrimitive.text>().map { it.text }.filter { it.toIntOrNull() == null }
        assertTrue("$dates", dates.size >= 3)
        assertEquals(ChartDateStride(CalendarUnit.hour, 6),
                     ChartDates.axisStride(ChartDate(start), ChartDate(start + 86400.0), ideal = 5))
    }
}
