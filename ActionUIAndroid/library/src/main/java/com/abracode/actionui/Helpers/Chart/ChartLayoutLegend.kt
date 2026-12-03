package com.abracode.actionui.Helpers.Chart

/*
 A chart's legend, from what ChartStyleMap lists. The port of ChartLayout+Legend.swift.

 A legend shows the names of the color scale's domain, or without one those of the series a {"by"}
 color makes, a dot and a name each, in that order, and then those of a symbol or line style or size
 scale, and a color scale over numbers or dates as a bar (ChartStyleMap). A series outside a domain
 is not listed. A color domain alone is enough, even over marks of a fixed color, and with no names
 there is no legend, however visible it is asked to be. It takes room outside everything else, at
 the bottom unless told otherwise, starting at the chart's own edge and in columns that line up. A
 plot style's frame centers the plot and all around it, and the legend stays with them. Across, it
 fills rows; at a side it fills columns as high as the chart. A name that does not fit is not
 shortened, and one too long for a side leaves the plot a point wide. The overlay position sits on
 the plot at its top trailing corner and the corner positions at its top leading corner, taking no
 room and wrapping inside the plot.
*/

private const val legendDateTicks = 4

internal fun ChartLayout.legend(lineHeight: Double): ChartLegend? {
    if (spec.legendVisibility == ChartVisibility.hidden) return null
    val place = ChartLegend.Place.of(spec.legendPosition)
    val styled = styles.legendEntries(metrics.number) { lo, hi ->
        dateLabels(listOf(lo, hi), ChartDates.stride(lo, hi, legendDateTicks).unit, countingLast = true)
    }
    val entries = styled.map { style -> ChartLegend.Entry(style, lineHeight, place.fillsDown) { metrics.size(it).width } }
    if (entries.isEmpty()) return null
    return ChartLegend(place, entries, lineHeight, width, height)
}

/** A chart's legend, sized and laid out in a grid (measured on macOS 27). */
internal class ChartLegend(
    private val place: Place,
    private val entries: List<Entry>,
    private val lineHeight: Double,
    width: Double,
    height: Double,
) {
    enum class Place {
        top, bottom, leading, trailing, overPlotLeading, overPlotTrailing;

        /** Rows fill first across the chart, columns first at a side. */
        val fillsDown: Boolean get() = this == leading || this == trailing

        companion object {
            fun of(position: ChartPosition): Place = when (position) {
                ChartPosition.automatic, ChartPosition.bottom -> bottom
                ChartPosition.top -> top
                ChartPosition.leading -> leading
                ChartPosition.trailing -> trailing
                ChartPosition.overlay -> overPlotTrailing
                ChartPosition.topLeading, ChartPosition.topTrailing, ChartPosition.bottomLeading, ChartPosition.bottomTrailing -> overPlotLeading
            }
        }
    }

    class Entry(val style: ChartLegendEntry, lineHeight: Double, down: Boolean, measure: (String) -> Double) {
        val width: Double
        val height: Double
        /** How far a bar across the chart starts in: half its first label, which stays inside. */
        val barStart: Double
        val sampleLength: Double = style.side?.let { it + sizedSampleEnds } ?: sample
        val textStart: Double = if (style.stroke == null) (style.side ?: dot) + dotGap else sampleLength + sampleGap

        init {
            val bar = style.bar
            if (bar == null) {
                height = swiftMax(lineHeight, style.side ?: 0.0)
                barStart = 0.0
                width = textStart + measure(style.name)
            } else {
                val labels = bar.ticks.map { (_, label) -> measure(label) }
                val beside = barThickness + barTick + barLabelGap
                barStart = if (down) 0.0 else (labels.firstOrNull() ?: 0.0) / 2
                width = if (down) beside + (labels.swiftMaxOrNull() ?: 0.0) else barStart + barLength + (labels.lastOrNull() ?: 0.0) / 2
                height = if (down) barLength + lineHeight else beside + lineHeight
            }
        }
    }

    private val down: Boolean = place.fillsDown
    private val rows: Int
    private val columnWidths: List<Double>
    private val rowHeights: List<Double>

    init {
        val columns: Int
        if (down) {
            rows = rowsFitting(entries, height)
            columns = (entries.size + rows - 1) / rows
        } else {
            columns = columnsFitting(entries, width)
            rows = (entries.size + columns - 1) / columns
        }
        columnWidths = widths(entries, columns, down, rows)
        rowHeights = heights(entries, columns, down, rows)
    }

    companion object {
        private const val dot = 8.0
        private const val dotGap = 5.0
        private const val columnGap = 8.0
        private const val rowGap = 8.0

        /**
         * A line's sample runs the whole of its room, and its caps past that; with a size scale it
         * runs past the symbol's box instead, however small (measured on macOS 27).
         */
        private const val sample = 16.0
        private const val sizedSampleEnds = 10.0
        private const val sampleGap = 5.0

        /** A color bar and the ticks past it, then a small gap to their labels. */
        private const val barLength = 120.0
        private const val barThickness = 12.0
        private const val barTick = 4.0
        private const val barLabelGap = 2.0
        private val barTickInk: ChartInk = ChartInk.text(0.25)

        /** From a legend across the chart to what it shares an edge with, and from one at a side. */
        private const val acrossGap = 4.0
        private const val sideGap = 8.0
        private const val plotInset = 8.0

        // As many as every column holds, each counted by its own entries' heights, down to a single
        // row. Rows then line up, so a tall entry can still push others past the edge (measured on
        // macOS 27).
        private fun rowsFitting(entries: List<Entry>, height: Double): Int {
            var rows = 0
            var used = 0.0
            for (entry in entries) {
                val next = used + (if (rows > 0) rowGap else 0.0) + entry.height
                if (rows > 0 && next > height) break
                used = next
                rows += 1
            }
            fun fits(rows: Int): Boolean = (entries.indices step rows).all { start ->
                val column = entries.subList(start, minOf(start + rows, entries.size))
                column.fold(0.0) { sum, entry -> sum + entry.height } + rowGap * (column.size - 1).toDouble() <= height
            }
            while (rows > 1 && !fits(rows)) rows -= 1
            return maxOf(rows, 1)
        }

        // Apple takes as many as fit the row as they come, then lines them up, which can push the
        // last past the edge. Here the columns stop where the lined up grid still fits.
        private fun columnsFitting(entries: List<Entry>, width: Double): Int {
            var columns = 0
            var used = 0.0
            for (entry in entries) {
                val next = used + (if (columns > 0) columnGap else 0.0) + entry.width
                if (columns > 0 && next > width) break
                used = next
                columns += 1
            }
            while (columns > 1 && total(widths(entries, columns, down = false, rows = 0)) > width) columns -= 1
            return maxOf(columns, 1)
        }

        private fun widths(entries: List<Entry>, columns: Int, down: Boolean, rows: Int): List<Double> {
            val widths = MutableList(columns) { 0.0 }
            for ((index, entry) in entries.withIndex()) {
                val column = if (down) index / rows else index % columns
                widths[column] = swiftMax(widths[column], entry.width)
            }
            return widths
        }

        private fun heights(entries: List<Entry>, columns: Int, down: Boolean, rows: Int): List<Double> {
            val heights = MutableList(rows) { 0.0 }
            for ((index, entry) in entries.withIndex()) {
                val row = if (down) index % rows else index / columns
                heights[row] = swiftMax(heights[row], entry.height)
            }
            return heights
        }

        private fun total(widths: List<Double>): Double = widths.fold(0.0) { sum, width -> sum + width } + columnGap * maxOf(widths.size - 1, 0).toDouble()
    }

    private val size: ChartSize
        get() = ChartSize(total(columnWidths), rowHeights.fold(0.0) { sum, height -> sum + height } + rowGap * (rows - 1).toDouble())

    /** What it takes from the plot on the edge it sits at, and nothing on any other. */
    fun room(edge: Place): Double {
        if (edge != place) return 0.0
        return when (place) {
            Place.top, Place.bottom -> size.height + acrossGap
            Place.leading, Place.trailing -> size.width + sideGap
            Place.overPlotLeading, Place.overPlotTrailing -> 0.0
        }
    }

    /** Over the plot it wraps inside it, which takes the plot's size, and that takes no room. (Swift's mutating fit(overPlot:).) */
    fun fitted(overPlot: ChartRect): ChartLegend {
        if (place != Place.overPlotLeading && place != Place.overPlotTrailing) return this
        return ChartLegend(place, entries, lineHeight, overPlot.width - plotInset * 2, overPlot.height)
    }

    /**
     * `area` holds the plot and all around it: the chart, unless a frame sized the plot or
     * what it holds does not fit. `plot` is the plot's frame, before any padding.
     */
    fun append(primitives: MutableList<ChartPrimitive>, area: ChartRect, plot: ChartRect) {
        var originX = area.x
        var originY = area.y
        when (place) {
            Place.top, Place.leading -> {}
            Place.bottom -> originY = area.y + area.height - size.height
            Place.trailing -> originX = area.x + area.width - size.width
            Place.overPlotLeading -> {
                originX = plot.x + plotInset
                originY = plot.y + plotInset
            }
            Place.overPlotTrailing -> {
                originX = plot.x + plot.width - plotInset - size.width
                originY = plot.y + plotInset
            }
        }
        val columnStarts = mutableListOf<Double>()
        var start = originX
        for (width in columnWidths) {
            columnStarts.add(start)
            start += width + columnGap
        }
        val rowTops = mutableListOf<Double>()
        var top = originY
        for (height in rowHeights) {
            rowTops.add(top)
            top += height + rowGap
        }
        for ((index, entry) in entries.withIndex()) {
            val column = if (down) index / rows else index % columnWidths.size
            val row = if (down) index % rows else index / columnWidths.size
            val middle = rowTops[row] + rowHeights[row] / 2
            val x = columnStarts[column]
            val bar = entry.style.bar
            if (bar != null) {
                append(bar, entry, x, middle - entry.height / 2, primitives)
                continue
            }
            entry.style.stroke?.let { stroke ->
                primitives.add(ChartPrimitive.line(ChartPoint(x, middle), ChartPoint(x + entry.sampleLength, middle), entry.style.ink, stroke))
            }
            val side = entry.style.side ?: dot
            val symbol = entry.style.symbol
            if (symbol != null && side > 0) {
                val center = x + (if (entry.style.stroke == null) side else entry.sampleLength) / 2
                primitives.add(ChartPrimitive.symbol(symbol, ChartPoint(center, middle), side, entry.style.ink))
            }
            primitives.add(ChartPrimitive.text(entry.style.name, ChartPoint(x + entry.textStart, middle), ChartPoint(0.0, 0.5), ChartLayout.labelInk))
        }
    }

    // Down the chart's side it runs from the top, half a label in, with its labels past its ticks.
    private fun append(bar: ChartLegendBar, entry: Entry, x: Double, top: Double, primitives: MutableList<ChartPrimitive>) {
        val tickStroke = ChartStroke(lineWidth = 1.0)
        if (down) {
            val start = top + lineHeight / 2
            val tickStart = x + barThickness
            val tickEnd = tickStart + barTick
            primitives.add(ChartPrimitive.gradientBar(ChartRect(x, start, barThickness, barLength), bar.stops, true))
            for ((offset, label) in bar.ticks) {
                val y = start + offset * barLength
                primitives.add(ChartPrimitive.line(ChartPoint(tickStart, y), ChartPoint(tickEnd, y), barTickInk, tickStroke))
                primitives.add(ChartPrimitive.text(label, ChartPoint(tickEnd + barLabelGap, y), ChartPoint(0.0, 0.5), ChartLayout.labelInk))
            }
        } else {
            val start = x + entry.barStart
            val tickStart = top + barThickness
            val tickEnd = tickStart + barTick
            primitives.add(ChartPrimitive.gradientBar(ChartRect(start, top, barLength, barThickness), bar.stops, false))
            for ((offset, label) in bar.ticks) {
                val tickX = start + offset * barLength
                primitives.add(ChartPrimitive.line(ChartPoint(tickX, tickStart), ChartPoint(tickX, tickEnd), barTickInk, tickStroke))
                primitives.add(ChartPrimitive.text(label, ChartPoint(tickX, tickEnd + barLabelGap), ChartPoint(0.5, 0.0), ChartLayout.labelInk))
            }
        }
    }
}
