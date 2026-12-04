package com.abracode.actionui.Helpers.Chart

import kotlin.math.PI
import kotlin.math.abs

/*
 Where SectorMarks go: their angles and radii. Their outline is ChartSectors'. The port of
 ChartLayout+Sectors.swift.

 Sectors share one circle in the middle of the plot, as wide as its short side, each the share of
 the sum its size makes, in order from the top, negatives first with the last of them leading.
 Outer radii count from that circle and stop at it, and inner ones count from the outer. A chart
 with sectors has no axes, even when asked, and a zero draws nothing but keeps its color and its
 legend entry.
*/

/**
 * Each sector's start and end (radians), clockwise from the top. Values stack as bars do, out from
 * 0 on each side, and the whole span runs from the top, so negatives come first, the last of them
 * first (measured on macOS 27). Each is first measured against the largest, so a sum of large
 * values stays finite.
 */
internal fun ChartLayout.sectorAngles(): Map<Int, Pair<Double, Double>> {
    val values = mutableListOf<Pair<Int, Double>>()
    for ((index, instance) in marks.instances.withIndex()) {
        if (instance.mark.kind != ChartMarkKind.SectorMark) continue
        val value = number(instance.values["angle"])
        if (value != null && value.isFinite() && value != 0.0) values.add(index to value)
    }
    val largest = values.map { abs(it.second) }.swiftMaxOrNull() ?: return emptyMap()
    val negative = values.fold(0.0) { sum, entry -> sum + (if (entry.second < 0) -entry.second / largest else 0.0) }
    val sum = values.fold(0.0) { total, entry -> total + abs(entry.second) / largest }
    val angles = LinkedHashMap<Int, Pair<Double, Double>>()
    var above = negative
    var below = negative
    for ((index, value) in values) {
        val share = abs(value) / largest
        if (value > 0) {
            angles[index] = (above / sum * 2 * PI) to (swiftMin((above + share) / sum, 1.0) * 2 * PI)
            above += share
        } else {
            angles[index] = (swiftMax(below - share, 0.0) / sum * 2 * PI) to (below / sum * 2 * PI)
            below -= share
        }
    }
    return angles
}

internal fun ChartLayout.sector(instance: ChartMarkInstance, angle: Pair<Double, Double>, plot: ChartRect): ChartSector {
    fun radius(dimension: ChartDimension, whole: Double, automatic: Double): Double = when (dimension) {
        is ChartDimension.automatic -> automatic
        is ChartDimension.fixed -> dimension.value
        is ChartDimension.ratio -> whole * dimension.value
        is ChartDimension.inset -> whole - dimension.value
    }
    val mark = instance.mark
    val whole = swiftMin(plot.width, plot.height) / 2
    val outer = swiftMax(swiftMin(radius(mark.outerRadius, whole, automatic = whole), whole), 0.0)
    val inner = swiftMin(swiftMax(radius(mark.innerRadius, outer, automatic = 0.0), 0.0), outer)
    var corner = 0.0
    for (modifier in mark.modifiers.asReversed()) {
        if (modifier is ChartMarkModifier.cornerRadius) corner = modifier.radius
    }
    return ChartSector(
        ChartPoint(plot.x + plot.width / 2, plot.y + plot.height / 2), inner, outer,
        angle.first, angle.second, mark.points["angularInset"] ?: 0.0, corner,
    )
}
