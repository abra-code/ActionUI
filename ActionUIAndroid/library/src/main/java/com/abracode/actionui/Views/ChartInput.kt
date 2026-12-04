package com.abracode.actionui.Views

import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.awaitHorizontalTouchSlopOrCancellation
import androidx.compose.foundation.gestures.awaitTouchSlopOrCancellation
import androidx.compose.foundation.gestures.awaitVerticalTouchSlopOrCancellation
import androidx.compose.foundation.gestures.drag
import androidx.compose.foundation.gestures.horizontalDrag
import androidx.compose.foundation.gestures.verticalDrag
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.pointer.AwaitPointerEventScope
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.PointerType
import androidx.compose.ui.input.pointer.changedToUpIgnoreConsumed
import androidx.compose.ui.input.pointer.isPrimaryPressed
import androidx.compose.ui.input.pointer.positionChange
import com.abracode.actionui.Common.ViewModel
import com.abracode.actionui.Helpers.ActionDispatch
import com.abracode.actionui.Helpers.Chart.ChartAxis
import com.abracode.actionui.Helpers.Chart.ChartGeometry
import com.abracode.actionui.Helpers.Chart.ChartPoint
import com.abracode.actionui.Helpers.Chart.ChartPrimitive
import com.abracode.actionui.Helpers.Chart.ChartResolvedMarks
import com.abracode.actionui.Helpers.Chart.ChartScrollSpec
import com.abracode.actionui.Helpers.Chart.ChartScalar
import com.abracode.actionui.Helpers.Chart.ChartSelection
import com.abracode.actionui.Helpers.Chart.ChartSelectionPart
import com.abracode.actionui.Helpers.Chart.ChartSelectionCodec
import com.abracode.actionui.Helpers.Chart.ChartSelectionHit
import com.abracode.actionui.Helpers.Chart.ChartSelectionMode
import com.abracode.actionui.Helpers.Chart.ChartSpec
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.pow

/*
 A chart's input on Android, as GTK takes it on a touchscreen (ActionUIAdwaita's Chart+Adwaita.swift)
 and as Swift Charts takes it on iOS:

 - Selection (chartXSelection, chartYSelection, chartAngleSelection). A touch selects the values and
   the angle under the finger at once, and they follow it while it moves; a drag across the plot
   selects a range, from where it started to where it is. All of them go when the finger lifts, or
   when what holds the chart takes the drag (a page scrolled up or down from the chart). A mouse
   selects values by hovering and a range by dragging with its primary button, as on GTK and macOS.
 - Scrolling (chartScrollableAxes). On a chart that scrolls, a drag across it moves the window; the
   content follows the finger. One that also selects selects after a long press that has not moved,
   as Swift Charts does on iOS; the finger then selects, and keeps the drag from what holds the chart. A drag along the other axis is left to what
   holds the chart. A mouse wheel moves the window by the plot's length to the power of 2/3 a step,
   as GTK's scrolled windows do.

 The selection is the element's value (ChartSelection's JSON). A change by the user fires
 valueChangeActionID at once ("continuous", or a cleared selection) or once the selection has rested
 150 ms ("settled", the default); a value the host sets fires nothing. An element without an id has
 no value to hold a selection, so it selects nothing.
*/

/** What one chart keeps across compositions: its inputs, the layout at the last size, the scroll windows' places, and its input. */
internal class ChartViewState {
    // The inputs of the last composition, read by the input handlers.
    var spec = ChartSpec()
    var marks = ChartResolvedMarks()
    var viewModel: ViewModel? = null
    var viewID = 0
    var valueChangeActionID: String? = null
    var continuous = false
    var dispatch: ActionDispatch? = null
    var scope: CoroutineScope? = null

    // The inputs of the last layout: the spec and marks by identity (remember keeps them while
    // they are the same), the rest by value. A null key lays the chart out again at the next measure.
    var laidSpec: ChartSpec? = null
    var laidMarks: ChartResolvedMarks? = null
    var key: List<Any?>? = null
    var primitives: List<ChartPrimitive> = emptyList()
    /** The text the last layout measured with, which the draw writes with. */
    var text: ChartAxisText? = null
    /** Where the last layout put the plot and how its axes ran, for reading a place as a value. */
    var geometry = ChartGeometry()

    /** The leading edges of the scrolling axes' windows, null until the first layout places them; and the scrolling they were placed for. */
    var scroll: Pair<Double?, Double?> = null to null
    var scrollSpec: ChartScrollSpec? = null

    /** Read by the measure and the draw, so a change by input lays the chart out and draws it again. */
    val redraw = mutableIntStateOf(0)

    var reportedMarks: ChartResolvedMarks? = null

    /** A "settled" action waiting for the selection to rest. */
    var settleJob: Job? = null

    /** Where a mouse drag that selects a range started, in points. */
    var dragStart: ChartPoint? = null
}

internal object ChartInput {
    /** The settle time of a "settled" selection action (Apple's ChartSelectionBinder.settleDelay). */
    const val SETTLE_MILLISECONDS = 150L

    private fun PointerInputScope.point(position: Offset): ChartPoint =
        ChartPoint((position.x / density).toDouble(), (position.y / density).toDouble())

    private fun isTouch(change: PointerInputChange): Boolean = change.type != PointerType.Mouse

    /** The finger, a stylus and a mouse button: selection and, on a chart that scrolls, panning. */
    suspend fun PointerInputScope.handlePresses(state: ChartViewState) {
        awaitEachGesture {
            // A touch a control in an annotation took is the control's, as on GTK.
            val down = awaitFirstDown(requireUnconsumed = true)
            val touch = isTouch(down)
            val geometry = state.geometry
            val xScrolls = geometry.xScroll != null
            val yScrolls = geometry.yScroll != null
            val spec = state.spec.selection
            // A touch on a chart that scrolls moves its window. One that also selects selects after
            // a long press that has not moved, as Swift Charts does on iOS.
            var timedOut = false
            if (touch && (xScrolls || yScrolls)) {
                fun pan(change: PointerInputChange) {
                    val delta = change.positionChange()
                    if (move(state, state.scroll, -(delta.x / density).toDouble(), -(delta.y / density).toDouble())) change.consume()
                }
                // The move past the slop moves the window too, so the content does not trail the finger.
                fun overSlop(change: PointerInputChange, over: Offset) {
                    change.consume()
                    move(state, state.scroll, -(over.x / density).toDouble(), -(over.y / density).toDouble())
                }
                suspend fun AwaitPointerEventScope.slop(): PointerInputChange? = when {
                    xScrolls && !yScrolls -> awaitHorizontalTouchSlopOrCancellation(down.id) { change, over -> overSlop(change, Offset(over, 0f)) }
                    yScrolls && !xScrolls -> awaitVerticalTouchSlopOrCancellation(down.id) { change, over -> overSlop(change, Offset(0f, over)) }
                    else -> awaitTouchSlopOrCancellation(down.id) { change, over -> overSlop(change, over) }
                }
                val start: PointerInputChange? = if (spec.isEmpty) {
                    slop()
                } else {
                    var moved: PointerInputChange? = null
                    timedOut = withTimeoutOrNull(viewConfiguration.longPressTimeoutMillis) { moved = slop() } == null
                    moved
                }
                if (!timedOut) {
                    start ?: return@awaitEachGesture
                    when {
                        xScrolls && !yScrolls -> horizontalDrag(start.id) { pan(it) }
                        yScrolls && !xScrolls -> verticalDrag(start.id) { pan(it) }
                        else -> drag(start.id) { pan(it) }
                    }
                    return@awaitEachGesture
                }
            }
            val selectsRange = spec.x == ChartSelectionMode.range || spec.y == ChartSelectionMode.range
            // Only a chart that selects takes the press; another leaves it to what holds the chart.
            // A mouse selects with its primary button, as on GTK.
            if (!(selectsRange || (touch && !spec.isEmpty))) return@awaitEachGesture
            if (!touch && !currentEvent.buttons.isPrimaryPressed) return@awaitEachGesture
            // A range, and values after a long press on a chart that scrolls, keep the drag (as iOS
            // keeps a long press's); values otherwise leave it to what holds the chart, which then
            // ends the selection.
            val keepsDrag = selectsRange || timedOut
            val start = point(down.position)
            var moved = false
            var taken = false
            // The handler restarts (a new density or view configuration) by cancellation: the
            // mouse drag must not stay marked as running, or hover stays off until the next one.
            try {
                if (touch) {
                    write(state) { setValues(it, state, start) }
                } else {
                    state.dragStart = start
                }
                if (keepsDrag) down.consume()
                while (true) {
                    val event = awaitPointerEvent()
                    val change = event.changes.firstOrNull { it.id == down.id } ?: break
                    if (change.changedToUpIgnoreConsumed()) break
                    if (change.positionChange() != Offset.Zero) {
                        moved = true
                        dragged(state, start, point(change.position), touch)
                        if (keepsDrag) change.consume()
                    }
                    val check = awaitPointerEvent(PointerEventPass.Final)
                    if (!keepsDrag && check.changes.any { it.id == down.id && it.isConsumed }) {
                        taken = true
                        break
                    }
                }
            } finally {
                state.dragStart = null
            }
            // A click that did not move selected no range: there is nothing to clear.
            if (!(moved || touch || taken)) return@awaitEachGesture
            write(state) { selection ->
                var next = selection
                if (spec.x == ChartSelectionMode.range || (touch && spec.x == ChartSelectionMode.value)) next = next.copy(x = null)
                if (spec.y == ChartSelectionMode.range || (touch && spec.y == ChartSelectionMode.value)) next = next.copy(y = null)
                if (touch && spec.angle) next = next.copy(angle = null, row = null)
                next
            }
        }
    }

    /** A mouse over the chart, without a button: the values and the angle selected by value follow it, and the wheel scrolls. */
    suspend fun PointerInputScope.handleMouse(state: ChartViewState) {
        awaitPointerEventScope {
            while (true) {
                val event = awaitPointerEvent()
                val change = event.changes.firstOrNull() ?: continue
                if (change.type != PointerType.Mouse) continue
                when (event.type) {
                    PointerEventType.Enter, PointerEventType.Move ->
                        if (!change.pressed && state.dragStart == null) hover(state, point(change.position))
                    PointerEventType.Exit -> if (state.dragStart == null) clearValues(state)
                    PointerEventType.Scroll -> {
                        val delta = change.scrollDelta
                        if (scrolled(state, delta.x.toDouble(), delta.y.toDouble())) change.consume()
                    }
                }
            }
        }
    }

    /** A wheel scroll by (dx, dy) steps: moves the windows of the axes that scroll. Returns whether a window moved. */
    private fun scrolled(state: ChartViewState, dx: Double, dy: Double): Boolean {
        val geometry = state.geometry
        if (geometry.xScroll == null && geometry.yScroll == null) return false
        var x = dx
        var y = dy
        // Only the horizontal axis scrolls: a vertical wheel moves it.
        if (geometry.yScroll == null && x == 0.0) {
            x = y
            y = 0.0
        }
        return move(state, state.scroll, x * geometry.plot.width.pow(2.0 / 3), y * geometry.plot.height.pow(2.0 / 3))
    }

    /** Moves the windows `dx` points toward the trailing edge and `dy` points down from `start`. Returns whether a window moved. */
    private fun move(state: ChartViewState, start: Pair<Double?, Double?>, dx: Double, dy: Double): Boolean {
        val geometry = state.geometry
        var nextX = state.scroll.first
        var nextY = state.scroll.second
        // Down the plot: lower numbers on a rising axis (points per unit below 0), later bands and dates.
        val xWindow = geometry.xScroll
        val xLeading = start.first
        if (xWindow != null && xLeading != null && xWindow.pointsPerUnit != 0.0) nextX = xWindow.held(xLeading + dx / xWindow.pointsPerUnit)
        val yWindow = geometry.yScroll
        val yLeading = start.second
        if (yWindow != null && yLeading != null && yWindow.pointsPerUnit != 0.0) nextY = yWindow.held(yLeading + dy / yWindow.pointsPerUnit)
        if (nextX == state.scroll.first && nextY == state.scroll.second) return false
        state.scroll = nextX to nextY
        state.key = null
        state.redraw.intValue++
        return true
    }

    private fun hover(state: ChartViewState, point: ChartPoint) {
        val spec = state.spec.selection
        if (spec.x != ChartSelectionMode.value && spec.y != ChartSelectionMode.value && !spec.angle) return
        write(state) { setValues(it, state, point) }
    }

    private fun setValues(selection: ChartSelection, state: ChartViewState, point: ChartPoint): ChartSelection {
        val spec = state.spec.selection
        val geometry = state.geometry
        var next = selection
        if (spec.x == ChartSelectionMode.value) {
            next = next.copy(x = ChartSelectionHit.value(point, ChartAxis.horizontal, spec.xType, geometry)?.let(::selectedValue))
        }
        if (spec.y == ChartSelectionMode.value) {
            next = next.copy(y = ChartSelectionHit.value(point, ChartAxis.vertical, spec.yType, geometry)?.let(::selectedValue))
        }
        if (spec.angle) {
            val hit = ChartSelectionHit.angle(point, state.marks, spec.angleType, geometry)
            next = next.copy(angle = hit?.first, row = hit?.second)
        }
        return next
    }

    private fun selectedValue(scalar: ChartScalar) = ChartSelectionPart.value(scalar)

    /** A drag from `start` to `end`: the range it covers on an axis that selects a range, and on a touchscreen the values under the finger. */
    private fun dragged(state: ChartViewState, start: ChartPoint, end: ChartPoint, touch: Boolean) {
        val spec = state.spec.selection
        write(state) { selection ->
            var next = selection
            if (spec.x == ChartSelectionMode.range) {
                next = next.copy(x = ChartSelectionHit.range(start, end, ChartAxis.horizontal, spec.xType, state.geometry))
            }
            if (spec.y == ChartSelectionMode.range) {
                next = next.copy(y = ChartSelectionHit.range(start, end, ChartAxis.vertical, spec.yType, state.geometry))
            }
            if (touch) next = setValues(next, state, end)
            next
        }
    }

    /** The mouse left the chart: what follows it goes. */
    private fun clearValues(state: ChartViewState) {
        val spec = state.spec.selection
        write(state) { selection ->
            var next = selection
            if (spec.x == ChartSelectionMode.value) next = next.copy(x = null)
            if (spec.y == ChartSelectionMode.value) next = next.copy(y = null)
            if (spec.angle) next = next.copy(angle = null, row = null)
            next
        }
    }

    /**
     * Applies `change` to the selection the value holds, stores it when it differs, and fires the
     * action as selectionActionTiming says. The recomposition the new value causes draws the marks
     * that read it.
     */
    private fun write(state: ChartViewState, change: (ChartSelection) -> ChartSelection) {
        val viewModel = state.viewModel ?: return
        val spec = state.spec.selection
        if (spec.isEmpty) return
        val before = viewModel.value as? String ?: ""
        val after = ChartSelectionCodec.encode(change(ChartSelectionCodec.decode(before, spec)), spec)
        if (after == before) return
        viewModel.value = after
        val actionID = state.valueChangeActionID ?: return
        val dispatch = state.dispatch ?: return
        val viewID = state.viewID
        state.settleJob?.cancel()
        state.settleJob = null
        if (state.continuous || after.isEmpty()) {
            dispatch.fire(actionID, viewID = viewID, viewPartID = 0)
            return
        }
        state.settleJob = state.scope?.launch {
            delay(SETTLE_MILLISECONDS)
            state.settleJob = null
            dispatch.fire(actionID, viewID = viewID, viewPartID = 0)
        }
    }
}
