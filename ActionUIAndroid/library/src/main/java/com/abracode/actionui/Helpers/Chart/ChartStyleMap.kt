package com.abracode.actionui.Helpers.Chart

import kotlin.math.PI
import kotlin.math.sqrt

/*
 What a chart's style scales come to over its marks: the names on each, what a name draws, and the
 legend's entries (measured on macOS 27). The port of ActionUIRendererShared/Sources/Chart/
 ChartStyleMap.swift.

 A color scale has names from its domain alone. A symbol or line style scale needs a mark wearing
 its {"by"}, and a domain then is the whole list: a value outside it draws in the first automatic
 style, whatever range is given. Only points and lines wear a symbol's, and only lines and rules a
 line style's. Symbols come in one order of seven, or of five once any line wears a symbol. Scales
 over the same names share their legend entries, however they were reached; others follow in the
 order color, symbol, line style, size. An entry without a color is the first series color, even
 over marks of a fixed one.

 A {"by"} over numbers or dates is a scale of its own kind:
 - A color runs along a gradient over the data's lowest and highest, or a domain, and stops at its
   ends. Without a range the gradient is the first series color from nearly clear to full. Named
   colors make bins of one width and no legend. Its legend is a bar over that span widened to
   whole steps (0 only if a step lands there), so the bar can run on past the gradient's end, and a
   date's over its own span, labeled at its two ends: Apple writes seconds there, and a bar this
   short has room for little more. A single value sits halfway and has no bar. The bar comes after
   all other entries.
 - A size is an area in line with the value, over 0 and the data's highest, or a domain, onto 0 to
   1200 or a range, and no end stops it. A category takes its place among the names, the first
   drawing nothing, and one outside a domain is the default size. Its legend is a circle at each
   tick of the same automatic axis that has an area, and a single value has none. A size changes
   points, and a line's symbols where they are a {"by"} too; a line lists it either way.
 - A line style is a width, 0 to 5 over the data's lowest and highest, so the lowest does not show,
   with no legend. A single value is halfway.
 - A symbol has no such scale: a point is a circle and a line has none, with no legend.
*/

internal data class ChartLegendEntry(
    val name: String,
    val ink: ChartInk,
    /** What it shows: a symbol, a sample of a line, or a symbol on one. */
    val symbol: ChartSymbol? = null,
    val stroke: ChartStroke? = null,
    /** A symbol's own box, where a size scale sets one. */
    val side: Double? = null,
    /** In place of all the rest. */
    val bar: ChartLegendBar? = null,
)

internal data class ChartGradientStop(
    val color: ColorSpec,
    /** Along the bar, 0 to 1. */
    val offset: Double,
)

internal data class ChartLegendTick(val offset: Double, val label: String)

internal data class ChartLegendBar(val stops: List<ChartGradientStop>, val ticks: List<ChartLegendTick>)

/** The first position modifier's axis and span, which bars and rectangles without one go by. */
internal data class ChartFirstPosition(val axis: String?, val span: ChartDimension)

/** Where a position scale puts a name: slot `index` of `count` in every band. */
internal data class ChartPositionSlot(val index: Int, val count: Int)

/** Where values fall from `lo` to `hi`: a single value is halfway. */
private data class ChartNumberSpan(val lo: Double, val hi: Double) {
    /** Halved, so the widest doubles do not overflow; the smallest can halve to no span at all. */
    fun share(value: Double): Double {
        val span = hi / 2 - lo / 2
        return if (span > 0) (value / 2 - lo / 2) / span else 0.5
    }

    val withZero: ChartNumberSpan get() = ChartNumberSpan(swiftMin(lo, 0.0), swiftMax(hi, 0.0))

    companion object {
        // Swift's Sequence.min() and max(): the first of the least or greatest by `<`.
        fun of(values: List<Double>): ChartNumberSpan? {
            if (values.isEmpty()) return null
            val lo = values.reduce { least, value -> if (value < least) value else least }
            val hi = values.reduce { greatest, value -> if (greatest < value) value else greatest }
            return ChartNumberSpan(lo, hi)
        }
    }
}

internal class ChartStyleMap(spec: ChartSpec, marks: ChartResolvedMarks) {
    private val colorRange: List<ColorSpec>
    private val symbols: List<ChartSymbol>
    private val strokes: List<ChartStroke>
    private val colorNames: List<String>
    private val symbolNames: List<String>
    private val lineStyleNames: List<String>
    private val colorIndex: Map<String, Int>
    private val symbolIndex: Map<String, Int>
    private val lineStyleIndex: Map<String, Int>
    private val positionNames: List<String>
    private val positionIndex: Map<String, Int>
    private val positionSpan: ChartNumberSpan?
    /** The first position's axis and span, which bars and rectangles without one go by. */
    val firstPosition: ChartFirstPosition?
    private val sizeNames: List<String>
    private val sizeIndex: Map<String, Int>
    private val sizes: ChartRange<Double>
    private val colorSpan: ChartNumberSpan?
    private val colorsAreDates: Boolean
    private val colorBins: List<ColorSpec>?
    private val gradient: List<ColorSpec>
    private val lineWidthSpan: ChartNumberSpan?
    private val sizeSpan: ChartNumberSpan?

    companion object {
        private val pointSymbols = listOf(ChartSymbol.circle, ChartSymbol.cross, ChartSymbol.triangle, ChartSymbol.plus,
                                          ChartSymbol.square, ChartSymbol.asterisk, ChartSymbol.diamond)
        private val lineSymbols = listOf(ChartSymbol.circle, ChartSymbol.square, ChartSymbol.triangle, ChartSymbol.diamond, ChartSymbol.pentagon)
        private val lineStyles: List<ChartStroke> by lazy {
            listOf(ChartLayout.defaultLine, dashed(listOf(4.0, 4.0)), dashed(listOf(8.0, 4.0)), dashed(listOf(8.0, 4.0, 2.0, 4.0)), dashed(listOf(0.0, 3.0)))
        }

        private const val LOWEST_COLOR_OPACITY = 0.2
        private const val WIDEST_LINE = 5.0
        private val automaticSizes = ChartRange(0.0, 1200.0)

        private fun dashed(dash: List<Double>): ChartStroke = ChartLayout.defaultLine.copy(dash = dash)

        private fun number(scalar: ChartScalar): Double? {
            val value = when (scalar) {
                is ChartScalar.string -> return null
                is ChartScalar.number -> scalar.value
                is ChartScalar.integer -> scalar.value.toDouble()
                is ChartScalar.date -> scalar.value.seconds
            }
            return if (value.isFinite()) value else null
        }

        private fun span(domain: ChartDomain): ChartNumberSpan? = when (domain) {
            is ChartDomain.numbers -> ChartNumberSpan(domain.range.lowerBound, domain.range.upperBound)
            is ChartDomain.dates -> ChartNumberSpan(domain.range.lowerBound.seconds, domain.range.upperBound.seconds)
            else -> null
        }

        // The names in order of use, or the domain's once a mark uses any.
        private fun names(marks: ChartResolvedMarks, key: (ChartMarkInstance) -> String?, kinds: Set<ChartMarkKind>? = null,
                          domain: ChartDomain = ChartDomain.automatic()): List<String> {
            val names = mutableListOf<String>()
            val seen = mutableSetOf<String>()
            for (instance in marks.instances) {
                if (kinds != null && instance.mark.kind !in kinds) continue
                val name = key(instance) ?: continue
                if (seen.add(name)) names.add(name)
            }
            if (domain is ChartDomain.strings && names.isNotEmpty()) return domain.names
            return names
        }

        // A later duplicate takes the place, as a Swift dictionary assigned in order keeps the last.
        private fun index(names: List<String>): Map<String, Int> {
            val index = mutableMapOf<String, Int>()
            for ((position, name) in names.withIndex()) index[name] = position
            return index
        }

        private fun side(area: Double): Double = 2 * sqrt(swiftMax(area, 0.0) / PI)
    }

    init {
        val styles = spec.styles
        val foregroundRange = styles.foregroundRange
        colorRange = if (foregroundRange is ChartColorRange.colors && foregroundRange.colors.isNotEmpty()) {
            foregroundRange.colors
        } else {
            ChartLayout.seriesColors
        }
        val linesWearSymbols = marks.instances.any { instance ->
            instance.mark.kind == ChartMarkKind.LineMark &&
                instance.mark.modifiers.any { it is ChartMarkModifier.symbol || it is ChartMarkModifier.symbolBy }
        }
        symbols = styles.symbolRange.ifEmpty { if (linesWearSymbols) lineSymbols else pointSymbols }
        strokes = styles.lineStyleRange.ifEmpty { lineStyles }

        val foregroundDomain = styles.foregroundDomain
        colorNames = if (foregroundDomain is ChartDomain.strings) foregroundDomain.names else names(marks, { it.styleKey })
        symbolNames = names(marks, { it.symbolKey }, setOf(ChartMarkKind.PointMark, ChartMarkKind.LineMark), styles.symbolDomain)
        lineStyleNames = names(marks, { it.lineStyleKey }, setOf(ChartMarkKind.LineMark, ChartMarkKind.RuleMark), styles.lineStyleDomain)
        colorIndex = index(colorNames)
        symbolIndex = index(symbolNames)
        lineStyleIndex = index(lineStyleNames)

        val scaled = marks.instances.filter { it.mark.kind == ChartMarkKind.PointMark || it.mark.kind == ChartMarkKind.LineMark }
        val lined = marks.instances.filter { it.mark.kind == ChartMarkKind.LineMark || it.mark.kind == ChartMarkKind.RuleMark }
        positionNames = names(marks, { it.positionName })
        positionIndex = index(positionNames)
        positionSpan = ChartNumberSpan.of(marks.instances.mapNotNull { it.positionValue }.flatMap { listOf(it.start, it.end) })
        firstPosition = marks.instances.firstOrNull { it.positionKey != null }?.let { ChartFirstPosition(it.positionAxis, it.positionSpan) }
        sizeNames = names(marks, { it.sizeKey }, setOf(ChartMarkKind.PointMark, ChartMarkKind.LineMark), styles.symbolSizeDomain)
        sizeIndex = index(sizeNames)
        sizes = styles.symbolSizeRange ?: automaticSizes
        lineWidthSpan = ChartNumberSpan.of(lined.mapNotNull { instance -> instance.lineStyleValue?.let(::number) })
        val sized = ChartNumberSpan.of(scaled.mapNotNull { instance -> instance.sizeValue?.let(::number) })
        sizeSpan = sized?.let { span(styles.symbolSizeDomain) ?: it.withZero }

        val colored = marks.instances.mapNotNull { it.colorValue }
        val domain = span(styles.foregroundDomain)
        colorSpan = ChartNumberSpan.of(colored.mapNotNull(::number))?.let { domain ?: it }
        colorsAreDates = colored.any { it is ChartScalar.date }
        val first = ChartLayout.seriesColors[0]
        when {
            foregroundRange is ChartColorRange.colors && foregroundRange.colors.isNotEmpty() -> {
                colorBins = foregroundRange.colors
                gradient = emptyList()
            }
            foregroundRange is ChartColorRange.gradient && foregroundRange.colors.isNotEmpty() -> {
                colorBins = null
                gradient = foregroundRange.colors
            }
            else -> {
                colorBins = null
                gradient = listOf(ColorSpec.withOpacity(first, LOWEST_COLOR_OPACITY), first)
            }
        }
    }

    fun ink(instance: ChartMarkInstance): ChartInk {
        val span = colorSpan
        val value = instance.colorValue?.let(::number)
        if (span != null && value != null) {
            val share = swiftMin(swiftMax(span.share(value), 0.0), 1.0)
            val bins = colorBins
            if (bins != null) {
                return ChartInk.color(bins[minOf((share * bins.size.toDouble()).toInt(), bins.size - 1)])
            }
            return ChartInk.blend(gradient, share)
        }
        val key = instance.styleKey
        val index = if (key != null) colorIndex[key] else null
        if (index != null) return ChartInk.color(colorRange[index % colorRange.size])
        for (modifier in instance.mark.modifiers) {
            if (modifier is ChartMarkModifier.foregroundStyle) return ChartInk.color(modifier.color)
        }
        return ChartInk.color(ChartLayout.seriesColors[0])
    }

    /** Where a position scale puts a name: every name has a place in every band. */
    fun positionSlot(named: String): ChartPositionSlot? = positionIndex[named]?.let { ChartPositionSlot(it, positionNames.size) }

    /** How many slots a band has. */
    val positionSlots: Int get() = positionNames.size

    /** How far along a position's numbers or dates a value falls, halfway if they are all one. */
    fun positionShare(value: Double): Double = positionSpan?.share(value) ?: 0.5

    fun symbol(named: String): ChartSymbol = symbolIndex[named]?.let { symbols[it % symbols.size] } ?: ChartSymbol.circle

    fun stroke(named: String): ChartStroke = lineStyleIndex[named]?.let { strokes[it % strokes.size] } ?: ChartLayout.defaultLine

    /** A line's width by a number. */
    fun stroke(value: ChartScalar): ChartStroke {
        val span = lineWidthSpan
        val number = number(value)
        if (span == null || number == null) return ChartLayout.defaultLine
        return ChartLayout.defaultLine.copy(lineWidth = WIDEST_LINE * span.share(number))
    }

    private fun area(share: Double): Double = sizes.lowerBound + (sizes.upperBound - sizes.lowerBound) * share

    private fun area(named: String): Double? =
        sizeIndex[named]?.let { area(if (sizeNames.size > 1) it.toDouble() / (sizeNames.size - 1).toDouble() else 0.5) }

    /** The area a size scale gives a mark's symbol; null where it gives none. */
    fun area(instance: ChartMarkInstance): Double? {
        if (!(instance.mark.kind == ChartMarkKind.PointMark || (instance.mark.kind == ChartMarkKind.LineMark && instance.symbolKey != null))) return null
        instance.sizeKey?.let { return area(named = it) }
        val span = sizeSpan ?: return null
        val value = instance.sizeValue?.let(::number) ?: return null
        return area(share = span.share(value))
    }

    private fun sizeEntries(number: (Double, Int) -> String): List<ChartLegendEntry> {
        val span = sizeSpan ?: return emptyList()
        if (!(span.hi > span.lo)) return emptyList()
        val axis = ChartTicks.widened(span.lo, span.hi)
        val digits = ChartTicks.fractionDigits(step = axis.step)
        return axis.ticks.mapNotNull { tick ->
            val tickArea = area(share = span.share(tick))
            if (!(tickArea > 0)) return@mapNotNull null
            ChartLegendEntry(name = number(tick, if (tick == 0.0) 0 else digits), ink = ChartInk.color(ChartLayout.seriesColors[0]),
                             symbol = ChartSymbol.circle, side = side(tickArea))
        }
    }

    private fun barEntry(number: (Double, Int) -> String, dateTicks: (ChartDate, ChartDate) -> List<ChartAxisTick>): ChartLegendEntry? {
        val span = colorSpan
        if (colorBins != null || span == null || !(span.hi > span.lo)) return null
        var axis = span
        val ticks: List<Pair<Double, String>>
        if (colorsAreDates) {
            val dates = dateTicks(ChartDate(span.lo), ChartDate(span.hi))
            ticks = dates.mapNotNull { tick -> number(tick.value)?.let { it to tick.label } }
        } else {
            val whole = ChartTicks.widened(span.lo, span.hi)
            val digits = ChartTicks.fractionDigits(step = whole.step)
            axis = ChartNumberSpan(whole.lo, whole.hi)
            ticks = whole.ticks.map { it to number(it, if (it == 0.0) 0 else digits) }
        }
        val colors = if (gradient.size > 1) gradient else listOf(gradient[0], gradient[0])
        // Weighed, so the widest doubles do not overflow. Rounding can still pass the axis's end or
        // step back, and a gradient takes offsets only in order from 0 to 1.
        var reached = 0.0
        val stops = colors.mapIndexed { index, color ->
            val share = index.toDouble() / (colors.size - 1).toDouble()
            reached = swiftMax(reached, swiftMin(axis.share(span.lo * (1 - share) + span.hi * share), 1.0))
            ChartGradientStop(color, reached)
        }
        val bar = ChartLegendBar(stops, ticks.map { (value, label) -> ChartLegendTick(axis.share(value), label) })
        return ChartLegendEntry(name = "", ink = ChartInk.color(ChartLayout.seriesColors[0]), bar = bar)
    }

    private enum class Channel { colored, shaped, lined, sized }

    private class LegendGroup(val names: List<String>) {
        val channels = mutableSetOf<Channel>()
    }

    fun legendEntries(number: (Double, Int) -> String, dateTicks: (ChartDate, ChartDate) -> List<ChartAxisTick>): List<ChartLegendEntry> {
        val groups = mutableListOf<LegendGroup>()
        fun add(names: List<String>, channel: Channel) {
            if (names.isEmpty()) return
            val set = names.toSet()
            val group = groups.firstOrNull { it.names.toSet() == set } ?: LegendGroup(names).also { groups.add(it) }
            group.channels.add(channel)
        }
        add(colorNames, Channel.colored)
        add(symbolNames, Channel.shaped)
        add(lineStyleNames, Channel.lined)
        add(sizeNames, Channel.sized)
        val listed = groups.flatMap { group ->
            val colored = Channel.colored in group.channels
            val shaped = Channel.shaped in group.channels
            val lined = Channel.lined in group.channels
            val sized = Channel.sized in group.channels
            group.names.map { name ->
                val index = if (colored) colorIndex[name] else null
                val ink: ChartInk = ChartInk.color(if (index != null) colorRange[index % colorRange.size] else ChartLayout.seriesColors[0])
                val shape = if (shaped) symbol(named = name) else null
                ChartLegendEntry(name = name, ink = ink, symbol = shape ?: (if (lined && !sized) null else ChartSymbol.circle),
                                 stroke = if (lined) stroke(named = name) else null,
                                 side = if (sized) area(named = name)?.let(::side) else null)
            }
        }
        return listed + sizeEntries(number) + listOfNotNull(barEntry(number, dateTicks))
    }
}
