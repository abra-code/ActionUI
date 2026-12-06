package com.abracode.actionui.Views

import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.Measurable
import androidx.compose.ui.layout.Placeable
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.LocalStackAxis
import com.abracode.actionui.Common.StackAxis
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.ContainerShape
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.actionui.Common.SHAPE_IDEAL_SIZE
import com.abracode.actionui.Common.expandsAlong
import com.abracode.actionui.Common.frameCap
import com.abracode.actionui.Common.parseAlignment
import com.abracode.actionui.Helpers.BuildViewWithModifiers
import com.abracode.actionui.Helpers.ProvideTextStyleEnvironment
import com.abracode.actionui.Helpers.MAX_LENGTH_DP
import com.abracode.actionui.Helpers.clampFrameLength
import com.abracode.actionui.Helpers.numberProperty
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull

/**
 * Static two-dimensional table of cells with aligned columns. Mirror of the
 * Apple `Grid` element (`ActionUI/Views/Grid.swift`), which wraps
 * `SwiftUI.Grid`/`GridRow`. The cells come from the element's `rows` named
 * container (an array of arrays; see [ActionUIElement.rows]); each inner array
 * is one row, in column order, and rows may be ragged (shorter rows simply
 * have fewer cells, as on Apple).
 *
 * **Rendering.** Compose has no static column-aligning grid (`LazyVerticalGrid`
 * is a scrolling viewport with uniform tracks, the wrong shape), so this is a
 * small custom [Layout] - the "custom dependency-free UI when nothing native
 * fits" case, sizing its columns and rows as SwiftUI does ([sizeGridLines]): a
 * line holding a cell that fills along it is flexible and shares the room left by
 * the others, a fixed line is as long as its longest cell; a fixed cell is
 * measured at its natural size and aligned within its cell box, a filling cell
 * fills its cell.
 *
 * **Supported properties** (all optional, Apple's contract):
 *   * `alignment` - position of each cell within its cell box, the nine
 *     SwiftUI names resolved by [parseAlignment]; defaults to `center`.
 *   * `horizontalSpacing` / `verticalSpacing` - gaps between columns / rows;
 *     default 8, SwiftUI's own (Apple passes nil: SwiftUI's default spacing).
 *
 * **Runtime row insertion** is supported: `rows` is declared in
 * [insertableContainers] as a [ContainerShape.ROWS] container, so a host adds a
 * row of cells with `ActionUIModel.insertRow` and the grid recomposes (the
 * `effectiveElement` merge feeds the new `rows` straight into the layout).
 *
 * **Not ported with the element:** the per-cell modifiers SwiftUI offers outside
 * the JSON contract (`gridCellColumns` span and friends) do not exist on Apple's
 * ActionUI either.
 *
 * Sample JSON:
 * ```
 * { "type": "Grid",
 *   "properties": { "alignment": "leading", "horizontalSpacing": 16.0 },
 *   "rows": [
 *     [ { "type": "Text", ... }, { "type": "Text", ... } ],
 *     [ { "type": "Image", ... } ]
 *   ] }
 * ```
 */
object Grid : ActionUIViewConstruction {

    override val insertableContainers = mapOf("rows" to ContainerShape.ROWS)
    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        // Its children are laid out with no stack axis, and a Divider among them is a horizontal line, as
        // SwiftUI draws it in a Grid row even inside an HStack (measured on macOS); the axis an
        // enclosing HStack provides made it a vertical line.
        CompositionLocalProvider(LocalStackAxis provides StackAxis.Vertical) { BuildContent(element, modifier) }
    }

    @Composable
    private fun BuildContent(element: ActionUIElement, modifier: Modifier) {
        val logger = LocalActionUILogger.current
        val config = resolveGridConfig(element.properties, logger)
        // An EmptyView takes no cell and a row of them takes no row, as in SwiftUI (measured on iOS), and
        // so does a Table (an EmptyView off macOS), also with a background or overlay. The measure policy
        // below also drops any other cell that makes no layout node.
        // Each child of a Group takes a cell of its own, the Group's modifiers applying to each, as in a stack
        // (Views/Group.kt, stackSlots; measured on iOS, grid-group-children-take-cells).
        val liveChildren = liveGroupChildren()
        val rows = element.rows.orEmpty().map { row ->
            stackSlots(row, liveChildren).filter { ActionUIRegistry.lookup(it.type) != null }
        }.filter { it.isNotEmpty() }
        val alignment = parseAlignment(config.alignment ?: "") ?: Alignment.Center

        Layout(
            // One content slot per cell, so a cell that makes no layout node (a Link with no URL
            // falls back to rendering nothing) cannot put the other cells out of step with the rows.
            contents = rows.flatten().map { cell ->
                @Composable {
                    val builder = ActionUIRegistry.lookup(cell.type)
                    if (builder != null) {
                        ProvideTextStyleEnvironment(cell.properties, logger) {
                            // No scoped buildChildModifier here: a custom Layout has no
                            // Row/Column/Box scope, and cell positioning is the grid
                            // alignment's job (the LazyVGrid precedent).
                            builder.BuildViewWithModifiers(cell, Modifier)
                        }
                    }
                }
            },
            modifier = modifier,
        ) { cellMeasurables, constraints ->
            // Each cell's flexibility on each axis comes from the tree before anything is measured (a
            // Compose child is measured once): a fixed cell is measured first, at its natural size; the
            // columns and rows are then sized as SwiftUI sizes them (sizeGridLines); a flexible cell is
            // measured last, at its column's width or its row's height (measured on iOS, grid-flexible-*).
            // A cell capped by its frame (a finite maximum) counts as fixed: its line is as long as its cap.
            val hGap = config.horizontalSpacing.dp.roundToPx()
            val vGap = config.verticalSpacing.dp.roundToPx()
            val ideal = SHAPE_IDEAL_SIZE.roundToPx()
            // Every flag is computed outside and passed in: computed in this local class's property initializers
            // they came out false on the device, though the same calls returned true outside the class.
            class Cell(
                val element: ActionUIElement, val nodes: List<Measurable>, val wide: Boolean, val tall: Boolean,
                val spacer: Boolean, val wraps: Boolean,
            ) {
                var placeables: List<Placeable>? = null
            }
            // Regroup the cell slots into the row structure. A cell that made no layout node
            // takes no cell and a row left without cells takes no row, as an EmptyView does.
            var next = 0
            val cellRows = rows.map { row ->
                row.mapNotNull { element ->
                    val nodes = cellMeasurables[next++]
                    if (nodes.isEmpty()) null else Cell(
                        element, nodes,
                        wide = expandsAlong(element, horizontal = true, stackHorizontal = null) &&
                            frameCap(element, horizontal = true) == null,
                        tall = expandsAlong(element, horizontal = false, stackHorizontal = null) &&
                            frameCap(element, horizontal = false) == null,
                        spacer = slotLeaf(element).type == "Spacer", // a Group's copy of one too (grid-group-spacer-*)
                        wraps = wrapsInGrid(element),
                    )
                }
            }.filter { it.isNotEmpty() }
            val loose = constraints.copy(minWidth = 0, minHeight = 0)
            val allCells = cellRows.flatten()
            val rowsFirst = allCells.none { it.wide && !it.tall } && allCells.any { it.tall && !it.wide }
            // A Text that can wrap shares its row with the flexible cells: its column takes the Text's natural
            // width when that fits, else its share, where the Text wraps (measured on iOS: a long Text beside a
            // flexible Color in a 300-wide Grid wraps to 146, the Color 146; grid-long-text-beside-flexible). It
            // is measured once its column is known. When the rows are sized first, it is measured loosely.
            fun sharesWidth(cell: Cell) = cell.wraps && !rowsFirst
            allCells.filter { !it.wide && !it.tall && !sharesWidth(it) }.forEach { cell ->
                cell.placeables = cell.nodes.map { it.measure(loose) }
            }
            val wrapHeight = if (constraints.hasBoundedHeight) constraints.maxHeight else Constraints.Infinity
            // At most the longest length a layout here takes (a word of 100,000 letters, a font of 1e300): the
            // column's width must fit Constraints, and the Grid's the largest size a layout can report.
            val longestWidth = MAX_LENGTH_DP.dp.roundToPx()
            val naturalWidths = allCells.filter(::sharesWidth).associateWith { cell ->
                cell.nodes.maxOf { it.maxIntrinsicWidth(wrapHeight) }.coerceAtMost(longestWidth)
            }
            val minimumWidths = allCells.filter(::sharesWidth).associateWith { cell ->
                cell.nodes.maxOf { it.minIntrinsicWidth(wrapHeight) }.coerceAtMost(longestWidth)
            }
            fun frameLength(cell: Cell, key: String): Int? =
                ((cell.element.properties?.get("frame") as? JsonObject)?.get(key) as? JsonPrimitive)
                    ?.contentOrNull?.toDoubleOrNull()?.let(::clampFrameLength)?.dp?.roundToPx()
            // A cell's length along an axis it does not fill: measured, or its frame's for a cell that
            // fills the other axis (measured only once its line is known).
            fun fixedWidth(cell: Cell): Int? = when {
                cell.wide -> null
                sharesWidth(cell) -> minimumWidths[cell]
                cell.placeables != null -> cell.placeables!!.maxOf { it.width }
                else -> frameLength(cell, "width") ?: frameCap(cell.element, horizontal = true)?.dp?.roundToPx()
            }
            fun fixedHeight(cell: Cell): Int? = when {
                cell.tall -> null
                cell.placeables != null -> cell.placeables!!.maxOf { it.height }
                else -> frameLength(cell, "height") ?: frameCap(cell.element, horizontal = false)?.dp?.roundToPx()
            }
            val columnCount = cellRows.maxOfOrNull { it.size } ?: 0
            val columns = List(columnCount) { c -> cellRows.mapNotNull { it.getOrNull(c) } }
            // A Spacer line (its only filling cells Spacers) yields to the other flexible lines, as a
            // Spacer in a stack does; given no spacing, a gap next to a Spacer in every line across is 0,
            // as in a stack (measured on iOS, grid-spacer-*: a gap stays where another line has two other
            // cells beside it).
            fun spacerLine(cells: List<Cell>, fills: (Cell) -> Boolean) =
                cells.any(fills) && cells.filter(fills).all { it.spacer }
            val defaultHGap = element.properties?.get("horizontalSpacing") == null
            val defaultVGap = element.properties?.get("verticalSpacing") == null
            val columnGaps = List((columnCount - 1).coerceAtLeast(0)) { c ->
                val besideSpacer = cellRows.all { row ->
                    row.getOrNull(c)?.spacer != false || row.getOrNull(c + 1)?.spacer != false
                }
                if (defaultHGap && besideSpacer) 0 else hGap
            }
            val rowGaps = List((cellRows.size - 1).coerceAtLeast(0)) { r ->
                val besideSpacer = (0 until columnCount).all { c ->
                    cellRows[r].getOrNull(c)?.spacer != false || cellRows[r + 1].getOrNull(c)?.spacer != false
                }
                if (defaultVGap && besideSpacer) 0 else vGap
            }
            fun sizeColumns() = sizeGridLines(
                lengths = columns.map { cells -> cells.mapNotNull(::fixedWidth) },
                flexible = columns.map { cells -> cells.any { it.wide || sharesWidth(it) } },
                // A Spacer beside a Text in its column changes nothing: the column is capped at the Text's natural
                // width (measured on iOS: Spacer and "Short" in a column beside a Color, 42 and 250; with a long
                // Text, 146 and 146).
                caps = columns.map { cells ->
                    if (cells.any { it.wide && !it.spacer }) null
                    else cells.filter(::sharesWidth).maxOfOrNull { naturalWidths.getValue(it) }
                },
                spacerOnly = columns.map { cells -> spacerLine(cells) { it.wide || sharesWidth(it) } },
                gaps = columnGaps.sum(),
                available = constraints.maxWidth.takeIf { it != Constraints.Infinity },
                ideal = ideal,
            )
            fun sizeRows() = sizeGridLines(
                lengths = cellRows.map { row -> row.mapNotNull(::fixedHeight) },
                flexible = cellRows.map { row -> row.any { it.tall } },
                spacerOnly = cellRows.map { row -> spacerLine(row) { it.tall } },
                gaps = rowGaps.sum(),
                available = constraints.maxHeight.takeIf { it != Constraints.Infinity },
                ideal = ideal,
            )
            // A cell that fills one axis only (a text field, a slider, a stack holding one) is measured as
            // soon as the lines along that axis are known, at its natural length across them, which then
            // counts toward its line on the other axis (a text field's row is as tall as the field). The
            // lines it fills are sized first: the columns, unless only such cells that fill rows are there.
            fun measureOneAxisCells(wide: Boolean, lines: List<Int>) = cellRows.forEachIndexed { r, row ->
                row.forEachIndexed { c, cell ->
                    if (cell.placeables == null && cell.wide == wide && cell.tall == !wide) {
                        val limits = if (wide) {
                            Constraints(minWidth = lines[c], maxWidth = lines[c], maxHeight = constraints.maxHeight)
                        } else {
                            Constraints(maxWidth = constraints.maxWidth, minHeight = lines[r], maxHeight = lines[r])
                        }
                        cell.placeables = cell.nodes.map { it.measure(limits) }
                    }
                }
            }
            val columnWidths: List<Int>
            val rowHeights: List<Int>
            if (rowsFirst) {
                rowHeights = sizeRows()
                measureOneAxisCells(wide = false, lines = rowHeights)
                columnWidths = sizeColumns()
            } else {
                columnWidths = sizeColumns()
                measureOneAxisCells(wide = true, lines = columnWidths)
                cellRows.forEach { row ->
                    row.forEachIndexed { c, cell ->
                        // One that fills its row (frame maxHeight infinity) is measured with the other flexible
                        // cells, at its row's height: measured here, it filled the whole Grid's height.
                        if (sharesWidth(cell) && !cell.tall) {
                            val limits = Constraints.fitPrioritizingWidth(0, columnWidths[c], 0, loose.maxHeight)
                            cell.placeables = cell.nodes.map { it.measure(limits) }
                        }
                    }
                }
                rowHeights = sizeRows()
            }
            cellRows.forEachIndexed { r, row ->
                row.forEachIndexed { c, cell ->
                    if (cell.placeables == null) {
                        val w = columnWidths[c]
                        val h = rowHeights[r]
                        cell.placeables = cell.nodes.map {
                            it.measure(
                                Constraints(
                                    minWidth = if (cell.wide) w else 0, maxWidth = w,
                                    minHeight = if (cell.tall) h else 0, maxHeight = h,
                                ),
                            )
                        }
                    }
                }
            }
            val placeableRows = cellRows.map { row -> row.map { it.placeables!! } }
            val width = columnWidths.sum() + columnGaps.sum()
            val height = rowHeights.sum() + rowGaps.sum()

            layout(
                width.coerceIn(constraints.minWidth, maxOf(constraints.minWidth, constraints.maxWidth)),
                height.coerceIn(constraints.minHeight, maxOf(constraints.minHeight, constraints.maxHeight)),
            ) {
                var y = 0
                placeableRows.forEachIndexed { r, row ->
                    var x = 0
                    row.forEachIndexed { c, nodes ->
                        val cellBox = IntSize(columnWidths[c], rowHeights[r])
                        nodes.forEach { placeable ->
                            // In left-to-right terms: placeRelative below mirrors it in a right-to-left layout.
                            val offset = alignment.align(
                                IntSize(placeable.width, placeable.height), cellBox, LayoutDirection.Ltr,
                            )
                            placeable.placeRelative(x + offset.x, y + offset.y)
                        }
                        x += cellBox.width + (columnGaps.getOrNull(c) ?: 0)
                    }
                    y += rowHeights[r] + (rowGaps.getOrNull(r) ?: 0)
                }
            }
        }
    }
}

/**
 * The spacing between a Grid's rows and columns given none: SwiftUI's default (Apple passes nil, and
 * SwiftUI then puts 8 between them; measured on iOS, fixtures grid-*).
 */
internal const val GRID_DEFAULT_SPACING = 8.0

/** Resolved, validated grid properties. */
internal data class GridConfig(
    val alignment: String? = null,
    val horizontalSpacing: Double = GRID_DEFAULT_SPACING,
    val verticalSpacing: Double = GRID_DEFAULT_SPACING,
)

/**
 * Resolves and validates `alignment` / `horizontalSpacing` / `verticalSpacing`,
 * mirroring the Apple `Grid.validateProperties` warnings (an unknown alignment
 * or a non-numeric spacing warns and is ignored). Pure (logging aside) so it
 * is unit-testable.
 */
internal fun resolveGridConfig(props: JsonObject?, logger: ActionUILogger?): GridConfig {
    if (props == null) return GridConfig()

    var alignment: String? = null
    if (props["alignment"] != null) {
        val name = (props["alignment"] as? JsonPrimitive)?.takeIf { it.isString }?.contentOrNull
        if (name != null && parseAlignment(name) != null) {
            alignment = name
        } else {
            logger?.log(
                "Grid alignment '${name ?: props["alignment"]}' invalid; defaulting to nil",
                LoggerLevel.warning,
            )
        }
    }

    fun spacing(key: String): Double {
        if (props[key] == null) return GRID_DEFAULT_SPACING
        val number = props.numberProperty(key)
        if (number == null) {
            logger?.log("Grid $key must be a number; ignoring", LoggerLevel.warning)
            return GRID_DEFAULT_SPACING
        }
        return number
    }

    return GridConfig(alignment, spacing("horizontalSpacing"), spacing("verticalSpacing"))
}

/**
 * One axis of a Grid's lines - its columns, or its rows - as SwiftUI sizes them (measured on iOS,
 * grid-flexible-lines, grid-flexible-cell, grid-spacer-*): a line holding a cell that fills along the axis
 * ([flexible]) is flexible, any other line as long as its longest cell ([lengths]: the lengths of its cells
 * that do not fill). The flexible lines share what is left of [available] after the other lines and the
 * [gaps], equally, each at least as long as its longest fixed cell; a line whose filling cells are all
 * Spacers ([spacerOnly]) yields to the other flexible lines (its longest fixed cell), and shares only when
 * no other line is flexible. With no limit ([available] null) a flexible line is its longest fixed cell, at
 * least [ideal] (SwiftUI's ideal size for a filling view; a Spacer line 0). A flexible line with a cap
 * ([caps], a Text's natural width) takes no more than it, and what it leaves goes to the other sharing lines;
 * with no limit it is its cap. Pure, so unit-testable.
 */
internal fun sizeGridLines(
    lengths: List<List<Int>>,
    flexible: List<Boolean>,
    spacerOnly: List<Boolean> = List(flexible.size) { false },
    caps: List<Int?> = List(flexible.size) { null },
    gaps: Int,
    available: Int?,
    ideal: Int,
): List<Int> {
    val longest = lengths.map { it.maxOrNull() ?: 0 }
    val otherFlexible = flexible.indices.any { flexible[it] && !spacerOnly[it] }
    // The lines that share: the flexible ones, Spacer lines only when nothing else is flexible.
    val sharing = flexible.indices.map { flexible[it] && (!spacerOnly[it] || !otherFlexible) }
    val sharingCount = sharing.count { it }
    if (sharingCount == 0) return longest
    if (available == null) {
        return longest.mapIndexed { i, length ->
            when {
                !sharing[i] || spacerOnly[i] -> length
                caps[i] != null -> maxOf(length, caps[i]!!)
                else -> maxOf(length, ideal)
            }
        }
    }
    val fixedTotal = longest.filterIndexed { i, _ -> !sharing[i] }.sum()
    // A capped line shorter than its share takes its cap, and the others share what it leaves. One whose
    // longest fixed cell is longer than the share is that long first, as a fixed line is (measured on iOS and
    // macOS: a Text over a 200-wide Color beside two flexible Colors in 400 takes 200, the Colors 92 each).
    val settled = arrayOfNulls<Int>(flexible.size)
    var remaining = (available - fixedTotal - gaps).coerceAtLeast(0)
    var share: Int
    while (true) {
        val open = flexible.indices.filter { sharing[it] && settled[it] == null }
        if (open.isEmpty()) return longest.mapIndexed { i, length -> settled[i] ?: length }
        share = remaining / open.size
        val held = open.filter { caps[it] != null && longest[it] > share }
        val capped = held.ifEmpty { open.filter { caps[it] != null && maxOf(caps[it]!!, longest[it]) < share } }
        if (capped.isEmpty()) break
        capped.forEach {
            settled[it] = if (longest[it] > share) longest[it] else maxOf(caps[it]!!, longest[it])
            remaining = (remaining - settled[it]!!).coerceAtLeast(0)
        }
    }
    return longest.mapIndexed { i, length ->
        settled[i] ?: if (sharing[i]) maxOf(share, length) else length
    }
}

/**
 * Whether a Grid cell is a Text that can wrap to share its row ([sizeGridLines] caps): a Text with no width
 * of its own (no frame width or maximum).
 */
internal fun wrapsInGrid(element: ActionUIElement): Boolean {
    if (element.type != "Text") return false
    val frame = element.properties?.get("frame") as? JsonObject
    return frame?.get("width") == null && frame?.get("maxWidth") == null
}
