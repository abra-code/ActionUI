package com.abracode.actionui.Helpers

import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.Placeable
import androidx.compose.ui.unit.Constraints

/**
 * The row of a labeled control (a Toggle, a Stepper, a DatePicker, a menu Picker): its children side by
 * side and vertically centered, as a Row. The control at the end keeps its width: the children are measured
 * from the last back, so a long label or value takes what is left and wraps, while the label keeps at least
 * its longest word. Offered room only as a maximum (in a stack), it is as wide as its children, the compact
 * look. Handed a minimum width (a wide frame passes its width down, a Form row fills), the extra room goes
 * after the label - the first [labelChildren] children, the label and its gap - so the label sits leading
 * and the control trailing, as a Material list item. With no label ([labelChildren] 0) the extra room goes
 * after the control.
 */
@Composable
internal fun LabeledControlRow(
    modifier: Modifier = Modifier,
    labelChildren: Int,
    content: @Composable () -> Unit,
) {
    Layout(content = content, modifier = modifier) { measurables, constraints ->
        // Measured from the last child back, so the control (a switch, a stepper's buttons, a menu's arrow) keeps its
        // size and a long label or value wraps beside it rather than taking all the width and squeezing the control
        // out, as SwiftUI keeps a control whole.
        // The children between the label and the last one (a menu Picker's value) leave the label at least its
        // longest word, so a long value does not squeeze the label to nothing, one letter per line.
        var remaining = constraints.maxWidth
        val labelReserve = if (remaining == Constraints.Infinity) {
            0
        } else {
            (0 until labelChildren.coerceAtMost(measurables.size)).sumOf {
                measurables[it].minIntrinsicWidth(constraints.maxHeight)
            }
        }
        val measured = arrayOfNulls<Placeable>(measurables.size)
        for (index in measurables.indices.reversed()) {
            val middle = index >= labelChildren && index != measurables.lastIndex
            val available = if (middle) (remaining - labelReserve).coerceAtLeast(0) else remaining
            val placeable = measurables[index].measure(
                Constraints(maxWidth = available, maxHeight = constraints.maxHeight),
            )
            if (remaining != Constraints.Infinity) remaining = (remaining - placeable.width).coerceAtLeast(0)
            measured[index] = placeable
        }
        val placeables = measured.map { it!! }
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
