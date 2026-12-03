package com.abracode.actionui.Helpers.Chart

import kotlin.math.abs

/*
 Bars and rectangles: their size and their rounded corners. The port of ChartLayout+Bars.swift.

 - A bar takes 0.7 of its band or date bin, and 8 points where a value has neither.
 - A bar has a corner of 2 unless given. A stack, or a bar on its own on 0, rounds as one shape that
   cuts its parts: an end at 0 stays square, so one that stands on 0 rounds only its tip, facing its
   own way, and a centered stack both ends; a bar from a start to an end rounds all four. A corner
   stops at half across, and at half the length, or the whole of it with one end to round. A
   RectangleMark takes a bar's forms and sizes, 8 at a number on either axis, with no corner unless
   given, and then all four.
*/

private const val barRatio = 0.7
private const val unbinnedBarThickness = 8.0
private const val defaultBarCorner = 2.0

// Thinner bars stay plain rectangles: no corner would show, and side by side under a rounded clip
// they ink too much (measured with GSK on Linux: twice over at 5,000 in a plot 364 wide).
private const val thinnestRoundedBar = 1.0

// How thick a bar is in a slot, which an inset measures by its size.
private fun slotThickness(dimension: ChartDimension, slotWidth: Double): Double {
    if (dimension is ChartDimension.inset) return abs(abs(slotWidth) - 2 * dimension.value)
    return thickness(dimension, room = abs(slotWidth))
}

/**
 * How thick a bar is in `room`, the width of its band or bin. A value that has neither gives
 * no room: automatic is a fixed size there and a ratio nothing (measured on macOS 27).
 */
internal fun thickness(dimension: ChartDimension, room: Double): Double = when (dimension) {
    is ChartDimension.automatic -> if (room > 0) room * barRatio else unbinnedBarThickness
    is ChartDimension.fixed -> dimension.value
    is ChartDimension.ratio -> room * dimension.value
    is ChartDimension.inset -> swiftMax(room - 2 * dimension.value, 0.0)
}

internal fun ChartLayout.bar(
    instance: ChartMarkInstance,
    stack: ChartStacked?,
    x: ChartAxisScale,
    y: ChartAxisScale,
    plot: ChartRect,
    bandLabelRow: Double,
): ChartRect? {
    val mark = instance.mark
    val wholeX = plot.x to plot.x + plot.width
    val wholeY = plot.y to plot.y + plot.height

    fun crossSpan(key: String, scale: ChartAxisScale, dimension: ChartDimension): Pair<Double, Double>? {
        val value = instance.values[key] ?: return null
        val center = scale.position(value, mark.values[key]?.unit) ?: return null
        // On y a bar has what its band's label leaves of the band, in any form. Room below
        // nothing still counts, by its size (measured on macOS 27: 4.2 high on bands of 12, no minimum).
        if (key == "y" && bandLabelRow > 0) {
            val band = abs(scale.bandWidth)
            val room = band - bandLabelRow
            val slot = slot(instance, key, scale, room = abs(room), stacked = stack != null)
            var across = thickness(dimension, room = abs(room))
            if (dimension is ChartDimension.inset) across = abs(room - 2 * dimension.value)
            if (slot != null) across = slotThickness(dimension, slotWidth = slot.width)
            val middle = center - band / 2 + bandLabelRow + room / 2 + (slot?.shift ?: 0.0)
            return (middle - across / 2) to (middle + across / 2)
        }
        val slot = slot(instance, key, scale, stacked = stack != null)
        val across = slot?.let { slotThickness(dimension, slotWidth = it.width) }
            ?: thickness(dimension, room = scale.binWidth(value, mark.values[key]?.unit))
        val middle = center + (slot?.shift ?: 0.0)
        return (middle - across / 2) to (middle + across / 2)
    }

    var xs: Pair<Double, Double>? = null
    var ys: Pair<Double, Double>? = null
    if (stack != null) {
        // A stacked bar stands on 0 even above another: no place for 0, no bars (measured on macOS 27).
        if (!(if (stack.vertical) y else x).position(0.0).isFinite()) return null
        if (stack.vertical) {
            ys = y.position(stack.low) to y.position(stack.high)
            xs = if (mark.form == ChartMarkForm.yPoints) pointsSpan(instance, "xStart", "xEnd", wholeX) else crossSpan("x", x, mark.width)
        } else {
            xs = x.position(stack.low) to x.position(stack.high)
            ys = if (mark.form == ChartMarkForm.xPoints) pointsSpan(instance, "yStart", "yEnd", wholeY) else crossSpan("y", y, mark.height)
        }
    } else {
        when (mark.form) {
            ChartMarkForm.xy -> {
                // No number on either axis: a block where the two values meet.
                xs = crossSpan("x", x, mark.width)
                ys = crossSpan("y", y, mark.height)
            }
            ChartMarkForm.xPoints -> {
                xs = crossSpan("x", x, mark.width)
                ys = pointsSpan(instance, "yStart", "yEnd", wholeY)
            }
            ChartMarkForm.yPoints -> {
                ys = crossSpan("y", y, mark.height)
                xs = pointsSpan(instance, "xStart", "xEnd", wholeX)
            }
            ChartMarkForm.xPair -> {
                xs = crossSpan("x", x, mark.width)
                ys = span(instance, "yStart", "yEnd", y)
            }
            ChartMarkForm.pairY -> {
                xs = span(instance, "xStart", "xEnd", x)
                ys = crossSpan("y", y, mark.height)
            }
            ChartMarkForm.pointsPair -> {
                xs = pointsSpan(instance, "xStart", "xEnd", wholeX)
                ys = span(instance, "yStart", "yEnd", y)
            }
            ChartMarkForm.pairPoints -> {
                xs = span(instance, "xStart", "xEnd", x)
                ys = pointsSpan(instance, "yStart", "yEnd", wholeY)
            }
            ChartMarkForm.pairPair -> {
                xs = span(instance, "xStart", "xEnd", x)
                ys = span(instance, "yStart", "yEnd", y)
            }
            ChartMarkForm.pointsOnly -> {
                xs = pointsSpan(instance, "xStart", "xEnd", wholeX)
                ys = pointsSpan(instance, "yStart", "yEnd", wholeY)
            }
            else -> {}
        }
    }
    if (xs == null || ys == null) return null
    return ChartRect(swiftMin(xs.first, xs.second), swiftMin(ys.first, ys.second), abs(xs.second - xs.first), abs(ys.second - ys.first))
}

/**
 * A stack rounds as one shape, measured on macOS 27: a part under its corner is cut by it, an end
 * at 0 stays square, and with one end to round a corner has the whole length. Others have four.
 */
internal fun ChartLayout.rounded(
    rect: ChartRect,
    instance: ChartMarkInstance,
    stack: ChartStacked?,
    x: ChartAxisScale,
    y: ChartAxisScale,
    ink: ChartInk,
): ChartPrimitive {
    var radius = if (instance.mark.kind == ChartMarkKind.BarMark) defaultBarCorner else 0.0
    for (modifier in instance.mark.modifiers.asReversed()) {
        if (modifier is ChartMarkModifier.cornerRadius) radius = modifier.radius
    }
    if (!(radius > 0)) return ChartPrimitive.rect(rect, ink)
    if (stack == null) {
        val side = swiftMin(rect.width, rect.height)
        if (!(side >= thinnestRoundedBar)) return ChartPrimitive.rect(rect, ink)
        val corner = swiftMin(radius, side / 2)
        return ChartPrimitive.bar(rect, rect, ChartCorners(corner, corner, corner, corner), ink)
    }
    val scale = if (stack.vertical) y else x
    val lowEnd = scale.position(stack.whole.first)
    val highEnd = scale.position(stack.whole.second)
    val start = swiftMin(lowEnd, highEnd)
    val end = swiftMax(lowEnd, highEnd)
    val length = end - start
    val startValue = if (lowEnd < highEnd) stack.whole.first else stack.whole.second
    val endValue = if (lowEnd < highEnd) stack.whole.second else stack.whole.first
    val across = if (stack.vertical) rect.width else rect.height
    if (!(across >= thinnestRoundedBar)) return ChartPrimitive.rect(rect, ink)
    val corner = swiftMin(radius, across / 2, if (startValue != 0.0 && endValue != 0.0) length / 2 else length)
    val partStart = if (stack.vertical) rect.y else rect.x
    val partEnd = partStart + (if (stack.vertical) rect.height else rect.width)
    val cutAtStart = startValue != 0.0 && partStart < start + corner
    val cutAtEnd = endValue != 0.0 && partEnd > end - corner
    if (!cutAtStart && !cutAtEnd) return ChartPrimitive.rect(rect, ink)
    val atStart = if (cutAtStart) corner else 0.0
    val atEnd = if (cutAtEnd) corner else 0.0
    if (stack.vertical) {
        return ChartPrimitive.bar(rect, ChartRect(rect.x, start, rect.width, length), ChartCorners(atStart, atStart, atEnd, atEnd), ink)
    }
    return ChartPrimitive.bar(rect, ChartRect(start, rect.y, length, rect.height), ChartCorners(atStart, atEnd, atEnd, atStart), ink)
}
