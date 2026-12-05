package com.abracode.actionui.Views

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.RowScope
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.MultiContentMeasurePolicy
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.ContainerShape
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Helpers.BuildViewWithModifiers
import com.abracode.actionui.Helpers.ControlGroupSegment
import com.abracode.actionui.Helpers.LocalPendingControlGroupSegment
import com.abracode.actionui.Helpers.MAX_LENGTH_DP
import com.abracode.actionui.Helpers.ProvideTextStyleEnvironment

/**
 * A visually grouped cluster of controls. Mirror of the Apple `ControlGroup`
 * element (`ActionUI/Views/ControlGroup.swift`), which wraps
 * `SwiftUI.ControlGroup`.
 *
 * SwiftUI on iOS draws its default ControlGroup as one capsule that fills the width it is offered,
 * split into equal segments, one per control, with no title (measured with a probe; a button with
 * an icon shows the icon alone). Compose has no ControlGroup and Material 3 1.4 has no connected
 * button group for actions, so it is drawn as Material's segmented row: equal segments that fill
 * the width and overlap by the border, joined into one outlined pill. Each Button or Menu child
 * draws as an outlined segment ([ControlGroupSegmentButton]) with ordinary button semantics (a
 * SegmentedButton would announce a selection); any other child takes its segment's room as it is.
 *
 * **Supported properties.**
 *   * `title` - accepted and not shown, as on iOS.
 *   * `children` - the grouped controls, one equal segment each (a child that draws nothing, such as
 *     an EmptyView, takes none). A Button or Menu child's `padding` is not shown, as on iOS.
 *   * plus the universal modifiers resolved by `applyCommonProperties` (via
 *     [modifier]).
 *
 * Children-only, matching the Apple element (no value bridge, no `template`
 * mode - `ControlGroup` is a static cluster); `children` is insertable so the
 * runtime structural-mutation API can add controls to it.
 */
object ControlGroup : ActionUIViewConstruction {

    override val insertableContainers = mapOf("children" to ContainerShape.FLAT)

    /** The children that draw as segments; the segment reaches them alone (ReactiveEnvironment.kt). */
    private val SEGMENT_TYPES = setOf("Button", "Menu")

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        val logger = LocalActionUILogger.current
        val children = element.children.orEmpty().filter { ActionUIRegistry.lookup(it.type) != null }
        // The children that draw something, by their place in `children`, as the last measure found
        // them: a child that draws nothing (an EmptyView, a Link with no valid URL) takes no segment,
        // so the segments' end shapes count only the others. Until the first measure, all of them.
        val drawn = remember { mutableStateOf<List<Int>?>(null) }
        val measurePolicy = remember(drawn) { segmentsMeasurePolicy(drawn) }
        Layout(
            modifier = modifier,
            contents = children.mapIndexed { index, child ->
                @Composable {
                    val builder = ActionUIRegistry.lookup(child.type)
                    if (builder != null) {
                        val slots = drawn.value ?: children.indices.toList()
                        val position = slots.indexOf(index)
                        // iOS draws a segment from the control's label and shows no padding set on the
                        // control (measured: the demo's padded buttons are as tall as unpadded ones), so a
                        // segment drops it, authored or set at runtime (BuildViewWithModifiers).
                        val segment = if (child.type in SEGMENT_TYPES) {
                            ControlGroupSegment(if (position >= 0) position else index, if (position >= 0) slots.size else children.size)
                        } else {
                            null
                        }
                        CompositionLocalProvider(LocalPendingControlGroupSegment provides segment) {
                            ProvideTextStyleEnvironment(child.properties, logger) {
                                builder.BuildViewWithModifiers(child, Modifier)
                            }
                        }
                    }
                }
            },
            measurePolicy = measurePolicy,
        )
    }

    /**
     * Equal segments across the offered width, each overlapping the next by the border so neighbors
     * share one line (Material's segmented row); the last one takes what the division leaves, so the
     * row fills a width exactly. Offered no width limit (a horizontal ScrollView), each segment is as
     * wide as the widest child wants. A child that draws nothing takes no segment; which children
     * draw goes to [drawn] for their shapes (a change composes them again).
     */
    private fun segmentsMeasurePolicy(drawn: MutableState<List<Int>?>) = MultiContentMeasurePolicy { slots, constraints ->
        val drawnSlots = slots.indices.filter { slots[it].isNotEmpty() }
        if (drawn.value != drawnSlots) drawn.value = drawnSlots
        val measurables = drawnSlots.flatMap { slots[it] }
        val count = measurables.size
        if (count == 0) return@MultiContentMeasurePolicy layout(constraints.minWidth, constraints.minHeight) {}
        val overlap = SegmentedButtonDefaults.BorderWidth.roundToPx()
        val span = constraints.maxWidth + overlap * (count - 1)
        val segmentWidth = if (constraints.hasBoundedWidth) {
            span / count
        } else {
            // At most the layout's length limit: a 100,000-letter title asked for more than Constraints can hold.
            measurables.maxOf { it.maxIntrinsicWidth(constraints.maxHeight) }.coerceAtMost(MAX_LENGTH_DP.dp.roundToPx())
        }.coerceAtLeast(0)
        val lastWidth = if (constraints.hasBoundedWidth) (span - segmentWidth * (count - 1)).coerceAtLeast(0) else segmentWidth
        fun widthOf(index: Int) = if (index == count - 1) lastWidth else segmentWidth
        // All segments as tall as the tallest (a label wrapped in a narrow segment), as on iOS.
        val height = measurables.withIndex().maxOf { (index, it) -> it.minIntrinsicHeight(widthOf(index)) }
            .coerceIn(constraints.minHeight, constraints.maxHeight)
        // A segment shorter than that is stretched to it; the others keep Material's touch-target
        // room around a 40 dp button.
        val placeables = measurables.mapIndexed { index, it ->
            val width = widthOf(index)
            val stretch = it.minIntrinsicHeight(width) < height
            it.measure(Constraints(width, width, if (stretch) height else 0, height))
        }
        val width = (segmentWidth * (count - 1) + lastWidth - overlap * (count - 1)).coerceIn(constraints.minWidth, constraints.maxWidth)
        layout(width, height) {
            placeables.forEachIndexed { index, placeable ->
                placeable.place(index * (segmentWidth - overlap), (height - placeable.height) / 2)
            }
        }
    }
}

/**
 * A Button or Menu drawn as a ControlGroup segment: Material's segmented-button look (outlined,
 * the segment's end shapes, onSurface label) with an ordinary button's behavior and semantics.
 */
@Composable
internal fun ControlGroupSegmentButton(
    segment: ControlGroupSegment,
    onClick: () -> Unit,
    enabled: Boolean,
    modifier: Modifier,
    contentColor: Color,
    content: @Composable RowScope.() -> Unit,
) {
    val border = if (enabled) MaterialTheme.colorScheme.outline
        else MaterialTheme.colorScheme.onSurface.copy(alpha = 0.12f)
    OutlinedButton(
        onClick = onClick,
        modifier = modifier,
        enabled = enabled,
        shape = SegmentedButtonDefaults.itemShape(index = segment.index, count = segment.count),
        colors = ButtonDefaults.outlinedButtonColors(contentColor = contentColor),
        border = BorderStroke(SegmentedButtonDefaults.BorderWidth, border),
        contentPadding = PaddingValues(horizontal = 12.dp),
        content = content,
    )
}
