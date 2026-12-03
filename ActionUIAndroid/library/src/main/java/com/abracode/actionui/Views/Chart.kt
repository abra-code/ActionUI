package com.abracode.actionui.Views

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Modifier
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIValueType
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.actionui.Common.PlatformFilter
import com.abracode.actionui.Common.ViewModel
import com.abracode.actionui.Helpers.Chart.ChartDescription
import com.abracode.actionui.Helpers.Chart.ChartSelectionCodec
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/**
 * `Chart` on Android: a "Chart Unavailable" placeholder. Apple draws the element
 * with Swift Charts (`ActionUI/Views/Chart+SwiftUI.swift`); Android has no chart renderer,
 * so it draws the [ContentUnavailableView] look in the chart's place, sized by the
 * element's own frame and padding, and logs one warning per process.
 *
 * The model follows the Apple contract (`ActionUI/Core/Elements/Chart.swift`): the
 * description is stored cleaned (a property override, so getElementProperty reads the
 * cleaned one), with what it drops logged; its inline `data` becomes the rows
 * (`states["content"]`) and leaves the stored description, at load and when
 * `setElementProperty(id, "chart", ...)` replaces it; and a replaced description clears
 * a selection it cannot hold. The value is the selection as JSON, `""` when nothing is
 * selected; the user cannot change it here yet, and no action fires.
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

    // Id 0: no view model, so the placeholder shows its own title, not the chart's value.
    internal val placeholder = ActionUIElement(
        type = "ContentUnavailableView",
        properties = buildJsonObject {
            put("title", "Chart Unavailable")
            put("description", "Charts are not supported on this platform.")
            put("systemImage", "chart.bar")
        },
    )

    @Volatile
    private var warned = false

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        val logger = LocalActionUILogger.current
        LaunchedEffect(Unit) {
            if (!warned) {
                warned = true
                logger.log("Chart is not supported on Android; drawing a placeholder in its place", LoggerLevel.warning)
            }
        }
        ContentUnavailableView.BuildView(placeholder, modifier)
    }
}
