package com.abracode.actionui.Views

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Helpers.boundWidthIfUnbounded
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.ContainerShape
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalStackAxis
import com.abracode.actionui.Common.StackAxis
import com.abracode.actionui.Common.parseRowAlignment
import com.abracode.actionui.Common.scrollingPadding
import com.abracode.actionui.Helpers.BuildViewWithModifiers
import com.abracode.actionui.Helpers.LocalActionUIInputEnabled
import com.abracode.actionui.Helpers.ProvideTextStyleEnvironment
import com.abracode.actionui.Helpers.RegisterLazyScrollHandle
import com.abracode.actionui.Helpers.TemplateHelper
import com.abracode.actionui.Helpers.shownTemplateSlots
import com.abracode.actionui.Helpers.templateRows
import com.abracode.actionui.Helpers.primitiveOrNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull

/**
 * Horizontal stack that composes its children lazily - only those scrolled into
 * view are built - the Compose [LazyRow]. Mirror of the Apple `LazyHStack`
 * element (`ActionUI/Views/LazyHStack.swift`). The horizontal counterpart of
 * [LazyVStack]; see that file for the full SwiftUI-vs-Compose rationale.
 *
 * As with [LazyVStack], a `LazyRow` *is* both the lazy builder and the scroll
 * viewport, so it needs a **bounded main-axis (width)**. When JSON supplies
 * `frame.width` (already on [modifier]) it wins - including `"infinity"` to fill
 * a bounded parent; otherwise [DEFAULT_MAIN_EXTENT] is applied so an
 * unbounded-width parent cannot trip Compose's infinite-constraint error.
 *
 * **Supported properties.**
 *   * `spacing`   - gap between children (default 0).
 *   * `alignment` - vertical alignment, `top` / `center` / `bottom`
 *     (default `center`), resolved by [parseRowAlignment].
 *   * plus the universal modifiers resolved by `applyCommonProperties` (via
 *     [modifier]), notably `frame.width`.
 *
 * Children are placed via the lazy `items` DSL, whose item scope exposes neither
 * `weight` nor per-child `align`; each child receives only its
 * `applyCommonProperties` modifier.
 *
 * The stack also supports the data-driven `template` mode: when
 * [ActionUIElement.template] is present, one substituted template instance per
 * row in `states[`[ActionUIModel.ROWS_STATE_KEY]`]` (set via the rows API),
 * substituted lazily as rows scroll into view. See [LazyVStack] and
 * `Helpers/TemplateHelper.kt`.
 */
object LazyHStack : ActionUIViewConstruction {

    override val insertableContainers = mapOf("children" to ContainerShape.FLAT)

    override fun initialStates(element: ActionUIElement): Map<String, Any> =
        mapOf(ActionUIModel.ROWS_STATE_KEY to emptyList<List<String>>())

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        val props = element.properties
        val logger = LocalActionUILogger.current

        val spacing = props?.get("spacing")?.primitiveOrNull?.doubleOrNull
        // SwiftUI LazyHStack default alignment is .center - match it.
        val verticalAlignment = props?.get("alignment")?.primitiveOrNull?.contentOrNull
            ?.let { parseRowAlignment(it, logger) }
            ?: Alignment.CenterVertically

        // A LazyRow is its own scroll viewport and needs a bounded width. An
        // inherited frame.width (already on `modifier`) wins; otherwise apply a
        // default so an unbounded-width parent cannot crash it.
        // The default extent applies ONLY to an unbounded parent (see LazyVGrid): a
        // bounded one passes its constraint through, so the stack fills the width it
        // is given rather than being letterboxed at 320dp.
        // The padding along the axis it scrolls is part of what scrolls (scrollingPadding).
        val contentPadding = scrollingPadding(props, ScrollAxis.Horizontal)
        val paddingExtent = contentPadding.calculateStartPadding(LayoutDirection.Ltr) + contentPadding.calculateEndPadding(LayoutDirection.Ltr)
        val hasExplicitWidth = (props?.get("frame") as? JsonObject)?.get("width") != null
        // Across its axis it takes all the room it is given, as SwiftUI's LazyHStack (measured on
        // iOS: its children sit at its alignment within that height); a LazyRow wraps its tallest child.
        val listModifier = (if (hasExplicitWidth) modifier
            else modifier.boundWidthIfUnbounded(DEFAULT_MAIN_EXTENT + paddingExtent)).fillMaxHeight()

        // Template (data-driven) mode wins over children, as on Apple. The rows
        // are read here (composable scope) so the lazy DSL below stays plain.
        val template = element.template
        // As in a stack (Views/Group.kt, stackSlots): each child of a Group is a lazy item of its own, with the
        // item spacing between them, and an EmptyView is no item (measured on iOS, lazyvstack-group-item-spacing);
        // so is each of a Group's template rows (measured on macOS, TemplateStackRowsTests).
        val slots = if (template == null) stackSlots(element.children.orEmpty(), liveGroupChildren(), liveTemplateRows()) else emptyList()
        val rows = if (template != null) templateRows(element.id) else emptyList()
        // A template whose root is a Group: each of its children is an item of its own for each row (as in
        // LazyVStack).
        val rowSlots = if (template != null) templateRowSlots(template, inStack = true) else emptyList()
        val shownSlots = shownTemplateSlots(rows, rowSlots)

        // Hoisted so an enclosing ScrollViewReader can drive scroll-to-row
        // (no-op enrollment outside a reader; see ScrollReaderHelper.kt), its item looked up among
        // the slots, the items as composed (not the children: a Group or an EmptyView shifts the index).
        val listState = rememberLazyListState()
        RegisterLazyScrollHandle(element, listState, vertical = false, cells = slots)

        // A hidden scroll container must not consume touch (Apple/web make `hidden`
        // non-interactive) - see ListView. When hidden, render a bare
        // Box that reserves the bounded viewport but carries no scrollable/pointer node, so
        // hit-testing falls through to a visible sibling behind it in an overlapping ZStack.
        if (!LocalActionUIInputEnabled.current) {
            Box(listModifier.padding(contentPadding))
            return
        }

        CompositionLocalProvider(LocalStackAxis provides StackAxis.Horizontal) {
            LazyRow(
                state = listState,
                modifier = listModifier,
                contentPadding = contentPadding,
                horizontalArrangement = spacing
                    ?.let { Arrangement.spacedBy(it.dp) }
                    ?: Arrangement.Start,
                verticalAlignment = verticalAlignment,
            ) {
                if (template != null) {
                    items(shownSlots) { flatIndex ->
                        val rowIndex = flatIndex / rowSlots.size
                        TemplateHelper.BuildTemplateRow(
                            template = rowSlots[flatIndex % rowSlots.size], row = rows[rowIndex],
                            parentID = element.id, rowIndex = rowIndex,
                        )
                    }
                } else items(slots) { child ->
                    val builder = ActionUIRegistry.lookup(child.type) ?: return@items
                    ProvideTextStyleEnvironment(child.properties, logger) {
                        builder.BuildViewWithModifiers(child, Modifier)
                    }
                }
            }
        }
    }

    /** Default scroll-viewport width when JSON supplies no `frame.width`. */
    private val DEFAULT_MAIN_EXTENT = 320.dp
}
