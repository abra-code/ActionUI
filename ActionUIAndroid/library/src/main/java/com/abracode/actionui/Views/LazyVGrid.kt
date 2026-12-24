package com.abracode.actionui.Views

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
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
import com.abracode.actionui.Common.paddingAlong
import com.abracode.actionui.Common.parseColumnAlignment
import com.abracode.actionui.Common.scrollingPadding
import com.abracode.actionui.Helpers.BuildViewWithModifiers
import com.abracode.actionui.Helpers.LazyGridCell
import com.abracode.actionui.Helpers.LazyGridLine
import com.abracode.actionui.Helpers.gridCellFill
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
 * Vertical grid that composes its children lazily - the Compose
 * [LazyVerticalGrid]. Mirror of the Apple `LazyVGrid` element
 * (`ActionUI/Views/LazyVGrid.swift`).
 *
 * **Column model.** The `columns` property is an array of track dictionaries,
 * each either `{ "minimum": 100.0 }` (a fixed-width column - Apple maps it to
 * `GridItem(.fixed(minimum))`) or `{ "flexible": true }` (an equal share of the
 * leftover width - `GridItem(.flexible())`). Compose's stock
 * [androidx.compose.foundation.lazy.grid.GridCells] only model *uniform*
 * tracks, so a mixed list resolves through the custom [ActionUIGridCells]
 * (see `Helpers/GridTrackHelper.kt`). No/invalid `columns` defaults to a single
 * flexible column, matching the Apple element.
 *
 * As with [LazyVStack], a `LazyVerticalGrid` *is* both the lazy builder and the
 * scroll viewport, so it needs a **bounded height**: a JSON `frame.height`
 * (already on [modifier]) wins, otherwise the incoming height is used when the
 * parent bounds it - so a full-screen grid FILLS, as it does on Apple and web -
 * and only an UNBOUNDED parent falls back to [DEFAULT_MAIN_EXTENT], which is what
 * keeps Compose's infinite-constraint error off the table.
 *
 * **Supported properties.**
 *   * `columns`   - track list as above (default one flexible column).
 *   * `spacing`   - gap between *rows* (the main axis, matching SwiftUI; default 0).
 *   * `alignment` - horizontal alignment, `leading` / `center` / `trailing`
 *     (default `center`), visible only when fixed columns underfill the width.
 *   * plus the universal modifiers resolved by `applyCommonProperties` (via
 *     [modifier]), notably `frame.height`.
 *
 * Columns are 8 apart, as SwiftUI puts its default spacing between them when
 * `GridItem.spacing` is nil, which the JSON schema does not expose (measured on iOS).
 *
 * Children are placed via the lazy `items` DSL, whose item scope exposes neither
 * `weight` nor per-child `align`; each child receives its `applyCommonProperties`
 * modifier, inside the cell's wrap (`cell` in BuildView: a child that does not fill
 * the column keeps its own width at the grid's alignment).
 *
 * The grid also supports the data-driven `template` mode: when
 * [ActionUIElement.template] is present, one substituted template instance per
 * row in `states[`[ActionUIModel.ROWS_STATE_KEY]`]` (set via the rows API)
 * fills the next grid cell, substituted lazily as cells scroll into view. See
 * `Helpers/TemplateHelper.kt`.
 */
object LazyVGrid : ActionUIViewConstruction {

    override val insertableContainers = mapOf("children" to ContainerShape.FLAT)

    override fun initialStates(element: ActionUIElement): Map<String, Any> =
        mapOf(ActionUIModel.ROWS_STATE_KEY to emptyList<List<String>>())

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        val props = element.properties
        val logger = LocalActionUILogger.current

        val spacing = props?.get("spacing")?.primitiveOrNull?.doubleOrNull
        // SwiftUI LazyVGrid default alignment is .center - match it.
        val horizontalAlignment = props?.get("alignment")?.primitiveOrNull?.contentOrNull
            ?.let { parseColumnAlignment(it, logger) }
            ?: Alignment.CenterHorizontally
        val tracks = resolveGridTracks(props?.get("columns"), "LazyVGrid", "columns", logger)
        // A cell keeps its child's own width, placed at the grid's alignment within the column, and its own
        // height, centered in the row (measured on iOS, lazyvgrid-*). A child that takes the room it is
        // offered (a Color, a text field, a slider, a stack holding one: expandsAlong) fills the column, or
        // the row's height, as on iOS; offered no width, a Compose text field took its default 280.
        val alignAcross = { size: Int, space: Int -> horizontalAlignment.align(size, space, LayoutDirection.Ltr) }

        // A LazyVerticalGrid is its own scroll viewport and needs a bounded
        // height. An inherited frame.height (already on `modifier`) wins;
        // otherwise the default extent applies ONLY where it was meant to - to an
        // UNBOUNDED parent, which would otherwise trip Compose's infinite-constraint
        // error. Under a bounded parent the incoming constraint passes through and the
        // grid fills the space it is given, matching the Apple and web elements (both
        // grow to their parent and let an enclosing ScrollView handle the overflow).
        // This used to be an unconditional `.height(DEFAULT_MAIN_EXTENT)`, which
        // letterboxed every full-screen grid at 320dp with dead space beneath it.
        // The padding along the axis it scrolls is part of what scrolls (scrollingPadding).
        val contentPadding = scrollingPadding(props, ScrollAxis.Vertical)
        val paddingExtent = props?.let { paddingAlong(it, horizontal = false) } ?: 0f
        val hasExplicitHeight = (props?.get("frame") as? JsonObject)?.get("height") != null
        val sized = if (hasExplicitHeight) modifier
            else modifier.boundHeightIfUnbounded(DEFAULT_MAIN_EXTENT + paddingExtent.dp)
        // It ALSO needs a bounded WIDTH. Under a horizontally-scrollable (or
        // both-axis) ScrollView the proposed width is infinite, which Compose
        // crashes on ("...width should be bound by parent"). Bound it to the grid's
        // natural track width in that case; a no-op under a normal/finite-width
        // parent (and an explicit frame.width already bounds it).
        val gridModifier = sized.boundWidthIfUnbounded(
            gridNaturalCrossExtent(tracks, FLEXIBLE_FALLBACK_WIDTH),
        )

        // Template (data-driven) mode wins over children, as on Apple. The rows
        // are read here (composable scope) so the lazy DSL below stays plain.
        val template = element.template
        val rows = if (template != null) templateRows(element.id) else emptyList()
        val columnCount = tracks.size.coerceAtLeast(1)
        // As in SwiftUI (measured on iOS): an EmptyView takes no cell (the next child takes its place), and
        // each child of a Group takes a cell of its own, the Group's modifiers applying to each
        // (lazyvgrid-group-*), as in a stack (Views/Group.kt, stackSlots).
        val cells = stackSlots(element.children.orEmpty(), liveGroupChildren(), liveTemplateRows())

        // Hoisted so an enclosing ScrollViewReader can drive scroll-to-cell: it scrolls to the cell's row
        // (no-op enrollment outside a reader; see ScrollReaderHelper.kt).
        val listState = rememberLazyListState()
        RegisterLazyScrollHandle(element, listState, vertical = true, cells = cells, cellsPerLine = columnCount)

        // A hidden scroll container must not consume touch (Apple/web make `hidden`
        // non-interactive) - see ListView. When hidden, render a bare
        // Box that reserves the bounded viewport but carries no scrollable/pointer node, so
        // hit-testing falls through to a visible sibling behind it in an overlapping ZStack.
        if (!LocalActionUIInputEnabled.current) {
            Box(gridModifier.padding(contentPadding))
            return
        }

        // A lazy list of rows, each a LazyGridLine: Compose's LazyVerticalGrid places every cell at the top
        // of its row and cannot stretch one to the row (see LazyGridLine).
        val verticalArrangement = spacing?.let { Arrangement.spacedBy(it.dp) } ?: Arrangement.Top
        // A grid to accessibility services, as the lazy grid was (counts unknown): the LazyColumn alone
        // reports a list of its lines, so TalkBack announced "list, 67 items" for 200 cells.
        val semantics = Modifier.semantics { collectionInfo = CollectionInfo(rowCount = -1, columnCount = -1) }
        CompositionLocalProvider(LocalStackAxis provides StackAxis.Vertical) {
            LazyColumn(
                state = listState,
                modifier = gridModifier.then(semantics),
                contentPadding = contentPadding,
                verticalArrangement = verticalArrangement,
            ) {
                if (template != null) {
                    // A template whose root is a Group: each of its children takes a cell of its own for each row
                    // (measured on macOS, TemplateStackRowsTests); one cell per row drew them on top of each other.
                    val rowSlots = templateRowSlots(template, inStack = true)
                    val fills = rowSlots.map { gridCellFill(it, vertical = true) }
                    val lines = shownTemplateSlots(rows, rowSlots).chunked(columnCount)
                    items(lines) { line ->
                        LazyGridLine(tracks, vertical = true, fills = line.map { fills[it % rowSlots.size] }, alignAcross = alignAcross) {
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
                    val lines = cells.chunked(columnCount)
                    items(lines) { line ->
                        LazyGridLine(tracks, vertical = true, fills = line.map { gridCellFill(it, vertical = true) }, alignAcross = alignAcross) {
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

    /** Fallback scroll-viewport height when the parent bounds nothing and JSON
     *  supplies no `frame.height`. */
    private val DEFAULT_MAIN_EXTENT = 320.dp

    /** Per-flexible-column width used only to give the grid a finite cross extent
     *  when its parent proposes an unbounded width (see [gridNaturalCrossExtent]). */
    private val FLEXIBLE_FALLBACK_WIDTH = 100.dp
}
