package com.abracode.actionui.Views

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalWindowModel
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.actionui.Common.ViewModel
import com.abracode.actionui.Common.fillOfferedOrIdeal
import com.abracode.actionui.Common.parseAlignment
import com.abracode.actionui.Helpers.BuildViewWithModifiers
import com.abracode.actionui.Helpers.LocalTemplateContext
import com.abracode.actionui.Helpers.ProvideTextStyleEnvironment
import com.abracode.actionui.Helpers.RoomWithoutKeyboard
import com.abracode.actionui.Helpers.rememberActionDispatch
import com.abracode.actionui.Helpers.rememberRoomWithoutKeyboard
import com.abracode.actionui.Helpers.stringProperty
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull

/**
 * Greedy container that fills all available space and reports its size. Mirror
 * of the Apple `GeometryReader` element (`ActionUI/Views/GeometryReader.swift`),
 * which wraps `SwiftUI.GeometryReader`. Its single child comes from the
 * `content` named container (see [ActionUIElement.content]).
 *
 * **Greedy, like the shapes.** SwiftUI's GeometryReader expands to fill all the
 * space its parent offers regardless of its content's size, so like `ShapeView`
 * it declares [fillOfferedOrIdeal] - the element states its SwiftUI sizing nature
 * (widgets wrap, greedy elements fill), expanding through any
 * `wrapContentSize` a fixed `frame` applies. On an axis offered no limit (a vertical
 * scroller's height) it takes SwiftUI's ideal size, 10, and its content overflows it.
 *
 * **Observable contract** (Apple's, key for key): `states["size"]` holds the
 * container's current `[width, height]` as a two-element `List<Double>`,
 * seeded `[0.0, 0.0]` and updated whenever the container's measured size
 * changes. Reported in dp, the Android analog of Apple's points (the same unit
 * `frame` consumes), read via `getElementState(viewID, key = "size")`.
 *
 * **Supported properties** (Apple's contract):
 *   * `alignment` - position of the content within the reader, the nine
 *     SwiftUI names resolved by [parseAlignment]; defaults to `topLeading`,
 *     SwiftUI GeometryReader's native default (not `center` like most
 *     containers).
 *   * `sizeChangeActionID` - fired with the first size, then once a change has settled ([SizeReport]). Its
 *     context is `{"width": W, "height": H}` in dp, without the on-screen keyboard.
 *
 * Sample JSON:
 * ```
 * { "type": "GeometryReader", "id": 1,
 *   "properties": { "alignment": "center" },
 *   "content": { "type": "Text", "properties": { "text": "Content" } } }
 * ```
 */
object GeometryReader : ActionUIViewConstruction {
    override fun initialStates(element: ActionUIElement): Map<String, Any> =
        mapOf("size" to listOf(0.0, 0.0))

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        val logger = LocalActionUILogger.current
        val alignmentName = resolveGeometryReaderAlignment(element.properties, logger)
        val alignment = parseAlignment(alignmentName) ?: Alignment.TopStart

        // Size reports need a positive id's ViewModel; without one the reader
        // still renders (and stays greedy), it just has nowhere to report.
        val viewModel = LocalWindowModel.current?.viewModels?.get(element.id)
        val density = LocalDensity.current.density
        val report = element.properties?.stringProperty("sizeChangeActionID")?.let { rememberSizeReport(it, element, viewModel) }

        // The box renders even with no content, like Swift's EmptyView
        // fallback: an empty GeometryReader still occupies and reports space.
        val content = element.content
        val builder = content?.let { ActionUIRegistry.lookup(it.type) }

        // As SwiftUI's GeometryReader (measured on iOS, geometry-*): it fills what it is offered, taking the
        // ideal 10 along an axis offered no limit (in a ScrollView); its content is offered its size and
        // placed at the alignment where it fits, and from the top leading corner along an axis where it is
        // larger than the reader (it overflows to the trailing / bottom side).
        Layout(
            content = {
                if (content != null && builder != null) {
                    ProvideTextStyleEnvironment(content.properties, logger) {
                        builder.BuildViewWithModifiers(content, Modifier)
                    }
                }
            },
            modifier = modifier
                .then(report?.room?.modifier ?: Modifier)
                .fillOfferedOrIdeal()
                .onSizeChanged { size ->
                    val reported = geometrySizeState(size.width, size.height, density)
                    if (viewModel != null && viewModel.states["size"] != reported) {
                        viewModel.states["size"] = reported
                    }
                },
        ) { measurables, constraints ->
            // fillOfferedOrIdeal hands a fixed size; an intrinsic query (IntrinsicSize, a Material
            // DropdownMenu) measures this policy with an unbounded axis, which layout() refuses.
            val width = if (constraints.hasBoundedWidth) constraints.maxWidth else constraints.minWidth
            val height = if (constraints.hasBoundedHeight) constraints.maxHeight else constraints.minHeight
            report?.measured(width, height, this)
            val placeables = measurables.map { it.measure(constraints.copy(minWidth = 0, minHeight = 0)) }
            layout(width, height) {
                placeables.forEach { p ->
                    // A placeable larger than its constraints reports the constrained size and centers its
                    // content on it: count its real size and place it half its excess further on.
                    val realWidth = maxOf(p.width, p.measuredWidth)
                    val realHeight = maxOf(p.height, p.measuredHeight)
                    // In left-to-right terms: placeRelative mirrors it in a right-to-left layout.
                    val aligned = alignment.align(IntSize(realWidth, realHeight), IntSize(width, height), LayoutDirection.Ltr)
                    val x = if (realWidth > width) 0 else aligned.x
                    val y = if (realHeight > height) 0 else aligned.y
                    // Compose centers the content with the half excess rounded toward zero; mirrored, the other
                    // half lines its leading (right) edge up with the reader's.
                    val excessX = maxOf(0, p.measuredWidth - p.width)
                    val offsetX = if (layoutDirection == LayoutDirection.Rtl) excessX - excessX / 2 else excessX / 2
                    p.placeRelative(x + offsetX, y + maxOf(0, (p.measuredHeight - p.height) / 2))
                }
            }
        }
    }
}

/** How long a size must stay the same before `sizeChangeActionID` fires, in milliseconds. */
internal const val SIZE_SETTLES_AFTER = 150L

/**
 * What `sizeChangeActionID` is to be fired with: the size of the last layout pass, the on-screen keyboard not counted.
 */
private class SizeReport(val room: RoomWithoutKeyboard) {
    var latest by mutableStateOf<List<Double>?>(null)
        private set

    /** A size with no area (a closed pane) is no size. */
    fun measured(width: Int, height: Int, density: Density) {
        val fullHeight = room.height(width, height, density)
        if (width > 0 && height > 0) latest = geometrySizeState(width, fullHeight, density.density)
    }
}

/**
 * Fires [actionID] with the first size after its layout pass, then with the last one of a run of changes. The size
 * sent is kept in [viewModel], so an element composed again at the same size fires nothing. In a template row the
 * action names the container and the row.
 */
@Composable
private fun rememberSizeReport(actionID: String, element: ActionUIElement, viewModel: ViewModel?): SizeReport {
    val room = rememberRoomWithoutKeyboard()
    val report = remember(room) { SizeReport(room) }
    val row = LocalTemplateContext.current
    val dispatch = rememberActionDispatch()
    val model = viewModel ?: remember(element.id, row?.rowIndex) { ViewModel() }
    LaunchedEffect(report, model, actionID, dispatch) {
        snapshotFlow { report.latest }.filterNotNull().collectLatest { size ->
            if (size == model.sentSize) return@collectLatest
            if (model.sentSize != null) delay(SIZE_SETTLES_AFTER)
            model.sentSize = size
            dispatch.fire(actionID, viewID = row?.parentID ?: element.id, viewPartID = row?.rowIndex ?: 0,
                context = mapOf("width" to size[0], "height" to size[1]))
        }
    }
    return report
}

/**
 * Resolves and validates `alignment`, mirroring the Apple
 * `GeometryReader.validateProperties` warning: an unknown name warns and falls
 * back to `topLeading`, SwiftUI GeometryReader's native default. Pure (logging
 * aside) so it is unit-testable.
 */
internal fun resolveGeometryReaderAlignment(props: JsonObject?, logger: ActionUILogger?): String {
    val raw = props?.get("alignment") ?: return "topLeading"
    val name = (raw as? JsonPrimitive)?.takeIf { it.isString }?.contentOrNull
    if (name != null && parseAlignment(name) != null) return name
    logger?.log(
        "GeometryReader alignment '${name ?: raw}' invalid; defaulting to 'topLeading'",
        LoggerLevel.warning,
    )
    return "topLeading"
}

/**
 * The `states["size"]` value for a measured size: pixel dimensions converted
 * to dp doubles (`[width, height]`), the Android analog of Apple's points.
 * Pure so it is unit-testable.
 */
internal fun geometrySizeState(widthPx: Int, heightPx: Int, density: Float): List<Double> =
    listOf(widthPx / density.toDouble(), heightPx / density.toDouble())
