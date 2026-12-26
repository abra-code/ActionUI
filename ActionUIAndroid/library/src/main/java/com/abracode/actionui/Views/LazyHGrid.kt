package com.abracode.actionui.Views

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.CollectionInfo
import androidx.compose.ui.semantics.collectionInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.ContainerShape
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalStackAxis
import com.abracode.actionui.Common.StackAxis
import com.abracode.actionui.Common.parseRowAlignment
import com.abracode.actionui.Common.scrollingPadding
import com.abracode.actionui.Helpers.LazyGridCell
import com.abracode.actionui.Helpers.LazyGridLine
import com.abracode.actionui.Helpers.gridCellFill
import com.abracode.actionui.Helpers.BuildViewWithModifiers
import com.abracode.actionui.Helpers.LocalActionUIInputEnabled
import com.abracode.actionui.Helpers.ProvideTextStyleEnvironment
import com.abracode.actionui.Helpers.RegisterLazyScrollHandle
import com.abracode.actionui.Helpers.TemplateHelper
import com.abracode.actionui.Helpers.boundHeightIfUnbounded
import com.abracode.actionui.Helpers.boundWidthIfUnbounded
import com.abracode.actionui.Helpers.gridNaturalCrossExtent
import com.abracode.actionui.Helpers.resolveGridTracks
import com.abracode.actionui.Helpers.shownTemplateSlots
import com.abracode.actionui.Helpers.templateRows
import com.abracode.actionui.Helpers.primitiveOrNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull

/**
 * Horizontal grid that composes its children lazily - the Compose
 * [LazyHorizontalGrid]. Mirror of the Apple `LazyHGrid` element
 * (`ActionUI/Views/LazyHGrid.swift`). The horizontal counterpart of
 * [LazyVGrid]; see that file for the track model and the SwiftUI-vs-Compose
 * rationale - here the `rows` property defines fixed/flexible *row heights*
 * and children flow into columns.
 *
 * As with [LazyHStack], a `LazyHorizontalGrid` *is* both the lazy builder and
 * the scroll viewport, so it needs a **bounded width**: a JSON `frame.width`
 * (already on [modifier]) wins, otherwise [DEFAULT_MAIN_EXTENT] is applied so
 * an unbounded parent cannot trip Compose's infinite-constraint error.
 *
 * **Supported properties.**
 *   * `rows`      - track list, `{ "minimum": n }` fixed / `{ "flexible": true }`
 *     equal share (default one flexible row).
 *   * `spacing`   - gap between *columns* (the main axis, matching SwiftUI; default 0). Rows are 8
 *     apart, SwiftUI's default when `GridItem.spacing` is nil (not in the JSON schema).
 *   * `alignment` - vertical alignment, `top` / `center` / `bottom`
 *     (default `center`), visible only when fixed rows underfill the height.
 *   * plus the universal modifiers resolved by `applyCommonProperties` (via
 *     [modifier]), notably `frame.width`.
 *
 * The grid also supports the data-driven `template` mode: when
 * [ActionUIElement.template] is present, one substituted template instance per
 * row in `states[`[ActionUIModel.ROWS_STATE_KEY]`]` (set via the rows API)
 * fills the next grid cell, substituted lazily as cells scroll into view. See
 * [LazyVGrid] and `Helpers/TemplateHelper.kt`.
 */
object LazyHGrid : ActionUIViewConstruction {

    override val insertableContainers = mapOf("children" to ContainerShape.FLAT)

    override fun initialStates(element: ActionUIElement): Map<String, Any> =
        mapOf(ActionUIModel.ROWS_STATE_KEY to emptyList<List<String>>())

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        val props = element.properties
        val logger = LocalActionUILogger.current

        val spacing = props?.get("spacing")?.primitiveOrNull?.doubleOrNull
        // SwiftUI LazyHGrid default alignment is .center - match it.
        val verticalAlignment = props?.get("alignment")?.primitiveOrNull?.contentOrNull
            ?.let { parseRowAlignment(it, logger) }
            ?: Alignment.CenterVertically
        val tracks = resolveGridTracks(props?.get("rows"), "LazyHGrid", "rows", logger)
        // A cell keeps its child's own height, placed at the grid's alignment within the row, and its own
        // width, centered in the column (measured on iOS, lazyhgrid-*). A child that takes the room it is
        // offered (a Color, a text editor: expandsAlong) fills the row, or the column's width, as on iOS.
        val alignAcross = { size: Int, space: Int -> verticalAlignment.align(size, space) }

        // A LazyHorizontalGrid is its own scroll viewport and needs a bounded
        // width. An inherited frame.width (already on `modifier`) wins;
        // otherwise apply a default so an unbounded parent cannot crash it.
        // The default extent applies ONLY to an unbounded parent (see LazyVGrid): a
        // bounded one passes its constraint through, so the grid fills the width it
        // is given rather than being letterboxed at 320dp.
        // The padding along the axis it scrolls is part of what scrolls (scrollingPadding).
        val contentPadding = scrollingPadding(props, ScrollAxis.Horizontal)
        val paddingExtent = contentPadding.calculateStartPadding(LayoutDirection.Ltr) + contentPadding.calculateEndPadding(LayoutDirection.Ltr)
        val hasExplicitWidth = (props?.get("frame") as? JsonObject)?.get("width") != null
        val sized = if (hasExplicitWidth) modifier
            else modifier.boundWidthIfUnbounded(DEFAULT_MAIN_EXTENT + paddingExtent)
        // It ALSO needs a bounded HEIGHT (cross axis). Under a vertically-scrollable
        // (or both-axis) ScrollView the proposed height is infinite, which Compose
        // crashes on; bound it to the grid's natural row-track height. A no-op under
        // a normal/finite-height parent (and an explicit frame.height bounds it).
        val gridModifier = sized.boundHeightIfUnbounded(
            gridNaturalCrossExtent(tracks, FLEXIBLE_FALLBACK_HEIGHT),
        )

        // Template (data-driven) mode wins over children, as on Apple. The rows
        // are read here (composable scope) so the lazy DSL below stays plain.
        val template = element.template
        val rows = if (template != null) templateRows(element.id) else emptyList()
        val rowCount = tracks.size.coerceAtLeast(1)
        // As in SwiftUI (measured on iOS): an EmptyView takes no cell (the next child takes its place), and
        // each child of a Group takes a cell of its own, the Group's modifiers applying to each
        // (lazyvgrid-group-*), as in a stack (Views/Group.kt, stackSlots).
        val cells = stackSlots(element.children.orEmpty(), liveGroupChildren(), liveTemplateRows())

        // Hoisted so an enclosing ScrollViewReader can drive scroll-to-cell: it scrolls to the cell's
        // column (no-op enrollment outside a reader; see ScrollReaderHelper.kt).
        val listState = rememberLazyListState()
        RegisterLazyScrollHandle(element, listState, vertical = false, cells = cells, cellsPerLine = rowCount)

        // A hidden scroll container must not consume touch (Apple/web make `hidden`
        // non-interactive) - see ListView. When hidden, render a bare
        // Box that reserves the bounded viewport but carries no scrollable/pointer node, so
        // hit-testing falls through to a visible sibling behind it in an overlapping ZStack.
        if (!LocalActionUIInputEnabled.current) {
            Box(gridModifier.padding(contentPadding))
            return
        }

        // A lazy list of columns, each a LazyGridLine: Compose's LazyHorizontalGrid places every cell at the
        // leading edge of its column and cannot stretch one to the column (see LazyGridLine).
        val horizontalArrangement = spacing?.let { Arrangement.spacedBy(it.dp) } ?: Arrangement.Start
        // A grid to accessibility services, as the lazy grid was (counts unknown), not a list of its
        // columns (see LazyVGrid).
        val semantics = Modifier.semantics { collectionInfo = CollectionInfo(rowCount = -1, columnCount = -1) }
        CompositionLocalProvider(LocalStackAxis provides StackAxis.Horizontal) {
            LazyRow(
                state = listState,
                modifier = gridModifier.then(semantics),
                contentPadding = contentPadding,
                horizontalArrangement = horizontalArrangement,
            ) {
                if (template != null) {
                    // A template whose root is a Group: each of its children takes a cell of its own for each row
                    // (as in LazyVGrid).
                    val rowSlots = templateRowSlots(template, inStack = true)
                    val fills = rowSlots.map { gridCellFill(it, vertical = false) }
                    val lines = shownTemplateSlots(rows, rowSlots).chunked(rowCount)
                    items(lines) { line ->
                        LazyGridLine(tracks, vertical = false, fills = line.map { fills[it % rowSlots.size] }, alignAcross = alignAcross) {
                            line.forEach { flatIndex ->
                                val rowIndex = flatIndex / rowSlots.size
                                LazyGridCell {
                                    TemplateHelper.BuildTemplateRow(
                                        template = rowSlots[flatIndex % rowSlots.size], row = rows[rowIndex],
                                        parentID = element.id, rowIndex = rowIndex,
                                    )
                                }
                            }
                        }
                    }
                } else {
                    val lines = cells.chunked(rowCount)
                    items(lines) { line ->
                        LazyGridLine(tracks, vertical = false, fills = line.map { gridCellFill(it, vertical = false) }, alignAcross = alignAcross) {
                            line.forEach { child ->
                                LazyGridCell {
                                    ActionUIRegistry.lookup(child.type)?.let { builder ->
                                        ProvideTextStyleEnvironment(child.properties, logger) {
                                            builder.BuildViewWithModifiers(child, Modifier)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /** Default scroll-viewport width when JSON supplies no `frame.width`. */
    private val DEFAULT_MAIN_EXTENT = 320.dp

    /** Per-flexible-row height used only to give the grid a finite cross extent
     *  when its parent proposes an unbounded height (see [gridNaturalCrossExtent]). */
    private val FLEXIBLE_FALLBACK_HEIGHT = 100.dp
}
