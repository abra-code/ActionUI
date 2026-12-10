package com.abracode.actionui.Helpers.Chart

import kotlin.math.ceil

/*
 Lays out a chart for a size: its marks, axes and gridlines as drawing primitives in points. The
 port of ActionUIRendererShared/Sources/Chart/ChartLayout.swift. No Compose here: text is measured
 and formatted through ChartTextMetrics, so a test checks the geometry as numbers, and the Compose
 drawer only draws the primitives.

 The goal is a chart comparable to Swift Charts, not a copy (Documentation/Schemas/Chart.md lists the
 differences). Swift Charts' look, as drawn on macOS 27, is written down beside the code that follows
 it. This file works out the room around the plot and puts each part in place; the parts are in
 ChartLayoutStacks, Axes, AxisMarks, Legend, PlotStyle, and for marks Marks, Position, Bars, Lines
 and Sectors.

 An axis title sits outside the labels, 8 points off: an x title at the bottom and leading along
 the plot, a y title at the top and trailing along the whole chart, or leading on an axis with
 its labels there. On the leading or trailing side either is turned to run along the plot,
 centered unless aligned top or bottom. Two titles on one side do not stack, each is its own
 spacing off.

 Swift's ChartLayout extensions are Kotlin extension functions on ChartLayout, one file each, and
 the nested types they declare are top-level types with a Chart prefix (ChartStacked, ChartExtent,
 ChartLayoutAxis, ChartAxisGroup, ChartLegend, ChartPlotStyle).
*/

/** Text as the renderer measures and formats it. */
internal class ChartTextMetrics(
    val size: (String) -> ChartSize,
    /** A number with this many decimals. */
    val number: (Double, Int) -> String,
    /** A number in an axis's own format. */
    val formatted: (Double, NumberFormatSpec) -> String,
    /** A date by a skeleton. */
    val date: (ChartDate, String) -> String,
)

/**
 * Where a laid-out chart's plot is and how its axes map values onto it, so a place in the chart
 * reads back as a value (a selection).
 */
/**
 * The defaults Swift Charts draws with that differ between the platforms it runs on: macOS for the
 * desktop renderers, iOS for Android (measured on macOS 27.2 and the iOS 27.2 simulator).
 */
internal data class ChartLayoutDefaults(
    /**
     * The dash of the default x gridlines and ticks, of category band edges, and of an AxisMarks'
     * own AxisGridLine without a stroke: 3 points on and 3 off on macOS 27 (6 pixels each at 2x),
     * 2 and 2 on iOS 27.
     */
    val gridDash: List<Double>,
) {
    companion object {
        val macOS = ChartLayoutDefaults(gridDash = listOf(3.0, 3.0))
        val iOS = ChartLayoutDefaults(gridDash = listOf(2.0, 2.0))
    }
}

internal data class ChartGeometry(
    val plot: ChartRect = ChartRect(0.0, 0.0, 0.0, 0.0),
    val x: ChartAxisScale = ChartAxisScale(),
    val y: ChartAxisScale = ChartAxisScale(),
    val hasSectors: Boolean = false,
    /** The windows of the axes that scroll. */
    val xScroll: ChartScrollWindow? = null,
    val yScroll: ChartScrollWindow? = null,
    /**
     * Where the marks' annotations go (ChartAnnotationPlacement places each view by its frame),
     * and the chart's own bounds.
     */
    val annotations: List<ChartAnnotationFrame> = emptyList(),
    val chart: ChartRect = ChartRect(0.0, 0.0, 0.0, 0.0),
)

internal class ChartLayout(
    val spec: ChartSpec,
    val marks: ChartResolvedMarks,
    val styles: ChartStyleMap,
    val metrics: ChartTextMetrics,
    val width: Double,
    val height: Double,
    val defaults: ChartLayoutDefaults = ChartLayoutDefaults.macOS,
    /** The leading edges of the scrolling axes' windows so far (ChartScrollWindow), null the first time. */
    val scroll: Pair<Double?, Double?> = null to null,
) {
    companion object {
        // Swift Charts' order for series, in ActionUI's named colors.
        val seriesColors: List<ColorSpec> = listOf(
            ColorSpec.named(ColorName.blue), ColorSpec.named(ColorName.green), ColorSpec.named(ColorName.orange),
            ColorSpec.named(ColorName.purple), ColorSpec.named(ColorName.red), ColorSpec.named(ColorName.cyan),
            ColorSpec.named(ColorName.yellow),
        )
        // Half of .tertiary on both Apple platforms: 0.152 of the text color on macOS (black at 0.129 against
        // 0.847), 0.149 on iOS (measured on macOS 27.2 and the iOS 27.2 simulator).
        val gridInk: ChartInk = ChartInk.text(0.15)
        val labelInk: ChartInk = ChartInk.text(0.6)
        val defaultLine = ChartStroke(lineWidth = 2.0, lineCap = ChartLineCap.round, lineJoin = ChartLineJoin.round)

        // A scrolling date axis's spacing of ticks along the domain drawn at the window's scale
        // (ChartLayoutScroll.kt): a date label on x is wide; on y it needs only its height and some air.
        const val pointsPerDateTick = 80.0
        const val pointsPerYDateTick = 20.0

        // From the plot's edge to the labels.
        const val labelGap = 4.0
        private const val titleGap = 8.0

        fun primitives(spec: ChartSpec, marks: ChartResolvedMarks, width: Double, height: Double, metrics: ChartTextMetrics): List<ChartPrimitive> =
            laidOut(spec, marks, width, height, metrics).first

        /** The primitives, and where the plot and its scales ended up. */
        fun laidOut(
            spec: ChartSpec,
            marks: ChartResolvedMarks,
            width: Double,
            height: Double,
            metrics: ChartTextMetrics,
            scroll: Pair<Double?, Double?> = null to null,
            defaults: ChartLayoutDefaults = ChartLayoutDefaults.macOS,
        ): Pair<List<ChartPrimitive>, ChartGeometry> =
            ChartLayout(spec, marks, ChartStyleMap(spec, marks), metrics, width, height, defaults, scroll).layout()
    }

    private fun layout(): Pair<List<ChartPrimitive>, ChartGeometry> {
        val stacks = stacks()
        val extents = extents(stacks)
        val lineHeight = metrics.size("0").height
        val hasSectors = marks.instances.any { it.mark.kind == ChartMarkKind.SectorMark }

        // The y labels' width sets the plot's width, which sets the x ticks; the height is known
        // first. An x axis's kind and edges decide the room around the plot.
        val hasX = !hasSectors && !axis(extents.first, spec.x).isEmpty
        val unplacedY = axis(extents.second, spec.y)
        val hasY = !hasSectors && !unplacedY.isEmpty
        val yBands = unplacedY.scale.kind is ChartAxisScale.Kind.bands
        val xRows = if (hasX) labelEdges(spec.x, isX = true) else emptySet()
        val rowHeight = xLabelRowHeight
        // Labels of bands take no room, so they do not count as labels on the leading edge.
        val leadingLabels = !yBands && labelEdges(spec.y, isX = false) == setOf(ChartAxisMarkPosition.leading)
        var legend = legend(lineHeight)
        val legendLeading = legend?.room(ChartLegend.Place.leading) ?: 0.0
        val legendTrailing = legend?.room(ChartLegend.Place.trailing) ?: 0.0
        val titles = listOfNotNull(title(spec.x, isX = true, leadingLabels = false), title(spec.y, isX = false, leadingLabels = leadingLabels))

        // Two titles on an edge share it, and a spacing past the title's size takes no room back.
        fun titleRoom(edge: ChartAxisMarkPosition): Double =
            titles.filter { it.edge == edge }.map { swiftMax(0.0, lineHeight + it.spacing) }.swiftMaxOrNull() ?: 0.0

        val topTicks = if (hasX) tickRoom(spec.x, isX = true, ChartAxisMarkPosition.top) else 0.0
        val bottomTicks = if (hasX) tickRoom(spec.x, isX = true, ChartAxisMarkPosition.bottom) else 0.0
        val xLabelsTop = (if (ChartAxisMarkPosition.top in xRows) rowHeight else 0.0) + topTicks
        val xLabelsBottom = (if (ChartAxisMarkPosition.bottom in xRows) rowHeight else 0.0) + bottomTicks
        // No room above the plot for the top y label, which is centered on the top gridline and reaches half
        // a line above the chart: Swift Charts lets it out of the chart's frame, for bands and numbers alike
        // (measured on macOS 27: the plot starts at the frame's top, the label's ink 4 points above it).
        val top = xLabelsTop + titleRoom(ChartAxisMarkPosition.top) + (legend?.room(ChartLegend.Place.top) ?: 0.0)
        val bottom = xLabelsBottom + titleRoom(ChartAxisMarkPosition.bottom) + (legend?.room(ChartLegend.Place.bottom) ?: 0.0)
        val plotHeight = swiftMax(height - top - bottom, 1.0)
        val yAxis = axis(extents.second, spec.y)
        val scrolls = if (hasSectors) ChartAxes.none else spec.scroll.axes
        var yWindow = if (ChartAxes.vertical in scrolls) {
            scrollWindow(yAxis, spec.scroll.yLength, spec.scroll.initialY, scroll.second, plotLength = plotHeight, pointsPerTick = pointsPerYDateTick)
        } else {
            null
        }
        var yGroups = if (hasSectors) emptyList() else groups(spec.y, yAxis, isX = false, window = yWindow)

        fun room(edge: ChartAxisMarkPosition): Double {
            // Labels of bands sit in the plot and take none.
            val labeled = if (yBands) emptyList() else yGroups.filter { it.edge == edge && it.label != null }
            val widest = labeled.flatMap { it.ticks }.map { metrics.size(it.label).width }.swiftMaxOrNull() ?: 0.0
            // The gap to the plot, then the widest label rounded up to a whole point, as an x label row
            // (measured on macOS 27.2 and iOS 27.2: 4 + ceil of the widest label's frame).
            return (if (widest > 0) labelGap + ceil(widest) else 0.0) + (if (hasY) tickRoom(spec.y, isX = false, edge, bands = yBands) else 0.0)
        }

        val yLabelsLeading = room(ChartAxisMarkPosition.leading)
        val yLabelsTrailing = room(ChartAxisMarkPosition.trailing)
        val leading = yLabelsLeading + titleRoom(ChartAxisMarkPosition.leading) + legendLeading
        val trailing = yLabelsTrailing + titleRoom(ChartAxisMarkPosition.trailing) + legendTrailing
        val plotWidth = swiftMax(width - leading - trailing, 1.0)
        val xAxis = axis(extents.first, spec.x)
        var xWindow = if (ChartAxes.horizontal in scrolls) {
            scrollWindow(xAxis, spec.scroll.xLength, spec.scroll.initialX, scroll.first, plotLength = plotWidth, pointsPerTick = pointsPerDateTick)
        } else {
            null
        }
        var xGroups = if (hasSectors) emptyList() else groups(spec.x, xAxis, isX = true, window = xWindow)

        val style = ChartPlotStyle(spec.plotStyle)
        val frame = style.framed(ChartRect(leading, top, plotWidth, plotHeight))
        val plot = style.padded(frame)
        legend = legend?.fitted(overPlot = frame)
        val xWindowSoFar = xWindow
        if (xWindowSoFar != null) {
            xWindow = placeScrolled(xAxis, spec.x, xWindowSoFar, from = plot.x, to = plot.x + plot.width)
            xGroups = ticksInView(xGroups, xAxis.scale, low = plot.x, high = plot.x + plot.width)
        } else {
            place(xAxis, spec.x, from = plot.x, to = plot.x + plot.width)
        }
        // Numbers rise up the axis; bands and dates read from the top (measured on macOS 27).
        val yFrom: Double
        val yTo: Double
        when (yAxis.scale.kind) {
            is ChartAxisScale.Kind.bands, is ChartAxisScale.Kind.dates -> {
                yFrom = plot.y
                yTo = plot.y + plot.height
            }
            else -> {
                yFrom = plot.y + plot.height
                yTo = plot.y
            }
        }
        val yWindowSoFar = yWindow
        if (yWindowSoFar != null) {
            yWindow = placeScrolled(yAxis, spec.y, yWindowSoFar, from = yFrom, to = yTo)
            yGroups = ticksInView(yGroups, yAxis.scale, low = plot.y, high = plot.y + plot.height)
        } else {
            place(yAxis, spec.y, from = yFrom, to = yTo)
        }

        val primitives = mutableListOf<ChartPrimitive>()
        for (group in yGroups) appendYGroup(group, yAxis.scale, plot, lineHeight, primitives)
        for (group in xGroups) appendXGroup(group, xAxis.scale, plot, primitives)
        val outerTop = plot.y - xLabelsTop
        val outerBottom = plot.y + plot.height + xLabelsBottom
        val outerLeading = plot.x - yLabelsLeading
        val outerTrailing = plot.x + plot.width + yLabelsTrailing
        for (title in titles) {
            // An x title runs along the plot and a y title along the chart inside any legend, its
            // ends moved as far as a plot style moved the plot's (measured on macOS 27).
            val start = if (title.isX) plot.x else plot.x - leading + legendLeading
            val end = if (title.isX) plot.x + plot.width else width - legendTrailing + ((plot.x + plot.width) - (leading + plotWidth))
            val across = start + (end - start) * title.along
            // A turned title is placed by its center: its ends line up with the plot's.
            val along = plot.y + plot.height * title.along + metrics.size(title.text).width * (0.5 - title.along)
            when (title.edge) {
                ChartAxisMarkPosition.top -> primitives.add(
                    ChartPrimitive.text(title.text, ChartPoint(across, outerTop - title.spacing), ChartPoint(title.along, 1.0), labelInk),
                )
                ChartAxisMarkPosition.bottom -> primitives.add(
                    ChartPrimitive.text(title.text, ChartPoint(across, outerBottom + title.spacing), ChartPoint(title.along, 0.0), labelInk),
                )
                ChartAxisMarkPosition.leading -> primitives.add(
                    ChartPrimitive.turnedText(title.text, ChartPoint(outerLeading - title.spacing - lineHeight / 2, along), 90.0, labelInk),
                )
                ChartAxisMarkPosition.trailing -> primitives.add(
                    ChartPrimitive.turnedText(title.text, ChartPoint(outerTrailing + title.spacing + lineHeight / 2, along), 90.0, labelInk),
                )
                ChartAxisMarkPosition.automatic -> {}
            }
        }
        // A label's row is the room under the band's top line (measured on macOS 27: it follows the font).
        val bandLabelRow = if (yBands && labelEdges(spec.y, isX = false).isNotEmpty()) lineHeight + labelGap else 0.0
        // A scrolling chart's marks stop at the plot.
        var layer = style.layer(frame)
        if (xWindow != null || yWindow != null) {
            layer = layer?.copy(clips = true) ?: ChartPlotLayer(frame, 0.0, 1.0, true)
        }
        if (layer != null) {
            primitives.add(ChartPrimitive.beginPlot(layer))
            style.background?.let { primitives.add(ChartPrimitive.roundedFill(frame, layer.radius, ChartInk.color(it))) }
        }
        val annotations = mutableListOf<ChartAnnotationFrame>()
        appendMarks(stacks, xAxis.scale, yAxis.scale, plot, bandLabelRow, primitives, annotations)
        if (layer != null) primitives.add(ChartPrimitive.endPlot(layer))
        style.border?.let { primitives.add(ChartPrimitive.border(frame, it.first, it.second)) }
        val area = ChartRect(frame.x - leading, frame.y - top, leading + frame.width + trailing, top + frame.height + bottom)
        legend?.append(primitives, area = area, plot = frame)
        return primitives.filter { it.isDrawable } to ChartGeometry(
            plot = plot, x = xAxis.scale, y = yAxis.scale, hasSectors = hasSectors, xScroll = xWindow, yScroll = yWindow,
            annotations = annotations, chart = ChartRect(0.0, 0.0, width, height),
        )
    }

    /** An axis title, resolved: `along` is how far along its side it sits, 0 at the start. */
    private data class AxisTitle(
        val text: String,
        val isX: Boolean,
        val edge: ChartAxisMarkPosition,
        val along: Double,
        val spacing: Double,
    )

    // On the leading or trailing side only the vertical part of an alignment counts, and on the top
    // or bottom only the horizontal part (measured on macOS 27, for both axes).
    private fun title(spec: ChartAxisSpec, isX: Boolean, leadingLabels: Boolean): AxisTitle? {
        val text = spec.label ?: return null
        val edge = when (spec.labelPosition) {
            ChartPosition.top -> ChartAxisMarkPosition.top
            ChartPosition.bottom -> ChartAxisMarkPosition.bottom
            ChartPosition.leading -> ChartAxisMarkPosition.leading
            ChartPosition.trailing -> ChartAxisMarkPosition.trailing
            else -> if (isX) ChartAxisMarkPosition.bottom else ChartAxisMarkPosition.top
        }
        val alignment = spec.labelAlignment
        val along = if (edge == ChartAxisMarkPosition.leading || edge == ChartAxisMarkPosition.trailing) {
            if (alignment?.isTop == true) 0.0 else if (alignment?.isBottom == true) 1.0 else 0.5
        } else if (alignment != null) {
            if (alignment.isLeading) 0.0 else if (alignment.isTrailing) 1.0 else 0.5
        } else {
            if (isX || leadingLabels) 0.0 else 1.0
        }
        return AxisTitle(text, isX, edge, along, spec.labelSpacing ?: titleGap)
    }
}

/** Swift's `Sequence.max()` on Doubles: a later value replaces the result only when the result is less (Kotlin's maxOrNull returns NaN on any NaN). */
internal fun Iterable<Double>.swiftMaxOrNull(): Double? {
    val iterator = iterator()
    if (!iterator.hasNext()) return null
    var result = iterator.next()
    while (iterator.hasNext()) {
        val value = iterator.next()
        if (result < value) result = value
    }
    return result
}

/** Swift's `Sequence.min()` on Doubles: a later value replaces the result only when it is less. */
internal fun Iterable<Double>.swiftMinOrNull(): Double? {
    val iterator = iterator()
    if (!iterator.hasNext()) return null
    var result = iterator.next()
    while (iterator.hasNext()) {
        val value = iterator.next()
        if (value < result) result = value
    }
    return result
}
