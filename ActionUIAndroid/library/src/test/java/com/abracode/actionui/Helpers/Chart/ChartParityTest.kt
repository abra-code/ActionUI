package com.abracode.actionui.Helpers.Chart

import com.abracode.actionui.Common.ActionUIJson
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.LoggerLevel
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import java.io.File
import java.time.ZoneOffset
import java.util.GregorianCalendar
import java.util.TimeZone

/**
 * The text metrics of the corpus (ChartParity/README.md): fixed sizes and fixed number and date text,
 * so no font or locale enters the numbers. The port of ChartParityMetrics in
 * ActionUIRendererShared/Tests/Chart/ChartParityTests.swift.
 */
internal object ChartParityMetrics {
    const val CHARACTER_WIDTH = 6.0
    const val LINE_HEIGHT = 13.0

    /** `value` with `decimals` decimals, rounded half away from zero in double arithmetic, no grouping. */
    fun fixed(value: Double, decimals: Int): String {
        val places = maxOf(0, minOf(decimals, 6))
        if (!value.isFinite() || Math.abs(value) >= 1e15) return "big"
        var scale = 1.0
        repeat(places) { scale *= 10 }
        val units = swiftRounded(Math.abs(value) * scale)
        if (units >= 1e18) return "big"
        var digits = units.toLong().toString()
        if (places > 0) {
            if (digits.length <= places) digits = "0".repeat(places - digits.length + 1) + digits
            digits = digits.substring(0, digits.length - places) + "." + digits.substring(digits.length - places)
        }
        return (if (value < 0 && units != 0.0) "-" else "") + digits
    }

    fun formatted(value: Double, format: NumberFormatSpec): String = when (format) {
        is NumberFormatSpec.integer -> fixed(value, 0)
        is NumberFormatSpec.decimal -> fixed(value, format.maxFraction ?: format.minFraction ?: 2)
        is NumberFormatSpec.percent -> fixed(value * 100, format.maxFraction ?: format.minFraction ?: 0) + "%"
        is NumberFormatSpec.currency -> format.code + " " + fixed(value, format.maxFraction ?: format.minFraction ?: 2)
    }

    /** "yyyy-MM-dd HH:mm:ss|skeleton" in GMT on the Julian-Gregorian calendar, the fraction of a second dropped. */
    fun date(date: ChartDate, skeleton: String): String {
        val calendar = GregorianCalendar(TimeZone.getTimeZone("GMT"))
        calendar.timeInMillis = Math.floor(date.epochSeconds).toLong() * 1000
        fun padded(number: Int, width: Int) = number.toString().padStart(width, '0')
        return "${padded(calendar.get(GregorianCalendar.YEAR), 4)}-${padded(calendar.get(GregorianCalendar.MONTH) + 1, 2)}-" +
            "${padded(calendar.get(GregorianCalendar.DAY_OF_MONTH), 2)} ${padded(calendar.get(GregorianCalendar.HOUR_OF_DAY), 2)}:" +
            "${padded(calendar.get(GregorianCalendar.MINUTE), 2)}:${padded(calendar.get(GregorianCalendar.SECOND), 2)}|$skeleton"
    }

    val metrics: ChartTextMetrics
        get() = ChartTextMetrics(
            size = { text -> ChartSize(text.codePointCount(0, text.length) * CHARACTER_WIDTH, LINE_HEIGHT) },
            number = { value, decimals -> fixed(value, decimals) },
            formatted = { value, format -> formatted(value, format) },
            date = { value, skeleton -> date(value, skeleton) },
        )
}

private class ChartParityLog : ActionUILogger {
    val messages = mutableListOf<String>()

    @Synchronized
    override fun log(message: String, level: LoggerLevel) {
        messages.add(message)
    }
}

/**
 * Lays out every fixture in ChartParity/fixtures with the Kotlin port and compares the result with
 * what the Swift layout recorded in ChartParity/expected: the cleaned description, the warnings, the
 * geometry and the primitives, numbers within 0.001.
 */
class ChartParityTest {
    private lateinit var savedCalendar: ChartCalendar

    @Before
    fun setUp() {
        savedCalendar = ChartCalendar.current
        ChartCalendar.current = ChartCalendar(ZoneOffset.UTC, firstWeekday = 1)
    }

    @After
    fun tearDown() {
        ChartCalendar.current = savedCalendar
    }

    private val root: File by lazy {
        var directory: File? = File("").absoluteFile
        while (directory != null && !File(directory, "ChartParity/fixtures").isDirectory) directory = directory.parentFile
        directory?.let { File(it, "ChartParity") } ?: error("no ChartParity folder above ${File("").absolutePath}")
    }

    /** The fixture laid out, as the object an expected file holds. */
    private fun laidOut(fixture: JsonObject): JsonObject {
        val log = ChartParityLog()
        val description = fixture["chart"] as? JsonObject ?: JsonObject(emptyMap())
        val (cleaned, spec) = ChartDescription.parse(description, log)
        val result = LinkedHashMap<String, JsonElement>()
        result["cleaned"] = cleaned
        result["warnings"] = JsonArray(log.messages.sorted().map(::JsonPrimitive))
        val (geometry, primitives) = ChartParityEncoding.layout(fixture, cleaned, spec, ChartParityMetrics.metrics)
        result["geometry"] = geometry
        result["primitives"] = primitives
        return JsonObject(result)
    }

    @Test
    fun everyFixtureLaysOutAsRecorded() {
        val names = File(root, "fixtures").list { _, name -> name.endsWith(".json") }?.sorted() ?: emptyList()
        assertTrue("no fixtures in $root", names.isNotEmpty())
        val failures = mutableListOf<String>()
        for (name in names) {
            val fixture = ActionUIJson.parseToJsonElement(File(root, "fixtures/$name").readText()) as? JsonObject
            if (fixture == null) {
                failures.add("$name: a fixture is a JSON object")
                continue
            }
            val expectedFile = File(root, "expected/$name")
            if (!expectedFile.isFile) {
                failures.add("$name: no expected file; record it from the Swift side")
                continue
            }
            val expected = ActionUIJson.parseToJsonElement(expectedFile.readText()) as JsonObject
            val actual = try {
                laidOut(fixture)
            } catch (e: Throwable) {
                failures.add("$name: ${e::class.simpleName}: ${e.message}")
                continue
            }
            val differences = differences(expected, actual, "")
            if (differences.isNotEmpty()) failures.add("$name: " + differences.take(5).joinToString("; "))
        }
        if (failures.isNotEmpty()) fail("${failures.size} of ${names.size} fixtures differ:\n" + failures.joinToString("\n"))
    }

    @Test
    fun theFixedMetricsRoundAndPadAsTheReadmeSays() {
        assertEquals("3", ChartParityMetrics.fixed(2.5, 0))
        assertEquals("-3", ChartParityMetrics.fixed(-2.5, 0))
        assertEquals("0.05", ChartParityMetrics.fixed(0.05, 2))
        assertEquals("0.00", ChartParityMetrics.fixed(-0.0001, 2))
        assertEquals("1250.0", ChartParityMetrics.fixed(1250.0, 1))
        assertEquals("25%", ChartParityMetrics.formatted(0.25, NumberFormatSpec.percent(null, null)))
        assertEquals("1.00", ChartParityMetrics.fixed(1.005, 2))
        assertEquals("big", ChartParityMetrics.fixed(2e13, 6))
        assertEquals("1970-01-01 00:00:00|MMMd", ChartParityMetrics.date(ChartDate.fromEpochSeconds(0.0), "MMMd"))
        assertEquals("2001-01-01 00:00:59|j", ChartParityMetrics.date(ChartDate(59.75), "j"))
        assertEquals("1969-12-31 23:59:59|j", ChartParityMetrics.date(ChartDate.fromEpochSeconds(-0.5), "j"))
    }

    companion object {
        const val TOLERANCE = 0.001

        private fun number(value: JsonElement): Double? {
            val primitive = value as? JsonPrimitive ?: return null
            if (primitive.isString || primitive is JsonNull) return null
            return primitive.content.toDoubleOrNull()
        }

        /** Where `actual` differs from `expected`, numbers within the tolerance counting as equal. */
        fun differences(expected: JsonElement, actual: JsonElement, path: String): List<String> {
            val wanted = number(expected)
            val got = number(actual)
            if (wanted != null && got != null) {
                return if (Math.abs(wanted - got) <= TOLERANCE) emptyList() else listOf("$path: $wanted expected, $got laid out")
            }
            if (expected is JsonArray && actual is JsonArray) {
                if (expected.size != actual.size) return listOf("$path: ${expected.size} items expected, ${actual.size} laid out")
                return expected.indices.flatMap { differences(expected[it], actual[it], "$path[$it]") }
            }
            if (expected is JsonObject && actual is JsonObject) {
                if (expected.keys != actual.keys) return listOf("$path: keys ${expected.keys.sorted()} expected, ${actual.keys.sorted()} laid out")
                return expected.keys.sorted().flatMap { differences(expected[it]!!, actual[it]!!, "$path.$it") }
            }
            return if (expected == actual) emptyList() else listOf("$path: $expected expected, $actual laid out")
        }
    }
}
