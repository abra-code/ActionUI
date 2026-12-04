package com.abracode.actionui.Helpers.Chart

import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.ZonedDateTime
import java.time.temporal.TemporalAdjusters

/*
 Calendar arithmetic for charts in the user's time zone: the port of Swift's LocalCalendar
 (Core/Helpers/LocalTime.swift) and of DateHelper's date parsing and formatting (Core/Helpers/
 DateHelper.swift). This is the one file of the chart contract and layout that uses JVM-only APIs
 (java.time), so the rest can move to Kotlin Multiplatform common code if the web renderer wants
 a port; only this class would need another implementation there.

 Hours and finer are elapsed time, as on Apple: an hour's bin is that hour around the date, so each
 of an hour seen twice (clocks going back) is its own bin. Days and coarser are wall-clock time in
 the zone, so a day around a change of offset is 23 or 25 hours long. A wall-clock time that is
 missing (clocks go forward) moves forward by the gap; one that is there twice is the first.
*/

internal data class ChartDateComponents(
    val year: Int,
    val month: Int,
    val day: Int,
    val hour: Int,
    val minute: Int,
    val second: Int,
    val nanosecond: Int,
    /** 1 for Sunday, as Calendar counts. */
    val weekday: Int,
)

internal class ChartCalendar(val zone: ZoneId, firstWeekday: Int = 1) {
    /** The day a week starts on, 1 for Sunday. */
    var firstWeekday: Int = firstWeekday.coerceIn(1, 7)
        set(value) {
            field = value.coerceIn(1, 7)
        }

    private fun zoned(date: ChartDate): ZonedDateTime {
        val epoch = date.epochSeconds
        val seconds = Math.floor(epoch)
        val nanos = Math.round((epoch - seconds) * 1e9).coerceIn(0, 999_999_999)
        return Instant.ofEpochSecond(seconds.toLong(), nanos).atZone(zone)
    }

    private fun instant(local: LocalDateTime): ChartDate {
        val zonedTime = ZonedDateTime.ofLocal(local, zone, null)
        val instant = zonedTime.toInstant()
        return ChartDate.fromEpochSeconds(instant.epochSecond + instant.nano / 1e9)
    }

    fun dateComponents(date: ChartDate): ChartDateComponents {
        val time = zoned(date)
        return ChartDateComponents(time.year, time.monthValue, time.dayOfMonth, time.hour, time.minute, time.second, time.nano,
                                   time.dayOfWeek.value % 7 + 1)
    }

    fun component(unit: CalendarUnit, date: ChartDate): Int {
        val parts = dateComponents(date)
        return when (unit) {
            CalendarUnit.era -> 1
            CalendarUnit.year -> parts.year
            CalendarUnit.quarter -> (parts.month - 1) / 3 + 1
            CalendarUnit.month -> parts.month
            CalendarUnit.weekOfYear, CalendarUnit.weekOfMonth -> 0
            CalendarUnit.day -> parts.day
            CalendarUnit.hour -> parts.hour
            CalendarUnit.minute -> parts.minute
            CalendarUnit.second -> parts.second
            CalendarUnit.nanosecond -> parts.nanosecond
        }
    }

    /** The instant of a wall-clock time in the zone, missing times moved forward by the gap. */
    fun date(year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0, second: Int = 0, nanosecond: Int = 0): ChartDate? =
        runCatching { instant(LocalDateTime.of(year, month, day, hour, minute, second, nanosecond)) }.getOrNull()

    fun startOfDay(date: ChartDate): ChartDate = instant(zoned(date).toLocalDate().atStartOfDay())

    private val weekStart: DayOfWeek get() = DayOfWeek.of((firstWeekday + 5) % 7 + 1)

    /** The interval of `unit` holding `date`, start inclusive and end exclusive. */
    fun dateInterval(unit: CalendarUnit, date: ChartDate): Pair<ChartDate, ChartDate>? {
        val elapsed = when (unit) {
            CalendarUnit.hour -> 3600.0
            CalendarUnit.minute -> 60.0
            CalendarUnit.second -> 1.0
            else -> 0.0
        }
        if (elapsed > 0) {
            val wall = date.epochSeconds + zoned(date).offset.totalSeconds
            val into = wall - Math.floor(wall / elapsed) * elapsed
            val start = date.adding(-into)
            return start to start.adding(elapsed)
        }
        val day = zoned(date).toLocalDate()
        val (first, next) = when (unit) {
            CalendarUnit.day -> day to day.plusDays(1)
            CalendarUnit.weekOfYear, CalendarUnit.weekOfMonth -> {
                val start = day.with(TemporalAdjusters.previousOrSame(weekStart))
                start to start.plusWeeks(1)
            }
            CalendarUnit.month -> day.withDayOfMonth(1) to day.withDayOfMonth(1).plusMonths(1)
            CalendarUnit.quarter -> {
                val start = LocalDate.of(day.year, (day.monthValue - 1) / 3 * 3 + 1, 1)
                start to start.plusMonths(3)
            }
            CalendarUnit.year -> day.withDayOfYear(1) to day.withDayOfYear(1).plusYears(1)
            else -> return null
        }
        val start = instant(first.atStartOfDay())
        val end = instant(next.atStartOfDay())
        return if (end >= start) start to end else null
    }

    /** `date` moved by `value` of `unit`: hours and finer in elapsed time, days and coarser in wall-clock time. */
    fun dateByAdding(unit: CalendarUnit, value: Int, date: ChartDate): ChartDate? {
        when (unit) {
            CalendarUnit.hour -> return date.adding(value * 3600.0)
            CalendarUnit.minute -> return date.adding(value * 60.0)
            CalendarUnit.second -> return date.adding(value.toDouble())
            CalendarUnit.nanosecond -> return date.adding(value / 1e9)
            else -> {}
        }
        val local = zoned(date).toLocalDateTime()
        // java.time throws past year 999,999,999, which a stride of {"by": "year", "count": 2000000000} asks
        // for: nil, as Calendar gives when it cannot add.
        val moved = runCatching {
            when (unit) {
                CalendarUnit.day -> local.plusDays(value.toLong())
                CalendarUnit.weekOfYear, CalendarUnit.weekOfMonth -> local.plusWeeks(value.toLong())
                CalendarUnit.month -> local.plusMonths(value.toLong())
                CalendarUnit.quarter -> local.plusMonths(3L * value)
                CalendarUnit.year -> local.plusYears(value.toLong())
                else -> null
            }
        }.getOrNull() ?: return null
        return instant(moved)
    }

    /** The instant whose wall-clock time in the zone reads as `wallClock`. */
    fun dateFromWallClock(wallClock: LocalDateTime): ChartDate = instant(wallClock)

    companion object {
        /**
         * The calendar charts use: the user's zone, and the first day of the user's week, which the
         * renderer sets. Tests set a fixed zone. Main thread only.
         */
        @Volatile
        var current: ChartCalendar = ChartCalendar(ZoneId.systemDefault())

        val gmt: ZoneId = ZoneOffset.UTC
    }
}

/** DateHelper's ISO 8601 rules, in ChartCalendar.current's zone. */
internal object ChartDates8601 {
    /**
     * - "2024-07-16": a calendar day, at noon in the user's zone.
     * - "2024-07-16T14:30:00Z", "...+02:00" (also "+02", "+0200"; seconds and fractions optional): an instant.
     * - "2024-07-16T14:30:00" or "...T14:30", no designator: wall-clock time in the user's zone.
     * - "14:30" or "14:30:00": that wall-clock time today.
     */
    fun parseDate(raw: String): ChartDate? {
        val text = ChartText.trimmed(raw)
        val calendar = ChartCalendar.current
        if (!text.contains('T')) {
            // The day style reads "yyyy-MM-dd" and ignores what follows it.
            day(text)?.let { return calendar.dateFromWallClock(it.atTime(12, 0)) }
            return parseLocalTime(text)
        }
        val designatorStart = designatorOffset(text) ?: return null
        var local = text.substring(0, designatorStart)
        if (local.length == 16) local += ":00"
        val designator = text.substring(designatorStart)
        val wall = runCatching { LocalDateTime.parse(local) }.getOrNull() ?: return null
        if (designator.isNotEmpty()) {
            val offset = when {
                designator == "Z" || designator == "z" -> 0
                else -> {
                    val sign = if (designator[0] == '-') -1 else 1
                    val digits = designator.substring(1).replace(":", "")
                    val hours = digits.substring(0, 2).toInt()
                    val minutes = if (digits.length == 4) digits.substring(2, 4).toInt() else 0
                    if (hours > 23 || minutes > 59) return null
                    sign * (hours * 3600 + minutes * 60)
                }
            }
            val instant = wall.toInstant(ZoneOffset.ofTotalSeconds(offset))
            return ChartDate.fromEpochSeconds(instant.epochSecond + instant.nano / 1e9)
        }
        return calendar.dateFromWallClock(wall)
    }

    private val dayPattern = Regex("[0-9]{4}-[0-9]{2}-[0-9]{2}")

    private fun day(text: String): LocalDate? {
        if (text.length < 10) return null
        val head = text.substring(0, 10)
        if (!dayPattern.matches(head)) return null
        return runCatching { LocalDate.parse(head) }.getOrNull()
    }

    /** "YYYY-MM-DDTHH:mm[:ss[.f...]]" then nothing or a designator; the offset where the designator starts. */
    private fun designatorOffset(text: String): Int? {
        val b = text
        fun digit(i: Int) = i < b.length && b[i] in '0'..'9'
        fun digits(from: Int, to: Int) = (from until to).all(::digit)
        fun char(i: Int, c: Char) = i < b.length && b[i] == c
        if (!(digits(0, 4) && char(4, '-') && digits(5, 7) && char(7, '-') && digits(8, 10) && char(10, 'T') &&
                digits(11, 13) && char(13, ':') && digits(14, 16))) return null
        var i = 16
        if (char(i, ':')) {
            if (!digits(17, 19)) return null
            i = 19
            if (char(i, '.')) {
                var j = i + 1
                while (digit(j)) j++
                if (j <= i + 1) return null
                i = j
            }
        }
        val rest = b.length - i
        if (rest == 0 || (rest == 1 && (char(i, 'Z') || char(i, 'z')))) return i
        if (!(char(i, '+') || char(i, '-'))) return null
        val isOffset = (rest == 3 && digits(i + 1, i + 3)) || (rest == 5 && digits(i + 1, i + 5)) ||
            (rest == 6 && digits(i + 1, i + 3) && char(i + 3, ':') && digits(i + 4, i + 6))
        return if (isOffset) i else null
    }

    private fun parseLocalTime(text: String): ChartDate? {
        val parts = text.split(":")
        if (parts.size != 2 && parts.size != 3) return null
        val hour = ChartText.parseInt(parts[0]) ?: return null
        val minute = ChartText.parseInt(parts[1]) ?: return null
        val second = if (parts.size == 3) ChartText.parseInt(parts[2]) ?: -1L else 0L
        // Compared as Long, as Swift's Int: toInt() first would wrap 4294967305 to 9.
        if (hour !in 0L..23L || minute !in 0L..59L || second !in 0L..59L) return null
        val today = ZonedDateTime.now(ChartCalendar.current.zone).toLocalDate()
        return ChartCalendar.current.dateFromWallClock(today.atTime(hour.toInt(), minute.toInt(), second.toInt()))
    }

    /** "yyyy-MM-dd", the day in the user's zone. */
    fun formatDate(date: ChartDate): String {
        val c = ChartCalendar.current.dateComponents(date)
        return String.format(java.util.Locale.ROOT, "%04d-%02d-%02d", c.year, c.month, c.day)
    }

    /** "yyyy-MM-ddTHH:mm:ss" in the user's zone. */
    fun formatDateTime(date: ChartDate): String {
        val c = ChartCalendar.current.dateComponents(date)
        return String.format(java.util.Locale.ROOT, "%04d-%02d-%02dT%02d:%02d:%02d", c.year, c.month, c.day, c.hour, c.minute, c.second)
    }
}
