package com.abracode.actionui.Helpers.Chart

import com.abracode.actionui.Common.ActionUIJson
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test
import java.time.ZoneId

/**
 * Descriptions an app may be handed that the corpus does not hold: each must lay out without an
 * exception, where Swift returns nil or carries on.
 */
class ChartRobustnessTest {
    private lateinit var savedCalendar: ChartCalendar

    @Before
    fun setUp() {
        savedCalendar = ChartCalendar.current
        ChartCalendar.current = ChartCalendar(ZoneId.of("America/New_York"), firstWeekday = 1)
    }

    @After
    fun tearDown() {
        ChartCalendar.current = savedCalendar
    }

    private fun layOut(json: String) {
        val (cleaned, spec) = ChartDescription.parse(ActionUIJson.parseToJsonElement(json) as JsonObject, null)
        val rows = ChartDescription.rowStrings(cleaned["data"] as? JsonArray ?: JsonArray(emptyList()))
        val marks = ChartMarkResolver.resolve(spec, rows, ChartSelection())
        ChartLayout.laidOut(spec, marks, 300.0, 200.0, ChartParityMetrics.metrics, null to null)
    }

    @Test
    fun aYearStridePastJavaTimesRangeLaysOut() {
        // java.time throws past year 999,999,999; the stride limit lets this count through.
        layOut("""{"data": [["2026-01-01", 1], ["2027-01-01", 2]],
            "content": [{"type": "ForEach", "content": [{"type": "PointMark", "x": {"label": "d", "value": "${'$'}1", "type": "date"},
                "y": {"label": "v", "value": "${'$'}2", "type": "number"}}]}],
            "chartXAxis": [{"type": "AxisMarks", "values": {"stride": {"by": "year", "count": 2000000000}}}]}""")
        assertNull(ChartCalendar.current.dateByAdding(CalendarUnit.year, Int.MAX_VALUE, ChartDate(0.0)))
    }

    @Test
    fun aNaNZIndexLaysOut() {
        // kotlinx reads an unquoted NaN as a number; with it the drawing order's comparison was
        // inconsistent, and TimSort threw once there were enough marks to merge runs.
        val random = java.util.Random(7)
        val marks = (1..3000).joinToString(",") {
            val z = if (random.nextInt(4) == 0) "NaN" else random.nextInt(50).toString()
            """{"type": "RuleMark", "x": {"label": "x", "value": $it}, "zIndex": $z}"""
        }
        layOut("""{"content": [$marks]}""")
    }

    @Test
    fun anEmptyDomainIsIgnored() {
        // An empty list would be a string domain with no categories; as in Swift, it is ignored.
        val mark = """{"type": "BarMark", "x": {"label": "Day", "value": "Mon"}, "y": {"label": "High", "value": 1}}"""
        fun parse(extra: String) = ChartDescription.parse(ActionUIJson.parseToJsonElement("""{"content": [$mark], $extra}""") as JsonObject, null)
        assertEquals(ChartDomain.automatic(), parse(""""chartXScale": {"domain": []}""").second.x.domain)
        assertEquals(ChartDomain.automatic(), parse(""""chartForegroundStyleScale": {"domain": []}""").second.styles.foregroundDomain)
        assertEquals(ChartDomain.strings(listOf("Mon")), parse(""""chartXScale": {"domain": ["Mon"]}""").second.x.domain)
        layOut("""{"content": [$mark], "chartXScale": {"domain": []}}""")
    }

    @Test
    fun aTimeOfDayOutOfIntsRangeIsNoDate() {
        // Swift's Int("4294967305") is out of 0...23; a 32-bit Int wraps it to 9.
        assertNull(ChartDates8601.parseDate("4294967305:30"))
    }

    @Test
    fun aFractionLengthPastIntsRangeClamps() {
        val format = ChartAxisMarksParsing.resolveNumberFormat(mapOf("format" to JsonPrimitive("decimal"), "fractionLength" to JsonPrimitive(4294967298L)))
        assertEquals(NumberFormatSpec.decimal(Int.MAX_VALUE, Int.MAX_VALUE), format)
    }
}
