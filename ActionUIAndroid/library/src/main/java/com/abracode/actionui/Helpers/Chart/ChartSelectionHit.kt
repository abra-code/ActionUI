package com.abracode.actionui.Helpers.Chart

import kotlin.math.PI
import kotlin.math.atan2

/*
 A place in a laid-out chart read as a selection, as Swift Charts' selection gestures read one
 (ChartGeometry gives the plot and its scales; no Compose here). The port of ChartSelectionHit.swift.

 - A value on an axis is what the place stands for on its scale: the band under it on a category
   axis, the number or instant on a number or date axis (an integer axis gives the nearest whole
   number). Only places in the plot select.
 - A range is the values at the two ends of a drag, in order, each end held to the plot.
 - An angle is the place's direction from the plot's center, clockwise from the top, as a share of
   the sum of the sectors' positive values, as Swift Charts reads chartAngleSelection; its row is
   the first sector, in order, whose running sum reaches it (Apple's sectorRow).
*/

internal object ChartSelectionHit {
    fun contains(plot: ChartRect, point: ChartPoint): Boolean =
        point.x >= plot.x && point.x <= plot.x + plot.width && point.y >= plot.y && point.y <= plot.y + plot.height

    /**
     * The value at `point` on the x axis (`horizontal`) or the y axis, of the axis's `type`; null
     * outside the plot.
     */
    fun value(point: ChartPoint, axis: ChartAxis, type: ChartColumnType?, geometry: ChartGeometry): ChartScalar? {
        if (type == null || !contains(geometry.plot, point)) return null
        return if (axis == ChartAxis.horizontal) geometry.x.value(point.x, type) else geometry.y.value(point.y, type)
    }

    /**
     * The range a drag from `start` to `end` covers on an axis, its ends held to the plot, in
     * order; null where the axis has no values.
     */
    fun range(start: ChartPoint, end: ChartPoint, axis: ChartAxis, type: ChartColumnType?, geometry: ChartGeometry): ChartSelectionPart? {
        if (type == null) return null
        val plot = geometry.plot
        fun held(point: ChartPoint): ChartPoint = ChartPoint(
            swiftMin(swiftMax(point.x, plot.x), plot.x + plot.width),
            swiftMin(swiftMax(point.y, plot.y), plot.y + plot.height),
        )
        val first = value(held(start), axis, type, geometry) ?: return null
        val second = value(held(end), axis, type, geometry) ?: return null
        return if (ordered(first, second)) ChartSelectionPart.range(first, second) else ChartSelectionPart.range(second, first)
    }

    /** Whether `a` comes before `b` (or is `b`); values of two types never come in order. */
    fun ordered(a: ChartScalar, b: ChartScalar): Boolean = when {
        a is ChartScalar.string && b is ChartScalar.string -> compareScalars(a.value, b.value) <= 0
        a is ChartScalar.number && b is ChartScalar.number -> a.value <= b.value
        a is ChartScalar.integer && b is ChartScalar.integer -> a.value <= b.value
        a is ChartScalar.date && b is ChartScalar.date -> a.value.seconds <= b.value.seconds
        else -> true
    }

    // Swift orders strings by their Unicode scalars (after canonical normalization, which is not
    // done here); Kotlin's compareTo orders UTF-16 units, which differs past U+FFFF.
    private fun compareScalars(a: String, b: String): Int {
        var i = 0
        var j = 0
        while (i < a.length && j < b.length) {
            val x = a.codePointAt(i)
            val y = b.codePointAt(j)
            if (x != y) return x.compareTo(y)
            i += Character.charCount(x)
            j += Character.charCount(y)
        }
        return (a.length - i).compareTo(b.length - j)
    }

    /**
     * The angle at `point` in the sectors' values, and the row of the sector there; null outside
     * the plot or without sectors that add up to more than 0. An integer `type` gives the nearest
     * whole number.
     */
    fun angle(point: ChartPoint, marks: ChartResolvedMarks, type: ChartColumnType?, geometry: ChartGeometry): Pair<Double, Int?>? {
        if (!contains(geometry.plot, point)) return null
        val sectors = mutableListOf<Pair<Double, Int?>>()
        for (instance in marks.instances) {
            if (instance.mark.kind != ChartMarkKind.SectorMark || instance.readsSelection) continue
            val value = when (val angle = instance.values["angle"]) {
                is ChartScalar.number -> angle.value
                is ChartScalar.integer -> angle.value.toDouble()
                else -> null
            }
            if (value != null && value.isFinite() && value > 0) sectors.add(value to instance.row)
        }
        val total = sectors.fold(0.0) { sum, sector -> sum + sector.first }
        if (!(total > 0 && total.isFinite())) return null
        val plot = geometry.plot
        val dx = point.x - (plot.x + plot.width / 2)
        val dy = point.y - (plot.y + plot.height / 2)
        if (dx == 0.0 && dy == 0.0) return null
        var direction = atan2(dx, -dy)
        if (direction < 0) direction += 2 * PI
        var angle = direction / (2 * PI) * total
        if (type == ChartColumnType.integer) angle = swiftRounded(angle)
        var end = 0.0
        for ((value, row) in sectors) {
            end += value
            if (angle <= end) return angle to row
        }
        return angle to sectors.lastOrNull()?.second
    }
}
