package com.abracode.actionui.Helpers.Chart

import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIJson
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.actionui.Common.droppingUntypedElements
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/*
 Parses a Chart element's `chart` description into a typed ChartSpec: the Kotlin port of
 ActionUI/Core/Helpers/Chart/ChartDescription.swift, ChartMarkParsing.swift and ChartAxisMarks.swift.
 Every warning is Swift's word for word, and the cleaned JSON is Swift's (ChartParity/ checks both).
 The same parse serves the element's store, which keeps the cleaned JSON and logs what it dropped,
 and the renderer, which re-parses the stored JSON without a logger. Cleaning is idempotent.
*/

internal typealias Cleaned = MutableMap<String, JsonElement>

internal object ChartDescription {
    val supportedKeys = setOf(
        "columns", "data", "content", "chartXScale", "chartYScale", "chartXAxis", "chartYAxis",
        "chartXAxisLabel", "chartYAxisLabel", "chartLegend", "chartPlotStyle",
        "chartForegroundStyleScale", "chartSymbolScale", "chartLineStyleScale", "chartSymbolSizeScale",
        "chartXSelection", "chartYSelection", "chartAngleSelection",
        "chartScrollableAxes", "chartXVisibleDomain", "chartYVisibleDomain", "chartScrollPosition",
    )
    val plotStyleKeys = setOf(
        "padding", "background", "border", "frame", "cornerRadius", "clipShape", "shadow", "opacity", "offset", "foregroundStyle",
    )

    data class Column(val name: String?, val type: ChartColumnType?, val isBareName: Boolean) {
        /** A column given by bare name ("platform") is a string column. */
        val effectiveType: ChartColumnType? get() = type ?: if (isBareName) ChartColumnType.string else null
    }

    private fun ActionUILogger?.warn(message: String) {
        this?.log(message, LoggerLevel.warning)
    }

    /** Parses `description`: the cleaned JSON (unsupported or invalid parts removed) and the typed spec. */
    fun parse(description: JsonObject, logger: ActionUILogger?): Pair<JsonObject, ChartSpec> {
        val cleaned: Cleaned = LinkedHashMap()
        for (key in description.keys) {
            if (key !in supportedKeys) logger.warn("Chart: '$key' is not supported in a chart description; ignoring")
        }
        val columns = parseColumns(description["columns"], cleaned, logger)

        description["data"]?.let { data ->
            val rows = data.asArray
            if (rows != null && rows.all(::isDataRow)) {
                cleaned["data"] = rows
            } else {
                logger.warn("Chart: 'data' must be an array of rows, each an array of strings, numbers, booleans or null; ignoring")
            }
        }

        var content: List<ChartEntry> = emptyList()
        description["content"]?.let { raw ->
            val entries = raw.asArray
            if (entries != null) {
                val cleanedEntries = mutableListOf<JsonElement>()
                content = ChartMarkParsing.parseEntries(entries, insideForEach = false, columns = columns, cleaned = cleanedEntries, logger = logger)
                cleaned["content"] = JsonArray(cleanedEntries)
            } else {
                logger.warn("Chart: 'content' must be an array of chart content entries; ignoring")
            }
        }

        // One type per axis: number and integer may share an axis, string and date may not share
        // it with anything else. Marks that disagree with the first mark are dropped.
        val xType = axisType(content) { it.xValues }
        val yType = axisType(content) { it.yValues }
        val cleanedContent = (cleaned["content"] as? JsonArray)?.toMutableList() ?: mutableListOf()
        content = dropMismatched(content, cleanedContent, xType, yType, logger)
        if (cleaned["content"] != null) cleaned["content"] = JsonArray(cleanedContent)

        val x = parseAxis("X", xType, description, cleaned, logger)
        val y = parseAxis("Y", yType, description, cleaned, logger)
        val styles = parseStyleScales(content, description, cleaned, logger)
        val selection = parseSelection(content, xType, yType, description, cleaned, logger)
        content = typingSelectionValues(content, selection, logger)
        val scroll = parseScroll(xType, yType, description, cleaned, logger)

        var legendVisibility = ChartVisibility.automatic
        var legendPosition = ChartPosition.automatic
        description["chartLegend"]?.let { legend ->
            val visibility = legend.asString?.let { name -> ChartVisibility.entries.firstOrNull { it.name == name } }
            val position = legend.asObject?.get("position").asString
            val parsedPosition = position?.let { name -> ChartPosition.entries.firstOrNull { it.name == name } }
            when {
                visibility != null -> {
                    legendVisibility = visibility
                    cleaned["chartLegend"] = legend
                }
                parsedPosition != null -> {
                    legendPosition = parsedPosition
                    cleaned["chartLegend"] = JsonObject(mapOf("position" to JsonPrimitive(position)))
                }
                else -> logger.warn("Chart: 'chartLegend' must be \"automatic\", \"visible\", \"hidden\" or {\"position\": ...}; ignoring")
            }
        }

        var plotStyle: Map<String, JsonElement> = emptyMap()
        description["chartPlotStyle"]?.let { raw ->
            val properties = raw.asObject
            if (properties != null) {
                val visual = LinkedHashMap<String, JsonElement>()
                for ((key, value) in properties) {
                    if (key in plotStyleKeys) {
                        visual[key] = value
                    } else {
                        logger.warn("Chart: '$key' does not apply in chartPlotStyle (it takes ${plotStyleKeys.sorted().joinToString(", ")}); ignoring it")
                    }
                }
                plotStyle = visual
                cleaned["chartPlotStyle"] = JsonObject(visual)
            } else {
                logger.warn("Chart: 'chartPlotStyle' must be an object of View properties; ignoring")
            }
        }
        val spec = ChartSpec(
            columnCount = columns.size, content = content, x = x, y = y, styles = styles,
            legendVisibility = legendVisibility, legendPosition = legendPosition, plotStyle = plotStyle,
            selection = selection, scroll = scroll,
        )
        return JsonObject(cleaned) to spec
    }

    // MARK: - Columns and data

    fun parseColumns(value: JsonElement?, cleaned: Cleaned, logger: ActionUILogger?): List<Column> {
        value ?: return emptyList()
        val items = value.asArray ?: run {
            logger.warn("Chart: 'columns' must be an array; ignoring")
            return emptyList()
        }
        val columns = mutableListOf<Column>()
        val cleanedItems = mutableListOf<JsonElement>()
        val names = mutableSetOf<String>()
        for (item in items) {
            var name: String? = null
            var type: ChartColumnType? = null
            val plain = item.asString
            val obj = item.asObject
            if (plain != null) {
                name = plain
            } else if (obj != null) {
                name = obj["name"].asString
                obj["type"].asString?.let { typeName ->
                    type = ChartColumnType.entries.firstOrNull { it.name == typeName }
                    if (type == null) logger.warn("Chart: column type '$typeName' must be string, number, integer or date; leaving it untyped")
                }
            } else {
                logger.warn("Chart: a column must be a name or {\"name\", \"type\"}; leaving it unnamed")
            }
            val candidate = name
            if (candidate != null && (!ChartText.isIdentifier(candidate) || candidate in names)) {
                logger.warn("Chart: column name '$candidate' must be a unique identifier (letters, digits, _); leaving it unnamed")
                name = null
            }
            name?.let { names.add(it) }
            val isBareName = plain != null && name != null
            columns.add(Column(name, type, isBareName))
            if (name != null && type == null && isBareName) {
                cleanedItems.add(JsonPrimitive(name))
            } else {
                // An untyped {"name"} stays an object: as a bare name it would become a string column.
                val objectItem = LinkedHashMap<String, JsonElement>()
                name?.let { objectItem["name"] = JsonPrimitive(it) }
                type?.let { objectItem["type"] = JsonPrimitive(it.name) }
                cleanedItems.add(JsonObject(objectItem))
            }
        }
        cleaned["columns"] = JsonArray(cleanedItems)
        return columns
    }

    fun isDataRow(row: JsonElement): Boolean {
        val cells = row.asArray ?: return false
        return cells.all { it.asString != null || it.plainNumber != null || it.isBoolean() || it is JsonNull }
    }

    /** Inline `data` rows as row strings, by one rule on every platform. */
    fun rowStrings(data: JsonArray): List<List<String>> = data.mapNotNull { row -> row.asArray?.map(::cellString) }

    fun cellString(cell: JsonElement): String {
        cell.asString?.let { return it }
        cell.asBoolean?.let { return if (it) "true" else "false" }
        val value = cell.plainNumber ?: return ""
        if (value == 0.0) return "0"
        if (value == Math.floor(value) && Math.abs(value) < 9_007_199_254_740_992.0) return value.toLong().toString()
        return ChartText.shortest(value)
    }

    // MARK: - Plottable values

    fun parsePlottable(
        obj: JsonObject, role: String, insideForEach: Boolean, columns: List<Column>,
        selectionAxis: ChartAxis? = null, logger: ActionUILogger?,
    ): Pair<ChartPlottable, JsonObject>? {
        val label = obj["label"].asString ?: run {
            logger.warn("Chart: $role requires a 'label' string; ignoring the mark")
            return null
        }
        val cleaned: Cleaned = linkedMapOf("label" to JsonPrimitive(label))
        var declaredType: ChartColumnType? = null
        obj["type"].asString?.let { typeName ->
            declaredType = ChartColumnType.entries.firstOrNull { it.name == typeName }
            if (declaredType == null) {
                logger.warn("Chart: $role type '$typeName' must be string, number, integer or date; ignoring the type")
            } else {
                cleaned["type"] = JsonPrimitive(typeName)
            }
        }
        var unit: CalendarUnit? = null
        obj["unit"].asString?.let { unitName ->
            unit = calendarComponent(unitName)
            if (unit == null) {
                logger.warn("Chart: $role unit '$unitName' is not supported; ignoring the unit")
            } else {
                cleaned["unit"] = JsonPrimitive(unitName)
            }
        }

        val raw = obj["value"]
        val reference = raw.asString
        if (insideForEach && reference != null) {
            val index = columnIndex(reference, columns)
            if (index != null) {
                val columnType = if (index < columns.size) columns[index].effectiveType else null
                val type = declaredType ?: columnType ?: (if (unit != null) ChartColumnType.date else null)
                if (type == null) {
                    logger.warn("Chart: $role refers to column $reference, which has no type; give the column or the value a \"type\". Plotting it as text")
                    cleaned["value"] = JsonPrimitive(reference)
                    cleaned["type"] = JsonPrimitive(ChartColumnType.string.name)
                    return ChartPlottable(label, ChartPlottable.Source.column(index), ChartColumnType.string, null) to JsonObject(cleaned)
                }
                cleaned["value"] = JsonPrimitive(reference)
                return ChartPlottable(label, ChartPlottable.Source.column(index), type, if (type == ChartColumnType.date) unit else null) to JsonObject(cleaned)
            }
        }
        // "$selection" outside a ForEach reads the selection; its type is the axis's, set once known.
        if (!insideForEach && reference == ChartSelectionSpec.REFERENCE && declaredType != ChartColumnType.string) {
            if (selectionAxis == null) {
                logger.warn("Chart: $role value '${ChartSelectionSpec.REFERENCE}' reads the selection only as a plotted x or y value (x, xStart, xEnd, y, yStart, yEnd); plotting it as literal text")
                cleaned["value"] = JsonPrimitive(ChartSelectionSpec.REFERENCE)
                cleaned["type"] = JsonPrimitive(ChartColumnType.string.name)
                return ChartPlottable(label, ChartPlottable.Source.literal(ChartScalar.string(ChartSelectionSpec.REFERENCE)), ChartColumnType.string, null) to JsonObject(cleaned)
            }
            cleaned["value"] = JsonPrimitive(ChartSelectionSpec.REFERENCE)
            cleaned.remove("type")
            return ChartPlottable(label, ChartPlottable.Source.selection(selectionAxis), ChartColumnType.string, null) to JsonObject(cleaned)
        }
        // An explicit "type": "string" says the text is meant literally.
        var literalReference = false
        if (reference != null && isReferenceShaped(reference) && declaredType != ChartColumnType.string) {
            val reason = if (insideForEach) "names no column" else "is outside a ForEach"
            logger.warn("Chart: $role value '$reference' looks like a column reference but $reason; plotting it as literal text")
            literalReference = true
        }

        val number = raw.plainNumber
        if (number != null && raw != null) {
            cleaned["value"] = raw
            if (declaredType == ChartColumnType.integer) {
                val whole = exactLong(number) ?: run {
                    logger.warn("Chart: $role value ${swiftDescription(number)} is not a whole number in Int's range but the type is integer; ignoring the mark")
                    return null
                }
                return ChartPlottable(label, ChartPlottable.Source.literal(ChartScalar.integer(whole)), ChartColumnType.integer, null) to JsonObject(cleaned)
            }
            return ChartPlottable(label, ChartPlottable.Source.literal(ChartScalar.number(number)), ChartColumnType.number, null) to JsonObject(cleaned)
        }
        if (reference != null) {
            cleaned["value"] = JsonPrimitive(reference)
            if (declaredType == ChartColumnType.date || unit != null) {
                val date = ChartDates8601.parseDate(reference) ?: run {
                    logger.warn("Chart: $role value '$reference' is not an ISO 8601 date; ignoring the mark")
                    return null
                }
                cleaned["type"] = JsonPrimitive(ChartColumnType.date.name)
                return ChartPlottable(label, ChartPlottable.Source.literal(ChartScalar.date(date)), ChartColumnType.date, unit) to JsonObject(cleaned)
            }
            if (literalReference) cleaned["type"] = JsonPrimitive(ChartColumnType.string.name)
            return ChartPlottable(label, ChartPlottable.Source.literal(ChartScalar.string(reference)), ChartColumnType.string, null) to JsonObject(cleaned)
        }
        logger.warn("Chart: $role requires a 'value' (a column reference, a number or a string); ignoring the mark")
        return null
    }

    /** Int(exactly:) for a 64-bit Int. */
    fun exactLong(value: Double): Long? =
        if (value.isFinite() && value == Math.floor(value) && value >= -9.223372036854776E18 && value < 9.223372036854776E18) value.toLong() else null

    /** Swift's "\(double)" in a message. */
    fun swiftDescription(value: Double): String = ChartText.shortest(value)

    // MARK: - Axes

    private enum class AxisFamily { numeric, string, date }

    private fun family(type: ChartColumnType): AxisFamily = when (type) {
        ChartColumnType.number, ChartColumnType.integer -> AxisFamily.numeric
        ChartColumnType.string -> AxisFamily.string
        ChartColumnType.date -> AxisFamily.date
    }

    private fun styleType(entries: List<ChartEntry>, matches: (ChartMarkModifier) -> ChartPlottable?): ChartColumnType? =
        firstType(entries) { mark -> mark.modifiers.firstNotNullOfOrNull(matches) }

    /** Selection values take their axis's type, so they never decide it. */
    private fun axisType(entries: List<ChartEntry>, values: (ChartMarkSpec) -> List<ChartPlottable>): ChartColumnType? =
        firstType(entries) { mark -> values(mark).firstOrNull { !it.isSelection } }

    private fun firstType(entries: List<ChartEntry>, value: (ChartMarkSpec) -> ChartPlottable?): ChartColumnType? {
        for (entry in entries) {
            if (entry is ChartEntry.mark) {
                value(entry.spec)?.let { return it.type }
            } else {
                firstType(entry.children, value)?.let { return it }
            }
        }
        return null
    }

    private fun dropMismatched(
        entries: List<ChartEntry>, cleaned: MutableList<JsonElement>, xType: ChartColumnType?, yType: ChartColumnType?,
        logger: ActionUILogger?,
    ): List<ChartEntry> {
        val kept = mutableListOf<ChartEntry>()
        val keptCleaned = mutableListOf<JsonElement>()
        for ((entry, json) in entries.zip(cleaned)) {
            when (entry) {
                is ChartEntry.mark -> {
                    val mark = entry.spec
                    val otherX = xType?.let { type -> mark.xValues.firstOrNull { !it.isSelection && family(it.type) != family(type) } }
                    if (otherX != null) {
                        logger.warn("Chart: ${mark.kind.name} plots ${otherX.type.name} on an x axis of ${xType.name} values; ignoring it")
                        continue
                    }
                    val otherY = yType?.let { type -> mark.yValues.firstOrNull { !it.isSelection && family(it.type) != family(type) } }
                    if (otherY != null) {
                        logger.warn("Chart: ${mark.kind.name} plots ${otherY.type.name} on a y axis of ${yType.name} values; ignoring it")
                        continue
                    }
                    kept.add(entry)
                    keptCleaned.add(json)
                }
                else -> {
                    // The group keeps its own keys (a Plot's modifiers, a ForEach's data); only its content shrinks.
                    val groupJSON = LinkedHashMap(json.asObject ?: JsonObject(emptyMap()))
                    val childJSON = groupJSON["content"].asArray?.toMutableList() ?: mutableListOf()
                    val keptChildren = dropMismatched(entry.children, childJSON, xType, yType, logger)
                    kept.add(if (entry is ChartEntry.forEach) ChartEntry.forEach(keptChildren, entry.data) else ChartEntry.plot(keptChildren))
                    groupJSON["content"] = JsonArray(childJSON)
                    keptCleaned.add(JsonObject(groupJSON))
                }
            }
        }
        cleaned.clear()
        cleaned.addAll(keptCleaned)
        return kept
    }

    private fun parseSelection(
        entries: List<ChartEntry>, xType: ChartColumnType?, yType: ChartColumnType?, description: JsonObject, cleaned: Cleaned,
        logger: ActionUILogger?,
    ): ChartSelectionSpec {
        var spec = ChartSelectionSpec()
        for ((axis, type) in listOf("X" to xType, "Y" to yType)) {
            val key = "chart${axis}Selection"
            val raw = description[key] ?: continue
            val name = raw.asString
            val mode = name?.let { n -> ChartSelectionMode.entries.firstOrNull { it.name == n } }
            if (mode == null) {
                logger.warn("Chart: '$key' must be \"value\" or \"range\"; ignoring it")
                continue
            }
            if (type == null) {
                logger.warn("Chart: '$key' needs a mark that plots a value on the ${axis.lowercase()} axis; ignoring it")
                continue
            }
            // Swift orders a range of strings alphabetically, not as the categories stand on the axis.
            if (mode == ChartSelectionMode.range && type == ChartColumnType.string) {
                logger.warn("Chart: '$key' \"range\" needs a number or date axis, not categories; ignoring it")
                continue
            }
            cleaned[key] = JsonPrimitive(name)
            spec = if (axis == "X") {
                spec.copy(x = mode, xType = type, xDateOnly = type == ChartColumnType.date && dateOnly(entries) { it.xValues })
            } else {
                spec.copy(y = mode, yType = type, yDateOnly = type == ChartColumnType.date && dateOnly(entries) { it.yValues })
            }
        }
        description["chartAngleSelection"]?.let { raw ->
            val angleType = firstType(entries) { if (it.kind == ChartMarkKind.SectorMark) it.values["angle"] else null }
            when {
                raw.asString != ChartSelectionMode.value.name -> logger.warn("Chart: 'chartAngleSelection' must be \"value\"; ignoring it")
                angleType == null -> logger.warn("Chart: 'chartAngleSelection' needs a SectorMark; ignoring it")
                else -> {
                    cleaned["chartAngleSelection"] = JsonPrimitive(ChartSelectionMode.value.name)
                    spec = spec.copy(angle = true, angleType = angleType)
                }
            }
        }
        return spec
    }

    /** The longest visible length of a date axis, in seconds: about 30 million years. */
    const val maxDateVisibleLength = 1e15

    private fun parseScroll(
        xType: ChartColumnType?, yType: ChartColumnType?, description: JsonObject, cleaned: Cleaned, logger: ActionUILogger?,
    ): ChartScrollSpec {
        var spec = ChartScrollSpec(xType = xType, yType = yType)
        description["chartScrollableAxes"]?.let { raw ->
            val array = raw.asArray
            val names: List<String>? = raw.asString?.let { listOf(it) } ?: array?.mapNotNull { it.asString }
            val count = array?.size ?: 1
            val axes = names?.mapNotNull { mapOf("horizontal" to ChartAxes.horizontal, "vertical" to ChartAxes.vertical)[it] } ?: emptyList()
            // A repeated axis merges into one, as the verifier accepts it.
            if (names != null && axes.isNotEmpty() && axes.size == count) {
                var union = spec.axes
                axes.forEach { union = union.union(it) }
                spec = spec.copy(axes = union)
                cleaned["chartScrollableAxes"] = raw
            } else {
                logger.warn("Chart: 'chartScrollableAxes' must be \"horizontal\", \"vertical\" or both in an array; ignoring it")
            }
        }
        for ((axis, type) in listOf("X" to xType, "Y" to yType)) {
            val key = "chart${axis}VisibleDomain"
            val scrolls = (if (axis == "X") ChartAxes.horizontal else ChartAxes.vertical) in spec.axes
            val direction = if (axis == "X") "horizontal" else "vertical"
            val raw = description[key] ?: continue
            if (!scrolls) {
                logger.warn("Chart: '$key' needs chartScrollableAxes with \"$direction\"; ignoring it")
                continue
            }
            if (type == null) {
                logger.warn("Chart: '$key' needs a mark that plots a value on the ${axis.lowercase()} axis; ignoring it")
                continue
            }
            val obj = raw.asObject ?: JsonObject(emptyMap())
            for (name in obj.keys) {
                if (name != "length") logger.warn("Chart: $key.$name is not supported; ignoring it")
            }
            val number = obj["length"].plainNumber
            val length: ChartVisibleLength? = when {
                number == null -> null
                type == ChartColumnType.string ->
                    if (number >= 1 && number == swiftRounded(number) && number <= Int.MAX_VALUE.toDouble()) ChartVisibleLength.categories(number.toInt()) else null
                type == ChartColumnType.number || type == ChartColumnType.integer ->
                    if (number.isFinite() && number > 0) ChartVisibleLength.amount(number) else null
                // Swift Charts stops the app at a date length of about 1e19 seconds (Int's range).
                else -> if (number > 0 && number <= maxDateVisibleLength) ChartVisibleLength.amount(number) else null
            }
            if (length == null) {
                val unit = when (type) {
                    ChartColumnType.string -> "a whole count of categories"
                    ChartColumnType.date -> "a number of seconds above 0 and at most 1e15"
                    else -> "a number above 0"
                }
                logger.warn("Chart: '$key' must be {\"length\": n}, n $unit on this axis; ignoring it")
                continue
            }
            cleaned[key] = JsonObject(obj.filterKeys { it == "length" })
            spec = if (axis == "X") spec.copy(xLength = length) else spec.copy(yLength = length)
        }
        description["chartScrollPosition"]?.let { raw ->
            val obj = raw.asObject ?: run {
                logger.warn("Chart: 'chartScrollPosition' must be {\"initialX\", \"initialY\"}; ignoring it")
                return spec
            }
            val cleanedPosition = LinkedHashMap<String, JsonElement>()
            for (key in obj.keys) {
                if (key != "initialX" && key != "initialY") logger.warn("Chart: chartScrollPosition.$key is not supported; ignoring it")
            }
            for ((key, axis, type) in listOf(Triple("initialX", ChartAxes.horizontal, xType), Triple("initialY", ChartAxes.vertical, yType))) {
                val value = obj[key] ?: continue
                if (axis !in spec.axes) {
                    logger.warn("Chart: chartScrollPosition.$key needs chartScrollableAxes with \"${if (axis == ChartAxes.horizontal) "horizontal" else "vertical"}\"; ignoring it")
                    continue
                }
                var scalar = type?.let { ChartSelectionCodec.scalar(value, it) }
                if (type == null || scalar == null) {
                    logger.warn("Chart: chartScrollPosition.$key must be a value of the axis's type${type?.let { " (${it.name})" } ?: ""}; ignoring it")
                    continue
                }
                val text = value.asString
                if (scalar is ChartScalar.date && text != null) scalar = ChartScalar.date(axisDate(scalar.value, text))
                spec = if (axis == ChartAxes.horizontal) spec.copy(initialX = scalar) else spec.copy(initialY = scalar)
                cleanedPosition[key] = value
            }
            if (cleanedPosition.isNotEmpty()) cleaned["chartScrollPosition"] = JsonObject(cleanedPosition)
        }
        return spec
    }

    /** Whether the first value plotted on an axis has a unit of a day or coarser. */
    private fun dateOnly(entries: List<ChartEntry>, values: (ChartMarkSpec) -> List<ChartPlottable>): Boolean {
        val coarse = setOf(CalendarUnit.era, CalendarUnit.year, CalendarUnit.quarter, CalendarUnit.month, CalendarUnit.weekOfYear,
                           CalendarUnit.weekOfMonth, CalendarUnit.day)
        var found = false
        var unit: CalendarUnit? = null
        fun find(entries: List<ChartEntry>) {
            for (entry in entries) {
                if (found) return
                if (entry is ChartEntry.mark) {
                    values(entry.spec).firstOrNull { !it.isSelection }?.let {
                        found = true
                        unit = it.unit
                    }
                } else {
                    find(entry.children)
                }
            }
        }
        find(entries)
        return unit?.let { it in coarse } ?: false
    }

    /** "$selection" values take the type of the axis they are plotted on (only outside a ForEach). */
    private fun typingSelectionValues(entries: List<ChartEntry>, spec: ChartSelectionSpec, logger: ActionUILogger?): List<ChartEntry> =
        entries.map { entry ->
            when (entry) {
                is ChartEntry.mark -> {
                    val mark = entry.spec
                    val values = LinkedHashMap(mark.values)
                    for ((key, value) in mark.values) {
                        val source = value.source as? ChartPlottable.Source.selection ?: continue
                        val horizontal = source.axis == ChartAxis.horizontal
                        val name = if (horizontal) "X" else "Y"
                        val mode = if (horizontal) spec.x else spec.y
                        val type = if (horizontal) spec.xType else spec.yType
                        if (mode == null) {
                            logger.warn("Chart: ${mark.kind.name}.$key reads the selection, but the description has no chart${name}Selection; the mark is never drawn")
                        } else if (mode == ChartSelectionMode.range && (key == "x" || key == "y")) {
                            logger.warn("Chart: ${mark.kind.name}.$key reads a range selection, which only ${key}Start and ${key}End can read; the mark is never drawn")
                        }
                        values[key] = ChartPlottable(value.label, value.source, type ?: ChartColumnType.string, null)
                    }
                    ChartEntry.mark(mark.copy(values = values))
                }
                is ChartEntry.plot -> ChartEntry.plot(typingSelectionValues(entry.entries, spec, logger))
                is ChartEntry.forEach -> entry
            }
        }

    private fun parseAxis(axis: String, axisType: ChartColumnType?, description: JsonObject, cleaned: Cleaned, logger: ActionUILogger?): ChartAxisSpec {
        var spec = ChartAxisSpec()
        val scaleKey = "chart${axis}Scale"
        description[scaleKey]?.let { scale ->
            val obj = scale.asObject
            if (obj != null) {
                val cleanedScale = LinkedHashMap<String, JsonElement>()
                obj["domain"]?.let { domain ->
                    val parsed = parseDomain(domain, axisType)
                    if (parsed != null) {
                        spec = spec.copy(domain = parsed)
                        cleanedScale["domain"] = domain
                    } else {
                        logger.warn("Chart: $scaleKey.domain must be two numbers or two dates (a range), a list of one or more strings, or {\"automatic\": {...}}, typed by the axis; ignoring it")
                    }
                }
                obj["range"]?.let { range ->
                    val parsed = parseRange(range)
                    if (parsed != null) {
                        spec = spec.copy(range = parsed)
                        cleanedScale["range"] = range
                    } else {
                        logger.warn("Chart: $scaleKey.range must be {\"startPadding\", \"endPadding\"}, {\"padding\"} or two numbers (points); ignoring it")
                    }
                }
                obj["type"]?.let { type ->
                    val parsed = parseScaleType(type)
                    if (parsed != null) {
                        val problem = scaleTypeProblem(type, axisType, spec.domain)
                        if (problem != null) {
                            logger.warn("Chart: $scaleKey.type $problem; ignoring it")
                        } else {
                            spec = spec.copy(scaleType = parsed)
                            cleanedScale["type"] = type
                        }
                    } else {
                        logger.warn("Chart: $scaleKey.type must be linear, log, date, category, squareRoot, symmetricLog, {\"power\": {\"exponent\"}} or {\"symmetricLog\": {\"slopeAtZero\"}}; ignoring it")
                    }
                }
                for (key in obj.keys) {
                    if (key !in listOf("domain", "range", "type")) logger.warn("Chart: '$key' in $scaleKey is not supported; ignoring it")
                }
                cleaned[scaleKey] = JsonObject(cleanedScale)
            } else {
                logger.warn("Chart: $scaleKey must be an object with 'domain', 'range' or 'type'; ignoring it")
            }
        }
        val axisKey = "chart${axis}Axis"
        description[axisKey]?.let { visibility ->
            val name = visibility.asString
            val parsed = name?.let { n -> ChartVisibility.entries.firstOrNull { it.name == n } }
            val items = visibility.asArray
            when {
                parsed != null -> {
                    spec = spec.copy(visibility = parsed)
                    cleaned[axisKey] = JsonPrimitive(name)
                }
                items != null -> {
                    val (specs, cleanedMarks) = ChartAxisMarksParsing.parseAxisMarks(items, axisKey, axisType, logger)
                    spec = spec.copy(marks = specs)
                    cleaned[axisKey] = JsonArray(cleanedMarks)
                }
                else -> logger.warn("Chart: $axisKey must be \"automatic\", \"visible\", \"hidden\" or an array of AxisMarks; ignoring it")
            }
        }
        val labelKey = "chart${axis}AxisLabel"
        description[labelKey]?.let { label ->
            val text = label.asString
            val obj = label.asObject
            val objectText = obj?.get("text").asString
            when {
                text != null -> {
                    spec = spec.copy(label = text)
                    cleaned[labelKey] = JsonPrimitive(text)
                }
                obj != null && objectText != null -> {
                    spec = spec.copy(label = objectText)
                    val cleanedLabel = LinkedHashMap<String, JsonElement>()
                    cleanedLabel["text"] = JsonPrimitive(objectText)
                    obj["position"].asString?.let { position ->
                        ChartPosition.entries.firstOrNull { it.name == position }?.let {
                            spec = spec.copy(labelPosition = it)
                            cleanedLabel["position"] = JsonPrimitive(position)
                        }
                    }
                    obj["alignment"].asString?.let { alignment ->
                        ChartAlignment.entries.firstOrNull { it.name == alignment }?.let {
                            spec = spec.copy(labelAlignment = it)
                            cleanedLabel["alignment"] = JsonPrimitive(alignment)
                        }
                    }
                    obj["spacing"].plainNumber?.let { spacing ->
                        spec = spec.copy(labelSpacing = spacing)
                        cleanedLabel["spacing"] = obj["spacing"]!!
                    }
                    for (key in obj.keys) {
                        if (cleanedLabel[key] == null) logger.warn("Chart: '$key' in $labelKey is not supported or not valid; ignoring it")
                    }
                    cleaned[labelKey] = JsonObject(cleanedLabel)
                }
                else -> logger.warn("Chart: $labelKey must be a string or {\"text\", \"position\", \"alignment\", \"spacing\"}; ignoring it")
            }
        }
        return spec
    }

    // MARK: - Style scales

    private fun parseStyleScales(content: List<ChartEntry>, description: JsonObject, cleaned: Cleaned, logger: ActionUILogger?): ChartStyleScales {
        // Each scale is {"domain", "range"}; the domain is typed by its channel's by-values.
        fun <R> scale(key: String, byType: ChartColumnType?, rangeForms: String, parseRange: (JsonElement) -> R?): Pair<ChartDomain?, R?> {
            val raw = description[key] ?: return null to null
            val obj = raw.asObject ?: run {
                logger.warn("Chart: $key must be an object with 'domain' and/or 'range'; ignoring it")
                return null to null
            }
            val cleanedScale = LinkedHashMap<String, JsonElement>()
            var domain: ChartDomain? = null
            var range: R? = null
            obj["domain"]?.let { rawDomain ->
                val parsed = parseDomain(rawDomain, byType)
                if (parsed != null) {
                    domain = parsed
                    cleanedScale["domain"] = rawDomain
                } else {
                    logger.warn("Chart: $key.domain must be two numbers or two dates (a range), a list of one or more strings, or {\"automatic\": {...}}, typed by the {\"by\"} values it styles; ignoring it")
                }
            }
            obj["range"]?.let { rawRange ->
                val parsed = parseRange(rawRange)
                if (parsed != null) {
                    range = parsed
                    cleanedScale["range"] = rawRange
                } else {
                    logger.warn("Chart: $key.range must be $rangeForms; ignoring it")
                }
            }
            for (name in obj.keys) {
                if (name != "domain" && name != "range") logger.warn("Chart: '$name' in $key is not supported; ignoring it")
            }
            cleaned[key] = JsonObject(cleanedScale)
            return domain to range
        }
        // A non-empty list whose items all parse.
        fun <T> list(raw: JsonElement, item: (JsonElement) -> T?): List<T>? {
            val items = raw.asArray ?: return null
            if (items.isEmpty()) return null
            val parsed = items.mapNotNull(item)
            return if (parsed.size == items.size) parsed else null
        }
        fun color(raw: JsonElement): ColorSpec? = ColorSpec.parse(raw.asString)

        val foreground = scale("chartForegroundStyleScale", styleType(content) { (it as? ChartMarkModifier.foregroundStyleBy)?.value },
                               "a list of colors or {\"gradient\": [colors]}") { raw ->
            val obj = raw.asObject
            val stops = obj?.get("gradient")
            if (obj != null && obj.size == 1 && stops != null) {
                list(stops, ::color)?.let { ChartColorRange.gradient(it) }
            } else {
                list(raw, ::color)?.let { ChartColorRange.colors(it) }
            }
        }
        val symbol = scale("chartSymbolScale", styleType(content) { (it as? ChartMarkModifier.symbolBy)?.value },
                           "a list of circle, square, triangle, diamond, pentagon, plus, cross or asterisk") { raw ->
            list(raw) { item -> item.asString?.let { name -> ChartSymbol.entries.firstOrNull { it.name == name } } }
        }
        val lineStyle = scale("chartLineStyleScale", styleType(content) { (it as? ChartMarkModifier.lineStyleBy)?.value },
                              "a list of stroke styles {\"lineWidth\", \"lineCap\", \"lineJoin\", \"miterLimit\", \"dash\", \"dashPhase\"}") { raw ->
            list(raw) { item -> item.asObject?.let(ChartMarkParsing::parseStrokeStyle) }
        }
        // Two numbers, smallest and largest symbol area.
        val symbolSize = scale("chartSymbolSizeScale", styleType(content) { (it as? ChartMarkModifier.symbolSizeBy)?.value },
                               "two numbers 0 or more, the smallest and largest symbol area") { raw ->
            val items = raw.asArray
            val low = items?.getOrNull(0).plainNumber
            val high = items?.getOrNull(1).plainNumber
            if (items != null && items.size == 2 && low != null && high != null && low >= 0 && low <= high) ChartRange(low, high) else null
        }
        return ChartStyleScales(
            foregroundDomain = foreground.first ?: ChartDomain.automatic(),
            foregroundRange = foreground.second,
            symbolDomain = symbol.first ?: ChartDomain.automatic(),
            symbolRange = symbol.second ?: emptyList(),
            lineStyleDomain = lineStyle.first ?: ChartDomain.automatic(),
            lineStyleRange = lineStyle.second ?: emptyList(),
            symbolSizeDomain = symbolSize.first ?: ChartDomain.automatic(),
            symbolSizeRange = symbolSize.second,
        )
    }

    private fun parseRange(value: JsonElement): ChartPositionRange? {
        value.asObject?.let { obj ->
            if (obj.size == 1) {
                obj["padding"].numberOrBoolean?.let { return ChartPositionRange.plotDimension(it, it) }
            }
            val keys = obj.keys
            if (keys.isEmpty() || !setOf("startPadding", "endPadding").containsAll(keys)) return null
            val start = obj["startPadding"].numberOrBoolean
            val end = obj["endPadding"].numberOrBoolean
            if ((obj["startPadding"] != null && start == null) || (obj["endPadding"] != null && end == null)) return null
            return ChartPositionRange.plotDimension(start ?: 0.0, end ?: 0.0)
        }
        val items = value.asArray
        if (items != null && items.size == 2) {
            val low = items[0].numberOrBoolean
            val high = items[1].numberOrBoolean
            if (low != null && high != null && low <= high) return ChartPositionRange.points(ChartRange(low, high))
        }
        return null
    }

    private fun parseScaleType(value: JsonElement): ChartScaleType? {
        value.asString?.let { name ->
            return when (name) {
                "linear" -> ChartScaleType.linear
                "log" -> ChartScaleType.log
                "date" -> ChartScaleType.date
                "category" -> ChartScaleType.category
                "squareRoot" -> ChartScaleType.squareRoot
                "symmetricLog" -> ChartScaleType.symmetricLog(null)
                else -> null
            }
        }
        val obj = value.asObject
        if (obj != null && obj.size == 1) {
            obj["power"].asObject?.get("exponent").numberOrBoolean?.let { return ChartScaleType.power(it) }
            obj["symmetricLog"].asObject?.get("slopeAtZero").numberOrBoolean?.let { return ChartScaleType.symmetricLog(it) }
        }
        return null
    }

    // Swift Charts stops the app (a fatal error) for some scale types on a number or date axis:
    // "date" and "category" always, and log, squareRoot or power whenever a plotted value, a bar's
    // zero baseline included, is outside the type's domain (measured on macOS 27). An explicit domain
    // inside the type's own avoids that, so those three need one. A string axis, or an axis that
    // plots no values, takes any type unharmed.
    private fun scaleTypeProblem(raw: JsonElement, axisType: ChartColumnType?, domain: ChartDomain): String? {
        if (axisType == null || family(axisType) == AxisFamily.string) return null
        val name = raw.asString ?: raw.asObject?.keys?.firstOrNull() ?: ""
        return when (name) {
            "date", "category" -> "$name does not apply to an axis of ${axisType.name} values"
            "log", "squareRoot", "power" -> {
                if (family(axisType) == AxisFamily.date) return "$name does not apply to an axis of dates"
                // A power of 0 always fails; a negative power, like log, fails at 0.
                val exponent = raw.asObject?.get("power").asObject?.get("exponent").numberOrBoolean ?: 1.0
                if (exponent == 0.0) return "power needs a nonzero exponent"
                val aboveZero = name == "log" || exponent < 0
                val inside: (Double) -> Boolean = if (aboveZero) { v -> v > 0 } else { v -> v >= 0 }
                if (domain !is ChartDomain.numbers || !inside(domain.range.lowerBound)) {
                    return "$name needs a 'domain' of two numbers whose low end is ${if (aboveZero) "above 0" else "0 or more"}"
                }
                null
            }
            else -> null
        }
    }

    private fun parseDomain(value: JsonElement, axisType: ChartColumnType?): ChartDomain? {
        val obj = value.asObject
        val automatic = obj?.get("automatic").asObject
        if (obj != null && automatic != null && obj.size == 1) {
            return ChartDomain.automatic(automatic["includesZero"].asBoolean, automatic["reversed"].asBoolean)
        }
        val items = value.asArray ?: return null
        val family = axisType?.let(::family)
        if (family == null || family == AxisFamily.numeric) {
            if (items.size == 2) {
                val low = items[0].plainNumber
                val high = items[1].plainNumber
                if (low != null && high != null && low <= high) return ChartDomain.numbers(ChartRange(low, high))
            }
        }
        val strings = items.map { it.asString ?: return null }
        // An empty list would type as strings: a scale with no categories.
        if (strings.isEmpty()) return null
        if (family == AxisFamily.date) {
            if (strings.size != 2) return null
            val low = ChartDates8601.parseDate(strings[0])?.let { axisDate(it, strings[0]) } ?: return null
            val high = ChartDates8601.parseDate(strings[1])?.let { axisDate(it, strings[1]) } ?: return null
            if (low > high) return null
            return ChartDomain.dates(ChartRange(low, high))
        }
        if (family == null || family == AxisFamily.string) return ChartDomain.strings(strings)
        return null
    }

    /** A calendar day ("2026-09-20") places an axis at the start of that day; a time of day is kept. */
    fun axisDate(date: ChartDate, text: String): ChartDate =
        if (text.contains('-') && !text.contains('T')) ChartCalendar.current.startOfDay(date) else date

    // MARK: - Small parsers

    fun calendarComponent(name: String): CalendarUnit? = when (name) {
        "year" -> CalendarUnit.year
        "quarter" -> CalendarUnit.quarter
        "month" -> CalendarUnit.month
        "weekOfYear" -> CalendarUnit.weekOfYear
        "weekOfMonth" -> CalendarUnit.weekOfMonth
        "day" -> CalendarUnit.day
        "hour" -> CalendarUnit.hour
        "minute" -> CalendarUnit.minute
        "second" -> CalendarUnit.second
        else -> null
    }

    /** "$N" (1-based) or "$name"; null when it is neither or names no column. */
    fun columnIndex(reference: String, columns: List<Column>): Int? {
        if (!reference.startsWith("$")) return null
        val body = reference.substring(1)
        val number = ChartText.parseInt(body)
        if (number != null && body.all { it.code < 128 }) {
            // A positional reference may go past the declared columns: rows can be wider.
            return if (number >= 1) minOf(number - 1, Int.MAX_VALUE.toLong()).toInt() else null
        }
        val index = columns.indexOfFirst { it.name == body }
        return if (index >= 0) index else null
    }

    fun isReferenceShaped(string: String): Boolean {
        if (!string.startsWith("$") || string.codePointCount(0, string.length) <= 1) return false
        val body = string.substring(1)
        return ChartText.isIdentifier(body) || ChartText.parseInt(body) != null
    }
}

// MARK: - Marks and modifiers (ChartMarkParsing.swift)

internal object ChartMarkParsing {
    val argumentKeys = listOf("x", "y", "xStart", "xEnd", "yStart", "yEnd", "series", "angle", "angularInset")
    val dimensionKeys = listOf("width", "height", "stacking", "innerRadius", "outerRadius")
    val modifierKeys = listOf(
        "foregroundStyle", "symbol", "symbolSize", "lineStyle", "interpolationMethod", "position", "cornerRadius",
        "opacity", "zIndex", "offset", "blur", "shadow", "alignsMarkStylesWithPlotArea",
        "accessibilityLabel", "accessibilityValue", "accessibilityIdentifier", "accessibilityHidden", "annotation",
    )

    private class FormPattern(val form: ChartMarkForm, val values: Set<String>, val points: Set<String>, val dimensions: Set<String>, val text: String)

    private fun p(form: ChartMarkForm, values: Set<String>, points: Set<String>, dimensions: Set<String>, text: String) =
        FormPattern(form, values, points, dimensions, text)

    // From the SDK's initializers (Charts.swiftinterface).
    private fun patterns(kind: ChartMarkKind): List<FormPattern> = when (kind) {
        ChartMarkKind.BarMark -> listOf(
            p(ChartMarkForm.xy, setOf("x", "y"), setOf(), setOf("width", "height", "stacking"), "x + y"),
            p(ChartMarkForm.xPoints, setOf("x"), setOf("yStart", "yEnd"), setOf("width", "stacking"), "x (+ yStart/yEnd points)"),
            p(ChartMarkForm.xPair, setOf("x", "yStart", "yEnd"), setOf(), setOf("width"), "x + yStart + yEnd"),
            p(ChartMarkForm.yPoints, setOf("y"), setOf("xStart", "xEnd"), setOf("height", "stacking"), "(xStart/xEnd points +) y"),
            p(ChartMarkForm.pointsPair, setOf("yStart", "yEnd"), setOf("xStart", "xEnd"), setOf(), "(xStart/xEnd points +) yStart + yEnd"),
            p(ChartMarkForm.pairY, setOf("xStart", "xEnd", "y"), setOf(), setOf("height"), "xStart + xEnd + y"),
            p(ChartMarkForm.pairPoints, setOf("xStart", "xEnd"), setOf("yStart", "yEnd"), setOf(), "xStart + xEnd (+ yStart/yEnd points)"),
        )
        ChartMarkKind.LineMark -> listOf(
            p(ChartMarkForm.xy, setOf("x", "y"), setOf(), setOf(), "x + y"),
            p(ChartMarkForm.xySeries, setOf("x", "y", "series"), setOf(), setOf(), "x + y + series"),
        )
        ChartMarkKind.PointMark -> listOf(
            p(ChartMarkForm.xy, setOf("x", "y"), setOf(), setOf(), "x + y"),
            p(ChartMarkForm.yPoints, setOf("y"), setOf("x"), setOf(), "(x point +) y"),
            p(ChartMarkForm.xPoints, setOf("x"), setOf("y"), setOf(), "x (+ y point)"),
        )
        ChartMarkKind.RuleMark -> listOf(
            p(ChartMarkForm.pointsPair, setOf("yStart", "yEnd"), setOf("x"), setOf(), "(x point +) yStart + yEnd"),
            p(ChartMarkForm.xPoints, setOf("x"), setOf("yStart", "yEnd"), setOf(), "x (+ yStart/yEnd points)"),
            p(ChartMarkForm.xPair, setOf("x", "yStart", "yEnd"), setOf(), setOf(), "x + yStart + yEnd"),
            p(ChartMarkForm.yPoints, setOf("y"), setOf("xStart", "xEnd"), setOf(), "(xStart/xEnd points +) y"),
            p(ChartMarkForm.pairPoints, setOf("xStart", "xEnd"), setOf("y"), setOf(), "xStart + xEnd (+ y point)"),
            p(ChartMarkForm.pairY, setOf("xStart", "xEnd", "y"), setOf(), setOf(), "xStart + xEnd + y"),
        )
        ChartMarkKind.AreaMark -> listOf(
            p(ChartMarkForm.xy, setOf("x", "y"), setOf(), setOf("stacking"), "x + y"),
            p(ChartMarkForm.pairY, setOf("xStart", "xEnd", "y"), setOf(), setOf(), "xStart + xEnd + y"),
            p(ChartMarkForm.xPair, setOf("x", "yStart", "yEnd"), setOf(), setOf(), "x + yStart + yEnd"),
            p(ChartMarkForm.xySeries, setOf("x", "y", "series"), setOf(), setOf("stacking"), "x + y + series"),
            p(ChartMarkForm.pairYSeries, setOf("xStart", "xEnd", "y", "series"), setOf(), setOf(), "xStart + xEnd + y + series"),
            p(ChartMarkForm.xPairSeries, setOf("x", "yStart", "yEnd", "series"), setOf(), setOf(), "x + yStart + yEnd + series"),
        )
        ChartMarkKind.RectangleMark -> listOf(
            p(ChartMarkForm.xy, setOf("x", "y"), setOf(), setOf("width", "height"), "x + y"),
            p(ChartMarkForm.xPoints, setOf("x"), setOf("yStart", "yEnd"), setOf("width"), "x (+ yStart/yEnd points)"),
            p(ChartMarkForm.yPoints, setOf("y"), setOf("xStart", "xEnd"), setOf("height"), "(xStart/xEnd points +) y"),
            p(ChartMarkForm.pairY, setOf("xStart", "xEnd", "y"), setOf(), setOf("height"), "xStart + xEnd + y"),
            p(ChartMarkForm.pairPoints, setOf("xStart", "xEnd"), setOf("yStart", "yEnd"), setOf(), "xStart + xEnd (+ yStart/yEnd points)"),
            p(ChartMarkForm.xPair, setOf("x", "yStart", "yEnd"), setOf(), setOf("width"), "x + yStart + yEnd"),
            p(ChartMarkForm.pointsPair, setOf("yStart", "yEnd"), setOf("xStart", "xEnd"), setOf(), "(xStart/xEnd points +) yStart + yEnd"),
            p(ChartMarkForm.pairPair, setOf("xStart", "xEnd", "yStart", "yEnd"), setOf(), setOf(), "xStart + xEnd + yStart + yEnd"),
            p(ChartMarkForm.pointsOnly, setOf(), setOf("xStart", "xEnd", "yStart", "yEnd"), setOf(), "xStart/xEnd/yStart/yEnd points"),
        )
        ChartMarkKind.SectorMark -> listOf(
            p(ChartMarkForm.angle, setOf("angle"), setOf("angularInset"), setOf("innerRadius", "outerRadius"), "angle (+ angularInset points)"),
        )
    }

    private fun ActionUILogger?.warn(message: String) {
        this?.log(message, LoggerLevel.warning)
    }

    fun parseEntries(
        entries: List<JsonElement>, insideForEach: Boolean, columns: List<ChartDescription.Column>, cleaned: MutableList<JsonElement>,
        logger: ActionUILogger?,
    ): List<ChartEntry> {
        val result = mutableListOf<ChartEntry>()
        for (item in entries) {
            val entry = item.asObject
            val type = entry?.get("type").asString
            if (entry == null || type == null) {
                logger.warn("Chart: a content entry must be an object with a 'type'; ignoring it")
                continue
            }
            if (type == "ForEach") {
                if (insideForEach) {
                    logger.warn("Chart: a ForEach cannot be inside another ForEach; ignoring it")
                    continue
                }
                val children = entry["content"].asArray ?: run {
                    logger.warn("Chart: ForEach requires 'content' (an array); ignoring it")
                    null
                } ?: continue
                for (key in entry.keys) {
                    if (key !in listOf("type", "content", "data", "columns")) logger.warn("Chart: '$key' is not supported on ForEach; ignoring it")
                }
                val cleanedForEach: Cleaned = linkedMapOf("type" to JsonPrimitive("ForEach"))
                // Its own inline rows stay in the description, laid out by its own columns when it has them.
                var data: List<List<String>>? = null
                var rowColumns = columns
                entry["data"]?.let { raw ->
                    val rows = raw.asArray
                    if (rows != null && rows.all(ChartDescription::isDataRow)) {
                        data = ChartDescription.rowStrings(rows)
                        cleanedForEach["data"] = rows
                    } else {
                        logger.warn("Chart: ForEach 'data' must be an array of rows, each an array of strings, numbers, booleans or null; drawing it over the chart's rows")
                    }
                }
                entry["columns"]?.let { rawColumns ->
                    if (data != null) {
                        val own = ChartDescription.parseColumns(rawColumns, cleanedForEach, logger)
                        // Columns that are not an array are ignored (and not kept), so the chart's lay out the data.
                        if (cleanedForEach["columns"] != null) rowColumns = own
                    } else {
                        logger.warn("Chart: ForEach 'columns' lay out its own 'data', which it does not have; ignoring them")
                    }
                }
                val cleanedChildren = mutableListOf<JsonElement>()
                val parsed = parseEntries(children, insideForEach = true, columns = rowColumns, cleaned = cleanedChildren, logger = logger)
                result.add(ChartEntry.forEach(parsed, data))
                cleanedForEach["content"] = JsonArray(cleanedChildren)
                cleaned.add(JsonObject(cleanedForEach))
                continue
            }
            if (type == "Plot") {
                val known = setOf("type", "content") + modifierKeys
                for (key in entry.keys) {
                    if (key !in known) logger.warn("Chart: '$key' is not supported on Plot; ignoring it")
                }
                val children = entry["content"].asArray ?: run {
                    logger.warn("Chart: Plot requires 'content' (an array); ignoring it")
                    null
                } ?: continue
                val cleanedPlot: Cleaned = linkedMapOf("type" to JsonPrimitive("Plot"))
                val modifiers = parseModifiers(entry, "Plot", insideForEach, columns, cleanedPlot, logger)
                val cleanedChildren = mutableListOf<JsonElement>()
                val parsed = parseEntries(children, insideForEach, columns, cleanedChildren, logger)
                cleanedPlot["content"] = JsonArray(cleanedChildren)
                // Swift applies a Plot's modifiers to everything inside it, after the content's own.
                result.add(ChartEntry.plot(parsed.map { appending(modifiers, it) }))
                cleaned.add(JsonObject(cleanedPlot))
                continue
            }
            val kind = ChartMarkKind.entries.firstOrNull { it.name == type }
            if (kind == null) {
                logger.warn("Chart: content type '$type' is not supported; ignoring it")
                continue
            }
            parseMark(kind, entry, insideForEach, columns, logger)?.let { (spec, markCleaned) ->
                result.add(ChartEntry.mark(spec))
                cleaned.add(markCleaned)
            }
        }
        return result
    }

    private fun appending(modifiers: List<ChartMarkModifier>, entry: ChartEntry): ChartEntry = when (entry) {
        is ChartEntry.mark -> ChartEntry.mark(entry.spec.copy(modifiers = entry.spec.modifiers + modifiers))
        is ChartEntry.forEach -> ChartEntry.forEach(entry.entries.map { appending(modifiers, it) }, entry.data)
        is ChartEntry.plot -> ChartEntry.plot(entry.entries.map { appending(modifiers, it) })
    }

    private fun parseMark(
        kind: ChartMarkKind, entry: JsonObject, insideForEach: Boolean, columns: List<ChartDescription.Column>, logger: ActionUILogger?,
    ): Pair<ChartMarkSpec, JsonObject>? {
        val name = kind.name
        val cleaned: Cleaned = linkedMapOf("type" to JsonPrimitive(name))
        val known = setOf("type") + argumentKeys + dimensionKeys + modifierKeys
        for (key in entry.keys) {
            if (key !in known) logger.warn("Chart: '$key' is not supported on $name; ignoring it")
        }
        val values = LinkedHashMap<String, ChartPlottable>()
        val points = LinkedHashMap<String, Double>()
        for (key in argumentKeys) {
            val raw = entry[key] ?: continue
            val number = raw.plainNumber
            val obj = raw.asObject
            when {
                number != null -> {
                    points[key] = number
                    cleaned[key] = raw
                }
                obj != null -> {
                    val selectionAxis = when (key) {
                        "x", "xStart", "xEnd" -> ChartAxis.horizontal
                        "y", "yStart", "yEnd" -> ChartAxis.vertical
                        else -> null
                    }
                    val parsed = ChartDescription.parsePlottable(obj, "$name.$key", insideForEach, columns, selectionAxis, logger) ?: return null
                    values[key] = parsed.first
                    cleaned[key] = parsed.second
                }
                else -> {
                    logger.warn("Chart: $name.$key must be {\"label\", \"value\"} or a number in points; ignoring the mark")
                    return null
                }
            }
        }
        val candidates = patterns(kind)
        val pattern = candidates.firstOrNull { it.values == values.keys && it.points.containsAll(points.keys) } ?: run {
            val forms = candidates.joinToString(" | ") { it.text }
            logger.warn("Chart: $name arguments do not match an initializer (plottable values are objects, points are numbers). Accepted: $forms; ignoring it")
            return null
        }
        for ((start, end) in listOf("xStart" to "xEnd", "yStart" to "yEnd")) {
            val a = values[start]
            val b = values[end]
            // A selection value takes its axis's type later, so it has none to compare yet.
            if (a != null && b != null && !a.isSelection && !b.isSelection && a.type != b.type) {
                logger.warn("Chart: $name $start is ${a.type.name} but $end is ${b.type.name}; a start and end must have one type. Ignoring the mark")
                return null
            }
        }
        // A sector's size is its share of the angle values' sum, so the angle is a quantity.
        values["angle"]?.let { angle ->
            if (angle.type != ChartColumnType.number && angle.type != ChartColumnType.integer) {
                logger.warn("Chart: $name.angle must be a number or integer value, not ${angle.type.name}; ignoring the mark")
                return null
            }
        }
        var spec = ChartMarkSpec(kind, pattern.form, values, points)
        for (key in dimensionKeys) {
            val raw = entry[key] ?: continue
            if (key !in pattern.dimensions) {
                logger.warn("Chart: $name (${pattern.text}) takes no '$key'; ignoring it")
                continue
            }
            if (key == "stacking") {
                val method = raw.asString?.let { n -> ChartStacking.entries.firstOrNull { it.name == n } }
                if (method != null) {
                    spec = spec.copy(stacking = method)
                    cleaned[key] = raw
                } else {
                    logger.warn("Chart: $name.stacking must be standard, normalized, center or unstacked; ignoring it")
                }
            } else {
                val dimension = parseDimension(raw)
                if (dimension != null) {
                    spec = when (key) {
                        "width" -> spec.copy(width = dimension)
                        "height" -> spec.copy(height = dimension)
                        "innerRadius" -> spec.copy(innerRadius = dimension)
                        else -> spec.copy(outerRadius = dimension)
                    }
                    cleaned[key] = raw
                } else {
                    logger.warn("Chart: $name.$key must be a number, \"automatic\", {\"ratio\"}, {\"inset\"} or {\"fixed\"}; ignoring it")
                }
            }
        }
        spec = spec.copy(modifiers = parseModifiers(entry, name, insideForEach, columns, cleaned, logger))
        return spec to JsonObject(cleaned)
    }

    private fun parseModifiers(
        entry: JsonObject, role: String, insideForEach: Boolean, columns: List<ChartDescription.Column>, cleaned: Cleaned,
        logger: ActionUILogger?,
    ): List<ChartMarkModifier> {
        val modifiers = mutableListOf<ChartMarkModifier>()

        // A {"by": plottable} form: null when `raw` is not one; Result(null) when it is one that failed.
        fun by(raw: JsonElement, key: String): Result<Pair<ChartPlottable, JsonObject>?>? {
            val obj = raw.asObject ?: return null
            val byObject = obj["by"] ?: return null
            val plottable = byObject.asObject
            if (obj.size != 1 || plottable == null) {
                logger.warn("Chart: $role.$key must be {\"by\": {\"label\", \"value\"}} with no other keys; ignoring it")
                return Result.success(null)
            }
            return Result.success(ChartDescription.parsePlottable(plottable, "$role.$key.by", insideForEach, columns, null, logger))
        }
        fun invalid(key: String, expected: String) {
            logger.warn("Chart: $role.$key must be $expected; ignoring it")
        }

        for (key in modifierKeys) {
            val raw = entry[key] ?: continue
            when (key) {
                "foregroundStyle", "symbol", "symbolSize", "lineStyle" -> {
                    val parsedBy = by(raw, key)
                    if (parsedBy != null) {
                        val parsed = parsedBy.getOrNull() ?: continue
                        cleaned[key] = JsonObject(mapOf("by" to parsed.second))
                        modifiers.add(when (key) {
                            "foregroundStyle" -> ChartMarkModifier.foregroundStyleBy(parsed.first)
                            "symbol" -> ChartMarkModifier.symbolBy(parsed.first)
                            "symbolSize" -> ChartMarkModifier.symbolSizeBy(parsed.first)
                            else -> ChartMarkModifier.lineStyleBy(parsed.first)
                        })
                        continue
                    }
                    when (key) {
                        "foregroundStyle" -> {
                            val name = raw.asString
                            val color = ColorSpec.parse(name)
                            if (name != null && color != null) {
                                modifiers.add(ChartMarkModifier.foregroundStyle(color))
                                cleaned[key] = JsonPrimitive(name)
                            } else {
                                invalid(key, "a color or {\"by\": {\"label\", \"value\"}}")
                            }
                        }
                        "symbol" -> {
                            val name = raw.asString
                            val shape = name?.let { n -> ChartSymbol.entries.firstOrNull { it.name == n } }
                            if (shape != null) {
                                modifiers.add(ChartMarkModifier.symbol(shape))
                                cleaned[key] = JsonPrimitive(name)
                            } else {
                                invalid(key, "circle, square, triangle, diamond, pentagon, plus, cross, asterisk or {\"by\": ...}")
                            }
                        }
                        "symbolSize" -> {
                            val area = raw.plainNumber
                            val obj = raw.asObject
                            val width = obj?.get("width").plainNumber
                            val height = obj?.get("height").plainNumber
                            if (area != null) {
                                modifiers.add(ChartMarkModifier.symbolArea(area))
                                cleaned[key] = raw
                            } else if (obj != null && obj.size == 2 && width != null && height != null) {
                                modifiers.add(ChartMarkModifier.symbolSize(ChartSize(width, height)))
                                cleaned[key] = raw
                            } else {
                                invalid(key, "an area number, {\"width\", \"height\"} or {\"by\": ...}")
                            }
                        }
                        else -> {
                            val style = raw.asObject?.let(::parseStrokeStyle)
                            if (style != null) {
                                modifiers.add(ChartMarkModifier.lineStyle(style))
                                cleaned[key] = raw
                            } else {
                                invalid(key, "a stroke style {\"lineWidth\", \"lineCap\", \"lineJoin\", \"miterLimit\", \"dash\", \"dashPhase\"} or {\"by\": ...}")
                            }
                        }
                    }
                }
                "interpolationMethod" -> {
                    val method = parseInterpolation(raw)
                    if (method != null) {
                        modifiers.add(ChartMarkModifier.interpolationMethod(method))
                        cleaned[key] = raw
                    } else {
                        invalid(key, "linear, cardinal, catmullRom, monotone, stepStart, stepCenter, stepEnd, {\"cardinal\": {\"tension\"}} or {\"catmullRom\": {\"alpha\"}}")
                    }
                }
                "position" -> {
                    val obj = raw.asObject
                    val byObject = obj?.get("by").asObject
                    if (obj == null || byObject == null || !setOf("by", "axis", "span").containsAll(obj.keys)) {
                        invalid(key, "{\"by\": {\"label\", \"value\"}, \"axis\": \"horizontal\"|\"vertical\", \"span\": ...}")
                        continue
                    }
                    val parsed = ChartDescription.parsePlottable(byObject, "$role.position.by", insideForEach, columns, null, logger) ?: continue
                    var axis: ChartAxis? = null
                    val cleanedPosition: Cleaned = linkedMapOf("by" to parsed.second)
                    obj["axis"]?.let { axisName ->
                        when (axisName.asString) {
                            "horizontal" -> axis = ChartAxis.horizontal
                            "vertical" -> axis = ChartAxis.vertical
                            else -> invalid("position.axis", "horizontal or vertical")
                        }
                        if (axis != null) cleanedPosition["axis"] = axisName
                    }
                    var span: ChartDimension = ChartDimension.automatic
                    obj["span"]?.let { spanValue ->
                        val parsedSpan = parseDimension(spanValue)
                        if (parsedSpan != null) {
                            span = parsedSpan
                            cleanedPosition["span"] = spanValue
                        } else {
                            invalid("position.span", "a number, \"automatic\", {\"ratio\"}, {\"inset\"} or {\"fixed\"}")
                        }
                    }
                    modifiers.add(ChartMarkModifier.position(parsed.first, axis, span))
                    cleaned[key] = JsonObject(cleanedPosition)
                }
                "cornerRadius" -> {
                    val radius = raw.plainNumber
                    val obj = raw.asObject
                    val objectRadius = obj?.get("radius").plainNumber
                    if (radius != null) {
                        modifiers.add(ChartMarkModifier.cornerRadius(radius, ChartCornerStyle.continuous))
                        cleaned[key] = raw
                    } else if (obj != null && objectRadius != null && setOf("radius", "style").containsAll(obj.keys)) {
                        val styleRaw = obj["style"]
                        val style = when {
                            styleRaw == null -> ChartCornerStyle.continuous
                            styleRaw.asString == "continuous" -> ChartCornerStyle.continuous
                            styleRaw.asString == "circular" -> ChartCornerStyle.circular
                            else -> null
                        }
                        if (style != null) {
                            modifiers.add(ChartMarkModifier.cornerRadius(objectRadius, style))
                            cleaned[key] = raw
                        } else {
                            invalid(key, "a number or {\"radius\", \"style\": \"continuous\"|\"circular\"}")
                        }
                    } else {
                        invalid(key, "a number or {\"radius\", \"style\": \"continuous\"|\"circular\"}")
                    }
                }
                "opacity", "zIndex", "blur" -> {
                    val value = raw.plainNumber
                    if (value == null) {
                        invalid(key, "a number")
                        continue
                    }
                    modifiers.add(when (key) {
                        "opacity" -> ChartMarkModifier.opacity(value)
                        "zIndex" -> ChartMarkModifier.zIndex(value)
                        else -> ChartMarkModifier.blur(value)
                    })
                    cleaned[key] = raw
                }
                "offset" -> {
                    val offset = raw.asObject?.let(::parseOffset)
                    if (offset != null) {
                        modifiers.add(ChartMarkModifier.offset(offset))
                        cleaned[key] = raw
                    } else {
                        invalid(key, "{\"x\", \"y\"}, {\"x\", \"yStart\", \"yEnd\"}, {\"xStart\", \"xEnd\", \"y\"} or {\"xStart\", \"xEnd\", \"yStart\", \"yEnd\"} (numbers)")
                    }
                }
                "shadow" -> {
                    val obj = raw.asObject
                    val radius = obj?.get("radius").plainNumber
                    if (obj == null || radius == null || !setOf("color", "radius", "x", "y").containsAll(obj.keys)) {
                        invalid(key, "{\"radius\", \"color\", \"x\", \"y\"} with a numeric radius")
                        continue
                    }
                    var color: ColorSpec? = null
                    val colorRaw = obj["color"]
                    if (colorRaw != null) {
                        color = ColorSpec.parse(colorRaw.asString)
                        if (color == null) {
                            invalid("shadow.color", "a color")
                            continue
                        }
                    }
                    modifiers.add(ChartMarkModifier.shadow(color, radius, obj["x"].plainNumber ?: 0.0, obj["y"].plainNumber ?: 0.0))
                    cleaned[key] = raw
                }
                "alignsMarkStylesWithPlotArea", "accessibilityHidden" -> {
                    val flag = raw.asBoolean
                    if (flag == null) {
                        invalid(key, "true or false")
                        continue
                    }
                    modifiers.add(if (key == "accessibilityHidden") ChartMarkModifier.accessibilityHidden(flag) else ChartMarkModifier.alignsMarkStylesWithPlotArea(flag))
                    cleaned[key] = JsonPrimitive(flag)
                }
                "annotation" -> {
                    val obj = raw.asObject
                    if (obj == null) {
                        invalid(key, "{\"content\": {an element}, \"position\", \"alignment\", \"spacing\", \"overflowResolution\"}")
                        continue
                    }
                    val parsed = parseAnnotation(obj, "$role.annotation", insideForEach, columns, logger) ?: continue
                    modifiers.add(ChartMarkModifier.annotation(parsed.first))
                    cleaned[key] = parsed.second
                }
                else -> { // accessibilityLabel, accessibilityValue, accessibilityIdentifier
                    val text = raw.asString
                    if (text == null) {
                        invalid(key, "text")
                        continue
                    }
                    val chartText = if (insideForEach) textWithReferences(text, columns) else ChartTextValue.literal(text)
                    modifiers.add(when (key) {
                        "accessibilityLabel" -> ChartMarkModifier.accessibilityLabel(chartText)
                        "accessibilityValue" -> ChartMarkModifier.accessibilityValue(chartText)
                        else -> ChartMarkModifier.accessibilityIdentifier(chartText)
                    })
                    cleaned[key] = JsonPrimitive(text)
                }
            }
        }
        return modifiers
    }

    // MARK: - Annotations

    private val annotationKeys = setOf("content", "position", "alignment", "spacing", "overflowResolution")

    private fun parseAnnotation(
        obj: JsonObject, role: String, insideForEach: Boolean, columns: List<ChartDescription.Column>, logger: ActionUILogger?,
    ): Pair<ChartAnnotationSpec, JsonObject>? {
        for (key in obj.keys) {
            if (key !in annotationKeys) logger.warn("Chart: '$key' is not supported in $role; ignoring it")
        }
        val content = obj["content"].asObject ?: run {
            logger.warn("Chart: $role requires 'content', a view element such as {\"type\": \"Text\", \"properties\": {\"text\": \"...\"}}; ignoring the annotation")
            return null
        }
        val type = content["type"].asString
        if (type == null || ActionUIRegistry.lookup(type) == null) {
            logger.warn("Chart: $role.content must be a view element with a known 'type'; ignoring the annotation")
            return null
        }
        if (containsChart(content)) {
            logger.warn("Chart: $role.content cannot hold a Chart; ignoring the annotation")
            return null
        }
        val resolved = if (insideForEach) resolvingNames(content, columns) as? JsonObject ?: content else content
        // Through droppingUntypedElements as every decode of ActionUI JSON (Swift decodes the content with
        // ActionUIElement's own decoder): an invalid frame, say, is dropped and not applied in part.
        val element = runCatching {
            ActionUIJson.decodeFromJsonElement(ActionUIElement.serializer(), resolved).droppingUntypedElements(logger)
        }.getOrNull() ?: run {
            logger.warn("Chart: $role.content is not a valid element; ignoring the annotation")
            return null
        }
        var spec = ChartAnnotationSpec(content = element, readsRows = insideForEach)
        val cleaned: Cleaned = linkedMapOf("content" to content)
        obj["position"]?.let { raw ->
            val position = raw.asString?.let { n -> ChartPosition.entries.firstOrNull { it.name == n } }
            if (position != null) {
                spec = spec.copy(position = position)
                cleaned["position"] = raw
            } else {
                logger.warn("Chart: $role.position must be automatic, overlay, top, bottom, leading, trailing, topLeading, topTrailing, bottomLeading or bottomTrailing; ignoring it")
            }
        }
        obj["alignment"]?.let { raw ->
            val alignment = raw.asString?.let { n -> ChartAlignment.entries.firstOrNull { it.name == n } }
            if (alignment != null) {
                spec = spec.copy(alignment = alignment)
                cleaned["alignment"] = raw
            } else {
                logger.warn("Chart: $role.alignment must be center, leading, trailing, top, bottom, topLeading, topTrailing, bottomLeading or bottomTrailing; ignoring it")
            }
        }
        obj["spacing"]?.let { raw ->
            val number = raw.plainNumber
            if (number != null) {
                spec = spec.copy(spacing = number)
                cleaned["spacing"] = raw
            } else {
                logger.warn("Chart: $role.spacing must be a number; ignoring it")
            }
        }
        obj["overflowResolution"]?.let { raw ->
            val overflow = parseOverflowResolution(raw)
            if (overflow != null) {
                spec = spec.copy(overflow = overflow)
                cleaned["overflowResolution"] = raw
            } else {
                logger.warn("Chart: $role.overflowResolution must be {\"x\", \"y\"}, each automatic, fit, padScale, disabled or {\"fit\": \"plot\"|\"chart\"|\"automatic\"}; ignoring it")
            }
        }
        return spec to JsonObject(cleaned)
    }

    private fun containsChart(value: JsonElement): Boolean = when (value) {
        is JsonObject -> value["type"].asString == "Chart" || value.values.any(::containsChart)
        is JsonArray -> value.any(::containsChart)
        else -> false
    }

    /** Every string in an annotation's element, its children's included, with "$name" turned into "$N". */
    private fun resolvingNames(value: JsonElement, columns: List<ChartDescription.Column>): JsonElement = when {
        value.asString != null -> JsonPrimitive(resolvingNames(value.asString!!, columns).first)
        value is JsonObject -> JsonObject(value.mapValues { resolvingNames(it.value, columns) })
        value is JsonArray -> JsonArray(value.map { resolvingNames(it, columns) })
        else -> value
    }

    private fun parseOverflowResolution(raw: JsonElement): ChartOverflowResolution? {
        val obj = raw.asObject ?: return null
        if (!setOf("x", "y").containsAll(obj.keys)) return null
        val strategies = HashMap<String, ChartOverflowResolution.Strategy>()
        for ((axis, value) in obj) {
            strategies[axis] = parseOverflowStrategy(value) ?: return null
        }
        return ChartOverflowResolution(strategies["x"] ?: ChartOverflowResolution.Strategy.automatic,
                                       strategies["y"] ?: ChartOverflowResolution.Strategy.automatic)
    }

    private fun parseOverflowStrategy(raw: JsonElement): ChartOverflowResolution.Strategy? {
        raw.asString?.let { name ->
            return when (name) {
                "automatic" -> ChartOverflowResolution.Strategy.automatic
                "fit" -> ChartOverflowResolution.Strategy.fit
                "padScale" -> ChartOverflowResolution.Strategy.padScale
                "disabled" -> ChartOverflowResolution.Strategy.disabled
                else -> null
            }
        }
        val obj = raw.asObject ?: return null
        if (obj.size != 1) return null
        val boundary = obj["fit"].asString ?: return null
        return ChartOverflowResolution.Boundary.entries.firstOrNull { it.name == boundary }?.let { ChartOverflowResolution.Strategy.fitTo(it) }
    }

    // MARK: - Small parsers

    fun parseDimension(raw: JsonElement): ChartDimension? {
        raw.plainNumber?.let { return ChartDimension.fixed(it) }
        raw.asString?.let { return if (it == "automatic") ChartDimension.automatic else null }
        val obj = raw.asObject ?: return null
        if (obj.size != 1) return null
        val key = obj.keys.first()
        val value = obj[key].plainNumber ?: return null
        return when (key) {
            "ratio" -> ChartDimension.ratio(value)
            "inset" -> ChartDimension.inset(value)
            "fixed" -> ChartDimension.fixed(value)
            else -> null
        }
    }

    private fun parseInterpolation(raw: JsonElement): ChartInterpolation? {
        raw.asString?.let { name ->
            return when (name) {
                "linear" -> ChartInterpolation.linear
                "cardinal" -> ChartInterpolation.cardinal(null)
                "catmullRom" -> ChartInterpolation.catmullRom(null)
                "monotone" -> ChartInterpolation.monotone
                "stepStart" -> ChartInterpolation.stepStart
                "stepCenter" -> ChartInterpolation.stepCenter
                "stepEnd" -> ChartInterpolation.stepEnd
                else -> null
            }
        }
        val obj = raw.asObject ?: return null
        if (obj.size != 1) return null
        obj["cardinal"].asObject?.get("tension").numberOrBoolean?.let { return ChartInterpolation.cardinal(it) }
        obj["catmullRom"].asObject?.get("alpha").numberOrBoolean?.let { return ChartInterpolation.catmullRom(it) }
        return null
    }

    /** Canvas's stroke keys. Every present key must be valid. */
    fun parseStrokeStyle(obj: JsonObject): ChartStroke? {
        val keys = setOf("lineWidth", "lineCap", "lineJoin", "miterLimit", "dash", "dashPhase")
        if (!keys.containsAll(obj.keys)) return null
        if (obj["lineWidth"] != null && obj["lineWidth"].looseDouble == null) return null
        if (obj["miterLimit"] != null && obj["miterLimit"].looseDouble == null) return null
        if (obj["dashPhase"] != null && obj["dashPhase"].looseDouble == null) return null
        if (obj["dash"] != null && obj["dash"] !is JsonArray) return null
        obj["lineCap"]?.let { if (it.asString !in listOf("butt", "round", "square")) return null }
        obj["lineJoin"]?.let { if (it.asString !in listOf("miter", "round", "bevel")) return null }
        return ChartStroke(
            lineWidth = obj["lineWidth"].looseDouble ?: 1.0,
            lineCap = obj["lineCap"].asString?.let { n -> ChartLineCap.entries.firstOrNull { it.name == n } } ?: ChartLineCap.butt,
            lineJoin = obj["lineJoin"].asString?.let { n -> ChartLineJoin.entries.firstOrNull { it.name == n } } ?: ChartLineJoin.miter,
            miterLimit = obj["miterLimit"].looseDouble ?: 10.0,
            dash = obj["dash"].asArray?.map { it.numberOrBoolean ?: 0.0 } ?: emptyList(),
            dashPhase = obj["dashPhase"].looseDouble ?: 0.0,
        )
    }

    private fun parseOffset(obj: JsonObject): ChartOffset? {
        val keys = obj.keys
        if (keys.isEmpty() || !setOf("x", "y", "xStart", "xEnd", "yStart", "yEnd").containsAll(keys) ||
            !keys.all { obj[it].plainNumber != null }) return null
        val xRange = "xStart" in keys || "xEnd" in keys
        val yRange = "yStart" in keys || "yEnd" in keys
        if ((xRange && "x" in keys) || (yRange && "y" in keys)) return null
        fun v(key: String): Double = obj[key].plainNumber ?: 0.0
        return when {
            !xRange && !yRange -> ChartOffset.xy(v("x"), v("y"))
            !xRange && yRange -> ChartOffset.xYRange(v("x"), v("yStart"), v("yEnd"))
            xRange && !yRange -> ChartOffset.xRangeY(v("xStart"), v("xEnd"), v("y"))
            else -> ChartOffset.ranges(v("xStart"), v("xEnd"), v("yStart"), v("yEnd"))
        }
    }

    /** Text inside a ForEach may embed "$N" or "$name"; names become "$N" so each row only substitutes positions. */
    private fun textWithReferences(text: String, columns: List<ChartDescription.Column>): ChartTextValue {
        val (resolved, found) = resolvingNames(text, columns)
        return if (found) ChartTextValue.perRow(resolved) else ChartTextValue.literal(text)
    }

    private val referencePattern = Regex("\\$([A-Za-z_][A-Za-z0-9_]*|[0-9]+)")

    /** `text` with its "$name" references as "$N"; whether it refers to any column. */
    fun resolvingNames(text: String, columns: List<ChartDescription.Column>): Pair<String, Boolean> {
        if (!text.contains('$')) return text to false
        var found = false
        val result = referencePattern.replace(text) { match ->
            val token = match.value
            val index = ChartDescription.columnIndex(token, columns)
            if (index == null) {
                token
            } else {
                found = true
                "\$${index + 1}"
            }
        }
        return result to found
    }
}

// MARK: - Axis marks (ChartAxisMarks.swift)

internal object ChartAxisMarksParsing {
    const val maxAxisMarks = 4
    /** Swift Charts lays out as many marks as asked; a huge count stalls the main thread. */
    const val maxDesiredCount = 100

    private fun ActionUILogger?.warn(message: String) {
        this?.log(message, LoggerLevel.warning)
    }

    fun parseAxisMarks(items: JsonArray, key: String, axisType: ChartColumnType?, logger: ActionUILogger?): Pair<List<ChartAxisMarksSpec>, List<JsonElement>> {
        val specs = mutableListOf<ChartAxisMarksSpec>()
        val cleaned = mutableListOf<JsonElement>()
        for ((index, item) in items.withIndex()) {
            val role = "$key[$index]"
            val obj = item.asObject
            if (obj == null || obj["type"].asString != "AxisMarks") {
                logger.warn("Chart: $role must be {\"type\": \"AxisMarks\", ...}; ignoring it")
                continue
            }
            if (specs.size >= maxAxisMarks) {
                logger.warn("Chart: $key takes at most $maxAxisMarks AxisMarks; ignoring $role")
                continue
            }
            val (spec, objectCleaned) = parseOneAxisMarks(obj, role, axisType, logger)
            specs.add(spec)
            cleaned.add(objectCleaned)
        }
        return specs to cleaned
    }

    private fun parseOneAxisMarks(obj: JsonObject, role: String, axisType: ChartColumnType?, logger: ActionUILogger?): Pair<ChartAxisMarksSpec, JsonObject> {
        var spec = ChartAxisMarksSpec()
        val cleaned: Cleaned = linkedMapOf("type" to JsonPrimitive("AxisMarks"))
        val known = setOf("type", "preset", "position", "values", "format", "fractionLength", "currencyCode", "stroke", "content")
        for (key in obj.keys) {
            if (key !in known) logger.warn("Chart: '$key' is not supported on AxisMarks ($role); ignoring it")
        }
        fun invalid(key: String, expected: String) {
            logger.warn("Chart: $role.$key must be $expected; ignoring it")
        }

        obj["preset"]?.let { raw ->
            val preset = raw.asString?.let { n -> ChartAxisPreset.entries.firstOrNull { it.name == n } }
            if (preset != null) {
                spec = spec.copy(preset = preset)
                cleaned["preset"] = raw
            } else {
                invalid("preset", "automatic, extended, aligned or inset")
            }
        }
        obj["position"]?.let { raw ->
            val position = raw.asString?.let { n -> ChartAxisMarkPosition.entries.firstOrNull { it.name == n } }
            if (position != null) {
                spec = spec.copy(position = position)
                cleaned["position"] = raw
            } else {
                invalid("position", "automatic, leading, trailing, top or bottom")
            }
        }
        obj["values"]?.let { raw ->
            val values = parseAxisValues(raw, axisType)
            if (values != null) {
                spec = spec.copy(values = values)
                cleaned["values"] = raw
            } else {
                invalid("values", "\"automatic\", {\"automatic\": {\"desiredCount\" (1 to 100), \"roundLowerBound\", \"roundUpperBound\"}}, {\"stride\": {\"by\": a calendar unit but quarter or weekOfMonth (dates) or a step above 0 (numbers), \"count\"}}, or a list of values typed by the axis")
            }
        }

        val content = obj["content"]
        if (obj["format"] != null) {
            if (content != null) {
                logger.warn("Chart: $role.format applies only without 'content' (give the AxisValueLabel a format); ignoring it")
            } else {
                parseAxisFormat(obj, role, axisType, logger)?.let { (format, formatCleaned) ->
                    spec = spec.copy(format = format)
                    cleaned.putAll(formatCleaned)
                }
            }
        } else {
            for (key in listOf("fractionLength", "currencyCode")) {
                if (obj[key] != null) logger.warn("Chart: $role.$key applies only with a number 'format'; ignoring it")
            }
        }
        obj["stroke"]?.let { raw ->
            if (content != null) {
                logger.warn("Chart: $role.stroke applies only without 'content' (give the marks a stroke); ignoring it")
            } else {
                val stroke = raw.asObject?.let(ChartMarkParsing::parseStrokeStyle)
                if (stroke != null) {
                    spec = spec.copy(stroke = stroke)
                    cleaned["stroke"] = raw
                } else {
                    invalid("stroke", "a stroke style {\"lineWidth\", \"lineCap\", \"lineJoin\", \"miterLimit\", \"dash\", \"dashPhase\"}")
                }
            }
        }

        if (content != null) {
            val entries = content.asArray ?: run {
                invalid("content", "an array of AxisGridLine, AxisTick and AxisValueLabel entries")
                return spec to JsonObject(cleaned)
            }
            val items = mutableListOf<ChartAxisMarkItem>()
            val cleanedItems = mutableListOf<JsonElement>()
            for ((index, entry) in entries.withIndex()) {
                val itemRole = "$role.content[$index]"
                if (items.size >= maxAxisMarks) {
                    logger.warn("Chart: an AxisMarks takes at most $maxAxisMarks content entries; ignoring $itemRole")
                    continue
                }
                parseAxisMarkItem(entry, itemRole, axisType, logger)?.let { (item, itemCleaned) ->
                    items.add(item)
                    cleanedItems.add(itemCleaned)
                }
            }
            spec = spec.copy(items = items)
            cleaned["content"] = JsonArray(cleanedItems)
        }
        return spec to JsonObject(cleaned)
    }

    private fun parseAxisMarkItem(entry: JsonElement, role: String, axisType: ChartColumnType?, logger: ActionUILogger?): Pair<ChartAxisMarkItem, JsonObject>? {
        val obj = entry.asObject
        val type = obj?.get("type").asString
        if (obj == null || type == null || type !in listOf("AxisGridLine", "AxisTick", "AxisValueLabel")) {
            logger.warn("Chart: $role must be an AxisGridLine, AxisTick or AxisValueLabel entry; ignoring it")
            return null
        }
        val cleaned: Cleaned = linkedMapOf("type" to JsonPrimitive(type))
        fun invalid(key: String, expected: String) {
            logger.warn("Chart: $role.$key must be $expected; ignoring it")
        }
        fun number(key: String): Double? {
            val raw = obj[key] ?: return null
            val value = raw.plainNumber ?: run {
                invalid(key, "a number")
                return null
            }
            cleaned[key] = raw
            return value
        }
        fun flag(key: String): Boolean? {
            val raw = obj[key] ?: return null
            val value = raw.asBoolean ?: run {
                invalid(key, "true or false")
                return null
            }
            cleaned[key] = JsonPrimitive(value)
            return value
        }
        fun stroke(): ChartStroke? {
            val raw = obj["stroke"] ?: return null
            val style = raw.asObject?.let(ChartMarkParsing::parseStrokeStyle) ?: run {
                invalid("stroke", "a stroke style {\"lineWidth\", \"lineCap\", \"lineJoin\", \"miterLimit\", \"dash\", \"dashPhase\"}")
                return null
            }
            cleaned["stroke"] = raw
            return style
        }

        val common = setOf("type", "foregroundStyle", "font", "offset")
        val own: Set<String>
        val kind: ChartAxisMarkItem.Kind
        when (type) {
            "AxisGridLine" -> {
                own = setOf("centered", "stroke")
                kind = ChartAxisMarkItem.Kind.gridLine(flag("centered"), stroke())
            }
            "AxisTick" -> {
                own = setOf("centered", "length", "stroke")
                var length: ChartAxisMarkItem.TickLength = ChartAxisMarkItem.TickLength.automatic
                obj["length"]?.let { raw ->
                    val parsed = parseTickLength(raw)
                    if (parsed != null) {
                        length = parsed
                        cleaned["length"] = raw
                    } else {
                        invalid("length", "a number, \"automatic\", \"label\", \"longestLabel\", {\"label\": {\"extendPastBy\"}} or {\"longestLabel\": {\"extendPastBy\"}}")
                    }
                }
                val centered = flag("centered")
                kind = ChartAxisMarkItem.Kind.tick(centered, length, stroke())
            }
            else -> { // AxisValueLabel
                own = setOf("format", "fractionLength", "currencyCode", "centered", "anchor", "multiLabelAlignment", "collisionResolution",
                            "offsetsMarks", "orientation", "horizontalSpacing", "verticalSpacing")
                var format: ChartAxisFormat? = null
                if (obj["format"] != null) {
                    parseAxisFormat(obj, role, axisType, logger)?.let { (parsed, formatCleaned) ->
                        format = parsed
                        cleaned.putAll(formatCleaned)
                    }
                } else {
                    for (key in listOf("fractionLength", "currencyCode")) {
                        if (obj[key] != null) logger.warn("Chart: $role.$key applies only with a number 'format'; ignoring it")
                    }
                }
                var anchor: ChartAlignment? = null
                obj["anchor"]?.let { raw ->
                    // Swift Charts supports only the named points here.
                    anchor = raw.asString?.let { n -> ChartAlignment.entries.firstOrNull { it.name == n } }
                    if (anchor != null) cleaned["anchor"] = raw else invalid("anchor", "center, leading, trailing, top, bottom, topLeading, topTrailing, bottomLeading or bottomTrailing")
                }
                var alignment: ChartAlignment? = null
                obj["multiLabelAlignment"]?.let { raw ->
                    alignment = raw.asString?.let { n -> ChartAlignment.entries.firstOrNull { it.name == n } }
                    if (alignment != null) cleaned["multiLabelAlignment"] = raw else invalid("multiLabelAlignment", "an alignment such as leading or center")
                }
                var collision: ChartCollisionResolution = ChartCollisionResolution.automatic
                obj["collisionResolution"]?.let { raw ->
                    val parsed = parseCollisionResolution(raw)
                    if (parsed != null) {
                        collision = parsed
                        cleaned["collisionResolution"] = raw
                    } else {
                        invalid("collisionResolution", "automatic, greedy, truncate, disabled or {\"greedy\": {\"priority\", \"minimumSpacing\"}}")
                    }
                }
                var orientation = ChartLabelOrientation.automatic
                obj["orientation"]?.let { raw ->
                    val parsed = raw.asString?.let { n -> ChartLabelOrientation.entries.firstOrNull { it.name == n } }
                    if (parsed != null) {
                        orientation = parsed
                        cleaned["orientation"] = raw
                    } else {
                        invalid("orientation", "automatic, horizontal, vertical or verticalReversed")
                    }
                }
                val centered = flag("centered")
                val offsetsMarks = flag("offsetsMarks")
                val horizontalSpacing = number("horizontalSpacing")
                val verticalSpacing = number("verticalSpacing")
                kind = ChartAxisMarkItem.Kind.valueLabel(format, centered, anchor, alignment, collision, offsetsMarks, orientation,
                                                         horizontalSpacing, verticalSpacing)
            }
        }
        for (key in obj.keys) {
            if (key !in common && key !in own) logger.warn("Chart: '$key' is not supported on $type ($role); ignoring it")
        }

        var item = ChartAxisMarkItem(kind)
        obj["foregroundStyle"]?.let { raw ->
            val color = ColorSpec.parse(raw.asString)
            if (color != null) {
                item = item.copy(foregroundStyle = color)
                cleaned["foregroundStyle"] = raw
            } else {
                invalid("foregroundStyle", "a color")
            }
        }
        obj["font"]?.let { raw ->
            // A font FontSpec complains about is dropped whole, so the cleaned dict re-parses without a warning.
            val problems = mutableListOf<String>()
            val font = if (raw.asString != null || raw is JsonObject) parseFont(raw, problems) else null
            if (font != null && problems.isEmpty()) {
                item = item.copy(font = font)
                cleaned["font"] = raw
            } else {
                val detail = if (problems.isEmpty()) "" else " (${problems.joinToString("; ")})"
                invalid("font", "a text style or font name, or {\"name\", \"size\", \"weight\", \"design\"}$detail")
            }
        }
        obj["offset"]?.let { raw ->
            val offset = raw.asObject
            val keys = offset?.keys ?: emptySet()
            val x = offset?.get("x").plainNumber
            val y = offset?.get("y").plainNumber
            if (offset != null && keys.isNotEmpty() && setOf("x", "y").containsAll(keys) &&
                (offset["x"] == null || x != null) && (offset["y"] == null || y != null)) {
                item = item.copy(offset = ChartSize(x ?: 0.0, y ?: 0.0))
                cleaned["offset"] = raw
            } else {
                invalid("offset", "{\"x\", \"y\"} (numbers)")
            }
        }
        return item to JsonObject(cleaned)
    }

    /** FontSpec.parse, collecting its warnings in `problems`. */
    private fun parseFont(value: JsonElement, problems: MutableList<String>): FontSpec {
        value.asString?.let { text ->
            return FontTextStyle.entries.firstOrNull { it.name == text }?.let { FontSpec.textStyle(it) } ?: FontSpec.named(text)
        }
        val dict = value.asObject ?: run {
            problems.add("Font must be a String or Dictionary; defaulting to 'body'")
            return FontSpec.textStyle(FontTextStyle.body)
        }
        val size = dict["size"].looseDouble ?: run {
            problems.add("Font dictionary requires 'size'; defaulting to body")
            return FontSpec.textStyle(FontTextStyle.body)
        }
        var weight: FontWeight? = null
        dict["weight"].asString?.let { text ->
            weight = FontWeight.entries.firstOrNull { it.name == text }
            if (weight == null) problems.add("Unknown font weight '$text'; ignoring")
        }
        var design = FontDesign.default
        dict["design"].asString?.let { text ->
            val known = FontDesign.entries.firstOrNull { it.name == text }
            if (known != null) design = known else problems.add("Unknown font design '$text'; using default")
        }
        return FontSpec.sized(dict["name"].asString, size, weight, design)
    }

    /** NumberFormatSpec.resolve: null without a "format" key or with an unknown one. */
    fun resolveNumberFormat(properties: Map<String, JsonElement>): NumberFormatSpec? {
        val format = properties["format"].asString ?: return null
        val fractionLength = properties["fractionLength"]
        var minimum: Int? = null
        var maximum: Int? = null
        if (fractionLength != null) {
            // Swift's Int is 64-bit; clamped to Kotlin's Int rather than wrapped (4294967298 is not 2).
            fun clamped(value: Long?): Int? = value?.coerceIn(Int.MIN_VALUE.toLong(), Int.MAX_VALUE.toLong())?.toInt()
            val exact = clamped(fractionLength.wholeNumber)
            val dict = fractionLength.asObject
            if (exact != null) {
                minimum = exact
                maximum = exact
            } else if (dict != null) {
                minimum = clamped(dict["min"].wholeNumber)
                maximum = clamped(dict["max"].wholeNumber)
            }
        }
        return when (format) {
            "integer" -> NumberFormatSpec.integer
            "decimal" -> NumberFormatSpec.decimal(minimum, maximum)
            "percent" -> NumberFormatSpec.percent(minimum, maximum)
            "currency" -> NumberFormatSpec.currency(properties["currencyCode"].asString ?: "USD", minimum, maximum)
            else -> null
        }
    }

    // The format keys of an AxisMarks or AxisValueLabel dict, checked against the axis type.
    private fun parseAxisFormat(obj: JsonObject, role: String, axisType: ChartColumnType?, logger: ActionUILogger?): Pair<ChartAxisFormat, Map<String, JsonElement>>? {
        val raw = obj["format"]
        val name = raw.asString
        if (name != null) {
            if (name !in listOf("integer", "decimal", "percent", "currency") || resolveNumberFormat(obj) == null) {
                logger.warn("Chart: $role.format must be integer, decimal, percent or currency, or a date format object; ignoring it")
                return null
            }
            if (axisType != ChartColumnType.number && axisType != ChartColumnType.integer) {
                logger.warn("Chart: $role.format '$name' formats numbers, but the axis plots ${axisType?.name ?: "no values"}; ignoring it")
                return null
            }
            val cleaned: Cleaned = linkedMapOf("format" to JsonPrimitive(name))
            obj["fractionLength"]?.let { fractionLength ->
                val whole = fractionLength.wholeNumber
                val range = fractionLength.asObject
                val valid = if (whole != null) {
                    whole >= 0
                } else if (range != null) {
                    setOf("min", "max").containsAll(range.keys) && range.isNotEmpty() && range.values.all { (it.wholeNumber ?: -1) >= 0 }
                } else {
                    false
                }
                if (valid) cleaned["fractionLength"] = fractionLength else logger.warn("Chart: $role.fractionLength must be a whole number or {\"min\", \"max\"}; ignoring it")
            }
            obj["currencyCode"]?.let { code ->
                if (name == "currency" && code.asString != null) {
                    cleaned["currencyCode"] = code
                } else {
                    logger.warn("Chart: $role.currencyCode applies to a currency format and must be text; ignoring it")
                }
            }
            // Re-resolve from the accepted keys only, so an ignored key changes nothing.
            return resolveNumberFormat(cleaned)?.let { ChartAxisFormat.number(it) to cleaned }
        }
        val dateFormat = raw.asObject
        val format = dateFormat?.let(::parseDateFormat)
        if (dateFormat == null || format == null) {
            logger.warn("Chart: $role.format must be integer, decimal, percent or currency, {\"dateTime\": {...}} or {\"date\", \"time\"}; ignoring it")
            return null
        }
        if (axisType != ChartColumnType.date) {
            logger.warn("Chart: $role.format formats dates, but the axis plots ${axisType?.name ?: "no values"}; ignoring it")
            return null
        }
        for (key in listOf("fractionLength", "currencyCode")) {
            if (obj[key] != null) logger.warn("Chart: $role.$key applies only with a number format; ignoring it")
        }
        return ChartAxisFormat.date(format) to mapOf("format" to dateFormat)
    }

    /** {"dateTime": {"year": ..., "month": ...}} or {"date": style, "time": style}; every key must be valid. */
    fun parseDateFormat(obj: JsonObject): ChartDateFormat? {
        val fields = obj["dateTime"].asObject
        if (obj.size == 1 && fields != null && fields.isNotEmpty()) {
            val parsed = mutableListOf<ChartDateField>()
            for ((field, raw) in fields) {
                val name = raw.asString ?: return null
                parsed.add(ChartDateField.of("$field.$name") ?: return null)
            }
            // Sorted: a dictionary's order must not make two equal descriptions differ.
            return ChartDateFormat.fields(parsed.sortedBy { it.rawValue })
        }
        val keys = obj.keys
        if (keys.isEmpty() || !setOf("date", "time").containsAll(keys)) return null
        var date = ChartDateStyle.omitted
        var time = ChartTimeStyle.omitted
        obj["date"]?.let { raw -> date = raw.asString?.let { n -> ChartDateStyle.entries.firstOrNull { it.name == n } } ?: return null }
        obj["time"]?.let { raw -> time = raw.asString?.let { n -> ChartTimeStyle.entries.firstOrNull { it.name == n } } ?: return null }
        return ChartDateFormat.styles(date, time)
    }

    private fun parseAxisValues(raw: JsonElement, axisType: ChartColumnType?): ChartAxisValues? {
        if (raw.asString == "automatic") return ChartAxisValues.automatic()
        val obj = raw.asObject
        if (obj != null && obj.size == 1) {
            obj["automatic"].asObject?.let { automatic ->
                if (!setOf("desiredCount", "roundLowerBound", "roundUpperBound").containsAll(automatic.keys)) return null
                val count = automatic["desiredCount"]
                if (count != null && count.wholeNumber?.let { it > 0 && it <= maxDesiredCount } != true) return null
                for (key in listOf("roundLowerBound", "roundUpperBound")) {
                    if (automatic[key] != null && automatic[key].asBoolean == null) return null
                }
                return ChartAxisValues.automatic(count?.wholeNumber?.toInt(), automatic["roundLowerBound"].asBoolean, automatic["roundUpperBound"].asBoolean)
            }
            val stride = obj["stride"].asObject
            val by = stride?.get("by")
            if (stride != null && by != null) {
                val unit = by.asString?.let(ChartDescription::calendarComponent)
                if (unit != null) {
                    if (axisType != ChartColumnType.date || !setOf("by", "count").containsAll(stride.keys)) return null
                    // Swift Charts stops the app for these two: "Component is not supported" (macOS 27).
                    if (unit == CalendarUnit.quarter || unit == CalendarUnit.weekOfMonth) return null
                    val count = stride["count"]
                    if (count != null && count.wholeNumber?.let { it > 0 } != true) return null
                    return ChartAxisValues.calendarStride(unit, count?.wholeNumber?.let { minOf(it, Int.MAX_VALUE.toLong()).toInt() } ?: 1)
                }
                val step = by.plainNumber
                if (step != null && step > 0 && (axisType == ChartColumnType.number || axisType == ChartColumnType.integer) && stride.size == 1) {
                    return ChartAxisValues.numberStride(step)
                }
            }
            return null
        }
        val items = raw.asArray ?: return null
        if (items.isEmpty()) return null
        return when (axisType) {
            ChartColumnType.number, ChartColumnType.integer -> {
                val numbers = items.mapNotNull { it.plainNumber }
                if (numbers.size == items.size) ChartAxisValues.numbers(numbers) else null
            }
            ChartColumnType.date -> {
                // A calendar day's tick is at the start of that day, as in SwiftUI (ChartDescription.axisDate).
                val dates = items.mapNotNull { item -> item.asString?.let { text -> ChartDates8601.parseDate(text)?.let { ChartDescription.axisDate(it, text) } } }
                if (dates.size == items.size) ChartAxisValues.dates(dates) else null
            }
            ChartColumnType.string -> {
                val strings = items.mapNotNull { it.asString }
                if (strings.size == items.size) ChartAxisValues.strings(strings) else null
            }
            null -> null
        }
    }

    private fun parseTickLength(raw: JsonElement): ChartAxisMarkItem.TickLength? {
        raw.plainNumber?.let { if (it >= 0) return ChartAxisMarkItem.TickLength.fixed(it) }
        when (raw.asString) {
            "automatic" -> return ChartAxisMarkItem.TickLength.automatic
            "label" -> return ChartAxisMarkItem.TickLength.label(0.0)
            "longestLabel" -> return ChartAxisMarkItem.TickLength.longestLabel(0.0)
        }
        val obj = raw.asObject ?: return null
        if (obj.size != 1) return null
        val key = obj.keys.first()
        if (key != "label" && key != "longestLabel") return null
        val options = obj[key].asObject ?: return null
        if (options.size != 1) return null
        val extend = options["extendPastBy"].plainNumber ?: return null
        return if (key == "label") ChartAxisMarkItem.TickLength.label(extend) else ChartAxisMarkItem.TickLength.longestLabel(extend)
    }

    private fun parseCollisionResolution(raw: JsonElement): ChartCollisionResolution? {
        when (raw.asString) {
            "automatic" -> return ChartCollisionResolution.automatic
            "greedy" -> return ChartCollisionResolution.greedy(null, null)
            "truncate" -> return ChartCollisionResolution.truncate
            "disabled" -> return ChartCollisionResolution.disabled
        }
        val obj = raw.asObject ?: return null
        val options = obj["greedy"].asObject
        if (obj.size != 1 || options == null || !setOf("priority", "minimumSpacing").containsAll(options.keys)) return null
        val priority = options["priority"].plainNumber
        val spacing = options["minimumSpacing"].plainNumber
        if ((options["priority"] != null && priority == null) || (options["minimumSpacing"] != null && spacing == null)) return null
        return ChartCollisionResolution.greedy(priority ?: 0.0, spacing)
    }
}

// MARK: - The selection value (ChartSelection.swift)

internal object ChartSelectionCodec {
    /** Decodes `value` for `spec`; a part that does not fit the spec is left out. */
    fun decode(value: String?, spec: ChartSelectionSpec): ChartSelection {
        if (value.isNullOrEmpty() || spec.isEmpty) return ChartSelection()
        val obj = runCatching { ActionUIJson.parseToJsonElement(value) }.getOrNull().asObject ?: return ChartSelection()
        var selection = ChartSelection(
            x = part(obj["x"], spec.x, spec.xType),
            y = part(obj["y"], spec.y, spec.yType),
        )
        if (spec.angle) {
            val number = obj["angle"].plainNumber
            if (number != null && number.isFinite()) {
                selection = selection.copy(angle = number)
                val row = obj["row"].plainNumber?.let(ChartDescription::exactLong)
                if (row != null && row >= 0 && row <= Int.MAX_VALUE) selection = selection.copy(row = row.toInt())
            }
        }
        return selection
    }

    /** The JSON value, keys sorted; "" when nothing is selected. */
    fun encode(selection: ChartSelection, spec: ChartSelectionSpec): String {
        val parts = sortedMapOf<String, String>()
        selection.x?.let { part -> json(part, spec.xDateOnly)?.let { parts["x"] = it } }
        selection.y?.let { part -> json(part, spec.yDateOnly)?.let { parts["y"] = it } }
        selection.angle?.let { angle ->
            if (!angle.isFinite()) return ""
            parts["angle"] = number(angle)
            selection.row?.let { parts["row"] = it.toString() }
        }
        if (parts.isEmpty()) return ""
        return parts.entries.joinToString(",", "{", "}") { "\"${it.key}\":${it.value}" }
    }

    private fun part(raw: JsonElement?, mode: ChartSelectionMode?, type: ChartColumnType?): ChartSelectionPart? {
        if (raw == null || mode == null || type == null) return null
        return when (mode) {
            ChartSelectionMode.value -> scalar(raw, type)?.let { ChartSelectionPart.value(it) }
            ChartSelectionMode.range -> {
                val pair = raw.asArray ?: return null
                if (pair.size != 2) return null
                val start = scalar(pair[0], type) ?: return null
                val end = scalar(pair[1], type) ?: return null
                if (!ordered(start, end)) return null
                ChartSelectionPart.range(start, end)
            }
        }
    }

    /** A JSON value as a scalar of `type`; also reads a scroll position. */
    fun scalar(raw: JsonElement, type: ChartColumnType): ChartScalar? = when (type) {
        ChartColumnType.string -> raw.asString?.let { ChartScalar.string(it) }
        ChartColumnType.number -> raw.plainNumber?.takeIf { it.isFinite() }?.let { ChartScalar.number(it) }
        ChartColumnType.integer -> raw.plainNumber?.let(ChartDescription::exactLong)?.let { ChartScalar.integer(it) }
        ChartColumnType.date -> raw.asString?.let(ChartDates8601::parseDate)?.let { ChartScalar.date(it) }
    }

    private fun ordered(start: ChartScalar, end: ChartScalar): Boolean = when {
        start is ChartScalar.string && end is ChartScalar.string -> start.value <= end.value
        start is ChartScalar.number && end is ChartScalar.number -> start.value <= end.value
        start is ChartScalar.integer && end is ChartScalar.integer -> start.value <= end.value
        start is ChartScalar.date && end is ChartScalar.date -> start.value <= end.value
        else -> false
    }

    private fun json(part: ChartSelectionPart, dateOnly: Boolean): String? = when (part) {
        is ChartSelectionPart.value -> json(part.scalar, dateOnly)
        is ChartSelectionPart.range -> {
            val a = json(part.start, dateOnly)
            val b = json(part.end, dateOnly)
            if (a != null && b != null) "[$a,$b]" else null
        }
    }

    private fun json(scalar: ChartScalar, dateOnly: Boolean): String? = when (scalar) {
        is ChartScalar.string -> quoted(scalar.value)
        is ChartScalar.number -> if (scalar.value.isFinite()) number(scalar.value) else null
        is ChartScalar.integer -> scalar.value.toString()
        is ChartScalar.date -> quoted(if (dateOnly) ChartDates8601.formatDate(scalar.value) else ChartDates8601.formatDateTime(scalar.value))
    }

    /** JSONWriter's number: the shortest text, without a trailing ".0". */
    private fun number(value: Double): String = ChartText.shortest(value).removeSuffix(".0")

    /** JSONWriter's string, "/" not escaped. */
    private fun quoted(text: String): String {
        val out = StringBuilder("\"")
        for (c in text) {
            when (c) {
                '"' -> out.append("\\\"")
                '\\' -> out.append("\\\\")
                '\b' -> out.append("\\b")
                '\t' -> out.append("\\t")
                '\n' -> out.append("\\n")
                '\u000C' -> out.append("\\f")
                '\r' -> out.append("\\r")
                else -> if (c.code < 0x20) out.append(String.format(java.util.Locale.ROOT, "\\u%04x", c.code)) else out.append(c)
            }
        }
        return out.append('"').toString()
    }
}

// MARK: - Limits on what Swift Charts would lay out (ChartAxisMarks.swift, ChartScrolling.swift)

// Swift Charts lays out every mark a stride asks for: a step of 0.0000001 over 0...900, or a
// one-second stride over months, keeps the main thread busy for minutes. A stride is checked
// against the axis span (the explicit domain, else the plotted values, with 0 for numbers unless
// the automatic domain excludes it, and 0...1 for a normalized stack) whenever the marks are built, and one that would draw more
// than `maxStrideMarks` marks falls back to automatic values with a warning.
internal object ChartAxisStrideLimit {
    const val maxStrideMarks = 1000

    /** `extent` is what the marks plot on the axis (dates as seconds since the reference date). */
    fun limited(
        specs: List<ChartAxisMarksSpec>?, domain: ChartDomain, extent: ChartRange<Double>?, key: String, viewID: Int, logger: ActionUILogger?,
    ): List<ChartAxisMarksSpec>? {
        specs ?: return null
        return specs.mapIndexed { index, spec ->
            val values = spec.values
            val (stepSeconds, span) = when (values) {
                is ChartAxisValues.numberStride -> values.step to span(domain, extent, dates = false)
                is ChartAxisValues.calendarStride -> approximateSeconds(values.unit) * values.count to span(domain, extent, dates = true)
                else -> return@mapIndexed spec
            }
            if (span == null || stepSeconds <= 0 || span / stepSeconds <= maxStrideMarks) return@mapIndexed spec
            logger?.log("Chart $viewID: $key[$index] values stride would draw about ${swiftMin(span / stepSeconds, 1e15).toLong()} marks (at most $maxStrideMarks); using automatic values", LoggerLevel.warning)
            spec.copy(values = ChartAxisValues.automatic())
        }
    }

    /** The axis span in the axis's unit (dates in seconds); also bounds a scrolling axis's visible length. */
    fun span(domain: ChartDomain, extent: ChartRange<Double>?, dates: Boolean): Double? {
        if (dates) {
            if (domain is ChartDomain.dates) return domain.range.upperBound.timeIntervalSince(domain.range.lowerBound)
            return extent?.let { it.upperBound - it.lowerBound }
        }
        return when {
            domain is ChartDomain.numbers -> domain.range.upperBound - domain.range.lowerBound
            domain is ChartDomain.automatic && domain.includesZero == false -> extent?.let { it.upperBound - it.lowerBound }
            else -> extent?.let { swiftMax(it.upperBound, 0.0) - swiftMin(it.lowerBound, 0.0) }
        }
    }

    // The shortest length of a unit, so the estimate never undercounts.
    private fun approximateSeconds(unit: CalendarUnit): Double = when (unit) {
        CalendarUnit.year -> 365.0 * 86400
        CalendarUnit.quarter -> 89.0 * 86400
        CalendarUnit.month -> 28.0 * 86400
        CalendarUnit.weekOfYear, CalendarUnit.weekOfMonth -> 7.0 * 86400
        CalendarUnit.day -> 86400.0
        CalendarUnit.hour -> 3600.0
        CalendarUnit.minute -> 60.0
        else -> 1.0
    }
}

internal object ChartVisibleLengthLimit {
    const val maxAutomaticMarks = 100.0
    const val defaultMarksPerLength = 2.5

    fun limited(
        scroll: ChartScrollSpec, x: ChartAxisSpec, y: ChartAxisSpec, xExtent: ChartRange<Double>?, yExtent: ChartRange<Double>?,
        viewID: Int, logger: ActionUILogger?,
    ): ChartScrollSpec = scroll.copy(
        xLength = limited(scroll.xLength, x, scroll.xType, xExtent, "chartXVisibleDomain", viewID, logger),
        yLength = limited(scroll.yLength, y, scroll.yType, yExtent, "chartYVisibleDomain", viewID, logger),
    )

    private fun limited(
        length: ChartVisibleLength?, axis: ChartAxisSpec, type: ChartColumnType?, extent: ChartRange<Double>?, key: String, viewID: Int,
        logger: ActionUILogger?,
    ): ChartVisibleLength? {
        val perLength = marksPerLength(axis)
        val amount = (length as? ChartVisibleLength.amount)?.value ?: return length
        if (type == null || perLength <= 0) return length
        val span = ChartAxisStrideLimit.span(axis.domain, extent, dates = type == ChartColumnType.date) ?: return length
        if (span / amount * perLength <= maxAutomaticMarks) return length
        val shortest = span * perLength / maxAutomaticMarks
        logger?.log("Chart $viewID: '$key' length ${ChartText.shortest(amount)} of an axis span of ${ChartText.shortest(span)} would lay out about ${swiftMin(span / amount * perLength, 1e15).toLong()} automatic axis marks (at most ${maxAutomaticMarks.toLong()}); using a length of ${ChartText.shortest(shortest)}", LoggerLevel.warning)
        return ChartVisibleLength.amount(shortest)
    }

    // The automatic marks the axis asks for in each visible length; 0 when it draws none.
    private fun marksPerLength(axis: ChartAxisSpec): Double {
        if (axis.visibility == ChartVisibility.hidden) return 0.0
        val marks = axis.marks
        if (marks.isNullOrEmpty()) return defaultMarksPerLength
        return marks.sumOf { mark ->
            val values = mark.values
            if (values is ChartAxisValues.automatic) values.desiredCount?.toDouble() ?: defaultMarksPerLength else 0.0
        }
    }
}
