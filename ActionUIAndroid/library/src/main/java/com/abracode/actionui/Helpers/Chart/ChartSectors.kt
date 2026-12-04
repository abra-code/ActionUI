package com.abracode.actionui.Helpers.Chart

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.asin
import kotlin.math.atan2
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.tan

/*
 The outline of a SectorMark, without Compose, as Swift Charts draws one (measured on macOS 27): the
 port of ActionUIRendererShared/Sources/Chart/ChartSectors.swift. Angles run clockwise from the top,
 in radians.

 An inset moves a sector's straight edges in, parallel to themselves, so the gap between two sectors
 has parallel sides, and the outer radius stays. It stops at 5% of that radius. Where the edges meet
 before they reach the inner radius the sector ends in a point, on its middle line. Past half a turn
 they cannot meet: they go round the center at the inset's distance, as a hole would. A corner radius
 rounds the corners at the arcs, and stops at 10% of the outer radius, or where a sector is too thin
 or too shallow for it. At the inner arc it stops sooner: short of half a turn at what an outer arc
 of that radius would allow, and from there on at the inner radius less the inset. A point stays
 sharp. A sector of the whole circle has neither.
*/

internal data class ChartSector(
    val center: ChartPoint,
    val inner: Double,
    val outer: Double,
    val start: Double,
    val end: Double,
    val inset: Double = 0.0,
    val corner: Double = 0.0,
)

internal object ChartSectors {
    private const val LARGEST_INSET = 0.05
    private const val LARGEST_CORNER = 0.1
    /** Past this a sector is the whole circle. */
    private const val WHOLE_CIRCLE = 2 * PI - 1e-9
    private const val QUARTER = PI / 2
    /** The longest arc one curve follows, closely enough not to show. */
    private const val LONGEST_PIECE = PI / 4

    /** Empty for a sector too thin to show under its inset. */
    fun outline(sector: ChartSector): List<ChartPathElement> {
        if (!(sector.outer > 0 && sector.end > sector.start)) return emptyList()
        if (sector.end - sector.start >= WHOLE_CIRCLE) return ring(sector)
        return Outline(sector).build()
    }

    private fun ring(sector: ChartSector): List<ChartPathElement> {
        val path = Arcs(sector.center)
        path.arc(sector.outer, 0.0, 2 * PI)
        path.close()
        if (sector.inner > 0) {
            path.arc(sector.inner, 2 * PI, 0.0, moving = true)
            path.close()
        }
        return path.elements
    }

    /** Arcs and lines around a center. */
    private class Arcs(val center: ChartPoint) {
        val elements = mutableListOf<ChartPathElement>()

        fun point(angle: Double, radius: Double, around: ChartPoint? = null): ChartPoint {
            val origin = around ?: center
            return ChartPoint(origin.x + radius * sin(angle), origin.y - radius * cos(angle))
        }

        fun close() {
            elements.add(ChartPathElement.close)
        }

        fun to(point: ChartPoint) {
            elements.add(if (elements.isEmpty()) ChartPathElement.move(point) else ChartPathElement.line(point))
        }

        // `moving` starts a new closed piece, for a ring's hole.
        fun arc(radius: Double, from: Double, end: Double, around: ChartPoint? = null, moving: Boolean = false) {
            val origin = around ?: center
            val first = point(from, radius, origin)
            elements.add(if (moving || elements.isEmpty()) ChartPathElement.move(first) else ChartPathElement.line(first))
            val pieces = maxOf(ceil(abs(end - from) / LONGEST_PIECE).toInt(), 1)
            val step = (end - from) / pieces.toDouble()
            val control = radius * 4 / 3 * tan(step / 4)
            for (piece in 0 until pieces) {
                val a = from + piece.toDouble() * step
                val b = a + step
                val p0 = point(a, radius, origin)
                val p3 = point(b, radius, origin)
                elements.add(ChartPathElement.curve(ChartPoint(p0.x + control * cos(a), p0.y + control * sin(a)),
                                                    ChartPoint(p3.x - control * cos(b), p3.y - control * sin(b)), p3))
            }
        }
    }

    private class Outline(val sector: ChartSector) {
        val inset: Double = swiftMin(swiftMax(sector.inset, 0.0), sector.outer * LARGEST_INSET)
        val half: Double = (sector.end - sector.start) / 2
        val middle: Double = sector.start + half
        val path = Arcs(sector.center)

        // A point `along` a straight edge from the center, and `inset` in from it. Which edge is
        // the sign of `side`: 1 at the start, -1 at the end.
        private fun onEdge(angle: Double, along: Double, side: Double): ChartPoint {
            val base = path.point(angle, along)
            val inward = path.point(angle + side * QUARTER, inset, ChartPoint(0.0, 0.0))
            return ChartPoint(base.x + inward.x, base.y + inward.y)
        }

        private fun angle(point: ChartPoint, around: ChartPoint): Double = atan2(point.x - around.x, around.y - point.y)

        // A corner of a sector turns clockwise, whichever arc it sits on.
        private fun corner(from: ChartPoint, to: ChartPoint, around: ChartPoint, radius: Double) {
            val start = angle(from, around)
            var end = angle(to, around)
            while (end < start) end += 2 * PI
            path.arc(radius, start, end, around)
        }

        fun build(): List<ChartPathElement> {
            val outer = sector.outer
            val inner = swiftMax(sector.inner, if (half < QUARTER) 0.0 else inset)
            val spine = sin(swiftMin(half, QUARTER))
            // Too thin: its edges have crossed before the outer arc.
            if (!(half >= QUARTER || outer * spine > inset)) return emptyList()
            val roundable = swiftMin(swiftMax(sector.corner, 0.0), outer * LARGEST_CORNER, (outer - inner) / 2)
            // Past half a turn every corner has room: spine is 1, and these only bound the arcs.
            val outerCorner = swiftMax(swiftMin(roundable, (outer * spine - inset) / (1 + spine)), 0.0)
            val outerAngle = asin(swiftMin((inset + outerCorner) / (outer - outerCorner), 1.0))
            val hasInner = inner > 0 && inner * spine >= inset
            val innerCorner = if (hasInner) {
                swiftMax(swiftMin(roundable, if (half < QUARTER) (inner * spine - inset) / (1 + spine) else inner - inset), 0.0)
            } else 0.0
            val innerAngle = if (hasInner) asin(swiftMin((inset + innerCorner) / (inner + innerCorner), 1.0)) else 0.0

            if (outerCorner > 0) {
                val center = path.point(sector.start + outerAngle, outer - outerCorner)
                val edge = onEdge(sector.start, (outer - outerCorner) * cos(outerAngle), 1.0)
                corner(edge, path.point(sector.start + outerAngle, outer), center, outerCorner)
            }
            path.arc(outer, sector.start + outerAngle, sector.end - outerAngle)
            if (outerCorner > 0) {
                val center = path.point(sector.end - outerAngle, outer - outerCorner)
                val edge = onEdge(sector.end, (outer - outerCorner) * cos(outerAngle), -1.0)
                corner(path.point(sector.end - outerAngle, outer), edge, center, outerCorner)
            }
            if (hasInner) {
                if (innerCorner > 0) {
                    val center = path.point(sector.end - innerAngle, inner + innerCorner)
                    val edge = onEdge(sector.end, (inner + innerCorner) * cos(innerAngle), -1.0)
                    path.to(edge)
                    corner(edge, path.point(sector.end - innerAngle, inner), center, innerCorner)
                }
                path.arc(inner, sector.end - innerAngle, sector.start + innerAngle)
                if (innerCorner > 0) {
                    val center = path.point(sector.start + innerAngle, inner + innerCorner)
                    val edge = onEdge(sector.start, (inner + innerCorner) * cos(innerAngle), 1.0)
                    corner(path.point(sector.start + innerAngle, inner), edge, center, innerCorner)
                }
            } else {
                path.to(path.point(middle, inset / sin(half)))
            }
            path.close()
            return path.elements
        }
    }
}
