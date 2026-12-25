package com.abracode.actionui.Views

import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.onConsumedWindowInsetsChanged
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.union
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.IntrinsicMeasurable
import androidx.compose.ui.layout.IntrinsicMeasureScope
import androidx.compose.ui.layout.Measurable
import androidx.compose.ui.layout.MeasureResult
import androidx.compose.ui.layout.MeasureScope
import androidx.compose.ui.layout.SubcomposeLayout
import androidx.compose.ui.node.LayoutModifierNode
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIValueType
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.AdaptiveLayout
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalStackAxis
import com.abracode.actionui.Common.LocalWindowModel
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.actionui.Common.SHAPE_IDEAL_SIZE
import com.abracode.actionui.Common.StackAxis
import com.abracode.actionui.Common.ViewModel
import com.abracode.actionui.Common.WindowModel
import com.abracode.actionui.Common.fillOfferedOrIdeal
import com.abracode.actionui.Helpers.ElementContent
import com.abracode.actionui.Helpers.LocalTemplateContext
import com.abracode.actionui.Helpers.rememberActionDispatch
import com.abracode.actionui.Helpers.stringProperty
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlinx.coroutines.launch

/**
 * Shows the first of its `layouts` whose `when` holds for the space it is given, or the last one. Mirror of
 * the Apple `AdaptiveView` (`ActionUI/Core/Elements/AdaptiveView.swift`, which describes the JSON).
 *
 * It fills the space it is offered, as a [GeometryReader] does, so its size never depends on the layout it
 * shows, and centers a layout of another size in it. The layout is chosen while it is measured and composed
 * in the same pass, so no frame shows another layout, or none. A layout that is left leaves the composition:
 * its scroll positions and focus are not kept, and its onDisappearActionID fires. What the elements of
 * several layouts share is in their view models ([WindowModel.useLayout]).
 *
 * The on-screen keyboard does not count: the height it takes from the window's content is added back for the
 * choice (the layout itself still makes room for it), so an upright screen does not turn into a wide one
 * while someone types.
 *
 * Its value is the name of the layout shown, read-only; `valueChangeActionID` fires once another one is shown.
 * In a template it shows nothing: a template row's elements have no view model to share.
 */
object AdaptiveView : ActionUIViewConstruction {
    override val valueType: ActionUIValueType = ActionUIValueType.STRING

    override val valueIsReadOnly: Boolean = true

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        if (LocalTemplateContext.current != null) {
            val logger = LocalActionUILogger.current
            LaunchedEffect(Unit) { logger.log(TEMPLATE_WARNING, LoggerLevel.warning) }
            return
        }
        val windowModel = LocalWindowModel.current ?: return
        val registered = windowModel.viewModels[element.id]
        val viewModel = registered ?: remember { ViewModel() }
        key(viewModel) { AdaptiveContainer(element, windowModel, viewModel, modifier) }
    }

    @OptIn(ExperimentalLayoutApi::class)
    @Composable
    private fun AdaptiveContainer(element: ActionUIElement, windowModel: WindowModel, viewModel: ViewModel, modifier: Modifier) {
        val logger = LocalActionUILogger.current
        val dispatch = rememberActionDispatch()
        val scope = rememberCoroutineScope()
        val onDismiss = { actionID: String, viewID: Int -> scope.launch { dispatch.fire(actionID, viewID = viewID) }; Unit }
        val layouts = element.layouts.orEmpty()
        val ime = WindowInsets.ime
        val bars = WindowInsets.systemBars.union(WindowInsets.displayCutout)
        var consumed by remember { mutableStateOf(WindowInsets(0, 0, 0, 0)) }
        val room = remember { RoomWithoutKeyboard() }
        SubcomposeLayout(
            modifier
                .onConsumedWindowInsetsChanged { consumed = it }
                .then(IdealIntrinsicSizeElement)
                .fillOfferedOrIdeal(),
        ) { constraints ->
            val width = constraints.maxWidth
            val height = constraints.maxHeight
            val keyboard = keyboardHeight(ime.getBottom(this), consumed.getBottom(this), bars.getBottom(this))
            // Not observed: this pass is the one that changes them.
            val shown = Snapshot.withoutReadObservation {
                val index = AdaptiveLayout.index(layouts, lengthInDp(width, this), lengthInDp(room.height(width, height, keyboard), this))
                // A size with no area (a closed pane) changes nothing.
                if (width > 0 && height > 0 && index != null && windowModel.useLayout(index, element, viewModel, onDismiss)) {
                    element.properties?.stringProperty("valueChangeActionID")?.let { actionID ->
                        scope.launch { dispatch.fire(actionID, viewID = element.id) }
                    }
                }
                viewModel.layoutInUse
            }
            val content = shown?.let { layouts.getOrNull(it)?.content }
            val placeables = if (content == null) emptyList() else subcompose(shown) {
                CompositionLocalProvider(LocalStackAxis provides StackAxis.Vertical) { ElementContent(content, logger) }
            }.map { it.measure(Constraints(maxWidth = width, maxHeight = height)) }
            layout(width, height) {
                // Compose centers a larger one on the size it was offered itself.
                placeables.forEach { it.place((width - it.width) / 2, (height - it.height) / 2) }
            }
        }
    }

    private const val TEMPLATE_WARNING =
        "An AdaptiveView in a template shows nothing: put the element with the template in its layouts instead"
}

/**
 * The height that the on-screen keyboard takes from an element, in pixels: the part of its bottom inset
 * [ime] that the element's containers made room for ([consumed]), beyond the system bars' own [bars].
 */
internal fun keyboardHeight(ime: Int, consumed: Int, bars: Int): Int = max(0, min(ime, consumed) - bars)

/**
 * The height an element has while the on-screen keyboard is hidden. An element's containers may have made room for the
 * keyboard without making the element itself shorter (it has a fixed height, or a Spacer gave up the room), so the
 * height seen before the keyboard came is the limit of what is added back. Pixels.
 */
internal class RoomWithoutKeyboard {
    private var width = -1
    private var height = 0

    /** For an element [height] tall now, with [keyboard] taken by the keyboard ([keyboardHeight]). */
    fun height(width: Int, height: Int, keyboard: Int): Int {
        if (keyboard == 0) {
            // A size with no area (a closed pane) says nothing of the room.
            if (width <= 0 || height <= 0) return height
            this.width = width
            this.height = height
            return height
        }
        val most = height + keyboard
        return if (width == this.width) min(most, max(height, this.height)) else most
    }
}

/**
 * [pixels] in dp, for comparing with a layout's limits: the whole number of dp it is rounded from, when there
 * is one, so an element 601 dp wide is not just below 601 on a screen whose density rounds it down.
 */
internal fun lengthInDp(pixels: Int, density: Density): Double {
    val length = pixels / density.density.toDouble()
    val whole = length.roundToInt()
    return if (abs(length - whole) * density.density <= 0.5) whole.toDouble() else length
}

/**
 * Answers an intrinsic size query (a Material DropdownMenu, IntrinsicSize) with the ideal size a view that
 * fills its space has: a [SubcomposeLayout] cannot answer one.
 */
private data object IdealIntrinsicSizeElement : ModifierNodeElement<IdealIntrinsicSizeNode>() {
    override fun create() = IdealIntrinsicSizeNode()
    override fun update(node: IdealIntrinsicSizeNode) = Unit
}

private class IdealIntrinsicSizeNode : Modifier.Node(), LayoutModifierNode {
    override fun MeasureScope.measure(measurable: Measurable, constraints: Constraints): MeasureResult {
        val placeable = measurable.measure(constraints)
        return layout(placeable.width, placeable.height) { placeable.place(0, 0) }
    }

    override fun IntrinsicMeasureScope.minIntrinsicWidth(measurable: IntrinsicMeasurable, height: Int) = SHAPE_IDEAL_SIZE.roundToPx()
    override fun IntrinsicMeasureScope.maxIntrinsicWidth(measurable: IntrinsicMeasurable, height: Int) = SHAPE_IDEAL_SIZE.roundToPx()
    override fun IntrinsicMeasureScope.minIntrinsicHeight(measurable: IntrinsicMeasurable, width: Int) = SHAPE_IDEAL_SIZE.roundToPx()
    override fun IntrinsicMeasureScope.maxIntrinsicHeight(measurable: IntrinsicMeasurable, width: Int) = SHAPE_IDEAL_SIZE.roundToPx()
}
