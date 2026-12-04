package com.abracode.actionui.Helpers.Chart

import kotlin.math.abs

/*
 Where a mark's values land on the plot: on its axes, and in a position scale's slots. The port of
 ChartLayout+Position.swift.

 - A position scale gives each of its names a slot in every band or bin, in order of first use, so
   a band without a name leaves that slot empty. The slots share what a bar would take, unless a
   span says otherwise, and on y a bar's room is what the label's row leaves, while other marks have
   the whole band. A bar takes its usual part of its slot, and others sit at its center. Stacks are
   per slot, and a position does not split a line. A date's bin is room for bars and rectangles
   alone. A position acts on one axis, the mark's own: a start and end of categories move by a slot
   as a value does, dates and numbers do not, and an inset past the room reverses the slots. A
   number or date falls along the room from the middle of the band, all of it a bar's slot. A bar
   that stacks and has no position takes the first slot, and one that does not, or a rectangle, the
   whole room, each in the first position's span.
 - A start and end on an axis of categories run from the edge of one band to the far edge of the other;
   dates with a unit go in the middle of their bins, as a single value does.
 - Points given to a mark count from the plot's top leading corner.
*/

/** A mark's place in a position scale's slot: how far it moves from the middle, and the slot's width. */
internal data class ChartSlot(val shift: Double, val width: Double)

internal fun ChartLayout.position(instance: ChartMarkInstance, key: String, scale: ChartAxisScale): Double? {
    val value = instance.values[key] ?: return null
    val place = scale.position(value, instance.mark.values[key]?.unit) ?: return null
    return place + (slot(instance, key, scale)?.shift ?: 0.0)
}

/**
 * Where a position scale puts a mark on `key`'s axis, from the middle of its band or bin, and
 * its slot's width, negative when an inset passes the room. `room` is that of a bar on y bands,
 * and a bar without a position takes the first slot if it stacks. null without one (all measured
 * on macOS 27).
 */
internal fun ChartLayout.slot(
    instance: ChartMarkInstance,
    key: String,
    scale: ChartAxisScale,
    room: Double? = null,
    stacked: Boolean = false,
): ChartSlot? {
    if (instance.positionAxis != key) return null
    val sized = instance.mark.kind == ChartMarkKind.BarMark || instance.mark.kind == ChartMarkKind.RectangleMark
    val first = styles.firstPosition
    val span: ChartDimension = if (instance.positionKey != null) {
        instance.positionSpan
    } else if (sized && first != null && first.axis == key) {
        first.span
    } else {
        return null
    }
    val bin = instance.values[key]?.let { scale.binWidth(it, instance.mark.values[key]?.unit) } ?: 0.0
    val whole = room ?: (if (sized) bin else abs(scale.bandWidth))
    val all = when {
        span is ChartDimension.automatic && whole <= 0 && !sized -> 0.0
        span is ChartDimension.inset -> whole - 2 * span.value
        else -> thickness(span, room = whole)
    }
    // A bar's or a rectangle's slots run with a date bin on an axis that runs backward. Other
    // marks and dates without a unit, which have no bin, keep their order (measured on macOS 27).
    var backward = false
    if (scale.kind is ChartAxisScale.Kind.dates) {
        backward = sized && instance.mark.values[key]?.unit != null && scale.end < scale.start
    }
    val along = if (backward) -1.0 else 1.0
    instance.positionValue?.let { value ->
        return ChartSlot(along * styles.positionShare(value.start) * all, all)
    }
    val name = instance.positionName
    if (name == null) {
        if (!stacked) return ChartSlot(0.0, all)
        val width = all / maxOf(styles.positionSlots, 1).toDouble()
        return ChartSlot(along * (width / 2 - all / 2), width)
    }
    val place = styles.positionSlot(name) ?: return null
    val width = all / place.count.toDouble()
    return ChartSlot(along * ((place.index.toDouble() + 0.5) * width - all / 2), width)
}

/**
 * Where a mark's value goes on an axis. A coordinate in points counts from the plot's corner; a
 * missing one is its middle.
 */
internal fun ChartLayout.coordinate(instance: ChartMarkInstance, key: String, scale: ChartAxisScale, origin: Double, length: Double): Double? {
    if (instance.values[key] != null) return position(instance, key, scale)
    return instance.mark.points[key]?.let { origin + it } ?: (origin + length / 2)
}

/**
 * The points a start and an end span on an axis: the middles of their date bins, or the outer
 * edges of their bands (measured on macOS 27: a pair of categories covers both whole).
 */
internal fun ChartLayout.span(instance: ChartMarkInstance, startKey: String, endKey: String, scale: ChartAxisScale): Pair<Double, Double>? {
    val unit = instance.mark.values[startKey]?.unit ?: instance.mark.values[endKey]?.unit
    val start = instance.values[startKey] ?: return null
    val end = instance.values[endKey] ?: return null
    val low = scale.position(start, unit) ?: return null
    val high = scale.position(end, unit) ?: return null
    var shift = 0.0
    if (scale.kind is ChartAxisScale.Kind.bands) {
        shift = slot(instance, if (startKey == "xStart") "x" else "y", scale, room = abs(scale.bandWidth))?.shift ?: 0.0
    }
    return (low - scale.bandWidth / 2 + shift) to (high + scale.bandWidth / 2 + shift)
}

/** A span in points from the plot's corner, or the plot's whole run where a mark gives none. */
internal fun pointsSpan(instance: ChartMarkInstance, startKey: String, endKey: String, whole: Pair<Double, Double>): Pair<Double, Double> =
    (instance.mark.points[startKey]?.let { whole.first + it } ?: whole.first) to
        (instance.mark.points[endKey]?.let { whole.first + it } ?: whole.second)
