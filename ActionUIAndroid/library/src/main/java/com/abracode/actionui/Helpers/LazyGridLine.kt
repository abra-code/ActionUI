package com.abracode.actionui.Helpers

import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.Placeable
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.expandsAlong
import com.abracode.actionui.Common.frameCap
import com.abracode.actionui.Views.GRID_DEFAULT_SPACING

/**
 * How a lazy grid's cell takes the room of its line: [across] its track (a LazyVGrid's column width, a
 * LazyHGrid's row height) and [along] the line (a LazyVGrid row's height, a LazyHGrid column's width).
 */
internal class GridCellFill(val across: Boolean, val along: Boolean)

/**
 * How [element] fills a cell of a lazy grid whose tracks run across the width ([vertical], a LazyVGrid)
 * or the height (a LazyHGrid): it takes the room offered along an axis where it expands without a cap
 * (a Color, a text field's width), and keeps its own size elsewhere.
 */
internal fun gridCellFill(element: ActionUIElement, vertical: Boolean): GridCellFill {
    // A Divider is drawn across the grid's axis, as in a stack (LocalStackAxis, Views/Divider.kt): it fills
    // that way only, and is centered along its line like any cell that keeps its size.
    val stackHorizontal = if (element.type == "Divider") !vertical else null
    fun fills(horizontal: Boolean): Boolean =
        expandsAlong(element, horizontal, stackHorizontal) && frameCap(element, horizontal) == null
    return GridCellFill(across = fills(horizontal = vertical), along = fills(horizontal = !vertical))
}

/**
 * One line of a lazy grid: a LazyVGrid's row ([vertical]) or a LazyHGrid's column, its cells in [tracks]
 * [GRID_DEFAULT_SPACING] apart, the track group and each cell placed within its track by [alignAcross]
 * (size, space -> offset, in left-to-right terms). As in SwiftUI's lazy grids (measured on iOS,
 * lazyvgrid-* and lazyhgrid-*): the line is as long along the grid as its longest cell, a cell shorter
 * than that is centered in it, and a cell that takes the room it is offered along the line (a Color with
 * no height in a LazyVGrid) is as long as the line. Compose's lazy grids place every cell at the start of
 * its line and cannot stretch one to the line, so the grid is a lazy list of these lines.
 *
 * [content] emits one cell per entry of [fills], in order; each is measured once: the cells that keep
 * their size first, then those that fill the line, offered its length (or no limit when every cell
 * fills it).
 */
@Composable
internal fun LazyGridLine(
    tracks: List<GridTrack>,
    vertical: Boolean,
    fills: List<GridCellFill>,
    alignAcross: (size: Int, space: Int) -> Int,
    content: @Composable () -> Unit,
) {
    val cells = ActionUIGridCells(tracks)
    Layout(content = content) { measurables, constraints ->
        val space = if (vertical) constraints.maxWidth else constraints.maxHeight
        val spacing = GRID_DEFAULT_SPACING.dp.roundToPx()
        // A negative fixed track (a JSON `minimum` below 0) is empty: as a constraint it would throw.
        val sizes = with(cells) { calculateCrossAxisCellSizes(space, spacing) }.map { it.coerceAtLeast(0) }
        val count = minOf(measurables.size, sizes.size, fills.size)
        val total = sizes.sum() + spacing * (sizes.size - 1).coerceAtLeast(0)
        val groupStart = alignAcross(total, space).coerceAtLeast(0)

        fun cellConstraints(index: Int, along: Int?): Constraints {
            val track = sizes[index]
            val acrossMin = if (fills[index].across) track else 0
            val alongMin = along ?: 0
            val alongMax = along ?: Constraints.Infinity
            return if (vertical) Constraints(acrossMin, track, alongMin, alongMax)
            else Constraints(alongMin, alongMax, acrossMin, track)
        }
        fun Placeable.along(): Int = if (vertical) height else width
        fun Placeable.across(): Int = if (vertical) width else height

        val placeables = arrayOfNulls<Placeable>(count)
        for (i in 0 until count) {
            if (!fills[i].along) placeables[i] = measurables[i].measure(cellConstraints(i, along = null))
        }
        val keptLength = placeables.maxOfOrNull { it?.along() ?: 0 } ?: 0
        for (i in 0 until count) {
            if (fills[i].along) {
                placeables[i] = measurables[i].measure(cellConstraints(i, along = keptLength.takeIf { it > 0 }))
            }
        }
        val length = placeables.maxOfOrNull { it?.along() ?: 0 } ?: 0

        val width = if (vertical) space else length
        val height = if (vertical) length else space
        layout(width, height) {
            var start = groupStart
            for (i in 0 until count) {
                val placeable = placeables[i] ?: continue
                val across = start + alignAcross(placeable.across(), sizes[i])
                val along = (length - placeable.along()) / 2
                // In left-to-right terms: placeRelative mirrors a row's cells in a right-to-left layout.
                if (vertical) placeable.placeRelative(across, along) else placeable.placeRelative(along, across)
                start += sizes[i] + spacing
            }
        }
    }
}

/**
 * A lazy grid cell's slot: exactly one layout node per cell for [LazyGridLine] (an element may emit
 * none, or several, as a Group does), handing the cell its constraints and reporting its content's size.
 */
@Composable
internal fun LazyGridCell(content: @Composable () -> Unit) {
    Layout(content = content, modifier = Modifier) { measurables, constraints ->
        val placeables = measurables.map { it.measure(constraints) }
        val width = maxOf(constraints.minWidth, placeables.maxOfOrNull { it.width } ?: 0)
        val height = maxOf(constraints.minHeight, placeables.maxOfOrNull { it.height } ?: 0)
        layout(width, height) { placeables.forEach { it.placeRelative(0, 0) } }
    }
}
