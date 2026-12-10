package com.abracode.actionui.Helpers.Chart

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/*
 Where a mark's annotation goes, as Swift Charts places one. The port of ChartAnnotations.swift
 (measured on macOS 27, ImageRenderer at 2x, a 20 x 10 view beside bars, points and rules):

 - The mark's frame: a bar's or rectangle's rectangle; a point's symbol, 1.5 points larger on each
   side (a point's annotation sits about 5.5 points off its symbol, 4 off a bar); a rule's line,
   without its width; one point of a line or area, where it is plotted; a sector's bounding box,
   and for overlay its centroid (a quarter sector of radius 100: 60 out along its middle).
 - automatic is top for every mark: bars of positive and negative values, vertical and horizontal
   (a negative bar's view is above the bar, over its zero end), points, lines, rules, sectors (a
   sector at the top of a pie puts it above the chart, where it is cut off).
 - spacing, 4 points unless given, lies between the frame and the view: top, bottom, leading and
   trailing put the view outside that edge, centered across it unless an alignment along the edge
   moves it to one end (top, alignment leading: the view's leading edge at the frame's); the corner
   positions are outside both edges; overlay centers it in the frame, an alignment moving it to an
   edge, spacing in from it.
 - What does not fit: without an overflow resolution, or with "disabled", the view stays where it
   goes, drawn past the chart's edges over what is around it (checked in a window on macOS 27; the
   renders above only showed the chart's own bounds); "fit" moves it into the chart ("plot": into
   the plot). padScale is taken as fit (the ports do not widen the scale).
 - Along an axis that scrolls, the chart and the plot that "fit" means are the whole scrolled
   content, not the window shown: a view moves with its mark, out of the window when the mark is,
   and one beside the window's edge is cut off there, by the plot's clip (checked with a scrolling
   date axis on macOS 27). Only a view that would reach past the content's ends is moved in.
*/

/**
 * One annotation of a drawn mark: which instance and which of its annotations, the frame it is
 * placed by and the position "automatic" stands for there.
 */
internal data class ChartAnnotationFrame(
    val instance: Int,
    val ordinal: Int,
    val frame: ChartRect,
    /** Where overlay centers the view, when not the frame's center: a sector's centroid. */
    val center: ChartPoint? = null,
)

internal object ChartAnnotationPlacement {
    const val defaultSpacing = 4.0

    /** How much larger than its symbol a point's frame is, on each side. */
    const val pointMargin = 1.5

    /**
     * The rectangle a view of `size` takes as `annotation` of a mark framed by `frame`, in a chart
     * `chart` with its plot `plot`.
     */
    fun place(
        annotation: ChartAnnotationSpec,
        frame: ChartRect,
        center: ChartPoint? = null,
        size: ChartSize,
        plot: ChartRect,
        chart: ChartRect,
    ): ChartRect {
        val spacing = annotation.spacing?.takeIf { it.isFinite() } ?: defaultSpacing
        val position = if (annotation.position == ChartPosition.automatic) ChartPosition.top else annotation.position
        val alignment = annotation.alignment
        val width = size.width
        val height = size.height
        fun alongX(): Double = when {
            alignment.isLeading -> frame.x
            alignment.isTrailing -> frame.x + frame.width - width
            else -> frame.x + (frame.width - width) / 2
        }
        fun alongY(): Double = when {
            alignment.isTop -> frame.y
            alignment.isBottom -> frame.y + frame.height - height
            else -> frame.y + (frame.height - height) / 2
        }
        val above = frame.y - spacing - height
        val below = frame.y + frame.height + spacing
        val before = frame.x - spacing - width
        val after = frame.x + frame.width + spacing
        var x: Double
        var y: Double
        when (position) {
            ChartPosition.top -> { x = alongX(); y = above }
            ChartPosition.bottom -> { x = alongX(); y = below }
            ChartPosition.leading -> { x = before; y = alongY() }
            ChartPosition.trailing -> { x = after; y = alongY() }
            ChartPosition.topLeading -> { x = before; y = above }
            ChartPosition.topTrailing -> { x = after; y = above }
            ChartPosition.bottomLeading -> { x = before; y = below }
            ChartPosition.bottomTrailing -> { x = after; y = below }
            ChartPosition.overlay, ChartPosition.automatic -> {
                x = (center?.x ?: (frame.x + frame.width / 2)) - width / 2
                y = (center?.y ?: (frame.y + frame.height / 2)) - height / 2
                if (alignment.isLeading) x = frame.x + spacing
                if (alignment.isTrailing) x = frame.x + frame.width - spacing - width
                if (alignment.isTop) y = frame.y + spacing
                if (alignment.isBottom) y = frame.y + frame.height - spacing - height
            }
        }
        val overflow = annotation.overflow
        if (overflow != null) {
            x = fitted(x, width, overflow.x, plot = plot.x to plot.x + plot.width, chart = chart.x to chart.x + chart.width)
            y = fitted(y, height, overflow.y, plot = plot.y to plot.y + plot.height, chart = chart.y to chart.y + chart.height)
        }
        return ChartRect(x, y, width, height)
    }

    /**
     * The box around a sector: its arc's ends, the points where it crosses an axis, and the
     * center or its inner arc's ends.
     */
    fun bounds(sector: ChartSector): ChartRect {
        fun point(angle: Double, radius: Double): ChartPoint =
            ChartPoint(sector.center.x + radius * sin(angle), sector.center.y - radius * cos(angle))
        val points = mutableListOf(point(sector.start, sector.outer), point(sector.end, sector.outer))
        if (sector.inner > 0) {
            points.add(point(sector.start, sector.inner))
            points.add(point(sector.end, sector.inner))
        } else {
            points.add(sector.center)
        }
        var quarter = swiftRoundedUp(sector.start / (PI / 2)) * (PI / 2)
        while (quarter < sector.end) {
            points.add(point(quarter, sector.outer))
            quarter += PI / 2
        }
        val xs = points.map { it.x }
        val ys = points.map { it.y }
        val minX = xs.swiftMinOrNull() ?: sector.center.x
        val minY = ys.swiftMinOrNull() ?: sector.center.y
        return ChartRect(minX, minY, (xs.swiftMaxOrNull() ?: minX) - minX, (ys.swiftMaxOrNull() ?: minY) - minY)
    }

    /**
     * A sector's centroid: 2/3 (R^3 - r^3) / (R^2 - r^2) sin(a/2) / (a/2) out along its middle, for
     * an angle a between radii r and R.
     */
    fun centroid(sector: ChartSector): ChartPoint {
        val angle = sector.end - sector.start
        val middle = (sector.start + sector.end) / 2
        val outer = sector.outer
        val inner = sector.inner
        if (!(angle > 0 && outer > inner)) return sector.center
        val radial = 2.0 / 3 * (outer * outer * outer - inner * inner * inner) / (outer * outer - inner * inner)
        val distance = radial * sin(angle / 2) / (angle / 2)
        return ChartPoint(sector.center.x + distance * sin(middle), sector.center.y - distance * cos(middle))
    }

    private fun fitted(
        start: Double,
        length: Double,
        strategy: ChartOverflowResolution.Strategy,
        plot: Pair<Double, Double>,
        chart: Pair<Double, Double>,
    ): Double {
        val bounds = when (strategy) {
            is ChartOverflowResolution.Strategy.automatic, is ChartOverflowResolution.Strategy.disabled -> return start
            is ChartOverflowResolution.Strategy.fit, is ChartOverflowResolution.Strategy.padScale -> chart
            is ChartOverflowResolution.Strategy.fitTo -> when (strategy.boundary) {
                ChartOverflowResolution.Boundary.chart, ChartOverflowResolution.Boundary.automatic -> chart
                ChartOverflowResolution.Boundary.plot -> plot
            }
        }
        // Larger than the room: its leading or top edge at the room's.
        if (!(length < bounds.second - bounds.first)) return bounds.first
        return swiftMin(swiftMax(start, bounds.first), bounds.second - length)
    }
}

/**
 * The plot and the chart that an annotation's overflow resolution fits its view into: along an axis
 * that scrolls, stretched over the whole scrolled content, so that a view goes with its mark instead
 * of being held in the window shown.
 */
internal val ChartGeometry.annotationBounds: Pair<ChartRect, ChartRect>
    get() {
        var plot = plot
        var chart = chart
        xScroll?.let { beyond(it, x) }?.let { (before, after) ->
            plot = plot.copy(x = plot.x - before, width = plot.width + before + after)
            chart = chart.copy(x = chart.x - before, width = chart.width + before + after)
        }
        yScroll?.let { beyond(it, y) }?.let { (before, after) ->
            plot = plot.copy(y = plot.y - before, height = plot.height + before + after)
            chart = chart.copy(y = chart.y - before, height = chart.height + before + after)
        }
        return plot to chart
    }

/**
 * How far, in points, a scrolled axis's content reaches past the window shown: before it (toward
 * lower coordinates) and after it. The window is placed as placeScrolled places it, from the
 * domain's low end as the axis runs unreversed (pointsPerUnit's way): a reversed scale's start is
 * the high end, and its window is not where its own math puts `leading`.
 */
private fun beyond(window: ChartScrollWindow, scale: ChartAxisScale): Pair<Double, Double>? {
    val low = if ((scale.end - scale.start) * window.pointsPerUnit >= 0) scale.start else scale.end
    val shownStart = low + (window.leading - window.lo) * window.pointsPerUnit
    val shownEnd = shownStart + window.visible * window.pointsPerUnit
    val before = swiftMin(shownStart, shownEnd) - swiftMin(scale.start, scale.end)
    val after = swiftMax(scale.start, scale.end) - swiftMax(shownStart, shownEnd)
    if (!before.isFinite() || !after.isFinite()) return null
    return swiftMax(before, 0.0) to swiftMax(after, 0.0)
}
