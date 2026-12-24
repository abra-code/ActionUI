package com.abracode.actionui.Views

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Helpers.boundHeightIfUnbounded
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.ContainerShape
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalStackAxis
import com.abracode.actionui.Common.StackAxis
import com.abracode.actionui.Common.paddingAlong
import com.abracode.actionui.Common.parseColumnAlignment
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
 * Vertical stack that composes its children lazily - only those scrolled into
 * view are built - the Compose [LazyColumn]. Mirror of the Apple `LazyVStack`
 * element (`ActionUI/Views/LazyVStack.swift`).
 *
 * **SwiftUI vs. Compose (the load-bearing difference).** SwiftUI's `LazyVStack`
 * only defers child *creation*; it does not scroll, so authors wrap it in a
 * `ScrollView`. Compose has no such split: a `LazyColumn` *is* both the lazy
 * builder and the scroll viewport in one. That makes it the correct primitive for
 * the goal here ("many children, do not eagerly build the off-screen ones"), but
 * it also means the list needs a **bounded main-axis (height)** - a scroll
 * viewport cannot be infinitely tall. ActionUI has no `ScrollView` element yet, so
 * this single composable plays the `ScrollView { LazyVStack }` role.
 *
 * **Height resolution.** When JSON supplies `frame.height` (already on
 * [modifier]) it wins - including `"infinity"` to fill a bounded parent. Otherwise
 * a [DEFAULT_MAIN_EXTENT] is applied so there is always a finite scroll viewport
 * and we never trip Compose's infinite-constraint error (the same "always
 * something to scroll within" stance [TextEditor] takes). The cross axis (width)
 * takes all the width it is given (where bounded), as SwiftUI's LazyVStack does.
 *
 * **Supported properties.**
 *   * `spacing`   - gap between children (default 0, matching the Apple element).
 *   * `alignment` - horizontal alignment, `leading` / `center` / `trailing`
 *     (default `center`), resolved by [parseColumnAlignment].
 *   * plus the universal modifiers resolved by `applyCommonProperties` (via
 *     [modifier]), notably `frame.height`.
 *
 * Children are placed via the lazy `items` DSL, whose [androidx.compose.foundation.lazy.LazyItemScope]
 * exposes neither `weight` nor per-child `align` (unlike a plain [VStack]); each
 * child therefore receives only its `applyCommonProperties` modifier. A `Spacer`
 * inside a lazy stack cannot flex and renders at its intrinsic size.
 *
 * The stack also supports the data-driven `template` mode: when
 * [ActionUIElement.template] is present, one substituted template instance per
 * row in `states[`[ActionUIModel.ROWS_STATE_KEY]`]` (set via the rows API). The
 * rows go through the lazy `items` DSL, so substitution happens only for
 * rows scrolled into view - a refinement over the Apple element, which builds
 * every template instance eagerly. See `Helpers/TemplateHelper.kt`.
 */
object LazyVStack : ActionUIViewConstruction {

    override val insertableContainers = mapOf("children" to ContainerShape.FLAT)

    override fun initialStates(element: ActionUIElement): Map<String, Any> =
        mapOf(ActionUIModel.ROWS_STATE_KEY to emptyList<List<String>>())

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        val props = element.properties
        val logger = LocalActionUILogger.current

        val spacing = props?.get("spacing")?.primitiveOrNull?.doubleOrNull
        // SwiftUI LazyVStack default alignment is .center - match it.
        val horizontalAlignment = props?.get("alignment")?.primitiveOrNull?.contentOrNull
            ?.let { parseColumnAlignment(it, logger) }
            ?: Alignment.CenterHorizontally

        // A LazyColumn is its own scroll viewport and needs a bounded height. An
        // inherited frame.height (already on `modifier`) wins; otherwise apply a
        // default so an unbounded parent (e.g. a verticalScroll) cannot crash it.
        // The default extent applies ONLY to an unbounded parent (see LazyVGrid): a
        // bounded one passes its constraint through, so the stack fills the space it
        // is given rather than being letterboxed at 320dp.
        // The padding along the axis it scrolls is part of what scrolls (scrollingPadding).
        val contentPadding = scrollingPadding(props, ScrollAxis.Vertical)
        val paddingExtent = props?.let { paddingAlong(it, horizontal = false) } ?: 0f
        val hasExplicitHeight = (props?.get("frame") as? JsonObject)?.get("height") != null
        // Across its axis it takes all the room it is given, as SwiftUI's LazyVStack (measured on
        // iOS: its children sit at its alignment within that width); a LazyColumn wraps its widest child.
        val listModifier = (if (hasExplicitHeight) modifier
            else modifier.boundHeightIfUnbounded(DEFAULT_MAIN_EXTENT + paddingExtent.dp)).fillMaxWidth()

        // Template (data-driven) mode wins over children, as on Apple. The rows
        // are read here (composable scope) so the lazy DSL below stays plain.
        val template = element.template
        // As in a stack (Views/Group.kt, stackSlots): each child of a Group is a lazy item of its own, with the
        // item spacing between them, and an EmptyView is no item (measured on iOS, lazyvstack-group-item-spacing);
        // so is each of a Group's template rows (measured on macOS, TemplateStackRowsTests).
        val slots = if (template == null) stackSlots(element.children.orEmpty(), liveGroupChildren(), liveTemplateRows()) else emptyList()
        val rows = if (template != null) templateRows(element.id) else emptyList()
        // A template whose root is a Group: each of its children is an item of its own for each row, with the
        // item spacing between them (measured on macOS, TemplateStackRowsTests); one item per row drew them
        // on top of each other.
        val rowSlots = if (template != null) templateRowSlots(template, inStack = true) else emptyList()
        val shownSlots = shownTemplateSlots(rows, rowSlots)

        // Hoisted so an enclosing ScrollViewReader can drive scroll-to-row
        // (no-op enrollment outside a reader; see ScrollReaderHelper.kt), its item looked up among
        // the slots, the items as composed (not the children: a Group or an EmptyView shifts the index).
        val listState = rememberLazyListState()
        RegisterLazyScrollHandle(element, listState, vertical = true, cells = slots)

        // A hidden scroll container must not consume touch (Apple/web make `hidden`
        // non-interactive) - see ListView. When hidden, render a bare
        // Box that reserves the bounded viewport but carries no scrollable/pointer node, so
        // hit-testing falls through to a visible sibling behind it in an overlapping ZStack.
        if (!LocalActionUIInputEnabled.current) {
            Box(listModifier.padding(contentPadding))
            return
        }

        CompositionLocalProvider(LocalStackAxis provides StackAxis.Vertical) {
            LazyColumn(
                state = listState,
                modifier = listModifier,
                contentPadding = contentPadding,
                verticalArrangement = spacing
                    ?.let { Arrangement.spacedBy(it.dp) }
                    ?: Arrangement.Top,
                horizontalAlignment = horizontalAlignment,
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

    /** Default scroll-viewport height when JSON supplies no `frame.height`. */
    private val DEFAULT_MAIN_EXTENT = 320.dp
}
