package com.abracode.actionui.Helpers.Chart

import kotlin.math.abs
import kotlin.math.ceil

/*
 What an axis draws, Swift Charts' default marks or its AxisMarks: gridlines, ticks and labels.
 The port of ChartLayout+AxisMarks.swift.

 - The y axis is on the trailing side, with solid gridlines at its ticks.
 - Categories are bands of equal width, in order of first use, with dashed lines at the band edges
   on x and solid ones on y. On y their labels take no room: each sits on the top line of its band,
   inside the plot at the leading edge or just past it at the trailing edge, and nothing thins or
   clips them. A bar there has only what a label's row leaves of its band; on a tight axis that is
   less than nothing, it draws at that size and runs past its band. Other marks stay at the band's
   center. Automatic marks sit at the leading edge, and a tick there runs into the plot.
 - Number and date ticks on the x axis have a dashed line, and their label starts at the tick.
 - An AxisMarks chooses its ticks and draws in its own way: desiredCount is the count of ticks an
   automatic axis aims for, and explicit values or a stride change the ticks, not the domain, which
   holds what each automatic AxisMarks widens it to. A list of names on bands changes nothing.
   Marks with content draw only that content, each entry its own way. Lines on x and on bands are
   dashed, and on bands they sit at the band edges, centered or not. A tick's given length adds to
   the room around the plot and moves no label.
 - A label's anchor counts only in these (measured on macOS 27): on x topTrailing and bottomTrailing
   end it before its tick or its band's end, and bottomLeading and bottomTrailing put it inside the
   plot; on a y axis of numbers top and bottom put it under or over its tick, and the side that
   faces the plot puts it inside. A centered label on x numbers and dates sits between its tick and
   the next.
*/


// How far an AxisTick of automatic length runs past the plot, into the labels' room.
private const val xTickLength = 6.0
private const val yTickLength = 4.0

/**
 * A line of an axis: a gridline across the plot, running `length` past it, or a tick that is
 * only that part outside it.
 */
internal data class ChartAxisLine(
    val ink: ChartInk = ChartLayout.gridInk,
    val stroke: ChartStroke,
    val length: Double = 0.0,
)

internal data class ChartAxisLabel(
    val ink: ChartInk = ChartLayout.labelInk,
    val anchor: ChartAlignment? = null,
    val centered: Boolean = false,
    val offset: ChartSize = ChartSize(0.0, 0.0),
)

/**
 * One thing an AxisMarks draws, or Swift Charts' default marks: the ticks, the edge its labels
 * and ticks are on, and what it draws at them.
 */
internal data class ChartAxisGroup(
    val ticks: List<ChartAxisTick>,
    val edge: ChartAxisMarkPosition,
    val grid: ChartAxisLine? = null,
    val tick: ChartAxisLine? = null,
    val label: ChartAxisLabel? = null,
    /** Where lines may go on a scrolled axis (points): its band lines past the plot are left out. */
    val inView: ClosedFloatingPointRange<Double>? = null,
)

/** The AxisMarks an axis draws (Swift's ChartLayout.marks(_:), renamed beside the `marks` property). */
internal fun ChartLayout.axisMarks(spec: ChartAxisSpec): List<ChartAxisMarksSpec> {
    if (spec.visibility == ChartVisibility.hidden) return emptyList()
    return spec.marks?.takeIf { it.isNotEmpty() } ?: listOf(ChartAxisMarksSpec())
}

private fun edge(marks: ChartAxisMarksSpec, isX: Boolean, bands: Boolean = false): ChartAxisMarkPosition {
    val position = marks.position
    return when {
        isX && (position == ChartAxisMarkPosition.top || position == ChartAxisMarkPosition.bottom) -> position
        !isX && (position == ChartAxisMarkPosition.leading || position == ChartAxisMarkPosition.trailing) -> position
        isX -> ChartAxisMarkPosition.bottom
        position == ChartAxisMarkPosition.automatic && bands -> ChartAxisMarkPosition.leading
        else -> ChartAxisMarkPosition.trailing
    }
}

/** The edges that hold labels, known before any tick is. */
internal fun ChartLayout.labelEdges(spec: ChartAxisSpec, isX: Boolean): Set<ChartAxisMarkPosition> =
    axisMarks(spec).filter { marks ->
        val items = marks.items ?: return@filter true
        items.any { it.kind is ChartAxisMarkItem.Kind.valueLabel }
    }.map { edge(it, isX) }.toCollection(LinkedHashSet())

/**
 * The height of a row of x labels: the room the plot leaves for it, which Swift Charts' default x
 * gridline runs through to its far side. The gap to the plot, then a line of text rounded up to a
 * whole point (measured on macOS 27.2 and iOS 27.2: 18 for 14-point lines, 18 for 13.33).
 */
internal val ChartLayout.xLabelRowHeight: Double get() = ChartLayout.labelGap + ceil(metrics.size("0").height)

/**
 * What ticks add to the room on an edge: a given length, and an automatic one on a y axis,
 * however long the labels there; they run on under the labels (measured on macOS 27).
 */
internal fun ChartLayout.tickRoom(spec: ChartAxisSpec, isX: Boolean, edge: ChartAxisMarkPosition, bands: Boolean = false): Double {
    var room = 0.0
    for (marks in axisMarks(spec)) {
        if (edge(marks, isX, bands) != edge) continue
        for (item in marks.items ?: emptyList()) {
            val kind = item.kind as? ChartAxisMarkItem.Kind.tick ?: continue
            when (val length = kind.length) {
                is ChartAxisMarkItem.TickLength.fixed -> room = swiftMax(room, length.length)
                is ChartAxisMarkItem.TickLength.automatic -> if (!isX) room = swiftMax(room, yTickLength)
                else -> {}
            }
        }
    }
    return room
}

internal fun ChartLayout.groups(spec: ChartAxisSpec, axis: ChartLayoutAxis, isX: Boolean, window: ChartScrollWindow? = null): List<ChartAxisGroup> {
    // Lines are dashed on x and plain on y (measured on macOS 27 and iOS 27).
    val dashed = isX
    val lineStroke = if (dashed) ChartStroke(lineWidth = 1.0, dash = defaults.gridDash) else ChartStroke()
    val bands = axis.scale.kind is ChartAxisScale.Kind.bands
    return axisMarks(spec).flatMap { marks ->
        val ticks = ticks(marks, axis, window)
        val edge = edge(marks, isX, bands)
        val items = marks.items
        if (items == null) {
            // Swift Charts' default: on x the dashed gridline runs on through the labels' row to its far
            // side, and grows with it (measured on macOS 27.2 and iOS 27.2, Dynamic Type too).
            val length = if (dashed) xLabelRowHeight else 0.0
            val format = marks.format
            return@flatMap listOf(
                ChartAxisGroup(
                    ticks = if (format != null) labeled(ticks, format) else ticks, edge = edge,
                    grid = ChartAxisLine(stroke = marks.stroke ?: lineStroke, length = length), label = ChartAxisLabel(),
                ),
            )
        }
        // Every entry draws, two labels or gridlines of one AxisMarks too (measured on macOS 27).
        items.map { item ->
            val ink = item.foregroundStyle?.let { ChartInk.color(it) }
            when (val kind = item.kind) {
                is ChartAxisMarkItem.Kind.gridLine ->
                    ChartAxisGroup(ticks, edge, grid = ChartAxisLine(ink ?: ChartLayout.gridInk, kind.stroke ?: lineStroke))
                is ChartAxisMarkItem.Kind.tick ->
                    ChartAxisGroup(
                        ticks, edge,
                        tick = ChartAxisLine(ink ?: ChartLayout.gridInk, kind.stroke ?: lineStroke, tickLength(kind.length, ticks, isX)),
                    )
                is ChartAxisMarkItem.Kind.valueLabel -> {
                    val format = kind.format
                    ChartAxisGroup(
                        if (format != null) labeled(ticks, format) else ticks, edge,
                        label = ChartAxisLabel(ink ?: ChartLayout.labelInk, kind.anchor, kind.centered == true, item.offset ?: ChartSize(0.0, 0.0)),
                    )
                }
            }
        }
    }
}

// How far a tick runs: to the far side of a label, across an axis's labels (measured on macOS 27).
private fun ChartLayout.tickLength(length: ChartAxisMarkItem.TickLength, ticks: List<ChartAxisTick>, isX: Boolean): Double {
    val past = when (length) {
        is ChartAxisMarkItem.TickLength.automatic -> return if (isX) xTickLength else yTickLength
        is ChartAxisMarkItem.TickLength.fixed -> return length.length
        is ChartAxisMarkItem.TickLength.label -> length.extendPastBy
        is ChartAxisMarkItem.TickLength.longestLabel -> length.extendPastBy
    }
    val sizes = ticks.map { metrics.size(it.label) }
    return (sizes.map { if (isX) it.height else it.width }.swiftMaxOrNull() ?: 0.0) + ChartLayout.labelGap + past
}

private fun ChartLayout.labeled(ticks: List<ChartAxisTick>, format: ChartAxisFormat): List<ChartAxisTick> = ticks.map { tick ->
    val value = tick.value
    when {
        format is ChartAxisFormat.number && value is ChartScalar.number -> ChartAxisTick(value, metrics.formatted(value.value, format.spec))
        format is ChartAxisFormat.number && value is ChartScalar.integer -> ChartAxisTick(value, metrics.formatted(value.value.toDouble(), format.spec))
        format is ChartAxisFormat.date && value is ChartScalar.date -> ChartAxisTick(value, metrics.date(value.value, format.format.skeleton))
        else -> tick
    }
}

/**
 * The ticks an AxisMarks asks for. Values outside the domain have no tick; they do not move it.
 * A stride or a list past ChartAxisStrideLimit is automatic values: a draw of 100,000 lines runs
 * the box out of memory. A list is in the axis's order, and a list of names on bands changes
 * nothing (measured on macOS 27).
 */
private fun ChartLayout.ticks(marks: ChartAxisMarksSpec, axis: ChartLayoutAxis, window: ChartScrollWindow?): List<ChartAxisTick> {
    fun numbers(values: List<Double>, digits: Int): List<ChartAxisTick> =
        values.map { ChartAxisTick(ChartScalar.number(it), metrics.number(it, if (it == 0.0) 0 else digits)) }

    fun chosen(values: List<Double>): List<ChartAxisTick> = numbers(values, ChartTicks.fractionDigits(values))

    val values = marks.values
    val kind = axis.scale.kind
    val limit = ChartAxisStrideLimit.maxStrideMarks
    return when {
        values is ChartAxisValues.automatic && kind is ChartAxisScale.Kind.numbers &&
            (values.desiredCount != null || values.roundLowerBound != null || values.roundUpperBound != null) -> {
            val steps = axis.steps ?: return axis.ticks
            val ideal = values.desiredCount ?: ChartTicks.idealTicks
            if (steps.exact) {
                val inside = ChartTicks.inside(steps.lo, steps.hi, ideal = ideal)
                return numbers(inside.ticks, ChartTicks.fractionDigits(inside.step))
            }
            val widened = ChartTicks.widened(
                steps.lo, steps.hi, ideal = ideal, roundLower = values.roundLowerBound ?: true, roundUpper = values.roundUpperBound ?: true,
            )
            numbers(widened.ticks, ChartTicks.fractionDigits(widened.step))
        }
        values is ChartAxisValues.automatic && values.desiredCount != null && kind is ChartAxisScale.Kind.dates -> {
            // The count is axisStride's ideal (measured on macOS 27). On an axis that scrolls, it is the
            // count in the window, and the stride runs on over the rest of the domain (measured on iOS 27.2:
            // 5 over a 24-hour window of 3 days ticks every 6 hours).
            val end = window?.let { ChartDate(kind.lo.seconds + it.visible) } ?: kind.hi
            dateTicks(kind.lo, kind.hi, ChartDates.axisStride(kind.lo, end, ideal = values.desiredCount))
        }
        values is ChartAxisValues.numberStride && kind is ChartAxisScale.Kind.numbers && kind.hi > kind.lo &&
            (kind.hi - kind.lo) / values.step <= limit.toDouble() ->
            chosen(ChartTicks.multiples(values.step, kind.lo, kind.hi))
        values is ChartAxisValues.calendarStride && kind is ChartAxisScale.Kind.dates -> {
            val dates = ChartDates.ticks(kind.lo, kind.hi, ChartDateStride(values.unit, values.count))
            if (dates.size < limit) dateLabels(dates, values.unit) else axis.ticks
        }
        values is ChartAxisValues.numbers && kind is ChartAxisScale.Kind.numbers -> {
            val shown = values.values.filter { it >= kind.lo && it <= kind.hi }
            if (shown.size <= limit) chosen(shown.sorted()) else axis.ticks
        }
        values is ChartAxisValues.dates && kind is ChartAxisScale.Kind.dates -> {
            val shown = values.values.filter { it >= kind.lo && it <= kind.hi }
            if (shown.size <= limit) dateLabels(shown.sorted(), labelUnit(values.values)) else axis.ticks
        }
        else -> axis.ticks
    }
}

/**
 * The unit listed dates are labeled in: the finest part of the day any of them sets; at midnight,
 * the coarsest unit all of them start (measured on macOS 27): noon Dec 1 and Jan 1 are "12 PM"
 * (and noon Nov 15, Dec 1, Jan 1 "Nov 15 at 12 PM" ...); midnight Dec 1 and Jan 1 are "Dec" and
 * "Jan", Jan 1 of 2026, 2027 and 2028 "2026" ..., and Nov 15, Dec 1, Jan 1 "Nov 15" ....
 * A date written without a time is the start of its day here (ChartDescription.axisDate).
 * Dates outside the domain count too: midnight Oct 15 (not drawn), Dec 1, Jan 1 are "Dec 1", "Jan 1".
 */
private fun labelUnit(dates: List<ChartDate>): CalendarUnit {
    val parts = dates.map { ChartCalendar.current.dateComponents(it) }
    if (parts.any { it.second != 0 }) return CalendarUnit.second
    if (parts.any { it.minute != 0 }) return CalendarUnit.minute
    if (parts.any { it.hour != 0 }) return CalendarUnit.hour
    if (!parts.all { it.day == 1 }) return CalendarUnit.day
    return if (parts.all { it.month == 1 }) CalendarUnit.year else CalendarUnit.month
}

/**
 * How many bands a label takes that needs `room` points, so labels never overlap, and their
 * lines, which would otherwise fill a tight axis.
 */
private fun bandStride(scale: ChartAxisScale, room: Double): Int {
    val kind = scale.kind as? ChartAxisScale.Kind.bands ?: return 1
    val band = abs(scale.bandWidth)
    // A range in points can make bands far narrower than an Int counts: past the last is enough.
    return if (band > 0) maxOf(1, swiftMin(swiftRoundedUp(room / band), (kind.names.size + 1).toDouble()).toInt()) else 1
}

/**
 * A tick's place among those a tight axis thins: on bands its band, so the labels of a scrolled
 * axis, which has only the ticks in view, stay on the bands of its lines; else its place in the list.
 */
private fun thinned(value: ChartScalar, scale: ChartAxisScale, index: Int): Int {
    val kind = scale.kind
    if (kind is ChartAxisScale.Kind.bands && value is ChartScalar.string) {
        kind.names[value.value]?.let { return it }
    }
    return index
}

// A band's lines are at its edges, centered or not (measured on macOS 27).
private fun linePositions(group: ChartAxisGroup, scale: ChartAxisScale, every: Int): List<Double> {
    val kind = scale.kind
    if (kind is ChartAxisScale.Kind.bands) {
        val edges = (0..kind.names.size step every).map { scale.start + it.toDouble() * scale.bandWidth }
        val view = group.inView ?: return edges
        return edges.filter { it in view }
    }
    return group.ticks.mapNotNull { scale.position(it.value, null) }
}

internal fun ChartLayout.appendYGroup(
    group: ChartAxisGroup,
    scale: ChartAxisScale,
    plot: ChartRect,
    lineHeight: Double,
    primitives: MutableList<ChartPrimitive>,
) {
    val left = plot.x
    val right = plot.x + plot.width
    val trailing = group.edge == ChartAxisMarkPosition.trailing
    val bands = scale.kind is ChartAxisScale.Kind.bands
    // Bands keep every line and label however tight; only lines under a point apart thin.
    val every = bandStride(scale, room = 1.0)
    group.grid?.let { grid ->
        for (y in linePositions(group, scale, every)) {
            val from = ChartPoint(if (trailing) left else left - grid.length, y)
            val to = ChartPoint(if (trailing) right + grid.length else right, y)
            primitives.add(ChartPrimitive.line(from, to, grid.ink, grid.stroke))
        }
    }
    group.tick?.let { tick ->
        for (y in linePositions(group, scale, every)) {
            // Out from the plot, and on bands into it (measured on macOS 27).
            val start = if (trailing) right else left
            val end = start + (if (trailing != bands) tick.length else -tick.length)
            primitives.add(ChartPrimitive.line(ChartPoint(start, y), ChartPoint(end, y), tick.ink, tick.stroke))
        }
    }
    val label = group.label ?: return
    val anchor = label.anchor
    // The anchor's side that faces the plot puts a label inside it, on either edge. On bands a
    // label starts past its edge, unless a trailing anchor ends it there (measured on macOS 27).
    val inward = if (trailing) anchor?.isTrailing == true else anchor?.isLeading == true
    val rightward = if (bands) anchor?.isTrailing != true else trailing != inward
    val x = (if (trailing) right else left) + (if (rightward) ChartLayout.labelGap else -ChartLayout.labelGap)
    for ((index, tick) in group.ticks.withIndex()) {
        if (thinned(tick.value, scale, index) % every != 0) continue
        var y = scale.position(tick.value, null) ?: continue
        // A band's tick is its top line.
        if (bands) y -= abs(scale.bandWidth) / 2
        var alignment = 0.5
        // Under or over its tick, one that would then pass the plot's end is left out.
        if (anchor?.isTop == true) {
            y += ChartLayout.labelGap
            alignment = 0.0
            if (!(y + lineHeight <= plot.y + plot.height)) continue
        } else if (anchor?.isBottom == true) {
            y -= ChartLayout.labelGap
            alignment = 1.0
            if (!(y - lineHeight >= plot.y)) continue
        }
        primitives.add(
            ChartPrimitive.text(
                tick.label, ChartPoint(x + label.offset.width, y + label.offset.height),
                ChartPoint(if (rightward) 0.0 else 1.0, alignment), label.ink,
            ),
        )
    }
}

internal fun ChartLayout.appendXGroup(group: ChartAxisGroup, scale: ChartAxisScale, plot: ChartRect, primitives: MutableList<ChartPrimitive>) {
    if (scale.kind is ChartAxisScale.Kind.none) return
    val top = plot.y
    val bottom = plot.y + plot.height
    val below = group.edge == ChartAxisMarkPosition.bottom
    val edgeY = if (below) bottom else top
    val outward = if (below) 1.0 else -1.0
    var every = 1
    if (scale.kind is ChartAxisScale.Kind.bands) {
        // Labels wider than their band show every few bands.
        val widest = group.ticks.map { metrics.size(it.label).width }.swiftMaxOrNull() ?: 0.0
        every = bandStride(scale, room = widest + ChartLayout.labelGap)
    }
    group.grid?.let { grid ->
        for (x in linePositions(group, scale, every)) {
            val far = if (below) top else bottom
            primitives.add(ChartPrimitive.line(ChartPoint(x, far), ChartPoint(x, edgeY + outward * grid.length), grid.ink, grid.stroke))
        }
    }
    group.tick?.let { tick ->
        for (x in linePositions(group, scale, every)) {
            primitives.add(ChartPrimitive.line(ChartPoint(x, edgeY), ChartPoint(x, edgeY + outward * tick.length), tick.ink, tick.stroke))
        }
    }
    val label = group.label ?: return
    val inside = label.anchor == ChartAlignment.bottomLeading || label.anchor == ChartAlignment.bottomTrailing
    val ending = label.anchor == ChartAlignment.topTrailing || label.anchor == ChartAlignment.bottomTrailing
    val labelY = edgeY + (if (inside) -outward else outward) * ChartLayout.labelGap
    val textY = if (below != inside) 0.0 else 1.0
    if (scale.kind is ChartAxisScale.Kind.bands) {
        for ((index, tick) in group.ticks.withIndex()) {
            if (thinned(tick.value, scale, index) % every != 0) continue
            val center = scale.position(tick.value, null) ?: continue
            val x = if (ending) center + abs(scale.bandWidth) / 2 - ChartLayout.labelGap else center
            primitives.add(
                ChartPrimitive.text(
                    tick.label, ChartPoint(x + label.offset.width, labelY + label.offset.height),
                    ChartPoint(if (ending) 1.0 else 0.5, textY), label.ink,
                ),
            )
        }
        return
    }
    val right = plot.x + plot.width
    // On an axis that runs right to left a label ends at its tick (measured on macOS 27).
    val backward = scale.end < scale.start
    var nextFree = if (backward) Double.POSITIVE_INFINITY else Double.NEGATIVE_INFINITY
    val places = group.ticks.mapNotNull { tick -> scale.position(tick.value, null)?.let { tick.label to it } }
    for ((index, place) in places.withIndex()) {
        val (text, placeX) = place
        // A label starts at its tick; one that would pass the plot's end or the label before
        // it is left out. A centered one sits between its tick and the next, and the last,
        // which has none, stays at its tick (measured on macOS 27).
        val labelWidth = metrics.size(text).width
        var start = if (backward || ending) placeX - ChartLayout.labelGap - labelWidth else placeX + ChartLayout.labelGap
        if (label.centered && index + 1 < places.size) {
            start = (placeX + places[index + 1].second - labelWidth) / 2
        }
        val fits = if (backward) {
            start + labelWidth <= nextFree && start >= plot.x
        } else {
            start >= nextFree && start + labelWidth <= right && (!ending || start >= plot.x)
        }
        if (!fits) continue
        primitives.add(
            ChartPrimitive.text(text, ChartPoint(start + label.offset.width, labelY + label.offset.height), ChartPoint(0.0, textY), label.ink),
        )
        nextFree = if (backward) start - ChartLayout.labelGap else start + labelWidth + ChartLayout.labelGap
    }
}
