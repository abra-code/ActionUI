@file:Suppress("EnumEntryName")

package com.abracode.actionui.Helpers.Chart

import com.abracode.actionui.Common.ActionUIElement

/*
 The vocabulary of a chart description, free of Compose: the Kotlin port of the Swift chart model
 (ActionUI/Core/Helpers/Chart/ChartModel.swift and the types of ChartDescription.swift,
 ChartMarkParsing.swift, ChartAxisMarks.swift, ChartSelection.swift and ChartScrolling.swift).
 Names follow the Swift ones, and enum entries keep Swift's case names, which are the names a
 description writes, so a later Swift change maps onto this file. Lengths are points as Double.

 A date is a ChartDate: seconds since 2001-01-01 00:00:00 GMT, the count Swift's Date keeps, so
 every date that becomes a number (a scroll window, a position) is the same number in both ports.
*/

/** An instant, as seconds since 2001-01-01 00:00:00 GMT (Swift's timeIntervalSinceReferenceDate). */
@JvmInline
internal value class ChartDate(val seconds: Double) : Comparable<ChartDate> {
    override fun compareTo(other: ChartDate): Int = seconds.compareTo(other.seconds)
    fun adding(interval: Double): ChartDate = ChartDate(seconds + interval)
    fun timeIntervalSince(other: ChartDate): Double = seconds - other.seconds

    companion object {
        /** Seconds from 1970-01-01 to 2001-01-01. */
        const val REFERENCE_FROM_1970 = 978_307_200.0
        fun fromEpochSeconds(epoch: Double): ChartDate = ChartDate(epoch - REFERENCE_FROM_1970)
    }

    val epochSeconds: Double get() = seconds + REFERENCE_FROM_1970
}

/** Calendar.Component, as far as charts use it. */
internal enum class CalendarUnit { era, year, quarter, month, weekOfYear, weekOfMonth, day, hour, minute, second, nanosecond }

internal enum class ChartAxis { horizontal, vertical }

/** An option set of axes. */
@JvmInline
internal value class ChartAxes(val rawValue: Int) {
    operator fun contains(other: ChartAxes): Boolean = rawValue and other.rawValue == other.rawValue && other.rawValue != 0
    fun union(other: ChartAxes): ChartAxes = ChartAxes(rawValue or other.rawValue)
    val isEmpty: Boolean get() = rawValue == 0

    companion object {
        val none = ChartAxes(0)
        val horizontal = ChartAxes(1)
        val vertical = ChartAxes(2)
    }
}

internal data class ChartSize(val width: Double, val height: Double)

/** A mark's width, height or radius. */
internal sealed interface ChartDimension {
    data object automatic : ChartDimension
    data class fixed(val value: Double) : ChartDimension
    data class ratio(val value: Double) : ChartDimension
    data class inset(val value: Double) : ChartDimension
}

internal enum class ChartStacking { standard, normalized, center, unstacked }

internal sealed interface ChartInterpolation {
    data object linear : ChartInterpolation
    data object monotone : ChartInterpolation
    data object stepStart : ChartInterpolation
    data object stepCenter : ChartInterpolation
    data object stepEnd : ChartInterpolation
    data class cardinal(val tension: Double?) : ChartInterpolation
    data class catmullRom(val alpha: Double?) : ChartInterpolation
}

internal enum class ChartSymbol { circle, square, triangle, diamond, pentagon, plus, cross, asterisk }

internal enum class ChartLineCap { butt, round, square }

internal enum class ChartLineJoin { miter, round, bevel }

internal data class ChartStroke(
    val lineWidth: Double = 1.0,
    val lineCap: ChartLineCap = ChartLineCap.butt,
    val lineJoin: ChartLineJoin = ChartLineJoin.miter,
    val miterLimit: Double = 10.0,
    val dash: List<Double> = emptyList(),
    val dashPhase: Double = 0.0,
)

internal enum class ChartCornerStyle { continuous, circular }

/** Where an annotation, an axis label or the legend goes. */
internal enum class ChartPosition { automatic, overlay, top, bottom, leading, trailing, topLeading, topTrailing, bottomLeading, bottomTrailing }

internal enum class ChartAlignment {
    center, leading, trailing, top, bottom, topLeading, topTrailing, bottomLeading, bottomTrailing;

    val isLeading: Boolean get() = this == leading || this == topLeading || this == bottomLeading
    val isTrailing: Boolean get() = this == trailing || this == topTrailing || this == bottomTrailing
    val isTop: Boolean get() = this == top || this == topLeading || this == topTrailing
    val isBottom: Boolean get() = this == bottom || this == bottomLeading || this == bottomTrailing
}

internal enum class ChartVisibility { automatic, visible, hidden }

internal sealed interface ChartScaleType {
    data object linear : ChartScaleType
    data object log : ChartScaleType
    data object date : ChartScaleType
    data object category : ChartScaleType
    data object squareRoot : ChartScaleType
    data class symmetricLog(val slopeAtZero: Double?) : ChartScaleType
    data class power(val exponent: Double) : ChartScaleType
}

/** A closed range, lower <= upper. */
internal data class ChartRange<T : Comparable<T>>(val lowerBound: T, val upperBound: T)

/** The values a scale covers: on a position axis, or a style channel's {"by"} values. */
internal sealed interface ChartDomain {
    data class automatic(val includesZero: Boolean? = null, val reversed: Boolean? = null) : ChartDomain
    data class numbers(val range: ChartRange<Double>) : ChartDomain
    data class dates(val range: ChartRange<ChartDate>) : ChartDomain
    data class strings(val names: List<String>) : ChartDomain
}

/** The points a position scale maps its domain onto. */
internal sealed interface ChartPositionRange {
    data object defaultPlotDimension : ChartPositionRange
    data class plotDimension(val startPadding: Double, val endPadding: Double) : ChartPositionRange
    data class points(val range: ChartRange<Double>) : ChartPositionRange
}

internal sealed interface ChartColorRange {
    data class colors(val colors: List<ColorSpec>) : ChartColorRange
    data class gradient(val colors: List<ColorSpec>) : ChartColorRange
}

/** What an annotation does when it does not fit. */
internal data class ChartOverflowResolution(val x: Strategy = Strategy.automatic, val y: Strategy = Strategy.automatic) {
    enum class Boundary { plot, chart, automatic }

    sealed interface Strategy {
        data object automatic : Strategy
        data object fit : Strategy
        data object padScale : Strategy
        data object disabled : Strategy
        data class fitTo(val boundary: Boundary) : Strategy
    }
}

internal enum class ChartAxisPreset { automatic, extended, aligned, inset }

internal enum class ChartAxisMarkPosition { automatic, leading, trailing, top, bottom }

internal enum class ChartLabelOrientation { automatic, horizontal, vertical, verticalReversed }

internal sealed interface ChartCollisionResolution {
    data object automatic : ChartCollisionResolution
    data object truncate : ChartCollisionResolution
    data object disabled : ChartCollisionResolution
    data class greedy(val priority: Double?, val minimumSpacing: Double?) : ChartCollisionResolution
}

/** One field of a date format with its width, as "field.width". */
internal enum class ChartDateField(val rawValue: String) {
    yearDefaultDigits("year.defaultDigits"),
    yearTwoDigits("year.twoDigits"),
    quarterOneDigit("quarter.oneDigit"),
    quarterTwoDigits("quarter.twoDigits"),
    quarterAbbreviated("quarter.abbreviated"),
    quarterWide("quarter.wide"),
    quarterNarrow("quarter.narrow"),
    monthDefaultDigits("month.defaultDigits"),
    monthTwoDigits("month.twoDigits"),
    monthAbbreviated("month.abbreviated"),
    monthWide("month.wide"),
    monthNarrow("month.narrow"),
    dayDefaultDigits("day.defaultDigits"),
    dayTwoDigits("day.twoDigits"),
    weekdayAbbreviated("weekday.abbreviated"),
    weekdayWide("weekday.wide"),
    weekdayNarrow("weekday.narrow"),
    weekdayShort("weekday.short"),
    hourDefaultDigits("hour.defaultDigits"),
    hourTwoDigits("hour.twoDigits"),
    minuteDefaultDigits("minute.defaultDigits"),
    minuteTwoDigits("minute.twoDigits"),
    secondDefaultDigits("second.defaultDigits"),
    secondTwoDigits("second.twoDigits");

    companion object {
        fun of(rawValue: String): ChartDateField? = entries.firstOrNull { it.rawValue == rawValue }
    }
}

internal enum class ChartDateStyle { omitted, numeric, abbreviated, long, complete }

internal enum class ChartTimeStyle { omitted, shortened, standard, complete }

internal sealed interface ChartDateFormat {
    data class fields(val fields: List<ChartDateField>) : ChartDateFormat
    data class styles(val date: ChartDateStyle, val time: ChartTimeStyle) : ChartDateFormat
}

// MARK: - Colors, fonts, number formats (Core/Helpers/ColorSpec.swift, FontSpec.swift, NumberFormatSpec.swift)

internal enum class ColorName(val rawValue: String) {
    red("red"), blue("blue"), green("green"), yellow("yellow"), orange("orange"), purple("purple"), pink("pink"), mint("mint"),
    teal("teal"), cyan("cyan"), indigo("indigo"), brown("brown"), gray("gray"), black("black"), white("white"), clear("clear"),
    primary("primary"), secondary("secondary"), accentColor("accentcolor");

    companion object {
        fun of(rawValue: String): ColorName? = entries.firstOrNull { it.rawValue == rawValue }
    }
}

internal sealed interface ColorSpec {
    /** Components in 0...1. */
    data class rgba(val red: Double, val green: Double, val blue: Double, val alpha: Double) : ColorSpec
    data class named(val name: ColorName) : ColorSpec
    /** `base` drawn at `opacity` (0...1). */
    data class withOpacity(val base: ColorSpec, val opacity: Double) : ColorSpec

    companion object {
        /** ColorSpec.parse: a color name, "#hex", or "<color>.opacity(<fraction>)"; null when the text names none. */
        fun parse(text: String?): ColorSpec? {
            text ?: return null
            val normalized = ChartText.trimmed(text).lowercase()
            ColorName.of(normalized)?.let { return named(it) }
            if (normalized.endsWith(")")) {
                val marker = normalized.indexOf(".opacity(")
                if (marker >= 0) {
                    val base = normalized.substring(0, marker)
                    val inner = normalized.substring(marker + ".opacity(".length, normalized.length - 1)
                    val fraction = ChartText.parseDouble(ChartText.trimmed(inner))
                    val baseColor = parse(base)
                    if (fraction != null && baseColor != null) {
                        return withOpacity(baseColor, minOf(1.0, maxOf(0.0, fraction)))
                    }
                }
            }
            return hex(normalized.replace("#", ""))
        }

        private fun hex(digits: String): ColorSpec? {
            if (digits.length !in setOf(3, 4, 6, 8) || !digits.all { it in '0'..'9' || it in 'a'..'f' || it in 'A'..'F' }) return null
            val value = digits.toULong(16)
            fun channel(shift: Int, mask: ULong): Double = ((value shr shift) and mask).toDouble() / mask.toDouble()
            return when (digits.length) {
                3 -> rgba(channel(8, 0xFUL), channel(4, 0xFUL), channel(0, 0xFUL), 1.0)
                4 -> rgba(channel(12, 0xFUL), channel(8, 0xFUL), channel(4, 0xFUL), channel(0, 0xFUL))
                6 -> rgba(channel(16, 0xFFUL), channel(8, 0xFFUL), channel(0, 0xFFUL), 1.0)
                else -> rgba(channel(24, 0xFFUL), channel(16, 0xFFUL), channel(8, 0xFFUL), channel(0, 0xFFUL))
            }
        }
    }
}

internal enum class FontTextStyle { largeTitle, title, title2, title3, headline, subheadline, body, callout, caption, caption2, footnote }

internal enum class FontWeight { ultraLight, thin, light, regular, medium, semibold, bold, heavy, black }

internal enum class FontDesign { default, monospaced, rounded, serif }

internal sealed interface FontSpec {
    data class textStyle(val style: FontTextStyle) : FontSpec
    data class named(val name: String) : FontSpec
    data class sized(val name: String?, val size: Double, val weight: FontWeight?, val design: FontDesign) : FontSpec
}

internal sealed interface NumberFormatSpec {
    data object integer : NumberFormatSpec
    data class decimal(val minFraction: Int?, val maxFraction: Int?) : NumberFormatSpec
    data class percent(val minFraction: Int?, val maxFraction: Int?) : NumberFormatSpec
    data class currency(val code: String, val minFraction: Int?, val maxFraction: Int?) : NumberFormatSpec
}

// MARK: - Description (ChartDescription.swift)

internal enum class ChartColumnType { string, number, integer, date }

internal sealed interface ChartScalar {
    data class string(val value: String) : ChartScalar
    data class number(val value: Double) : ChartScalar
    data class integer(val value: Long) : ChartScalar
    data class date(val value: ChartDate) : ChartScalar
}

/** A plottable value: a column reference resolved to its 0-based index, a literal, or the selection. */
internal data class ChartPlottable(
    val label: String,
    val source: Source,
    val type: ChartColumnType,
    val unit: CalendarUnit?,
) {
    sealed interface Source {
        data class column(val index: Int) : Source
        data class literal(val scalar: ChartScalar) : Source
        /** "$selection" outside a ForEach: the chart's selection on this axis. */
        data class selection(val axis: ChartAxis) : Source
    }

    val isSelection: Boolean get() = source is Source.selection
}

internal sealed interface ChartEntry {
    data class mark(val spec: ChartMarkSpec) : ChartEntry
    /** `data` is the ForEach's own inline rows; null draws it over the chart's rows. */
    data class forEach(val entries: List<ChartEntry>, val data: List<List<String>>?) : ChartEntry
    /** A Plot's entries, its modifiers already appended to every mark inside. */
    data class plot(val entries: List<ChartEntry>) : ChartEntry

    val children: List<ChartEntry>
        get() = when (this) {
            is mark -> emptyList()
            is forEach -> entries
            is plot -> entries
        }
}

/** The style scales: each domain is typed by the values its channel's {"by"} modifiers plot. */
internal data class ChartStyleScales(
    val foregroundDomain: ChartDomain = ChartDomain.automatic(),
    val foregroundRange: ChartColorRange? = null,
    val symbolDomain: ChartDomain = ChartDomain.automatic(),
    val symbolRange: List<ChartSymbol> = emptyList(),
    val lineStyleDomain: ChartDomain = ChartDomain.automatic(),
    val lineStyleRange: List<ChartStroke> = emptyList(),
    val symbolSizeDomain: ChartDomain = ChartDomain.automatic(),
    val symbolSizeRange: ChartRange<Double>? = null,
)

internal data class ChartAxisSpec(
    val domain: ChartDomain = ChartDomain.automatic(),
    val range: ChartPositionRange = ChartPositionRange.defaultPlotDimension,
    val scaleType: ChartScaleType? = null,
    val visibility: ChartVisibility = ChartVisibility.automatic,
    /** AxisMarks content; null draws Swift's default axis. */
    val marks: List<ChartAxisMarksSpec>? = null,
    val label: String? = null,
    val labelPosition: ChartPosition = ChartPosition.automatic,
    val labelAlignment: ChartAlignment? = null,
    val labelSpacing: Double? = null,
)

internal data class ChartColumnRef(val index: Int, val type: ChartColumnType)

internal data class ChartSpec(
    val columnCount: Int = 0,
    val content: List<ChartEntry> = emptyList(),
    val x: ChartAxisSpec = ChartAxisSpec(),
    val y: ChartAxisSpec = ChartAxisSpec(),
    val styles: ChartStyleScales = ChartStyleScales(),
    val legendVisibility: ChartVisibility = ChartVisibility.automatic,
    val legendPosition: ChartPosition = ChartPosition.automatic,
    /** View modifier properties for the plot area, as given (JSON values). */
    val plotStyle: Map<String, kotlinx.serialization.json.JsonElement> = emptyMap(),
    val selection: ChartSelectionSpec = ChartSelectionSpec(),
    val scroll: ChartScrollSpec = ChartScrollSpec(),
) {
    /** Every (column, type) pair the marks read from the chart's rows. A ForEach with its own data reads its own rows. */
    val referencedColumns: List<ChartColumnRef> get() = referencedColumns(content)

    companion object {
        fun referencedColumns(entries: List<ChartEntry>): List<ChartColumnRef> {
            val refs = mutableListOf<ChartColumnRef>()
            fun visit(entries: List<ChartEntry>) {
                for (entry in entries) {
                    when (entry) {
                        is ChartEntry.forEach -> if (entry.data == null) visit(entry.entries)
                        is ChartEntry.plot -> visit(entry.entries)
                        is ChartEntry.mark -> for (value in entry.spec.plottables) {
                            val source = value.source
                            if (source is ChartPlottable.Source.column) {
                                val ref = ChartColumnRef(source.index, value.type)
                                if (ref !in refs) refs.add(ref)
                            }
                        }
                    }
                }
            }
            visit(entries)
            return refs
        }

        /** The view element of each annotation in the content, not per row. */
        fun annotationContents(entries: List<ChartEntry>): List<ActionUIElement> = entries.flatMap { entry ->
            when (entry) {
                is ChartEntry.mark -> entry.spec.modifiers.mapNotNull { (it as? ChartMarkModifier.annotation)?.spec?.content }
                else -> annotationContents(entry.children)
            }
        }

        /** How many annotation views the content draws over `rowCount` rows, unparsable rows included. */
        fun annotationCount(entries: List<ChartEntry>, rowCount: Int): Int = entries.sumOf { entry ->
            when (entry) {
                is ChartEntry.mark -> entry.spec.modifiers.count { it is ChartMarkModifier.annotation }
                is ChartEntry.plot -> annotationCount(entry.entries, rowCount)
                is ChartEntry.forEach -> (entry.data?.size ?: rowCount) * annotationCount(entry.entries, rowCount)
            }
        }
    }
}

// MARK: - Marks (ChartMarkParsing.swift)

internal enum class ChartMarkKind { BarMark, LineMark, PointMark, RuleMark, AreaMark, RectangleMark, SectorMark }

/** The argument shapes the mark initializers share. */
internal enum class ChartMarkForm { xy, xySeries, xPoints, yPoints, xPair, pairY, pointsPair, pairPoints, xPairSeries, pairYSeries, pairPair, pointsOnly, angle }

internal sealed interface ChartTextValue {
    data class literal(val text: String) : ChartTextValue
    /** Contains "$N" references (names already resolved), substituted per row. */
    data class perRow(val text: String) : ChartTextValue
}

internal sealed interface ChartOffset {
    data class xy(val x: Double, val y: Double) : ChartOffset
    data class xYRange(val x: Double, val yStart: Double, val yEnd: Double) : ChartOffset
    data class xRangeY(val xStart: Double, val xEnd: Double, val y: Double) : ChartOffset
    data class ranges(val xStart: Double, val xEnd: Double, val yStart: Double, val yEnd: Double) : ChartOffset
}

/** A view drawn next to a mark: an ActionUI element built for each row as a template row is. */
internal data class ChartAnnotationSpec(
    val position: ChartPosition = ChartPosition.automatic,
    val alignment: ChartAlignment = ChartAlignment.center,
    val spacing: Double? = null,
    val overflow: ChartOverflowResolution? = null,
    val content: ActionUIElement,
    val readsRows: Boolean,
)

/** Mark and Plot modifiers, applied in this declaration order. */
internal sealed interface ChartMarkModifier {
    data class foregroundStyle(val color: ColorSpec) : ChartMarkModifier
    data class foregroundStyleBy(val value: ChartPlottable) : ChartMarkModifier
    data class symbol(val symbol: ChartSymbol) : ChartMarkModifier
    data class symbolBy(val value: ChartPlottable) : ChartMarkModifier
    data class symbolArea(val area: Double) : ChartMarkModifier
    data class symbolSize(val size: ChartSize) : ChartMarkModifier
    data class symbolSizeBy(val value: ChartPlottable) : ChartMarkModifier
    data class lineStyle(val stroke: ChartStroke) : ChartMarkModifier
    data class lineStyleBy(val value: ChartPlottable) : ChartMarkModifier
    data class interpolationMethod(val method: ChartInterpolation) : ChartMarkModifier
    data class position(val value: ChartPlottable, val axis: ChartAxis?, val span: ChartDimension) : ChartMarkModifier
    data class cornerRadius(val radius: Double, val style: ChartCornerStyle) : ChartMarkModifier
    data class opacity(val value: Double) : ChartMarkModifier
    data class zIndex(val value: Double) : ChartMarkModifier
    data class offset(val offset: ChartOffset) : ChartMarkModifier
    data class blur(val radius: Double) : ChartMarkModifier
    data class shadow(val color: ColorSpec?, val radius: Double, val x: Double, val y: Double) : ChartMarkModifier
    data class alignsMarkStylesWithPlotArea(val value: Boolean) : ChartMarkModifier
    data class accessibilityLabel(val text: ChartTextValue) : ChartMarkModifier
    data class accessibilityValue(val text: ChartTextValue) : ChartMarkModifier
    data class accessibilityIdentifier(val text: ChartTextValue) : ChartMarkModifier
    data class accessibilityHidden(val value: Boolean) : ChartMarkModifier
    data class annotation(val spec: ChartAnnotationSpec) : ChartMarkModifier

    val plottable: ChartPlottable?
        get() = when (this) {
            is foregroundStyleBy -> value
            is symbolBy -> value
            is symbolSizeBy -> value
            is lineStyleBy -> value
            is position -> value
            else -> null
        }
}

internal data class ChartMarkSpec(
    val kind: ChartMarkKind,
    val form: ChartMarkForm,
    /** Plottable arguments by initializer label (x, y, xStart, xEnd, yStart, yEnd, series, angle). */
    val values: Map<String, ChartPlottable>,
    /** Point arguments by initializer label. */
    val points: Map<String, Double>,
    val width: ChartDimension = ChartDimension.automatic,
    val height: ChartDimension = ChartDimension.automatic,
    val stacking: ChartStacking = ChartStacking.standard,
    val innerRadius: ChartDimension = ChartDimension.automatic,
    val outerRadius: ChartDimension = ChartDimension.automatic,
    val modifiers: List<ChartMarkModifier> = emptyList(),
) {
    val xValues: List<ChartPlottable> get() = listOf("x", "xStart", "xEnd").mapNotNull { values[it] }
    val yValues: List<ChartPlottable> get() = listOf("y", "yStart", "yEnd").mapNotNull { values[it] }
    val plottables: List<ChartPlottable>
        get() = listOf("x", "y", "xStart", "xEnd", "yStart", "yEnd", "series", "angle").mapNotNull { values[it] } + modifiers.mapNotNull { it.plottable }
}

// MARK: - Axis marks (ChartAxisMarks.swift)

internal sealed interface ChartAxisFormat {
    data class number(val spec: NumberFormatSpec) : ChartAxisFormat
    data class date(val format: ChartDateFormat) : ChartAxisFormat
}

internal sealed interface ChartAxisValues {
    data class automatic(val desiredCount: Int? = null, val roundLowerBound: Boolean? = null, val roundUpperBound: Boolean? = null) : ChartAxisValues
    data class calendarStride(val unit: CalendarUnit, val count: Int) : ChartAxisValues
    data class numberStride(val step: Double) : ChartAxisValues
    /** Explicit values, typed by the axis. Numbers are Double on number and integer axes alike. */
    data class numbers(val values: List<Double>) : ChartAxisValues
    data class dates(val values: List<ChartDate>) : ChartAxisValues
    data class strings(val values: List<String>) : ChartAxisValues
}

internal data class ChartAxisMarkItem(
    val kind: Kind,
    val foregroundStyle: ColorSpec? = null,
    val font: FontSpec? = null,
    val offset: ChartSize? = null,
) {
    sealed interface TickLength {
        data object automatic : TickLength
        data class fixed(val length: Double) : TickLength
        data class label(val extendPastBy: Double) : TickLength
        data class longestLabel(val extendPastBy: Double) : TickLength
    }

    sealed interface Kind {
        data class gridLine(val centered: Boolean?, val stroke: ChartStroke?) : Kind
        data class tick(val centered: Boolean?, val length: TickLength, val stroke: ChartStroke?) : Kind
        data class valueLabel(
            val format: ChartAxisFormat?,
            val centered: Boolean?,
            val anchor: ChartAlignment?,
            val multiLabelAlignment: ChartAlignment?,
            val collisionResolution: ChartCollisionResolution,
            val offsetsMarks: Boolean?,
            val orientation: ChartLabelOrientation,
            val horizontalSpacing: Double?,
            val verticalSpacing: Double?,
        ) : Kind
    }
}

internal data class ChartAxisMarksSpec(
    val preset: ChartAxisPreset = ChartAxisPreset.automatic,
    val position: ChartAxisMarkPosition = ChartAxisMarkPosition.automatic,
    val values: ChartAxisValues = ChartAxisValues.automatic(),
    /** Only without `items` (AxisMarks(format:stroke:) keeps Swift's default marks). */
    val format: ChartAxisFormat? = null,
    val stroke: ChartStroke? = null,
    /** null: Swift's default marks. Empty: no marks at all. */
    val items: List<ChartAxisMarkItem>? = null,
)

// MARK: - Selection (ChartSelection.swift) and scrolling (ChartScrolling.swift)

internal enum class ChartSelectionMode { value, range }

internal data class ChartSelectionSpec(
    val x: ChartSelectionMode? = null,
    val y: ChartSelectionMode? = null,
    val angle: Boolean = false,
    val xType: ChartColumnType? = null,
    val yType: ChartColumnType? = null,
    val angleType: ChartColumnType? = null,
    /** A date axis whose first mark has a unit of a day or coarser prints its selection as a calendar day. */
    val xDateOnly: Boolean = false,
    val yDateOnly: Boolean = false,
) {
    val isEmpty: Boolean get() = x == null && y == null && !angle

    companion object {
        /** The plotted value that reads the selection, outside a ForEach. */
        const val REFERENCE = "\$selection"
    }
}

internal sealed interface ChartSelectionPart {
    data class value(val scalar: ChartScalar) : ChartSelectionPart
    data class range(val start: ChartScalar, val end: ChartScalar) : ChartSelectionPart
}

internal data class ChartSelection(
    val x: ChartSelectionPart? = null,
    val y: ChartSelectionPart? = null,
    val angle: Double? = null,
    /** The 0-based row of the selected sector. */
    val row: Int? = null,
) {
    val isEmpty: Boolean get() = x == null && y == null && angle == null
}

/** The visible length of a scrolling axis: data units on a number axis, seconds on a date axis, categories on a string axis. */
internal sealed interface ChartVisibleLength {
    data class amount(val value: Double) : ChartVisibleLength
    data class categories(val count: Int) : ChartVisibleLength
}

internal data class ChartScrollSpec(
    val axes: ChartAxes = ChartAxes.none,
    val xLength: ChartVisibleLength? = null,
    val yLength: ChartVisibleLength? = null,
    val initialX: ChartScalar? = null,
    val initialY: ChartScalar? = null,
    val xType: ChartColumnType? = null,
    val yType: ChartColumnType? = null,
) {
    val isEmpty: Boolean get() = axes.isEmpty
}
