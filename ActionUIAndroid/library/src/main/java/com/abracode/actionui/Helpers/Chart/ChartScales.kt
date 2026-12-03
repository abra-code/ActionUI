@file:Suppress("ClassName")

package com.abracode.actionui.Helpers.Chart

import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.expm1
import kotlin.math.floor
import kotlin.math.ln1p
import kotlin.math.log10
import kotlin.math.pow
import kotlin.math.sqrt

/*
 The arithmetic of chart axes, without Compose: tick steps, the scale of an axis from values to
 points, and date bins and ticks. The port of ActionUIRendererShared/Sources/Chart/ChartScales.swift.
 ChartLayout uses these; a test checks them as numbers.

 Steps are a power of ten times 1, 2, 2.5 or 5, and an automatic domain is widened to whole steps,
 as Swift Charts' are ("0, 500, 1,000, 1,500" for values up to 1,250).
*/

internal object ChartTicks {
    /** How many number ticks an axis aims for, unless an AxisMarks gives a desiredCount. */
    const val idealTicks = 4

    /** An axis widened to whole steps: its ends, its step, and the ticks over it. */
    data class Widened(val lo: Double, val hi: Double, val step: Double, val ticks: List<Double>)

    /** The ticks of whole steps inside an axis that stays as it is. */
    data class Inside(val step: Double, val ticks: List<Double>)

    /** A symmetric log axis's ends and ticks. */
    data class SymmetricLog(val lo: Double, val hi: Double, val ticks: List<Double>)

    /**
     * The step of 1, 2, 2.5 or 5 times a power of ten that gives the count of ticks closest to
     * `ideal`, the smaller step of two as close, counted to whole steps past the ends when
     * `widening` (an automatic domain) and inside them otherwise (an explicit one). 2.5 only when
     * the step is a whole number. This fits all 71 axes measured on macOS 27. The size of the chart
     * plays no part.
     */
    fun step(lo: Double, hi: Double, widening: Boolean, ideal: Int = idealTicks): Double =
        step(lo, hi, roundLower = widening, roundUpper = widening, ideal = ideal)

    /**
     * The same with each end counted on its own: to the whole step past it when it is rounded, and
     * to the last one inside when not (measured on macOS 27: 125...178 without a rounded lower end
     * steps by 25, and without a rounded upper end by 20).
     */
    fun step(lo: Double, hi: Double, roundLower: Boolean, roundUpper: Boolean, ideal: Int): Double {
        val span = hi - lo
        if (!(span > 0 && span.isFinite())) return 1.0
        val target = maxOf(ideal, 1).toDouble()
        var power = 10.0.pow(floor(log10(span / target)) - 1)
        var best = span
        var bestMiss = Double.POSITIVE_INFINITY
        // Five decades always hold one, unless the values are at the ends of Double's range.
        repeat(5) {
            for (factor in doubleArrayOf(1.0, 2.0, 2.5, 5.0)) {
                if (factor == 2.5 && power < 10) continue
                val step = factor * power
                val first = if (roundLower) floor(lo / step) else ceil(lo / step)
                val last = if (roundUpper) ceil(hi / step) else floor(hi / step)
                val miss = abs(last - first + 1 - target)
                if (miss < bestMiss) {
                    best = step
                    bestMiss = miss
                }
            }
            power *= 10
        }
        return best
    }

    /**
     * `lo...hi` widened to whole steps, and the ticks over it. An end that is not rounded stays
     * where it is, without the ticks past it.
     */
    fun widened(lo: Double, hi: Double, ideal: Int = idealTicks, roundLower: Boolean = true, roundUpper: Boolean = true): Widened {
        val top = if (hi > lo) hi else lo + 1
        val step = step(lo, top, roundLower, roundUpper, ideal)
        val start = floor(lo / step) * step
        val end = ceil(top / step) * step
        val intervals = swiftRounded((end - start) / step)
        // At the ends of Double's range whole steps do not exist: the values as they are.
        if (!(intervals.isFinite() && intervals >= 1)) return Widened(lo, top, step, listOf(lo, top))
        val ticks = (0..intervals.toInt()).map { start + it.toDouble() * step }
        return Widened(if (roundLower) start else lo, if (roundUpper) end else top, step,
                       ticks.filter { (roundLower || it >= lo) && (roundUpper || it <= top) })
    }

    /** The ticks of whole steps inside `lo...hi`, which stays as it is. */
    fun inside(lo: Double, hi: Double, ideal: Int = idealTicks): Inside {
        val step = step(lo, hi, widening = false, ideal = ideal)
        val ticks = multiples(step, lo, hi)
        return Inside(step, ticks.ifEmpty { listOf(lo, hi) })
    }

    /**
     * The multiples of `step` inside `lo...hi`; none where there are none, or more than an axis
     * draws (ChartAxisStrideLimit), which a stride from ActionUI JSON can ask for.
     */
    fun multiples(step: Double, lo: Double, hi: Double): List<Double> {
        val first = ceil(lo / step)
        val last = floor(hi / step)
        val intervals = last - first
        if (!(intervals.isFinite() && intervals >= 0 && intervals <= ChartAxisStrideLimit.maxStrideMarks.toDouble())) return emptyList()
        return (0..intervals.toInt()).map { (first + it.toDouble()) * step }
    }

    /**
     * How many decimals write all of `values`, so ticks ActionUI JSON chose share theirs (measured on
     * macOS 27: 0.5 and 1.25 show 0.50 and 1.25, 1 and 2 show none, whatever the axis's own step).
     */
    fun fractionDigits(of: List<Double>): Int {
        var digits = 0
        for (value in of) {
            if (!value.isFinite()) continue
            while (digits < 15) {
                val scaled = abs(value) * 10.0.pow(digits.toDouble())
                if (abs(scaled - swiftRounded(scaled)) <= scaled * 1e-9) break
                digits += 1
            }
        }
        return digits
    }

    /** How many decimals a step's labels take, so all of an axis's show the same: 1.0, 0.5, 0. */
    fun fractionDigits(step: Double): Int {
        if (!(step > 0 && step.isFinite())) return 0
        return minOf(maxOf(0, ceil(-log10(step) - 1e-9).toInt()), 15)
    }

    /** The powers of ten inside `lo...hi`, for a log scale. */
    fun powersOfTen(lo: Double, hi: Double): List<Double> {
        if (!(lo > 0 && hi >= lo && hi.isFinite())) return emptyList()
        val first = ceil(log10(lo))
        val last = floor(log10(hi))
        if (!(first <= last)) return emptyList()
        return (0..(last - first).toInt()).map { 10.0.pow(first + it.toDouble()) }
    }

    /**
     * A symmetric log scale's domain and ticks: on each side of 0 the powers of ten from 10, or
     * from the decade of the near end when all of `lo...hi` is on that side, out to the first at or
     * past the far end; and 0 between two sides that have any. An automatic domain (`widening`)
     * grows to its outer ticks; an explicit one stays, with the ticks inside it (measured on
     * macOS 27: 0...2 ticks 10, -5...5 ticks -10, 0, 10, 2...3 ticks 1, 10, and 0...1 none).
     */
    fun symmetricLog(lo: Double, hi: Double, widening: Boolean): SymmetricLog {
        // Distances from 0, `far` the larger.
        fun powers(near: Double, far: Double): List<Double> {
            if (!(far > 0 && far.isFinite())) return emptyList()
            val first = if (near > 0) swiftMax(floor(log10(near)), -323.0) else 1.0
            val last = swiftMin(ceil(log10(far)), 308.0)
            if (!(first <= last)) return emptyList()
            return (0..(last - first).toInt()).map { 10.0.pow(first + it.toDouble()) }
        }
        val above = powers(lo, hi)
        val below = powers(-hi, -lo)
        val ticks = below.reversed().map { -it } + (if (above.isEmpty() || below.isEmpty()) emptyList() else listOf(0.0)) + above
        if (!widening) return SymmetricLog(lo, hi, ticks.filter { it >= lo && it <= hi })
        return SymmetricLog(swiftMin(ticks.firstOrNull() ?: lo, lo), swiftMax(ticks.lastOrNull() ?: hi, hi), ticks)
    }
}

/** How an axis spaces its numbers. */
internal sealed interface ChartScaleTransform {
    data object linear : ChartScaleTransform
    data object log : ChartScaleTransform
    data object squareRoot : ChartScaleTransform
    data class power(val exponent: Double) : ChartScaleTransform
    /** `log1p` of the distance from 0, with this slope there, signed. */
    data class symmetricLog(val slope: Double) : ChartScaleTransform

    fun apply(number: Double): Double = when (this) {
        linear -> number
        log -> log10(number)
        squareRoot -> sqrt(number)
        is power -> number.pow(exponent)
        is symmetricLog -> {
            val distance = ln1p(abs(number) * slope)
            if (number < 0) -distance else distance
        }
    }

    /** The number `apply` maps onto `value`: what a place on the axis stands for. */
    fun invert(value: Double): Double = when (this) {
        linear -> value
        log -> 10.0.pow(value)
        squareRoot -> value * value
        // `apply` gives a negative only for a negative number and an odd whole exponent, whose
        // root pow cannot take: take it of the distance from 0.
        is power -> if (exponent == 0.0) value else if (value < 0) -(-value).pow(1 / exponent) else value.pow(1 / exponent)
        is symmetricLog -> {
            val distance = expm1(abs(value)) / (if (slope == 0.0) 1.0 else slope)
            if (value < 0) -distance else distance
        }
    }

    companion object {
        fun of(type: ChartScaleType?): ChartScaleTransform = when (type) {
            ChartScaleType.log -> log
            ChartScaleType.squareRoot -> squareRoot
            is ChartScaleType.power -> power(type.exponent)
            is ChartScaleType.symmetricLog -> symmetricLog(type.slopeAtZero ?: 1.0)
            ChartScaleType.linear, ChartScaleType.date, ChartScaleType.category, null -> linear
        }
    }
}

/** The CLDR skeleton that asks ICU for this format, as Date.FormatStyle's fields and styles ask. */
internal val ChartDateFormat.skeleton: String
    get() = when (this) {
        is ChartDateFormat.fields -> fields.joinToString("") { it.skeleton }
        is ChartDateFormat.styles -> {
            // With both omitted a style writes a numeric date and a short time (measured on
            // macOS 27), and ICU has no pattern for an empty skeleton.
            val skeleton = date.skeleton + time.skeleton
            skeleton.ifEmpty { "yMdjm" }
        }
    }

private val ChartDateField.skeleton: String
    get() = when (this) {
        ChartDateField.yearDefaultDigits -> "y"
        ChartDateField.yearTwoDigits -> "yy"
        ChartDateField.quarterOneDigit -> "Q"
        ChartDateField.quarterTwoDigits -> "QQ"
        ChartDateField.quarterAbbreviated -> "QQQ"
        ChartDateField.quarterWide -> "QQQQ"
        ChartDateField.quarterNarrow -> "QQQQQ"
        ChartDateField.monthDefaultDigits -> "M"
        ChartDateField.monthTwoDigits -> "MM"
        ChartDateField.monthAbbreviated -> "MMM"
        ChartDateField.monthWide -> "MMMM"
        ChartDateField.monthNarrow -> "MMMMM"
        ChartDateField.dayDefaultDigits -> "d"
        ChartDateField.dayTwoDigits -> "dd"
        ChartDateField.weekdayAbbreviated -> "E"
        ChartDateField.weekdayWide -> "EEEE"
        ChartDateField.weekdayNarrow -> "EEEEE"
        ChartDateField.weekdayShort -> "EEEEEE"
        ChartDateField.hourDefaultDigits -> "j"
        ChartDateField.hourTwoDigits -> "jj"
        ChartDateField.minuteDefaultDigits -> "m"
        ChartDateField.minuteTwoDigits -> "mm"
        ChartDateField.secondDefaultDigits -> "s"
        ChartDateField.secondTwoDigits -> "ss"
    }

private val ChartDateStyle.skeleton: String
    get() = when (this) {
        ChartDateStyle.omitted -> ""
        ChartDateStyle.numeric -> "yMd"
        ChartDateStyle.abbreviated -> "yMMMd"
        ChartDateStyle.long -> "yMMMMd"
        ChartDateStyle.complete -> "yMMMMEEEEd"
    }

private val ChartTimeStyle.skeleton: String
    get() = when (this) {
        ChartTimeStyle.omitted -> ""
        ChartTimeStyle.shortened -> "jm"
        ChartTimeStyle.standard -> "jms"
        ChartTimeStyle.complete -> "jmsz"
    }

/** How a date axis marks time: every `count` of `unit`. */
internal data class ChartDateStride(val unit: CalendarUnit, val count: Int) {
    internal val seconds: Double
        get() {
            val one = when (unit) {
                CalendarUnit.year -> 365 * 86400.0
                CalendarUnit.month -> 30 * 86400.0
                CalendarUnit.weekOfYear -> 7 * 86400.0
                CalendarUnit.day -> 86400.0
                CalendarUnit.hour -> 3600.0
                CalendarUnit.minute -> 60.0
                else -> 1.0
            }
            return one * count.toDouble()
        }

    companion object {
        // Swift Charts' strides, finest first, as measured on macOS 27 from 5 seconds to 30 years: 1, 5,
        // 15 and 30 seconds; 1, 5, 15 and 30 minutes; 1, 3, 6 and 12 hours; 1 and 2 days; 1 and 2
        // weeks; 1, 2, 3 and 6 months; 1, 2, 5 and 10 years. None between them: 2 or 10 seconds,
        // 2 or 10 minutes, 2 or 4 hours, 3 days, 3 or 4 years would each have come closer to the ideal
        // count in a span where it was not taken. Past 30 years (20, 50, 100) is not measured.
        internal val automatic: List<ChartDateStride> = listOf(
            ChartDateStride(CalendarUnit.second, 1), ChartDateStride(CalendarUnit.second, 5),
            ChartDateStride(CalendarUnit.second, 15), ChartDateStride(CalendarUnit.second, 30),
            ChartDateStride(CalendarUnit.minute, 1), ChartDateStride(CalendarUnit.minute, 5),
            ChartDateStride(CalendarUnit.minute, 15), ChartDateStride(CalendarUnit.minute, 30),
            ChartDateStride(CalendarUnit.hour, 1), ChartDateStride(CalendarUnit.hour, 3), ChartDateStride(CalendarUnit.hour, 6),
            ChartDateStride(CalendarUnit.hour, 12), ChartDateStride(CalendarUnit.day, 1), ChartDateStride(CalendarUnit.day, 2),
            ChartDateStride(CalendarUnit.weekOfYear, 1), ChartDateStride(CalendarUnit.weekOfYear, 2),
            ChartDateStride(CalendarUnit.month, 1), ChartDateStride(CalendarUnit.month, 2), ChartDateStride(CalendarUnit.month, 3),
            ChartDateStride(CalendarUnit.month, 6),
            ChartDateStride(CalendarUnit.year, 1), ChartDateStride(CalendarUnit.year, 2), ChartDateStride(CalendarUnit.year, 5),
            ChartDateStride(CalendarUnit.year, 10), ChartDateStride(CalendarUnit.year, 20), ChartDateStride(CalendarUnit.year, 50),
            ChartDateStride(CalendarUnit.year, 100),
        )
    }
}

internal object ChartDates {
    /**
     * The calendar bins and ticks use, in the user's time zone, with the first day of the user's
     * week, which the renderer sets (ChartCalendar.current). Main thread only.
     */
    val calendar: ChartCalendar get() = ChartCalendar.current

    /**
     * The bin a date falls in, start (first) inclusive and end (second) exclusive: the interval of
     * `unit` holding it, or the date itself without a unit.
     */
    fun bin(date: ChartDate, unit: CalendarUnit?): Pair<ChartDate, ChartDate> {
        unit ?: return date to date
        return calendar.dateInterval(unit, date) ?: (date to date)
    }

    /** The first stride that draws at most `count` ticks over the span. */
    fun stride(lo: ChartDate, hi: ChartDate, count: Int): ChartDateStride {
        val span = hi.timeIntervalSince(lo)
        return ChartDateStride.automatic.firstOrNull { span / it.seconds <= maxOf(count, 1).toDouble() }
            ?: ChartDateStride(CalendarUnit.year, 1000)
    }

    /**
     * An automatic date axis's stride: the one whose ticks inside `lo...hi` (ticks(lo, hi, stride))
     * come closest to `ideal` in number, the finer of two as close. Measured on macOS 27, Swift
     * Charts picks it from the span alone, whatever the plot's length, and counts the ticks that
     * fall inside: Jan 3 to Feb 8 takes 2 weeks, where weeks would draw 6 ticks (Jan 4 to Feb 8),
     * while Jan 4 at noon to Feb 14 takes weeks, 5 ticks from Jan 11.
     *
     * Of two as close, a stride of months whose ticks cross into another year gives way to one
     * whose ticks do not, or to years: Mar 10, 2026 to Jan 5, 2027 takes 3 months (Jun, Sep, Dec)
     * over 2 months (May to Jan 2027), where Jan 5 to Nov 1 takes 2 months, 5 ticks against 3 in
     * both; Feb 10, 2026 to Jan 5, 2029 takes years (2027 to 2029) over 6 months (Aug 2026 to Aug
     * 2028). Finer strides keep their ties across a year: Dec 1 to Feb 21 keeps 2 weeks over months,
     * Dec 28 to Jan 10 2 days over weeks, and 12 hours stay ahead of days.
     *
     * An AxisMarks's desiredCount is the ideal (2 over 133 days gives Mar, May; 8 gives every 2 weeks).
     */
    fun axisStride(lo: ChartDate, hi: ChartDate, ideal: Int = ChartTicks.idealTicks): ChartDateStride {
        val span = hi.timeIntervalSince(lo)
        var best: ChartDateStride? = null
        var bestDistance = 0
        var bestCrosses = false
        for (stride in ChartDateStride.automatic) {
            // A stride far finer than the span would make hundreds of ticks; it is never the closest.
            if (!(span / stride.seconds <= (maxOf(ideal, 1) * 8).toDouble())) continue
            val found = ticks(lo, hi, stride)
            val distance = abs(found.size - ideal)
            val crosses = stride.unit == CalendarUnit.month && crossesAYear(found)
            if (best != null) {
                if (distance > bestDistance) continue
                // As close as the finer one: taken only when the finer one is of months crossing a
                // year, and it does not cross one.
                if (distance == bestDistance && (!bestCrosses || crosses)) continue
            }
            best = stride
            bestDistance = distance
            bestCrosses = crosses
        }
        return best ?: ChartDateStride(CalendarUnit.year, 1000)
    }

    /** Whether `dates` fall in more than one calendar year. */
    private fun crossesAYear(dates: List<ChartDate>): Boolean {
        val first = dates.firstOrNull() ?: return false
        val year = calendar.component(CalendarUnit.year, first)
        return dates.any { calendar.component(CalendarUnit.year, it) != year }
    }

    /** The whole strides inside `lo...hi`. */
    fun ticks(lo: ChartDate, hi: ChartDate, stride: ChartDateStride): List<ChartDate> {
        // A domain of one instant has none (measured on macOS 27), as one number has none.
        if (!(lo < hi)) return emptyList()
        var tick = bin(lo, stride.unit).first
        val ticks = mutableListOf<ChartDate>()
        // The bound only guards a stride the calendar cannot step: `stride` draws far fewer.
        while (tick <= hi && ticks.size < 1000) {
            if (tick >= lo) ticks.add(tick)
            val next = calendar.dateByAdding(stride.unit, stride.count, tick)
            if (next == null || !(next > tick)) break
            tick = next
        }
        return ticks
    }
}

/** An axis: what it covers and the points it maps that onto (`start` is where the low end goes). */
internal data class ChartAxisScale(
    val kind: Kind = Kind.none,
    val start: Double = 0.0,
    val end: Double = 0.0,
    val transform: ChartScaleTransform = ChartScaleTransform.linear,
) {
    sealed interface Kind {
        data object none : Kind
        /** Each category's place, so that finding one does not walk the rest. */
        data class bands(val names: Map<String, Int>) : Kind
        data class numbers(val lo: Double, val hi: Double) : Kind
        data class dates(val lo: ChartDate, val hi: ChartDate) : Kind
    }

    val bandWidth: Double
        get() {
            val bands = kind as? Kind.bands ?: return 0.0
            if (bands.names.isEmpty()) return 0.0
            return (end - start) / bands.names.size.toDouble()
        }

    /**
     * Any number has the place the scale's math gives it, in or past the domain (measured on
     * macOS 27, for all scale types); one the math has no answer for (0 or less on a log scale, say)
     * comes back not finite.
     */
    fun position(number: Double): Double {
        val numbers = kind as? Kind.numbers ?: return start
        if (numbers.hi == numbers.lo) return (start + end) / 2
        val low = transform.apply(numbers.lo)
        return start + (transform.apply(number) - low) / (transform.apply(numbers.hi) - low) * (end - start)
    }

    fun position(date: ChartDate): Double {
        val dates = kind as? Kind.dates ?: return start
        val span = dates.hi.timeIntervalSince(dates.lo)
        return if (span == 0.0) (start + end) / 2 else start + date.timeIntervalSince(dates.lo) / span * (end - start)
    }

    /** A number's place, null when it has none on this axis. */
    private fun placed(number: Double): Double? {
        val place = position(number)
        return if (number.isFinite() && place.isFinite()) place else null
    }

    /**
     * Where a value goes: a band's center, or a date with a unit in the middle of its bin, as
     * Swift Charts places it. null for a value of another type than the axis's, or one with no place.
     */
    fun position(value: ChartScalar, unit: CalendarUnit?): Double? {
        val kind = kind
        return when {
            kind is Kind.bands && value is ChartScalar.string ->
                kind.names[value.value]?.let { start + (it.toDouble() + 0.5) * bandWidth }
            kind is Kind.numbers && value is ChartScalar.number -> placed(value.value)
            kind is Kind.numbers && value is ChartScalar.integer -> placed(value.value.toDouble())
            kind is Kind.dates && value is ChartScalar.date -> {
                if (unit == null) return position(value.value)
                val bin = ChartDates.bin(value.value, unit)
                (position(bin.first) + position(bin.second)) / 2
            }
            else -> null
        }
    }

    /**
     * The value at `place` on the axis, as a selection reads it (ChartSelection): the band there
     * (the nearest at either end), or the number or instant the place stands for, of the axis's
     * `type`; an integer axis gives the nearest whole number. null for an axis with no values, or a
     * place that stands for none.
     */
    fun value(at: Double, type: ChartColumnType): ChartScalar? {
        val place = at
        return when (val kind = kind) {
            Kind.none -> null
            is Kind.bands -> {
                val width = bandWidth
                if (kind.names.isEmpty() || width == 0.0 || !place.isFinite()) return null
                val index = minOf(maxOf(floor((place - start) / width).toInt(), 0), kind.names.size - 1)
                kind.names.entries.firstOrNull { it.value == index }?.let { ChartScalar.string(it.key) }
            }
            is Kind.numbers -> {
                if (end == start) return null
                val low = transform.apply(kind.lo)
                val high = transform.apply(kind.hi)
                val number = transform.invert(low + (place - start) / (end - start) * (high - low))
                if (!number.isFinite()) return null
                if (type == ChartColumnType.integer) {
                    val whole = swiftRounded(number)
                    return if (abs(whole) < 9e15) ChartScalar.integer(whole.toLong()) else null
                }
                ChartScalar.number(number)
            }
            is Kind.dates -> {
                if (end == start) return ChartScalar.date(kind.lo)
                val seconds = (place - start) / (end - start) * kind.hi.timeIntervalSince(kind.lo)
                if (seconds.isFinite()) ChartScalar.date(kind.lo.adding(seconds)) else null
            }
        }
    }

    /** The room a value's bin takes on the axis: a band, or a date bin; 0 where values have none. */
    fun binWidth(value: ChartScalar, unit: CalendarUnit?): Double {
        if (kind is Kind.bands) return abs(bandWidth)
        if (unit == null || value !is ChartScalar.date) return 0.0
        val bin = ChartDates.bin(value.value, unit)
        return abs(position(bin.second) - position(bin.first))
    }
}
