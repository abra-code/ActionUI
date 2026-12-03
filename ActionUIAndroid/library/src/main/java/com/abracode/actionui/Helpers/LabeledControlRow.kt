package com.abracode.actionui.Helpers

import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.unit.Constraints

/**
 * The row of a labeled control (a Toggle, a Stepper, a DatePicker, a menu Picker): its children side by
 * side and vertically centered, as a Row. Offered room only as a maximum (in a stack), it is as wide as
 * its children, the compact look. Handed a minimum width (a wide frame passes its width down, a Form row
 * fills), the extra room goes after the label - the first [labelChildren] children, the label and its
 * gap - so the label sits leading and the control trailing, as a Material list item. With no label
 * ([labelChildren] 0) the extra room goes after the control.
 */
@Composable
internal fun LabeledControlRow(
    modifier: Modifier = Modifier,
    labelChildren: Int,
    content: @Composable () -> Unit,
) {
    Layout(content = content, modifier = modifier) { measurables, constraints ->
        var remaining = constraints.maxWidth
        val placeables = measurables.map { measurable ->
            val placeable = measurable.measure(
                Constraints(maxWidth = remaining, maxHeight = constraints.maxHeight),
            )
            if (remaining != Constraints.Infinity) remaining = (remaining - placeable.width).coerceAtLeast(0)
            placeable
        }
        val natural = placeables.sumOf { it.width }
        val width = natural.coerceIn(constraints.minWidth, maxOf(constraints.minWidth, constraints.maxWidth))
        val height = (placeables.maxOfOrNull { it.height } ?: 0)
            .coerceIn(constraints.minHeight, maxOf(constraints.minHeight, constraints.maxHeight))
        val extra = (width - natural).coerceAtLeast(0)
        val gapAfter = if (labelChildren > 0) labelChildren - 1 else placeables.size - 1
        layout(width, height) {
            var x = 0
            placeables.forEachIndexed { index, placeable ->
                placeable.placeRelative(x, (height - placeable.height) / 2)
                x += placeable.width
                if (index == gapAfter) x += extra
            }
        }
    }
}
