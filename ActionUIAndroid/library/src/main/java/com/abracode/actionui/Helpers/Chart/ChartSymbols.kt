package com.abracode.actionui.Helpers.Chart

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin
import kotlin.math.sqrt

/*
 The outlines of Swift Charts' symbols, without Compose: the port of ActionUIRendererShared/
 Sources/Chart/ChartSymbols.swift. Each sits in a box of one side, which a circle fills exactly; the
 others reach past it or stop short of it by their own amounts, and their corners are rounded
 (measured on macOS 27, at an area of 900). Each is centered by what it covers.
*/

internal object ChartSymbols {
    private const val CORNER_RADIUS = 0.09
    /** From a corner of a circle's quarter to its curve's control points, for a radius of 1. */
    private const val CIRCLE_CONTROL = 0.5523
    private const val SQUARE_HALF = 0.455
    private val triangle = listOf(ChartPoint(0.0, -0.551), ChartPoint(0.61, 0.485), ChartPoint(-0.61, 0.485))
    private const val DIAMOND_HALF = 0.577
    private val pentagon: List<ChartPoint> = (0 until 5).map { index ->
        val angle = -PI / 2 + index.toDouble() * 2 * PI / 5
        ChartPoint(0.584 * cos(angle), 0.584 * sin(angle) + 0.046)
    }

    /**
     * Whether it has an inside: on a line it is then an outline, and the line stops at it. Plus,
     * cross and asterisk stay solid there.
     */
    fun isHollowOnALine(shape: ChartSymbol): Boolean = when (shape) {
        ChartSymbol.circle, ChartSymbol.square, ChartSymbol.triangle, ChartSymbol.diamond, ChartSymbol.pentagon -> true
        ChartSymbol.plus, ChartSymbol.cross, ChartSymbol.asterisk -> false
    }

    fun outline(shape: ChartSymbol, center: ChartPoint, side: Double): List<ChartPathElement> = when (shape) {
        ChartSymbol.circle -> circle(center, side / 2)
        ChartSymbol.square -> {
            val half = SQUARE_HALF
            rounded(listOf(ChartPoint(-half, -half), ChartPoint(half, -half), ChartPoint(half, half), ChartPoint(-half, half)), center, side)
        }
        ChartSymbol.triangle -> rounded(triangle, center, side)
        ChartSymbol.diamond -> {
            val half = DIAMOND_HALF
            rounded(listOf(ChartPoint(0.0, -half), ChartPoint(half, 0.0), ChartPoint(0.0, half), ChartPoint(-half, 0.0)), center, side)
        }
        ChartSymbol.pentagon -> rounded(pentagon, center, side)
        ChartSymbol.plus -> bars(1.14, 0.37, listOf(0.0, 90.0), center, side)
        ChartSymbol.cross -> bars(1.08, 0.37, listOf(45.0, 135.0), center, side)
        ChartSymbol.asterisk -> bars(1.15, 0.295, listOf(0.0, 60.0, 120.0), center, side)
    }

    private fun circle(center: ChartPoint, radius: Double): List<ChartPathElement> {
        val control = radius * CIRCLE_CONTROL
        fun point(x: Double, y: Double) = ChartPoint(center.x + x, center.y + y)
        return listOf(
            ChartPathElement.move(point(radius, 0.0)),
            ChartPathElement.curve(point(radius, control), point(control, radius), point(0.0, radius)),
            ChartPathElement.curve(point(-control, radius), point(-radius, control), point(-radius, 0.0)),
            ChartPathElement.curve(point(-radius, -control), point(-control, -radius), point(0.0, -radius)),
            ChartPathElement.curve(point(control, -radius), point(radius, -control), point(radius, 0.0)),
            ChartPathElement.close,
        )
    }

    // Upright bars turned around the middle. They overlap, and a winding fill draws them as one.
    private fun bars(length: Double, thickness: Double, degrees: List<Double>, center: ChartPoint, side: Double): List<ChartPathElement> {
        val halfLength = length / 2
        val halfThickness = thickness / 2
        return degrees.flatMap { angle ->
            val radians = angle * PI / 180
            val sine = sin(radians)
            val cosine = cos(radians)
            val corners = listOf(-halfThickness to -halfLength, halfThickness to -halfLength, halfThickness to halfLength, -halfThickness to halfLength)
            rounded(corners.map { (x, y) -> ChartPoint(x * cosine - y * sine, x * sine + y * cosine) }, center, side)
        }
    }

    // A closed shape of `corners`, in a box of 1 around 0, each corner rounded to the same radius.
    private fun rounded(corners: List<ChartPoint>, center: ChartPoint, side: Double): List<ChartPathElement> {
        fun placed(point: ChartPoint) = ChartPoint(center.x + point.x * side, center.y + point.y * side)
        fun toward(from: ChartPoint, to: ChartPoint, share: Double) =
            ChartPoint(from.x + (to.x - from.x) * share, from.y + (to.y - from.y) * share)
        val elements = mutableListOf<ChartPathElement>()
        for ((index, corner) in corners.withIndex()) {
            val before = corners[(index + corners.size - 1) % corners.size]
            val after = corners[(index + 1) % corners.size]
            val backward = ChartPoint(before.x - corner.x, before.y - corner.y)
            val forward = ChartPoint(after.x - corner.x, after.y - corner.y)
            val toBefore = hypot(backward.x, backward.y)
            val toAfter = hypot(forward.x, forward.y)
            val cosine = (backward.x * forward.x + backward.y * forward.y) / (toBefore * toAfter)
            // Where a circle of the radius touches the two sides.
            val reach = swiftMin(CORNER_RADIUS / sqrt((1 - cosine) / (1 + cosine)), swiftMin(toBefore, toAfter) / 2)
            val start = toward(corner, before, reach / toBefore)
            val end = toward(corner, after, reach / toAfter)
            elements.add(if (index == 0) ChartPathElement.move(placed(start)) else ChartPathElement.line(placed(start)))
            elements.add(ChartPathElement.curve(placed(toward(start, corner, 2.0 / 3)), placed(toward(end, corner, 2.0 / 3)), placed(end)))
        }
        elements.add(ChartPathElement.close)
        return elements
    }
}
