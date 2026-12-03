package com.abracode.actionui.Helpers.Chart

/*
 How bars and areas stack: each stacking mark's reach along its value axis, known before any axis is.
 The port of ChartLayout+Stacks.swift.

 Bars at one position stack in row order, those below 0 downward. A normalized stack is that as a
 percentage of the longer side, on an axis of plain numbers (a rule at 40 sits at 40 of 100); a
 centered one is that moved so its two ends are as far from 0.
*/

private const val percent = 100.0

/** One bar's reach along its value axis, when it comes from stacking. */
internal data class ChartStacked(
    val vertical: Boolean,
    val low: Double,
    val high: Double,
    /** The reach of its whole stack, which rounds as one shape: low, then high. */
    val whole: Pair<Double, Double>,
)

private fun isNumber(value: ChartScalar?): Boolean = value is ChartScalar.number || value is ChartScalar.integer

/** A number or an integer as a Double; null for any other value. */
internal fun ChartLayout.number(value: ChartScalar?): Double? = numberOf(value)

private fun numberOf(value: ChartScalar?): Double? = when (value) {
    is ChartScalar.number -> value.value
    is ChartScalar.integer -> value.value.toDouble()
    else -> null
}

/**
 * What marks stack by: their kind (a bar and an area at one place do not stack, measured on
 * macOS 27), direction and position, one for a date bin however the dates in it differ, and one
 * for a number written as an integer or not.
 */
private data class StackKey(
    val kind: ChartMarkKind,
    val vertical: Boolean,
    val position: Position,
    /** A position scale's name: only marks in one slot stack. */
    val slot: String?,
) {
    sealed interface Position {
        data object none : Position
        data class category(val name: String) : Position
        data class number(val value: Double) : Position
        data class date(val date: ChartDate) : Position
    }
}

private fun stackPosition(value: ChartScalar?, unit: CalendarUnit?): StackKey.Position = when (value) {
    is ChartScalar.string -> StackKey.Position.category(value.value)
    // Adding 0 makes -0 into 0: Swift's Hashable has them as one key, a Kotlin data class two.
    is ChartScalar.number -> StackKey.Position.number(value.value + 0.0)
    is ChartScalar.integer -> StackKey.Position.number(value.value.toDouble() + 0.0)
    is ChartScalar.date -> StackKey.Position.date(ChartDates.bin(value.value, unit).first)
    null -> StackKey.Position.none
}

// The value of a bar that stacks, and where. null for one that spans two values of its own or
// has no number.
private fun stackedValue(instance: ChartMarkInstance): Pair<Double, StackKey>? {
    val kind = instance.mark.kind
    if (kind != ChartMarkKind.BarMark && kind != ChartMarkKind.AreaMark) return null
    val x = instance.values["x"]
    val y = instance.values["y"]
    return when (instance.mark.form) {
        ChartMarkForm.xy, ChartMarkForm.xySeries -> {
            val vertical = !(isNumber(x) && !isNumber(y))
            val position = if (vertical) {
                stackPosition(x, instance.mark.values["x"]?.unit)
            } else {
                stackPosition(y, instance.mark.values["y"]?.unit)
            }
            numberOf(if (vertical) y else x)?.let { it to StackKey(kind, vertical, position, instance.positionKey) }
        }
        ChartMarkForm.xPoints -> numberOf(x)?.let { it to StackKey(kind, false, StackKey.Position.none, instance.positionKey) }
        ChartMarkForm.yPoints -> numberOf(y)?.let { it to StackKey(kind, true, StackKey.Position.none, instance.positionKey) }
        else -> null
    }
}

private class Sides(var positive: Double = 0.0, var negative: Double = 0.0)

private class StackEntry(val index: Int, val value: Double, val key: StackKey)

/**
 * Each stacking bar's span, by instance. Bars at one position and in one direction stack in
 * row order, out from 0 on each side. Normalized divides that by the longer side, so it reaches
 * 1; center moves it so its ends are as far from 0 (measured on macOS 27, negatives included).
 */
internal fun ChartLayout.stacks(): Map<Int, ChartStacked> {
    val entries = mutableListOf<StackEntry>()
    val totals = LinkedHashMap<StackKey, Sides>()
    for ((index, instance) in marks.instances.withIndex()) {
        val stacked = stackedValue(instance) ?: continue
        if (!stacked.first.isFinite()) continue
        entries.add(StackEntry(index, stacked.first, stacked.second))
        val total = totals.getOrPut(stacked.second) { Sides() }
        if (stacked.first >= 0) total.positive += stacked.first else total.negative += stacked.first
    }
    val reached = LinkedHashMap<StackKey, Sides>()
    val spans = LinkedHashMap<Int, ChartStacked>()
    val wholes = LinkedHashMap<StackKey, Pair<Double, Double>>()
    for (entry in entries) {
        val stacking = marks.instances[entry.index].mark.stacking
        var low = 0.0
        var high = entry.value
        if (stacking != ChartStacking.unstacked) {
            if (entry.value >= 0) {
                low = reached[entry.key]?.positive ?: 0.0
                high = low + entry.value
                reached.getOrPut(entry.key) { Sides() }.positive = high
            } else {
                low = reached[entry.key]?.negative ?: 0.0
                high = low + entry.value
                reached.getOrPut(entry.key) { Sides() }.negative = high
            }
        }
        val total = totals[entry.key] ?: Sides()
        if (stacking == ChartStacking.normalized) {
            val longest = swiftMax(total.positive, -total.negative)
            low = if (longest == 0.0) 0.0 else low / longest * percent
            high = if (longest == 0.0) 0.0 else high / longest * percent
        } else if (stacking == ChartStacking.center) {
            val shift = (total.positive + total.negative) / 2
            low -= shift
            high -= shift
        }
        if (stacking != ChartStacking.unstacked) {
            val known = wholes[entry.key] ?: (low to high)
            wholes[entry.key] = swiftMin(known.first, low, high) to swiftMax(known.second, low, high)
        }
        spans[entry.index] = ChartStacked(entry.key.vertical, low, high, swiftMin(low, high) to swiftMax(low, high))
    }
    for (entry in entries) {
        if (marks.instances[entry.index].mark.stacking == ChartStacking.unstacked) continue
        val span = spans[entry.index] ?: continue
        spans[entry.index] = span.copy(whole = wholes[entry.key] ?: (0.0 to 0.0))
    }
    return spans
}
