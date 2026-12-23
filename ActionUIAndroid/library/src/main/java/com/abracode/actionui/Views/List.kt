package com.abracode.actionui.Views

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.TextButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text as M3Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import com.abracode.actionui.Helpers.rememberActionDispatch
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.ActionUIValueType
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.ContainerShape
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalWindowModel
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.actionui.Helpers.BuildViewWithModifiers
import com.abracode.actionui.Helpers.effectiveElement
import com.abracode.actionui.Helpers.boundHeightIfUnbounded
import com.abracode.actionui.Helpers.LocalActionUIInputEnabled
import com.abracode.actionui.Helpers.LocalSelectedRowHighlight
import com.abracode.actionui.Helpers.ProvideTextStyleEnvironment
import com.abracode.actionui.Helpers.RefreshableScrollContainer
import com.abracode.actionui.Helpers.RegisterLazyScrollHandle
import com.abracode.actionui.Helpers.TemplateHelper
import com.abracode.actionui.Helpers.applyScrollContentBackground
import com.abracode.actionui.Helpers.shownTemplateSlots
import com.abracode.actionui.Helpers.stringProperty
import com.abracode.actionui.Helpers.templateRows
import kotlinx.serialization.json.JsonObject

/**
 * Scrollable list. Mirror of the Apple `List` element (`ActionUI/Views/List.swift`),
 * which wraps `SwiftUI.List`. Like [LazyVStack] it maps to a Compose [LazyColumn]
 * - both the lazy builder and the scroll viewport in one - so it needs a bounded
 * height (an inherited `frame.height` wins, else it fills the height it is offered, and
 * [DEFAULT_MAIN_EXTENT] under an unbounded one; the same "always a finite viewport"
 * stance the lazy stacks take).
 *
 * Three modes, resolved in the same precedence as Swift:
 *
 *   1. **Template (data-driven repeater)** - when a [ActionUIElement.template] is
 *      present: one substituted template instance per row in
 *      `states[`[ActionUIModel.ROWS_STATE_KEY]`]` (set via the rows API), with
 *      `$1`/`$2`/`$0` column substitution. See `Helpers/TemplateHelper.kt`.
 *   2. **Heterogeneous (children)** - when `children` are present: each child is a
 *      full ActionUI view, built through the registry. This is the only mode that
 *      renders from a static JSON (no host data needed).
 *   3. **Homogeneous (itemType)** - otherwise: each row renders its first column
 *      via [resolveItemType]. `Text` (default) and `Button` are supported;
 *      `Button` fires its `itemType.actionID` with the row's value (or index,
 *      when `actionContext` is `"rowIndex"`) as context.
 *
 * The rows are seeded empty via [initialStates] so a host can address them by id
 * before data arrives (the element needs a positive `id`, as on Apple).
 *
 * **Selection (value bridge, B6).** Like Apple, the selected row is exposed as the
 * element's [ActionUIValueType.STRING_LIST] `value` - the selected row's columns
 * (empty when nothing is selected) - so a host reads it with
 * `ActionUIModel.getElementValueAsString` (tab-joined) and writes it with
 * `setElementValueFromString`. In the data-row modes (template / homogeneous) rows are **selectable whether
 * or not the List has an `actionID`**, as on Apple, Linux, Windows and the web:
 * a tap selects the row, stores it as the value,
 * highlights it, and fires `actionID`, when there is one, with `viewPartID` 0 and no context; the
 * handler reads the selected row from the value. Single-selection
 * only. Per-row `Button` actions still fire independently (the inner control
 * consumes its own tap).
 *
 * **Pull-to-refresh.** When the element carries an `onRefreshActionID`, the LazyColumn is
 * wrapped in a Material3 pull-to-refresh box (see [RefreshableScrollContainer]); a pull fires
 * the actionID and the indicator stays until the client delivers fresh rows. Apple parity is
 * the `.refreshable` modifier on the same element.
 *
 * **Deferred vs. Apple (documented).**
 *   * **Children-mode selection.** With an `actionID`, a child row is selectable, as on Apple, Linux, Windows
 *     and the web: a tap makes the child's id, as text, the value and fires `actionID` with `viewPartID` 0 and
 *     the id as context. A Group's children and a Section's children are rows of their own, selected by their
 *     own ids; a DisclosureGroup's rows are not selectable, nor is a child without an id. A control in a row (a Button, a Toggle) consumes
 *     its own tap, as in the data rows. Without an `actionID` the rows are not selectable.
 *   * **Rows.** Each row is a Material list item, as a Form row is (Form.kt, [FormRow]): full width, at least
 *     56 dp tall, 16 dp in at the sides, its content vertically centered at the leading edge, no dividers. A
 *     DisclosureGroup or a Section among the children is what it is in a Form. iOS's rows are 44 points with
 *     separators, inset or grouped by `listStyle`.
 *   * **`listStyle`** and the `listRow*` styling (background / separator / insets)
 *     are accepted in the schema but not honored here (no portable Compose
 *     `List` styling surface); they are ignored silently.
 *
 * Named `ListView` (not `List`) so the type does not shadow `kotlin.collections.List`
 * across the `Views` package; it is registered under the canonical string `"List"`.
 */
object ListView : ActionUIViewConstruction {

    override val insertableContainers = mapOf("children" to ContainerShape.FLAT)

    /** The selected row, as the Apple-parity `[String]` selection value. */
    override val valueType = ActionUIValueType.STRING_LIST

    /** Nothing selected initially (matches Apple's empty `[String]` default). */
    override fun initialValue(element: ActionUIElement): Any? = emptyList<String>()

    override fun initialStates(element: ActionUIElement): Map<String, Any> =
        mapOf(ActionUIModel.ROWS_STATE_KEY to emptyList<List<String>>())

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        val logger = LocalActionUILogger.current
        val props = element.properties
        val template = element.template
        val children = element.children.orEmpty()
        // Each child of a Group is a row of its own, as on iOS ([rowSlots]).
        val childRows = if (template == null) rowSlots(children) else emptyList()

        // A LazyColumn is its own scroll viewport and needs a bounded height; an
        // inherited frame.height wins, else a default keeps an unbounded parent
        // from crashing it (same guard as LazyVStack). Otherwise SwiftUI's List takes all the
        // room it is offered, in both axes, whatever its rows (measured on iOS and macOS,
        // list-padded-in-capped-vstack-fills-width); a LazyColumn wraps its widest row, so an
        // empty List in a stack that hugs its children was a strip as wide as its padding.
        val hasExplicitHeight = (props?.get("frame") as? JsonObject)?.get("height") != null
        val listModifier = (if (hasExplicitHeight) modifier
            else modifier.boundHeightIfUnbounded(DEFAULT_MAIN_EXTENT).fillMaxHeight())
            .fillMaxWidth()
            .applyScrollContentBackground(props, logger)

        // Selection (value bridge): data rows are selectable whether or not there is an
        // actionID, as on Apple. The selected row is the element value.
        val viewModel = LocalWindowModel.current?.viewModels?.get(element.id)
        val actionID = props?.stringProperty("actionID")
        val dispatch = rememberActionDispatch()
        @Suppress("UNCHECKED_CAST")
        val selection: List<String> = (viewModel?.value as? List<String>) ?: emptyList()
        val onSelect: (List<String>) -> Unit = { row ->
            if (selection != row) {
                viewModel?.value = row
                actionID?.let {
                    dispatch.fire(it, viewID = element.id, viewPartID = 0)
                }
            }
        }
        // Children rows: with an actionID, the selected child's id as text is the value, as on Apple
        // (RowSelection.commitChildSelection), and the actionID fires with the id as context.
        val childSelection = actionID?.let { id ->
            ListChildSelection(selection.singleOrNull()?.toIntOrNull()) { childID ->
                val value = listOf(childID.toString())
                if (selection != value) {
                    viewModel?.value = value
                    dispatch.fire(id, viewID = element.id, viewPartID = 0, context = childID)
                }
            }
        }

        // Hoisted so an enclosing ScrollViewReader can drive scroll-to-row.
        // Only children mode is addressable (template / homogeneous rows
        // carry no element ids); see ScrollReaderHelper.kt.
        val listState = rememberLazyListState()
        RegisterLazyScrollHandle(element, listState, vertical = true, cells = childRows)

        // A hidden subtree must not consume touch - Apple's `.hidden()` and web's `visibility: hidden`
        // are non-interactive, but Android `hidden` is only `alpha(0f)` (invisible, still laid out
        // AND still hit-testable). In the section-switcher idiom (overlapping bodies in a ZStack,
        // all but one hidden) an invisible List on top in z-order would otherwise steal the vertical
        // drag: its LazyColumn is hit first and Compose stops hit-testing there, so the visible List
        // behind never scrolls. A disabled `userScrollEnabled` is not enough -
        // the LazyColumn is still a hit target and still blocks the sibling. So when hidden we render
        // a bare Box that reserves the same bounded viewport size (the reserve-space semantics stay)
        // but carries no scrollable/pointer node, so hit-testing falls through
        // to the visible sibling behind. LocalActionUIInputEnabled is provided false for a hidden
        // subtree by ProvideReactiveEnvironment (see ReactiveEnvironment.kt).
        if (!LocalActionUIInputEnabled.current) {
            Box(listModifier)
            return
        }

        // Pull-to-refresh wraps the scroll viewport when onRefreshActionID is set; otherwise
        // this renders the LazyColumn unchanged (see RefreshableScrollContainer).
        RefreshableScrollContainer(element) {
            when {
                template != null -> {
                    val rows = templateRows(element.id)
                    // A Group template makes a row per child for each content row ([templateRowSlots]); the rows of
                    // one content row are selected together, as SwiftUI tags each of them with the row's id.
                    val slots = templateRowSlots(template)
                    val shownSlots = shownTemplateSlots(rows, slots)
                    LazyColumn(state = listState, modifier = listModifier) {
                        items(shownSlots) { flatIndex ->
                            val index = flatIndex / slots.size
                            val slot = slots[flatIndex % slots.size]
                            val row = rows[index]
                            SelectableRow(selectable = true, selected = selection == row, onClick = { onSelect(row) }) {
                                FormRow(slot) {
                                    TemplateHelper.BuildTemplateRow(
                                        template = slot, row = row, parentID = element.id, rowIndex = index,
                                        baseModifier = if (formRowFills(slot)) Modifier.fillMaxWidth() else Modifier,
                                    )
                                }
                            }
                        }
                    }
                }

                children.isNotEmpty() -> {
                    LazyColumn(state = listState, modifier = listModifier) {
                        items(childRows) { child ->
                            val builder = ActionUIRegistry.lookup(child.type) ?: return@items
                            val build: @Composable (Modifier) -> Unit = { childModifier ->
                                ProvideTextStyleEnvironment(child.properties, logger) {
                                    builder.BuildViewWithModifiers(child, childModifier)
                                }
                            }
                            when (slotLeaf(child).type) {
                                // No row, as in a Form.
                                "EmptyView" -> Unit
                                // A group of rows, as in a Form (Section.kt); its rows are selected as this List's.
                                "Section" -> CompositionLocalProvider(
                                    LocalInForm provides true, LocalListChildSelection provides childSelection,
                                ) { build(Modifier) }
                                // Its title and each child it shows are rows of their own, as on iOS, each selected by its
                                // own id (DisclosureGroup.kt). Not one a Group template makes: its rows share the template's ids.
                                "DisclosureGroup" -> CompositionLocalProvider(
                                    LocalDisclosureRows provides DisclosureRows(
                                        selection = childSelection?.takeIf { selectableChildID(child) != 0 },
                                    ),
                                    LocalListChildSelection provides null,
                                ) { build(Modifier) }
                                else -> SelectableChildRow(childSelection, selectableChildID(child)) {
                                    FormRow(effectiveElement(child)) {
                                        build(if (formRowFills(child)) Modifier.fillMaxWidth() else Modifier)
                                    }
                                }
                            }
                        }
                    }
                }

                else -> {
                    val rows = templateRows(element.id)
                    val itemType = resolveItemType(props, logger)
                    LazyColumn(state = listState, modifier = listModifier) {
                        itemsIndexed(rows) { index, row ->
                            SelectableRow(selectable = true, selected = selection == row, onClick = { onSelect(row) }) {
                                FormRow(null) {
                                    HomogeneousRow(itemType, row.firstOrNull().orEmpty(), index, element.id)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /** Default scroll-viewport height under an unbounded height when JSON supplies no `frame.height`. */
    private val DEFAULT_MAIN_EXTENT = 320.dp
}

/**
 * Wraps a data row so it can be selected. When [selectable] is false the [content]
 * renders bare (no selection affordance); otherwise it is wrapped in a
 * full-width, tappable surface that highlights when [selected]. An inner control
 * (e.g. a `Button` cell) consumes its own tap, so per-row actions and row
 * selection coexist.
 */
@Composable
internal fun SelectableRow(
    selectable: Boolean,
    selected: Boolean,
    onClick: () -> Unit,
    content: @Composable () -> Unit,
) {
    if (!selectable) {
        content()
        return
    }
    val highlight = if (selected) MaterialTheme.colorScheme.secondaryContainer else null
    Box(Modifier.fillMaxWidth().background(highlight ?: Color.Transparent).clickable(onClick = onClick)) {
        // A row with swipe actions slides on an opaque surface, which draws the highlight itself (SwipeActionsHelper).
        CompositionLocalProvider(LocalSelectedRowHighlight provides highlight, content = content)
    }
}

/** A selectable List's children selection: the selected child's id, and how a tap selects a child. */
internal class ListChildSelection(val selectedID: Int?, val select: (Int) -> Unit)

/** The selection of the List whose Section is being built, for the Section's rows (Section.kt); else null. */
internal val LocalListChildSelection = compositionLocalOf<ListChildSelection?> { null }

/**
 * A List's child row, selectable by the child's [id] when the List is ([selection] not null). The row's
 * content sees no selection, so a List, a Form or a Section inside the row does not select by this List.
 * A child whose JSON gives no id has a generated negative one (droppingUntypedElements), as in Swift and on
 * the web, and is selected by it. Only an element built in Kotlin has id 0; it is not selectable: selected by
 * 0, every such row was highlighted and the actionID named no child.
 */
@Composable
internal fun SelectableChildRow(selection: ListChildSelection?, id: Int, content: @Composable () -> Unit) {
    if (selection == null || id == 0) {
        // A row that is not selected: in a List or Form inside a selected row, it takes none of that row's highlight.
        CompositionLocalProvider(LocalSelectedRowHighlight provides null, content = content)
        return
    }
    SelectableRow(selectable = true, selected = selection.selectedID == id, onClick = { selection.select(id) }) {
        CompositionLocalProvider(LocalListChildSelection provides null, content = content)
    }
}

/**
 * The id a List selects the row of [slot] by: its leaf's id ([slotLeaf]), or 0 (not selectable) for a row a Group
 * template makes. Every row of one template has the template's id, so selecting one by it highlighted them all.
 */
internal fun selectableChildID(slot: ActionUIElement): Int {
    val copy = slot.children as? GroupSlotChildren ?: return slot.id
    return if (copy.templateRow != null) 0 else copy.firstOrNull()?.let(::selectableChildID) ?: slot.id
}

/**
 * Resolved homogeneous `itemType`. [viewType] is narrowed to what the Android
 * renderer draws today - `"Text"` or `"Button"`; `Image`/`AsyncImage` cells
 * downgrade to `Text` (the image-resolution contract is the B2 track).
 */
internal data class ListItemType(
    val viewType: String,
    val actionContext: String,
    val actionID: String?,
)

/**
 * Resolves the `itemType` object for homogeneous mode, defaulting to a `Text`
 * cell and warning (matching Swift's validator) on an unknown `viewType` or
 * `actionContext`. `Image`/`AsyncImage` warn and render as text (B2). Pure
 * (logging aside) so it is unit-testable.
 */
internal fun resolveItemType(props: JsonObject?, logger: ActionUILogger): ListItemType {
    val itemType = props?.get("itemType") as? JsonObject

    val viewType = when (val raw = itemType?.stringProperty("viewType") ?: "Text") {
        "Text", "Button" -> raw
        "Image", "AsyncImage" -> {
            logger.log(
                "List itemType.viewType '$raw' renders as text on Android (image contract deferred, B2)",
                LoggerLevel.warning,
            )
            "Text"
        }
        "Toggle" -> {
            // A one-column item has nowhere to hold both a title and a state.
            logger.log(
                "List itemType.viewType 'Toggle' is not supported; use a template with a Toggle " +
                    "(\"isOn\": \"\$1\", \"title\": \"\$2\") instead; defaulting to Text",
                LoggerLevel.warning,
            )
            "Text"
        }
        else -> {
            logger.log("List itemType.viewType '$raw' invalid; defaulting to Text", LoggerLevel.warning)
            "Text"
        }
    }

    val actionContext = when (val raw = itemType?.stringProperty("actionContext")) {
        null, "title", "rowIndex" -> raw ?: "title"
        else -> {
            logger.log("List itemType.actionContext '$raw' invalid; defaulting to title", LoggerLevel.warning)
            "title"
        }
    }

    return ListItemType(viewType, actionContext, itemType?.stringProperty("actionID"))
}

/**
 * One homogeneous row. A `Text` cell shows the value; a `Button` cell fires its
 * `itemType.actionID` with the owning list id as `viewID`, 0 as `viewPartID` (as Apple and
 * the web do), and the value (or the index, for `actionContext == "rowIndex"`)
 * as context.
 */
@Composable
private fun HomogeneousRow(itemType: ListItemType, value: String, index: Int, parentID: Int) {
    val dispatch = rememberActionDispatch()
    when (itemType.viewType) {
        // Tinted text, as a SwiftUI Button in a List row (List+SwiftUI.swift).
        "Button" -> TextButton(
            onClick = {
                itemType.actionID?.let { actionID ->
                    val context: Any = if (itemType.actionContext == "rowIndex") index else value
                    dispatch.fire(
                        actionID, viewID = parentID, viewPartID = 0, context = context,
                    )
                }
            }
        ) { M3Text(text = value) }
        else -> M3Text(text = value)
    }
}
