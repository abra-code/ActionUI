@file:Suppress("ClassName")

package com.abracode.actionui.Helpers.Chart

import kotlin.math.abs
import kotlin.math.pow

/*
 The path through a line's or an area's points, for each interpolation method, without Compose.
 The port of ActionUIRendererShared/Sources/Chart/ChartCurves.swift. Points stay in the order
 given: Swift Charts joins them in data order, not by x.

 stepStart jumps at the start of each interval, stepEnd at its end and stepCenter halfway (measured
 on macOS 27). The curves pass through every point and are the standard ones, as in D3: cardinal is
 a cubic through neighbors, reflected at the ends; catmullRom is parameterized by chord length to the
 power alpha, centripetal unless given; monotone keeps each interval's direction (Steffen's method),
 so it never overshoots.
*/

internal sealed interface ChartPathElement {
    data class move(val to: ChartPoint) : ChartPathElement
    data class line(val to: ChartPoint) : ChartPathElement
    data class curve(val first: ChartPoint, val second: ChartPoint, val end: ChartPoint) : ChartPathElement
    data object close : ChartPathElement
}

internal object ChartCurves {
    private const val DEFAULT_CATMULL_ROM_ALPHA = 0.5

    /** A path through `points`, starting with a move; empty without points. */
    fun elements(points: List<ChartPoint>, method: ChartInterpolation): List<ChartPathElement> {
        val first = points.firstOrNull() ?: return emptyList()
        val elements = mutableListOf<ChartPathElement>(ChartPathElement.move(first))
        if (points.size <= 1) return elements
        val pairs = points.zipWithNext()
        when (method) {
            ChartInterpolation.linear -> points.drop(1).mapTo(elements) { ChartPathElement.line(it) }
            ChartInterpolation.stepStart -> for ((from, to) in pairs) {
                elements.add(ChartPathElement.line(ChartPoint(from.x, to.y)))
                elements.add(ChartPathElement.line(to))
            }
            ChartInterpolation.stepEnd -> for ((from, to) in pairs) {
                elements.add(ChartPathElement.line(ChartPoint(to.x, from.y)))
                elements.add(ChartPathElement.line(to))
            }
            ChartInterpolation.stepCenter -> for ((from, to) in pairs) {
                val middle = (from.x + to.x) / 2
                elements.add(ChartPathElement.line(ChartPoint(middle, from.y)))
                elements.add(ChartPathElement.line(ChartPoint(middle, to.y)))
                elements.add(ChartPathElement.line(to))
            }
            is ChartInterpolation.cardinal -> elements += cardinal(points, method.tension ?: 0.0)
            is ChartInterpolation.catmullRom -> elements += catmullRom(points, method.alpha ?: DEFAULT_CATMULL_ROM_ALPHA)
            ChartInterpolation.monotone -> elements += monotone(points)
        }
        return elements
    }

    /**
     * The method that draws the same path walked from the last point to the first: a step that
     * jumps at the start of an interval going forward jumps at its end going back.
     */
    fun backward(method: ChartInterpolation): ChartInterpolation = when (method) {
        ChartInterpolation.stepStart -> ChartInterpolation.stepEnd
        ChartInterpolation.stepEnd -> ChartInterpolation.stepStart
        else -> method
    }

    private fun cardinal(points: List<ChartPoint>, tension: Double): List<ChartPathElement> {
        val k = (1 - tension) / 6
        return (0 until points.size - 1).map { index ->
            val p1 = points[index]
            val p2 = points[index + 1]
            // At an end, the neighbor on the other side stands in for the missing one.
            val p0 = if (index > 0) points[index - 1] else p2
            val p3 = if (index + 2 < points.size) points[index + 2] else p1
            ChartPathElement.curve(ChartPoint(p1.x + k * (p2.x - p0.x), p1.y + k * (p2.y - p0.y)),
                                   ChartPoint(p2.x + k * (p1.x - p3.x), p2.y + k * (p1.y - p3.y)), p2)
        }
    }

    private fun catmullRom(points: List<ChartPoint>, alpha: Double): List<ChartPathElement> {
        fun chord(a: ChartPoint, b: ChartPoint): Double =
            ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).pow(alpha / 2)
        return (0 until points.size - 1).map { index ->
            val p1 = points[index]
            val p2 = points[index + 1]
            val d12 = chord(p1, p2)
            var c1 = p1
            var c2 = p2
            if (index > 0) {
                val p0 = points[index - 1]
                val d01 = chord(p0, p1)
                if (d01 > 1e-12) {
                    val a = 2 * d01 * d01 + 3 * d01 * d12 + d12 * d12
                    val n = 3 * d01 * (d01 + d12)
                    c1 = ChartPoint((p1.x * a - p0.x * d12 * d12 + p2.x * d01 * d01) / n,
                                    (p1.y * a - p0.y * d12 * d12 + p2.y * d01 * d01) / n)
                }
            }
            if (index + 2 < points.size) {
                val p3 = points[index + 2]
                val d23 = chord(p2, p3)
                if (d23 > 1e-12) {
                    val b = 2 * d23 * d23 + 3 * d23 * d12 + d12 * d12
                    val m = 3 * d23 * (d23 + d12)
                    c2 = ChartPoint((p2.x * b + p1.x * d23 * d23 - p3.x * d12 * d12) / m,
                                    (p2.y * b + p1.y * d23 * d23 - p3.y * d12 * d12) / m)
                }
            }
            ChartPathElement.curve(c1, c2, p2)
        }
    }

    private fun monotone(points: List<ChartPoint>): List<ChartPathElement> {
        // Two points have no tangent to take from a neighbor: straight, as Swift Charts draws them.
        if (points.size <= 2) return points.drop(1).map { ChartPathElement.line(it) }
        val slopes = DoubleArray(points.size)
        fun sign(value: Double): Double = if (value < 0) -1.0 else 1.0
        fun finite(value: Double): Double = if (value.isFinite()) value else 0.0
        for (index in 1 until points.size - 1) {
            val h0 = points[index].x - points[index - 1].x
            val h1 = points[index + 1].x - points[index].x
            val s0 = (points[index].y - points[index - 1].y) / h0
            val s1 = (points[index + 1].y - points[index].y) / h1
            val p = (s0 * h1 + s1 * h0) / (h0 + h1)
            slopes[index] = finite((sign(s0) + sign(s1)) * swiftMin(abs(s0), abs(s1), 0.5 * abs(p)))
        }
        fun endSlope(from: ChartPoint, to: ChartPoint, tangent: Double): Double {
            val h = to.x - from.x
            return if (h != 0.0) finite((3 * (to.y - from.y) / h - tangent) / 2) else tangent
        }
        val last = points.size - 1
        slopes[0] = endSlope(points[0], points[1], slopes[1])
        slopes[last] = endSlope(points[last - 1], points[last], slopes[last - 1])
        return (0 until last).map { index ->
            val p1 = points[index]
            val p2 = points[index + 1]
            val third = (p2.x - p1.x) / 3
            ChartPathElement.curve(ChartPoint(p1.x + third, p1.y + third * slopes[index]),
                                   ChartPoint(p2.x - third, p2.y - third * slopes[index + 1]), p2)
        }
    }
}
