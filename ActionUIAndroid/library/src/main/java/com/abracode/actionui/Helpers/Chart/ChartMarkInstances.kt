package com.abracode.actionui.Helpers.Chart

import com.abracode.actionui.Helpers.TemplateHelper

/*
 What a chart's entries come to over its rows: one instance per drawn mark, with its plotted values
 read, following Apple's ChartContentBuilder. The port of ActionUIRendererShared/Sources/Chart/
 ChartMarkInstances.swift. A mark in a ForEach is drawn once per row, a ForEach with its own data
 over those rows, and a row with a cell that does not parse is skipped whole.

 A mark that reads the selection ("$selection", outside a ForEach) is drawn only while there is a
 selection it can read, as on Apple: x, xStart and xEnd read the x selection's value, and xStart and
 xEnd a range's start and end (y likewise). A selected category that no other mark plots on that
 axis is not drawn, as it would add a category. Selection marks say nothing in the chart's
 accessible name, which would otherwise change as the pointer moves.
*/

/** Where a number or date falls on a position scale: a bin from start to end. */
internal data class ChartPositionValue(val start: Double, val end: Double)

internal data class ChartMarkInstance(
    val mark: ChartMarkSpec,
    /** Plotted values by initializer label (x, y, xStart, ...). */
    val values: Map<String, ChartScalar>,
    /** The series a {"by"} foreground style puts it in, unless a style nearer the mark sets its color. */
    val styleKey: String?,
    /** The same for a {"by"} symbol, line style and symbol size. */
    val symbolKey: String?,
    val lineStyleKey: String?,
    val sizeKey: String?,
    /** Its accessibility label and value for this row, unless hidden or past what a name holds. */
    val accessibleText: String?,
    /**
     * What a position scale groups it by, one key for a date bin however the dates in it differ,
     * and the room the group shares. A number or date also has where it falls, a bin from start to end.
     */
    val positionKey: String?,
    val positionValue: ChartPositionValue?,
    val positionSpan: ChartDimension,
    /** The key of the one axis a position can spread it over, with or without a position. */
    val positionAxis: String?,
    /** A {"by"} over numbers or dates has no series to name: where it falls on its scale instead. */
    val colorValue: ChartScalar?,
    val lineStyleValue: ChartScalar?,
    val sizeValue: ChartScalar?,
    /**
     * What joins it to other lines or areas: its series, or without one the {"by"} styles it
     * wears: of color, line and symbol on a line, of color alone on an area. Marks that share this
     * are one line, in the style of the first. A {"by"} that a style nearer the mark replaces, a
     * symbol's size and a position do not split a line (measured on macOS 27).
     */
    val seriesKey: String,
    /** The row it was read from (of a ForEach's own data when it has some); null outside a ForEach. */
    val row: Int?,
    /** Whether one of its values reads the selection. */
    val readsSelection: Boolean,
    /** The cells of its row, for an annotation that reads them ("$N"); empty when it has none. */
    val annotationRow: List<String>,
) {
    /** A name that takes a slot: a number or date falls along the room instead. */
    val positionName: String? get() = if (positionValue == null) positionKey else null
}

/** The first cell that did not parse. */
internal data class ChartSkippedCell(val row: Int, val column: Int, val type: ChartColumnType, val inlineData: Boolean)

internal data class ChartResolvedMarks(
    val instances: List<ChartMarkInstance> = emptyList(),
    /** Rows with a cell that did not parse, and the first such cell. */
    val skippedRows: Int = 0,
    val firstSkip: ChartSkippedCell? = null,
    /** The text of the first marks with any, which a name is made of; no more is worked out. */
    val said: List<String> = emptyList(),
) {
    /**
     * What the marks say, as one name for the chart: no mark has an accessible object of its own.
     * Null if none says anything, and a name stops at some marks, as a name is read out whole.
     */
    val accessibleName: String? get() = if (said.isEmpty()) null else said.joinToString("; ")

    companion object {
        internal const val namedMarks = 100
    }
}

internal class ChartMarkResolver private constructor(private var columns: ChartTypedColumns, private val selection: ChartSelection) {
    private var inlineData = false
    private val instances = mutableListOf<ChartMarkInstance>()
    private var skippedRows = 0
    private var firstSkip: ChartSkippedCell? = null
    private val said = mutableListOf<String>()

    companion object {
        fun resolve(spec: ChartSpec, rows: List<List<String>>, selection: ChartSelection = ChartSelection()): ChartResolvedMarks {
            val resolver = ChartMarkResolver(ChartTypedColumns(rows, spec.referencedColumns), selection)
            resolver.append(spec.content)
            resolver.dropUnplottedSelections()
            return ChartResolvedMarks(resolver.instances.toList(), resolver.skippedRows, resolver.firstSkip, resolver.said.toList())
        }

        private val xKeys = setOf("x", "xStart", "xEnd")
        private val yKeys = setOf("y", "yStart", "yEnd")

        /** Joins the parts of a series key. */
        private val seriesSeparator = Char(0x1F).toString()

        // The one axis a position can spread a mark over, a start counting as its axis: x with bands or
        // dates, or y with them beside something on x, or x between two numbers. A mark on one axis
        // alone has none, unless that is x with bands or dates (measured on macOS 27).
        private fun positionAxis(values: Map<String, ChartScalar>): String? {
            fun hasBands(scalar: ChartScalar?): Boolean = scalar is ChartScalar.string || scalar is ChartScalar.date
            val x = values["x"] ?: values["xStart"]
            val y = values["y"] ?: values["yStart"]
            if (hasBands(x)) return "x"
            if (x == null) return null
            if (hasBands(y)) return "y"
            return if (y == null) null else "x"
        }

        // An axis named against the one a mark has changes nothing, and leaves a Plot's position to
        // apply (measured on macOS 27).
        private fun spreads(axis: ChartAxis?, key: String?): Boolean = when (axis) {
            ChartAxis.horizontal -> key == "x"
            ChartAxis.vertical -> key == "y"
            null -> key != null
        }

        private data class Place(val key: String, val start: Double, val end: Double)

        // A number, or a date at its bin, which ends where the bin does. Null for one that is no number.
        private fun positionPlace(scalar: ChartScalar, unit: CalendarUnit?): Place? = when (scalar) {
            is ChartScalar.string -> null
            is ChartScalar.number -> if (scalar.value.isFinite()) Place(ChartText.shortest(scalar.value), scalar.value, scalar.value) else null
            is ChartScalar.integer -> {
                val number = scalar.value.toDouble()
                Place(ChartText.shortest(number), number, number)
            }
            is ChartScalar.date -> {
                val bin = ChartDates.bin(scalar.value, unit)
                Place(ChartText.shortest(bin.first.seconds), bin.first.seconds, bin.second.seconds)
            }
        }

        private fun key(scalar: ChartScalar): String = when (scalar) {
            is ChartScalar.string -> scalar.value
            is ChartScalar.number -> ChartText.shortest(scalar.value)
            is ChartScalar.integer -> scalar.value.toString()
            is ChartScalar.date -> ChartText.shortest(scalar.value.seconds)
        }
    }

    /** Drops a selection mark at a category that no other mark plots on its axis. */
    private fun dropUnplottedSelections() {
        if (instances.none { it.readsSelection }) return
        val xCategories = mutableSetOf<String>()
        val yCategories = mutableSetOf<String>()
        for (instance in instances) {
            if (instance.readsSelection) continue
            for ((key, value) in instance.values) {
                val name = (value as? ChartScalar.string)?.value ?: continue
                if (key in xKeys) xCategories.add(name)
                if (key in yKeys) yCategories.add(name)
            }
        }
        instances.removeAll { instance ->
            if (!instance.readsSelection) return@removeAll false
            instance.mark.values.any { (key, plottable) ->
                if (plottable.source !is ChartPlottable.Source.selection) return@any false
                val name = (instance.values[key] as? ChartScalar.string)?.value ?: return@any false
                if (key in xKeys) name !in xCategories else name !in yCategories
            }
        }
    }

    private fun append(entries: List<ChartEntry>) {
        for (entry in entries) {
            when (entry) {
                is ChartEntry.mark -> instance(entry.spec, null)?.let { keep(it) }
                is ChartEntry.plot -> append(entry.entries)
                is ChartEntry.forEach -> {
                    val chartRows = columns
                    val data = entry.data
                    if (data != null) {
                        columns = ChartTypedColumns(data, ChartSpec.referencedColumns(entry.entries))
                        inlineData = true
                    }
                    appendRows(entry.entries)
                    columns = chartRows
                    inlineData = false
                }
            }
        }
    }

    private fun appendRows(entries: List<ChartEntry>) {
        val rowInstances = mutableListOf<ChartMarkInstance>()
        for (row in 0 until columns.rowCount) {
            rowInstances.clear()
            if (appendRow(entries, row, rowInstances)) {
                rowInstances.forEach { keep(it) }
            } else {
                skippedRows += 1
            }
        }
    }

    private fun keep(instance: ChartMarkInstance) {
        instances.add(instance)
        val text = instance.accessibleText
        if (!instance.readsSelection && text != null && said.size < ChartResolvedMarks.namedMarks) {
            said.add(text)
        }
    }

    // One row's marks; false as soon as one cannot be read.
    private fun appendRow(entries: List<ChartEntry>, row: Int, into: MutableList<ChartMarkInstance>): Boolean {
        for (entry in entries) {
            when (entry) {
                is ChartEntry.mark -> into.add(instance(entry.spec, row) ?: return false)
                is ChartEntry.plot -> if (!appendRow(entry.entries, row, into)) return false
                is ChartEntry.forEach -> return false
            }
        }
        return true
    }

    private fun read(plottable: ChartPlottable, row: Int?, key: String = ""): ChartScalar? {
        return when (val source = plottable.source) {
            is ChartPlottable.Source.literal -> source.scalar
            is ChartPlottable.Source.selection -> when (val part = if (source.axis == ChartAxis.horizontal) selection.x else selection.y) {
                is ChartSelectionPart.value -> part.scalar
                is ChartSelectionPart.range -> if (key.endsWith("Start")) part.start else if (key.endsWith("End")) part.end else null
                null -> null
            }
            is ChartPlottable.Source.column -> {
                row ?: return null
                val value = columns.scalar(row, ChartColumnRef(source.index, plottable.type))
                if (value == null && firstSkip == null) {
                    firstSkip = ChartSkippedCell(row, source.index, plottable.type, inlineData)
                }
                value
            }
        }
    }

    private fun instance(mark: ChartMarkSpec, row: Int?): ChartMarkInstance? {
        val values = mutableMapOf<String, ChartScalar>()
        var readsSelection = false
        for ((key, plottable) in mark.values) {
            values[key] = read(plottable, row, key) ?: return null
            if (plottable.source is ChartPlottable.Source.selection) readsSelection = true
        }
        var styleKey: String? = null
        var symbolKey: String? = null
        var lineStyleKey: String? = null
        var sizeKey: String? = null
        var positionKey: String? = null
        var positionValue: ChartPositionValue? = null
        var positionSpan: ChartDimension = ChartDimension.automatic
        val positionAxis = positionAxis(values)
        var colorValue: ChartScalar? = null
        var lineStyleValue: ChartScalar? = null
        var sizeValue: ChartScalar? = null
        val series = values["series"]
        val seriesParts = mutableListOf(if (series != null) key(series) else "")
        // The mark's own modifiers come first, a Plot's after them, and the first of each kind wins.
        var styled = false
        var lined = false
        var marked = false
        var sized = false
        for (modifier in mark.modifiers) {
            when (modifier) {
                is ChartMarkModifier.foregroundStyle -> styled = true
                is ChartMarkModifier.lineStyle -> lined = true
                is ChartMarkModifier.symbol -> marked = true
                is ChartMarkModifier.symbolArea, is ChartMarkModifier.symbolSize -> sized = true
                else -> {}
            }
            val plottable = modifier.plottable ?: continue
            val scalar = read(plottable, row) ?: return null
            when {
                modifier is ChartMarkModifier.foregroundStyleBy && !styled -> {
                    if (scalar is ChartScalar.string) styleKey = scalar.value else colorValue = scalar
                    if (series == null) seriesParts.add(key(scalar))
                    styled = true
                }
                modifier is ChartMarkModifier.lineStyleBy && !lined -> {
                    if (scalar is ChartScalar.string) lineStyleKey = scalar.value else lineStyleValue = scalar
                    if (series == null && mark.kind != ChartMarkKind.AreaMark) seriesParts.add(key(scalar))
                    lined = true
                }
                modifier is ChartMarkModifier.symbolBy && !marked -> {
                    if (scalar is ChartScalar.string) symbolKey = scalar.value
                    if (series == null && mark.kind != ChartMarkKind.AreaMark) seriesParts.add(key(scalar))
                    marked = true
                }
                modifier is ChartMarkModifier.symbolSizeBy && !sized -> {
                    if (scalar is ChartScalar.string) sizeKey = scalar.value else sizeValue = scalar
                    sized = true
                }
                modifier is ChartMarkModifier.position && positionKey == null && spreads(modifier.axis, positionAxis) -> {
                    if (scalar is ChartScalar.string) {
                        positionKey = scalar.value
                    } else {
                        val place = positionPlace(scalar, plottable.unit) ?: continue
                        positionKey = place.key
                        positionValue = ChartPositionValue(place.start, place.end)
                    }
                    positionSpan = modifier.span
                }
                else -> {}
            }
        }
        return ChartMarkInstance(
            mark = mark, values = values, styleKey = styleKey, symbolKey = symbolKey, lineStyleKey = lineStyleKey, sizeKey = sizeKey,
            accessibleText = if (said.size < ChartResolvedMarks.namedMarks) accessibleText(mark, row) else null,
            positionKey = positionKey, positionValue = positionValue, positionSpan = positionSpan, positionAxis = positionAxis,
            colorValue = colorValue, lineStyleValue = lineStyleValue, sizeValue = sizeValue,
            seriesKey = seriesParts.joinToString(seriesSeparator), row = row, readsSelection = readsSelection,
            annotationRow = annotationRow(mark, row),
        )
    }

    /** The row's cells when one of the mark's annotations reads them. */
    private fun annotationRow(mark: ChartMarkSpec, row: Int?): List<String> {
        if (row == null || row >= columns.rows.size) return emptyList()
        val reads = mark.modifiers.any { it is ChartMarkModifier.annotation && it.spec.readsRows }
        return if (reads) columns.rows[row] else emptyList()
    }

    private fun text(text: ChartTextValue, row: Int?): String = when (text) {
        is ChartTextValue.literal -> text.text
        is ChartTextValue.perRow -> if (row == null) text.text else TemplateHelper.substituteString(text.text, columns.rows[row])
    }

    // Backward, so the modifier nearest the mark is the one that stays.
    private fun accessibleText(mark: ChartMarkSpec, row: Int?): String? {
        var label: ChartTextValue? = null
        var value: ChartTextValue? = null
        var hidden = false
        for (modifier in mark.modifiers.asReversed()) {
            when (modifier) {
                is ChartMarkModifier.accessibilityLabel -> label = modifier.text
                is ChartMarkModifier.accessibilityValue -> value = modifier.text
                is ChartMarkModifier.accessibilityHidden -> hidden = modifier.value
                else -> {}
            }
        }
        if (hidden || (label == null && value == null)) return null
        val said = listOfNotNull(label, value).map { text(it, row) }.filter { it.isNotEmpty() }
        return if (said.isEmpty()) null else said.joinToString(", ")
    }
}
