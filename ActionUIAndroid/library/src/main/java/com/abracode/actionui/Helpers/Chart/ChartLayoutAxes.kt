package com.abracode.actionui.Helpers.Chart

/*
 An axis from what the marks plot: its domain, its scale and its ticks, and its place on the plot.
 The port of ChartLayout+Axes.swift.

 - An automatic number domain includes 0 and is widened to whole steps (ChartTicks), and a date
   axis covers each value's whole bin. An explicit domain is exact; marks past it still draw, and a
   category it does not name does not. Labels of one axis share their decimals. A domain of one
   value has no ticks and puts every mark in the middle.
 - Numbers rise up a y axis, and dates read down it, the earliest at the top.
*/

/** What one axis plots, before it has points. */
internal class ChartExtent {
    val categories = mutableListOf<String>()
    private val seen = LinkedHashSet<String>()
    var lo = Double.POSITIVE_INFINITY
        private set
    var hi = Double.NEGATIVE_INFINITY
        private set
    var dateLo: ChartDate? = null
        private set
    var dateHi: ChartDate? = null
        private set

    fun add(value: ChartScalar, unit: CalendarUnit?) {
        when (value) {
            is ChartScalar.string -> if (seen.add(value.value)) categories.add(value.value)
            is ChartScalar.number -> add(value.value)
            is ChartScalar.integer -> add(value.value.toDouble())
            is ChartScalar.date -> {
                val bin = ChartDates.bin(value.value, unit)
                dateLo = dateLo?.let { minOf(it, bin.first) } ?: bin.first
                dateHi = dateHi?.let { maxOf(it, bin.second) } ?: bin.second
            }
        }
    }

    fun add(number: Double) {
        if (!number.isFinite()) return
        lo = swiftMin(lo, number)
        hi = swiftMax(hi, number)
    }

    val hasNumbers: Boolean get() = lo <= hi
}

/** One tick of an axis: where it goes and its label. */
internal data class ChartAxisTick(val value: ChartScalar, val label: String)

/** What an automatic AxisMarks steps over, and whether that is an explicit domain. */
internal data class ChartAxisSteps(val lo: Double, val hi: Double, val exact: Boolean)

/**
 * An axis's scale, without its points, and its ticks. Swift's ChartLayout.Axis, a struct passed
 * inout: here a class changed in place, and copied where Swift copies it (placeScrolled).
 */
internal class ChartLayoutAxis(
    var scale: ChartAxisScale = ChartAxisScale(),
    /** As a plain axis ticks. An AxisMarks that says how makes its own. */
    var ticks: List<ChartAxisTick> = emptyList(),
    /**
     * What an automatic AxisMarks steps over, and whether that is an explicit domain. null where
     * a count of ticks means nothing: on a log scale, or over one value (measured on macOS 27).
     */
    var steps: ChartAxisSteps? = null,
    var reversed: Boolean = false,
) {
    val isEmpty: Boolean get() = scale.kind is ChartAxisScale.Kind.none

    fun copy(): ChartLayoutAxis = ChartLayoutAxis(scale, ticks, steps, reversed)
}

/** What each axis plots: x first, then y. */
internal fun ChartLayout.extents(stacks: Map<Int, ChartStacked>): Pair<ChartExtent, ChartExtent> {
    val x = ChartExtent()
    val y = ChartExtent()
    val sides = listOf(listOf("x", "xStart", "xEnd") to true, listOf("y", "yStart", "yEnd") to false)
    for ((index, instance) in marks.instances.withIndex()) {
        val stack = stacks[index]
        for ((keys, isX) in sides) {
            val stacksHere = stack?.let { it.vertical != isX } ?: false
            // As Apple's ChartContentBuilder opens them, a start and end share one unit.
            val unit = keys.firstNotNullOfOrNull { instance.mark.values[it]?.unit }
            if (stacksHere) continue
            for (key in keys) {
                val value = instance.values[key] ?: continue
                if (isX) x.add(value, unit) else y.add(value, unit)
            }
        }
        if (stack == null) continue
        if (stack.vertical) {
            y.add(stack.low)
            y.add(stack.high)
        } else {
            x.add(stack.low)
            x.add(stack.high)
        }
    }
    return x to y
}

internal fun ChartLayout.axis(extent: ChartExtent, spec: ChartAxisSpec): ChartLayoutAxis {
    val axis = ChartLayoutAxis()
    var includesZero = true
    val domain = spec.domain
    if (domain is ChartDomain.automatic) {
        includesZero = domain.includesZero ?: true
        axis.reversed = domain.reversed ?: false
    }
    var dates: Pair<ChartDate, ChartDate>? = null
    val dateLo = extent.dateLo
    val dateHi = extent.dateHi
    if (dateLo != null && dateHi != null) dates = dateLo to dateHi
    var categories: List<String> = extent.categories
    when (domain) {
        is ChartDomain.strings -> {
            // A name given twice is one band here. Swift Charts keeps a band for each, the first empty.
            categories = LinkedHashSet(domain.names).toList()
        }
        is ChartDomain.dates -> dates = domain.range.lowerBound to domain.range.upperBound
        is ChartDomain.numbers -> {
            numberAxis(axis, spec, domain.range.lowerBound, domain.range.upperBound, exact = true)
            return axis
        }
        is ChartDomain.automatic -> {}
    }
    if (categories.isNotEmpty()) {
        val places = LinkedHashMap<String, Int>()
        for ((index, name) in categories.withIndex()) places[name] = index
        axis.scale = axis.scale.copy(kind = ChartAxisScale.Kind.bands(places))
        axis.ticks = categories.map { ChartAxisTick(ChartScalar.string(it), it) }
    } else if (dates != null) {
        axis.scale = axis.scale.copy(kind = ChartAxisScale.Kind.dates(dates.first, dates.second))
        // The stride comes from the span alone, not the plot's length (ChartDates.axisStride); a
        // label that would overlap the one before it is left out (appendXGroup).
        axis.ticks = dateTicks(dates.first, dates.second, ChartDates.axisStride(dates.first, dates.second))
    } else if (extent.hasNumbers) {
        val lo = if (includesZero) swiftMin(extent.lo, 0.0) else extent.lo
        val hi = if (includesZero) swiftMax(extent.hi, 0.0) else extent.hi
        numberAxis(axis, spec, lo, hi, exact = false)
    }
    return axis
}

private fun ChartLayout.numberAxis(axis: ChartLayoutAxis, spec: ChartAxisSpec, lo: Double, hi: Double, exact: Boolean) {
    val transform = ChartScaleTransform.of(spec.scaleType)
    axis.scale = axis.scale.copy(transform = transform)
    // One value, explicit or the only one plotted (measured on macOS 27).
    if (!(hi > lo)) {
        axis.scale = axis.scale.copy(kind = ChartAxisScale.Kind.numbers(lo, hi))
        return
    }
    var low = lo
    var high = hi
    val ticks: List<Double>
    val digits: Int
    when (transform) {
        is ChartScaleTransform.log -> {
            ticks = ChartTicks.powersOfTen(lo, hi)
            digits = smallestDigits(ticks)
        }
        is ChartScaleTransform.symmetricLog -> {
            val scale = ChartTicks.symmetricLog(lo, hi, widening = !exact)
            low = scale.lo
            high = scale.hi
            ticks = scale.ticks
            digits = smallestDigits(ticks)
        }
        is ChartScaleTransform.linear, is ChartScaleTransform.squareRoot, is ChartScaleTransform.power -> {
            axis.steps = ChartAxisSteps(lo, hi, exact)
            if (exact) {
                val inside = ChartTicks.inside(lo, hi)
                ticks = inside.ticks
                digits = ChartTicks.fractionDigits(inside.step)
            } else {
                val plain = ChartTicks.widened(lo, hi)
                low = plain.lo
                high = plain.hi
                ticks = plain.ticks
                digits = ChartTicks.fractionDigits(plain.step)
                // The domain holds what each automatic AxisMarks widens it to (measured on
                // macOS 27: 4 and 8 ticks over values up to 90 are 0...100, in either order).
                val domains = automaticMarks(spec).map {
                    ChartTicks.widened(lo, hi, ideal = it.ideal, roundLower = it.roundLower, roundUpper = it.roundUpper)
                }
                low = domains.map { it.lo }.swiftMinOrNull() ?: low
                high = domains.map { it.hi }.swiftMaxOrNull() ?: high
            }
        }
    }
    axis.scale = axis.scale.copy(kind = ChartAxisScale.Kind.numbers(low, high))
    axis.ticks = ticks.map { ChartAxisTick(ChartScalar.number(it), metrics.number(it, if (it == 0.0) 0 else digits)) }
}

private data class AutomaticMarks(val ideal: Int, val roundLower: Boolean, val roundUpper: Boolean)

// The AxisMarks with automatic values, which set an automatic domain; a plain axis has one, and
// so has an axis whose AxisMarks all give their own values.
private fun ChartLayout.automaticMarks(spec: ChartAxisSpec): List<AutomaticMarks> {
    val automatic = axisMarks(spec).mapNotNull { marks ->
        val values = marks.values as? ChartAxisValues.automatic ?: return@mapNotNull null
        AutomaticMarks(values.desiredCount ?: ChartTicks.idealTicks, values.roundLowerBound ?: true, values.roundUpperBound ?: true)
    }
    return automatic.ifEmpty { listOf(AutomaticMarks(ChartTicks.idealTicks, roundLower = true, roundUpper = true)) }
}

// Powers of ten have no step: their labels take the decimals of the smallest, as 0.01 and 100.00.
private fun smallestDigits(ticks: List<Double>): Int =
    ticks.map { kotlin.math.abs(it) }.filter { it > 0 }.swiftMinOrNull()?.let { ChartTicks.fractionDigits(it) } ?: 0

internal fun ChartLayout.dateTicks(lo: ChartDate, hi: ChartDate, count: Int): List<ChartAxisTick> =
    dateTicks(lo, hi, ChartDates.stride(lo, hi, count))

internal fun ChartLayout.dateTicks(lo: ChartDate, hi: ChartDate, stride: ChartDateStride): List<ChartAxisTick> =
    dateLabels(ChartDates.ticks(lo, hi, stride), stride.unit)

/**
 * Labels as Swift Charts writes them for a stride of `unit` (measured on macOS 27): a month
 * "Feb", a week or day "Feb 1", a time "6 PM", "6:30 PM", "6:30:15 PM".
 *
 * Every label also names the year ("Nov 2026", "Dec 30, 2026"), and a time its day ("Jan 5 at
 * 6 PM", with the year too across years), when the dates without the last one cross into
 * another. Weeks Dec 13 to Jan 3 have no year and Dec 27 to Jan 10 have it; months over a year
 * ending on Jan 1 have none, and Oct to Jan, Jan drawn, have none either.
 *
 * `countingLast` counts the last date too, for a pair of ends.
 */
internal fun ChartLayout.dateLabels(dates: List<ChartDate>, unit: CalendarUnit, countingLast: Boolean = false): List<ChartAxisTick> {
    val counted = if (countingLast) dates else dates.dropLast(1)
    fun crosses(component: CalendarUnit): Boolean {
        val first = counted.firstOrNull() ?: return false
        val start = ChartDates.bin(first, component).first
        return counted.any { ChartDates.bin(it, component).first != start }
    }
    val year = if (unit != CalendarUnit.year && crosses(CalendarUnit.year)) "y" else ""
    val skeleton = when (unit) {
        CalendarUnit.year -> "y"
        CalendarUnit.month -> year + "MMM"
        CalendarUnit.weekOfYear, CalendarUnit.weekOfMonth, CalendarUnit.day -> year + "MMMd"
        else -> {
            val time = when (unit) {
                CalendarUnit.hour -> "j"
                CalendarUnit.minute -> "jm"
                else -> "jms"
            }
            (if (year.isEmpty() && !crosses(CalendarUnit.day)) "" else year + "MMMd") + time
        }
    }
    return dates.map { ChartAxisTick(ChartScalar.date(it), metrics.date(it, skeleton)) }
}

/**
 * Puts an axis on the plot, between `from` and `to` in the direction it reads, with its padding
 * or its range in points, which count from the plot's corner.
 */
internal fun ChartLayout.place(axis: ChartLayoutAxis, spec: ChartAxisSpec, from: Double, to: Double) {
    var start = from
    var end = to
    when (val range = spec.range) {
        is ChartPositionRange.defaultPlotDimension -> {}
        is ChartPositionRange.plotDimension -> {
            val direction = if (to >= from) 1.0 else -1.0
            start += direction * range.startPadding
            end -= direction * range.endPadding
        }
        is ChartPositionRange.points -> {
            val corner = swiftMin(from, to)
            start = corner + range.range.lowerBound
            end = corner + range.range.upperBound
        }
    }
    axis.scale = axis.scale.copy(start = if (axis.reversed) end else start, end = if (axis.reversed) start else end)
}
