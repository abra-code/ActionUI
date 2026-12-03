package com.abracode.actionui.Views

import androidx.compose.foundation.Canvas
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.input.pointer.pointerInput
import com.abracode.actionui.Helpers.stringProperty
import com.abracode.actionui.Helpers.rememberActionDispatch
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.layout
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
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
import com.abracode.actionui.Helpers.Chart.ChartCalendar
import com.abracode.actionui.Helpers.Chart.ChartDescription
import com.abracode.actionui.Helpers.Chart.ChartGeometry
import com.abracode.actionui.Helpers.Chart.ChartLayout
import com.abracode.actionui.Helpers.Chart.ChartLayoutDefaults
import com.abracode.actionui.Helpers.Chart.ChartMarkResolver
import com.abracode.actionui.Helpers.Chart.ChartPrimitive
import com.abracode.actionui.Helpers.Chart.ChartResolvedMarks
import com.abracode.actionui.Helpers.Chart.ChartScrollSpec
import com.abracode.actionui.Helpers.Chart.ChartSelectionCodec
import com.abracode.actionui.Helpers.Chart.ChartSpec
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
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
 * Selection and scrolling by touch and mouse: [ChartInput]. Not drawn yet: annotations.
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

    /**
     * Greedy: all the room a bounded axis offers; on an unbounded one (a scroll's) the minimum a
     * frame asks for, at least [IDEAL_LENGTH]. (fillMaxSize leaves a Canvas 0 long there: Canvas is
     * a Spacer, which takes only a fixed size.)
     */
    private fun Modifier.chartFill(): Modifier = layout { measurable, constraints ->
        val ideal = IDEAL_LENGTH.roundToPx()
        val width = if (constraints.hasBoundedWidth) constraints.maxWidth else maxOf(constraints.minWidth, ideal)
        val height = if (constraints.hasBoundedHeight) constraints.maxHeight else maxOf(constraints.minHeight, ideal)
        val placeable = measurable.measure(Constraints.fixed(width, height))
        layout(width, height) { placeable.place(0, 0) }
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
        if (state.scrollSpec != spec.scroll) {
            state.scrollSpec = spec.scroll
            state.scroll = null to null
        }

        val density = LocalDensity.current
        val foreground = LocalContentColor.current
        val colorScheme = MaterialTheme.colorScheme
        val zoneID = calendar.zone.id
        val input = Modifier
            .pointerInput(state) { with(ChartInput) { handlePresses(state) } }
            .pointerInput(state) { with(ChartInput) { handleMouse(state) } }
        Canvas(modifier = modifier.chartFill().then(input)) {
            state.redraw.intValue
            val scale = density.density
            if (scale <= 0f || size.width <= 0f || size.height <= 0f) return@Canvas
            val width = (size.width / scale).toDouble()
            val height = (size.height / scale).toDouble()
            val text = ChartAxisText(density.fontScale)
            // Laid out again only after the chart, the size or the text changed.
            val key = listOf(width, height, density.fontScale, locale, zoneID)
            if (state.laidSpec !== spec || state.laidMarks !== marks || state.key != key) {
                val (primitives, geometry) = ChartLayout.laidOut(spec, marks, width, height, chartTextMetrics(text, locale, zoneID),
                                                                 state.scroll, ChartLayoutDefaults.iOS)
                state.laidSpec = spec
                state.laidMarks = marks
                state.key = key
                state.primitives = primitives
                state.geometry = geometry
                state.scroll = geometry.xScroll?.leading to geometry.yScroll?.leading
            }
            drawIntoCanvas { canvas ->
                val native = canvas.nativeCanvas
                val saved = native.save()
                native.scale(scale, scale)
                ChartDrawing(native, text, foreground, colorScheme).draw(state.primitives)
                native.restoreToCount(saved)
            }
        }
    }
}
