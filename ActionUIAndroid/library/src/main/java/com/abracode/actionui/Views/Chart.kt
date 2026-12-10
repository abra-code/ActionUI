package com.abracode.actionui.Views

import androidx.compose.foundation.layout.Box
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.MeasureScope
import androidx.compose.ui.layout.MeasureResult
import androidx.compose.ui.layout.MeasurePolicy
import androidx.compose.ui.layout.Measurable
import androidx.compose.ui.layout.IntrinsicMeasureScope
import androidx.compose.ui.layout.IntrinsicMeasurable
import androidx.compose.ui.layout.Placeable
import androidx.compose.ui.layout.layoutId
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIValueType
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalWindowModel
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.actionui.Common.PlatformFilter
import com.abracode.actionui.Common.ViewModel
import com.abracode.actionui.Helpers.Chart.ChartAnnotationPlacement
import com.abracode.actionui.Helpers.Chart.ChartAnnotationSpec
import com.abracode.actionui.Helpers.Chart.ChartCalendar
import com.abracode.actionui.Helpers.Chart.ChartDescription
import com.abracode.actionui.Helpers.Chart.ChartGeometry
import com.abracode.actionui.Helpers.Chart.ChartLayout
import com.abracode.actionui.Helpers.Chart.ChartLayoutDefaults
import com.abracode.actionui.Helpers.Chart.ChartMarkModifier
import com.abracode.actionui.Helpers.Chart.ChartMarkResolver
import com.abracode.actionui.Helpers.Chart.ChartRect
import com.abracode.actionui.Helpers.Chart.ChartResolvedMarks
import com.abracode.actionui.Helpers.Chart.ChartSelectionCodec
import com.abracode.actionui.Helpers.Chart.ChartSize
import com.abracode.actionui.Helpers.Chart.ChartSpec
import com.abracode.actionui.Helpers.Chart.annotationBounds
import com.abracode.actionui.Helpers.Chart.keptScroll
import com.abracode.actionui.Helpers.Chart.swiftRounded
import com.abracode.actionui.Helpers.TemplateHelper
import com.abracode.actionui.Helpers.rememberActionDispatch
import com.abracode.actionui.Helpers.stringProperty
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.time.ZoneId
import java.util.Locale

/**
 * `Chart` on Android: draws what the shared chart layout (`Helpers/Chart`, the Kotlin port of
 * `ActionUIRendererShared/Sources/Chart`) lays out, with [ChartDrawing] on the canvas. Greedy in
 * both axes, as Canvas is and as Swift Charts is. Android takes its look from Swift Charts on iOS
 * ([ChartLayoutDefaults.iOS]).
 *
 * The model follows the Apple contract (`ActionUI/Core/Elements/Chart.swift`): the
 * description is stored cleaned (a property override, so getElementProperty reads the
 * cleaned one), with what it drops logged; its inline `data` becomes the rows
 * (`states["content"]`) and leaves the stored description, at load and when
 * `setElementProperty(id, "chart", ...)` replaces it; and a replaced description clears
 * a selection it cannot hold. The value is the selection as JSON, `""` when nothing is
 * selected; marks that read `"$selection"` draw it. A chart without an id has no view
 * model: it draws its authored description, its inline `data` as the rows.
 *
 * Selection and scrolling by touch and mouse: [ChartInput].
 *
 * Annotations (ChartAnnotations): each is the element in its "content" shown with its mark's row,
 * as a template row is (TemplateHelper.BuildTemplateRow: its controls act with the chart's id and
 * the row as viewPartID, -1 outside a ForEach), placed beside its mark at each layout and drawn over
 * the marks. A view is kept while its mark's row and content stay the same; past 1000 annotations
 * the chart draws its marks without them, with a warning, as on Apple.
 */
object Chart : ActionUIViewConstruction {
    override val valueType = ActionUIValueType.STRING

    override fun initialValue(element: ActionUIElement): Any? = ""

    override fun initialStates(element: ActionUIElement): Map<String, Any> =
        mapOf(ActionUIModel.ROWS_STATE_KEY to emptyList<List<String>>())

    override fun didPopulate(viewModel: ViewModel, logger: ActionUILogger) {
        normalizeStoredDescription(viewModel, logger)
        takeInlineData(viewModel)?.let { viewModel.states[ActionUIModel.ROWS_STATE_KEY] = it }
    }

    override fun didSetProperty(name: String, viewModel: ViewModel, logger: ActionUILogger) {
        if (name != "chart") return
        normalizeStoredDescription(viewModel, logger)
        takeInlineData(viewModel)?.let { viewModel.states[ActionUIModel.ROWS_STATE_KEY] = it }
        // A selection the new description cannot hold (another axis type, no such selection)
        // is cleared, so the value never reports what the chart does not show.
        val value = viewModel.value as? String
        if (!value.isNullOrEmpty()) {
            val spec = ChartDescription.parse(storedDescription(viewModel) ?: JsonObject(emptyMap()), null).second.selection
            val fitted = ChartSelectionCodec.encode(ChartSelectionCodec.decode(value, spec), spec)
            if (fitted != value) viewModel.value = fitted
        }
    }

    /** The description as Chart stores it: filtered for Android and cleaned by the parse, which logs what it drops. */
    internal fun normalizedDescription(value: JsonElement, logger: ActionUILogger): JsonObject? {
        val obj = value as? JsonObject ?: return null
        val filtered = PlatformFilter.Android.withLogger(logger).filter(obj) as? JsonObject ?: obj
        return ChartDescription.parse(filtered, logger).first
    }

    /** The stored description: the override a load or a runtime set wrote, else the authored one. */
    internal fun storedDescription(viewModel: ViewModel): JsonObject? =
        (viewModel.propertyOverrides["chart"] ?: viewModel.authoredProperties?.get("chart")) as? JsonObject

    private fun normalizeStoredDescription(viewModel: ViewModel, logger: ActionUILogger) {
        val value = viewModel.propertyOverrides["chart"] ?: viewModel.authoredProperties?.get("chart") ?: return
        if (value is JsonNull) return
        val description = normalizedDescription(value, logger)
        if (description != null) {
            viewModel.propertyOverrides["chart"] = description
        } else {
            logger.log("Chart 'chart' must be an object (the chart description); ignoring", LoggerLevel.warning)
            viewModel.propertyOverrides["chart"] = JsonNull
        }
    }

    // Moves the stored description's `data` into row strings and removes it from the description,
    // so the stored description never holds stale data: reading it back and setting it again
    // cannot wipe rows a host streamed in.
    private fun takeInlineData(viewModel: ViewModel): List<List<String>>? {
        val description = storedDescription(viewModel) ?: return null
        val data = description["data"] as? JsonArray ?: return null
        viewModel.propertyOverrides["chart"] = JsonObject(description - "data")
        return ChartDescription.rowStrings(data)
    }

    /** The length a chart takes along an axis that offers no room (a scroll's), as a greedy view's ideal one is. */
    private val IDEAL_LENGTH = 10.dp

    /** Swift Charts' limit, past which a chart draws its marks without annotations (ChartRenderCache). */
    internal const val MAX_ANNOTATIONS = 1000

    /** One annotation view: the `ordinal`th annotation of mark instance `instance`, shown with `cells` of row `row`. */
    private data class AnnotationView(
        val instance: Int, val ordinal: Int, val spec: ChartAnnotationSpec, val row: Int, val cells: List<String>,
    )

    /** The layout id of an annotation view: its mark instance and ordinal, as ChartAnnotationFrame names them. */
    private data class AnnotationID(val instance: Int, val ordinal: Int)

    /** The annotation views of `marks`, in order; empty past [MAX_ANNOTATIONS]. */
    private fun annotationViews(marks: ChartResolvedMarks): List<AnnotationView> {
        val views = mutableListOf<AnnotationView>()
        marks.instances.forEachIndexed { index, instance ->
            var ordinal = 0
            for (modifier in instance.mark.modifiers) {
                if (modifier !is ChartMarkModifier.annotation) continue
                // As on Apple (ChartContentBuilder): one that reads no row gets none, and -1 as its row.
                val spec = modifier.spec
                val row = if (spec.readsRows) instance.row ?: -1 else -1
                views.add(AnnotationView(index, ordinal, spec, row, if (spec.readsRows) instance.annotationRow else emptyList()))
                ordinal += 1
            }
        }
        return if (views.size > MAX_ANNOTATIONS) emptyList() else views
    }

    /**
     * Where annotation views are seen: anywhere, past the chart's edges too, as Swift Charts draws
     * them; along a scrolling axis only the plot, where the marks stop, so the views of marks out of
     * the window go with them.
     */
    private fun annotationRoom(geometry: ChartGeometry): ChartRect {
        val reach = 100_000.0
        var room = ChartRect(-reach, -reach, geometry.chart.width + 2 * reach, geometry.chart.height + 2 * reach)
        if (geometry.xScroll != null) room = room.copy(x = geometry.plot.x, width = geometry.plot.width)
        if (geometry.yScroll != null) room = room.copy(y = geometry.plot.y, height = geometry.plot.height)
        return room
    }

    /** The chart calendar in the user's zone and week, which the description's dates are read in. */
    private fun syncCalendar(locale: Locale): ChartCalendar {
        val zone = ZoneId.systemDefault()
        val firstWeekday = android.icu.util.Calendar.getInstance(locale).firstDayOfWeek
        val current = ChartCalendar.current
        if (current.zone != zone || current.firstWeekday != firstWeekday) {
            ChartCalendar.current = ChartCalendar(zone, firstWeekday)
        }
        return ChartCalendar.current
    }

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        val logger = LocalActionUILogger.current
        val viewModel = if (element.id > 0) LocalWindowModel.current?.viewModels?.get(element.id) else null
        val locale = LocalConfiguration.current.locales[0] ?: Locale.getDefault()
        val calendar = syncCalendar(locale)
        val stored = element.properties?.get("chart")
        val description = stored as? JsonObject
        // With a view model the description was cleaned where it was stored, and its warnings
        // logged then; without one it is the authored description, cleaned and logged here once.
        val parsed = remember(description, viewModel == null, calendar) {
            if (viewModel != null) {
                description?.let { ChartDescription.parse(it, null) }
            } else {
                stored?.takeIf { it !is JsonNull }?.let { value ->
                    normalizedDescription(value, logger) ?: run {
                        logger.log("Chart 'chart' must be an object (the chart description); ignoring", LoggerLevel.warning)
                        null
                    }
                }?.let { ChartDescription.parse(it, null) }
            }
        }
        val spec = parsed?.second ?: ChartSpec()
        @Suppress("UNCHECKED_CAST")
        val rows: List<List<String>> = if (viewModel != null) {
            viewModel.states[ActionUIModel.ROWS_STATE_KEY] as? List<List<String>> ?: emptyList()
        } else {
            remember(parsed) { (parsed?.first?.get("data") as? JsonArray)?.let(ChartDescription::rowStrings) ?: emptyList() }
        }
        val selectionValue = viewModel?.value as? String
        // The calendar too: the rows' dates are read in its zone, and a spec parsed again in a new
        // zone can be equal to the old one.
        val marks = remember(spec, rows, selectionValue, calendar) {
            ChartMarkResolver.resolve(spec, rows, ChartSelectionCodec.decode(selectionValue, spec.selection))
        }
        val state = remember { ChartViewState() }
        state.spec = spec
        state.marks = marks
        state.viewModel = viewModel
        state.viewID = element.id
        state.valueChangeActionID = element.properties?.stringProperty("valueChangeActionID")
        state.continuous = element.properties?.stringProperty("selectionActionTiming") == "continuous"
        state.dispatch = rememberActionDispatch()
        state.scope = rememberCoroutineScope()
        LaunchedEffect(marks) {
            if (state.reportedMarks?.let { it.skippedRows == marks.skippedRows && it.firstSkip == marks.firstSkip } != true) {
                val first = marks.firstSkip
                if (marks.skippedRows > 0 && first != null) {
                    val place = if (first.inlineData) "row ${first.row + 1} of a ForEach's data" else "row ${first.row + 1}"
                    logger.log("Chart ${element.id}: skipped ${marks.skippedRows} row(s) with a cell that does not parse; first: $place, column ${first.column + 1} is not a ${first.type.name}", LoggerLevel.warning)
                }
            }
            state.reportedMarks = marks
        }
        keptScroll(state.scroll, state.scrollSpec, spec.scroll).let { (place, keys) ->
            state.scroll = place
            state.scrollSpec = keys
        }

        val annotations = remember(marks) { annotationViews(marks) }
        val annotationCount = remember(marks) {
            marks.instances.sumOf { instance -> instance.mark.modifiers.count { it is ChartMarkModifier.annotation } }
        }
        LaunchedEffect(annotationCount > MAX_ANNOTATIONS) {
            if (annotationCount > MAX_ANNOTATIONS) {
                logger.log("Chart ${element.id}: $annotationCount annotations (more than $MAX_ANNOTATIONS); drawing the marks without them", LoggerLevel.warning)
            }
        }

        val foreground = LocalContentColor.current
        val colorScheme = MaterialTheme.colorScheme
        val zoneID = calendar.zone.id
        val input = Modifier
            .pointerInput(state) { with(ChartInput) { handlePresses(state) } }
            .pointerInput(state) { with(ChartInput) { handleMouse(state) } }
        // Made again with what the measure policy lays the chart out from: a layout made again at the
        // same size invalidates no draw by itself, and a lambda that captures none of them is kept.
        val drawing = remember(spec, marks, locale, zoneID, foreground, colorScheme) {
            Modifier.drawWithContent {
                state.redraw.intValue
                val scale = density
                val text = state.text
                if (scale > 0f && size.width > 0f && size.height > 0f && text != null) {
                    drawIntoCanvas { canvas ->
                        val native = canvas.nativeCanvas
                        val saved = native.save()
                        native.scale(scale, scale)
                        ChartDrawing(native, text, foreground, colorScheme).draw(state.primitives)
                        native.restoreToCount(saved)
                    }
                }
                // The annotations, over the marks, cut off only where a scrolling axis's window ends.
                val room = annotationRoom(state.geometry)
                clipRect((room.x * scale).toFloat(), (room.y * scale).toFloat(), ((room.x + room.width) * scale).toFloat(),
                         ((room.y + room.height) * scale).toFloat()) {
                    this@drawWithContent.drawContent()
                }
            }
        }
        // TalkBack reads the chart by what its marks say (their accessibilityLabel and
        // accessibilityValue), for the first 100 marks, as one name: no mark has an accessible
        // node of its own. The chart's own accessibilityLabel, which the common modifiers apply,
        // takes its place, as on Linux. On one node the outermost contentDescription replaces the
        // others, so this one goes first in the chain and carries the hint the common modifiers
        // would otherwise have read alone.
        val accessibleName = marks.accessibleName
        val authored = { key: String ->
            (element.properties?.get(key) as? JsonPrimitive)?.takeIf { it.isString }?.content?.takeIf { it.isNotEmpty() }
        }
        val accessible = if (accessibleName == null || authored("accessibilityLabel") != null) {
            Modifier
        } else {
            val described = listOfNotNull(accessibleName, authored("accessibilityHint")).joinToString(". ")
            Modifier.semantics { contentDescription = described }
        }
        Layout(
            content = {
                // A view is kept while its mark's row and content stay the same.
                val seen = HashMap<List<Any>, Int>()
                for (view in annotations) {
                    val copy = seen.merge(listOf(view.ordinal, view.spec.content, view.row, view.cells), 1, Int::plus) ?: 1
                    key(view.ordinal, view.spec.content, view.row, view.cells, copy) {
                        Box(Modifier.layoutId(AnnotationID(view.instance, view.ordinal))) {
                            TemplateHelper.BuildTemplateRow(view.spec.content, view.cells, element.id, view.row)
                        }
                    }
                }
            },
            modifier = accessible.then(modifier).then(input).then(drawing),
            measurePolicy = object : MeasurePolicy {
                // An intrinsic size is the ideal length, asked without laying the chart out: the layout
                // keeps its results (and the scroll window's place), which a parent's question must not move.
                override fun IntrinsicMeasureScope.minIntrinsicWidth(measurables: List<IntrinsicMeasurable>, height: Int) = IDEAL_LENGTH.roundToPx()
                override fun IntrinsicMeasureScope.maxIntrinsicWidth(measurables: List<IntrinsicMeasurable>, height: Int) = IDEAL_LENGTH.roundToPx()
                override fun IntrinsicMeasureScope.minIntrinsicHeight(measurables: List<IntrinsicMeasurable>, width: Int) = IDEAL_LENGTH.roundToPx()
                override fun IntrinsicMeasureScope.maxIntrinsicHeight(measurables: List<IntrinsicMeasurable>, width: Int) = IDEAL_LENGTH.roundToPx()

                override fun MeasureScope.measure(measurables: List<Measurable>, constraints: Constraints): MeasureResult {
                    state.redraw.intValue
                    // Greedy: all the room a bounded axis offers; on an unbounded one (a scroll's) the
                    // minimum a frame asks for, at least IDEAL_LENGTH.
                    val ideal = IDEAL_LENGTH.roundToPx()
                    val widthPx = if (constraints.hasBoundedWidth) constraints.maxWidth else maxOf(constraints.minWidth, ideal)
                    val heightPx = if (constraints.hasBoundedHeight) constraints.maxHeight else maxOf(constraints.minHeight, ideal)
                    val scale = density.toDouble()
                    val placed = mutableListOf<Triple<Placeable, Int, Int>>()
                    if (scale > 0 && widthPx > 0 && heightPx > 0) {
                        val width = widthPx / scale
                        val height = heightPx / scale
                        // Laid out again only after the chart, the size, the text or the scroll changed.
                        val key = listOf(width, height, fontScale, locale, zoneID)
                        if (state.laidSpec !== spec || state.laidMarks !== marks || state.key != key) {
                            val text = ChartAxisText(fontScale)
                            val (primitives, geometry) = ChartLayout.laidOut(spec, marks, width, height, chartTextMetrics(text, locale, zoneID),
                                                                             state.scroll, ChartLayoutDefaults.iOS)
                            state.laidSpec = spec
                            state.laidMarks = marks
                            state.key = key
                            state.text = text
                            state.primitives = primitives
                            state.geometry = geometry
                            state.scroll = geometry.xScroll?.leading to geometry.yScroll?.leading
                        }
                        val geometry = state.geometry
                        val room = annotationRoom(geometry)
                        val (fitPlot, fitChart) = geometry.annotationBounds
                        val byID = measurables.associateBy { it.layoutId as? AnnotationID }
                        for (frame in geometry.annotations) {
                            val measurable = byID[AnnotationID(frame.instance, frame.ordinal)] ?: continue
                            val specs = marks.instances.getOrNull(frame.instance)?.mark?.modifiers
                                ?.filterIsInstance<ChartMarkModifier.annotation>() ?: continue
                            val spec = specs.getOrNull(frame.ordinal)?.spec ?: continue
                            // Its natural size, as GTK measures it.
                            val placeable = measurable.measure(Constraints())
                            val rect = ChartAnnotationPlacement.place(spec, frame.frame, frame.center,
                                                                      ChartSize(placeable.width / scale, placeable.height / scale),
                                                                      fitPlot, fitChart)
                            if (rect.x >= room.x + room.width || rect.x + rect.width <= room.x ||
                                rect.y >= room.y + room.height || rect.y + rect.height <= room.y) continue
                            placed.add(Triple(placeable, swiftRounded(rect.x * scale).toInt(), swiftRounded(rect.y * scale).toInt()))
                        }
                    }
                    // A view not placed (its mark is not drawn, or it is out of the room) is not drawn.
                    return layout(widthPx, heightPx) {
                        for ((placeable, x, y) in placed) placeable.place(x, y)
                    }
                }
            },
        )
    }
}
