package com.abracode.actionui.Views

import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.ContainerShape
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalWindowModel
import com.abracode.actionui.Helpers.BuildViewWithModifiers
import com.abracode.actionui.Helpers.ProvideTextStyleEnvironment
import com.abracode.actionui.Helpers.TemplateHelper
import com.abracode.actionui.Helpers.isCollapsed
import com.abracode.actionui.Helpers.laidOut
import com.abracode.actionui.Helpers.stringProperty
import com.abracode.actionui.Helpers.templateRows
import kotlinx.serialization.json.JsonObject

/**
 * A stack's or a lazy grid's children as its slots (cells), as SwiftUI lays out a Group's subviews there: each child
 * of a Group takes a slot of its own (its own place and spacing), as a single-child copy of the Group so
 * the Group's modifiers apply to it alone; recursively for a Group in a Group. A Group with no children
 * takes no slot, and neither does an EmptyView or a collapsed view: it makes no layout node, and a wrapping Box would be a
 * child of its own. A Group in template mode takes a slot per row when the caller passes its rows (the stacks, lazy
 * stacks and lazy grids, through [liveTemplateRows]); otherwise it stays one slot.
 *
 * Needed because a stack wraps each slot in a Box carrying its stack data: a Group emitting several
 * children into one Box would stack them on top of each other.
 *
 * [liveChildren] gives a Group's children with the host's runtime insertions and removals
 * ([liveGroupChildren] in a composition), and each copy carries its one child as [GroupSlotChildren],
 * so the build entry point does not put the Group's whole live list back into every copy.
 *
 * What applies once per Group, measured on iOS (a Group of three Texts in a VStack): its onAppear action
 * fires once, an opened URL fires its openURL action once, a `searchable` gives one search field, and a
 * `popover` shows on none of the children (one child: it shows). So only the first copy keeps the
 * [ONCE_PER_GROUP] properties, and a copy keeps the popover only when it is the Group's only slot. A
 * `sheet` or `fullScreenCover` needs nothing here: it is presented once, from the window root.
 */
internal fun stackSlots(
    children: List<ActionUIElement>,
    liveChildren: (ActionUIElement) -> List<ActionUIElement> = { it.children.orEmpty() },
    liveRows: (ActionUIElement) -> List<List<String>>? = { null },
    sectionsAsGroups: Boolean = true,
): List<ActionUIElement> = children.flatMap { child ->
    when {
        // An EmptyView takes no slot and no spacing, as in SwiftUI (measured on iOS), nor does a collapsed view.
        child.type == "EmptyView" || child.isCollapsed() -> emptyList()
        // A Section with no header outside a List or Form is a Group: SwiftUI lays out its children as the
        // stack's own, a Spacer in it included (measured on iOS and macOS: section-hstack-children puts them
        // side by side in an HStack, section-group-vstack-spacer). With a header it stays a column (Section.kt).
        // In a List or a Form ([sectionsAsGroups] false) a Section is a group of rows of its own (Section.kt).
        sectionsAsGroups && isStackGroupSection(child) ->
            stackSlots(listOf(child.copy(type = "Group")), liveChildren, liveRows, sectionsAsGroups)
        child.type == "Group" && child.template == null ->
            groupCopies(child, stackSlots(liveChildren(child), liveChildren, liveRows, sectionsAsGroups).map { it to null })
        // A Group's template rows, when the caller reads them ([liveRows]): each row is a slot of its own, as
        // SwiftUI lays out a ForEach in a Group in a stack, a lazy stack or a lazy grid (measured on macOS:
        // TemplateStackRowsTests). The copy's one child is the substituted row, so the stack classifies the
        // row ([slotLeaf]); Group builds only that row, with its template context ([TemplateRowSlot]).
        child.type == "Group" -> child.template?.let { template ->
            liveRows(child)?.let { rows ->
                groupCopies(child, rows.mapIndexed { index, row ->
                    TemplateHelper.substituteElement(template, row) to TemplateRowSlot(index, row)
                }.filterNot { (view, _) -> view.isCollapsed() })
            }
        } ?: listOf(child)
        else -> listOf(child)
    }
}

/** A Group's single-child copies, one per slot (the child, and the template row it was built from, if any). */
private fun groupCopies(group: ActionUIElement, slots: List<Pair<ActionUIElement, TemplateRowSlot?>>): List<ActionUIElement> =
    slots.mapIndexed { index, (slot, templateRow) ->
        group.copy(
            children = GroupSlotChildren(slot, keepsOncePerGroup = index == 0, templateRow = templateRow),
            properties = if (index == 0) group.properties
                else group.properties?.let { props -> JsonObject(props.filterKeys { it !in ONCE_PER_GROUP }) },
            popover = if (slots.size == 1) group.popover else null,
        )
    }

/** A Group's template rows for [stackSlots]: the rows the host set, read in the calling composition. */
@Composable
internal fun liveTemplateRows(): (ActionUIElement) -> List<List<String>>? {
    val viewModels = LocalWindowModel.current?.viewModels
    return { group ->
        @Suppress("UNCHECKED_CAST")
        (if (group.id > 0) viewModels?.get(group.id)?.states?.get(ActionUIModel.ROWS_STATE_KEY) as? List<List<String>> else null)
            ?: emptyList()
    }
}

/**
 * A List's or a Form's children as its rows: each child of a Group, and each of a Group's template rows, is a
 * row of its own, as on iOS (a List or Form holding Group { Color; Color } and a Color has three rows, 52 apart);
 * an EmptyView is no row; a Section stays one child, a group of rows of its own. Read in the calling
 * composition, so the host's changes to a Group's children or rows re-make the rows.
 */
@Composable
internal fun rowSlots(children: List<ActionUIElement>): List<ActionUIElement> =
    stackSlots(children, liveGroupChildren(), liveTemplateRows(), sectionsAsGroups = false)

/**
 * What a container builds for each of its template rows: the template, or, when the template is a Group (with no
 * template of its own), one single-child copy of it per child ([stackSlots]), each a row of its own with the
 * Group's modifiers. SwiftUI's ForEach of a Group in a List makes each of the Group's views a row, and the Group's
 * modifiers (contextMenu, swipeActions, overlay) apply to each. Built in one row's Box, the children were stacked
 * on top of each other. A lazy stack or grid ([inStack]) makes each of them an item (cell) of its own, as SwiftUI
 * does (measured on macOS: TemplateStackRowsTests), and lays out a headerless Section in the Group as a Group, as
 * a stack does; a List or a Form keeps such a Section a group of rows.
 */
internal fun templateRowSlots(template: ActionUIElement, inStack: Boolean = false): List<ActionUIElement> =
    if (template.type == "Group" && template.template == null) stackSlots(listOf(template), sectionsAsGroups = inStack)
    else listOf(template)

/**
 * Whether [element] is one stack slot as it is: a registered view that [stackSlots] keeps whole (not a Group,
 * a Section laid out as one, or an EmptyView). A stack's own template rows take a slot each only then.
 */
internal fun takesOneStackSlot(element: ActionUIElement): Boolean =
    ActionUIRegistry.lookup(element.type) != null && stackSlots(listOf(element)).singleOrNull() === element

/** The template row a Group copy made by [stackSlots] stands for: its index and its data. */
internal data class TemplateRowSlot(val index: Int, val row: List<String>)

/**
 * A Section that [stackSlots] lays out as a Group: one with no template and no header (as Section.kt reads it).
 * expandsAlong (Common/StackFlexibility.kt) reads it so too, so a stack judges its flexibility from the children it really holds.
 */
internal fun isStackGroupSection(element: ActionUIElement): Boolean =
    element.type == "Section" && element.template == null && element.properties?.stringProperty("header") == null

/** The view a [stackSlots] slot stands for: a Group copy's one child (through nested Groups), else the slot. */
internal fun slotLeaf(slot: ActionUIElement): ActionUIElement =
    (slot.children as? GroupSlotChildren)?.firstOrNull()?.let(::slotLeaf) ?: slot

/** A Group's properties that act once for the whole Group, not once per child (see [stackSlots]). */
internal val ONCE_PER_GROUP = setOf("onAppearActionID", "onDisappearActionID", "openURLActionID", "searchable")

/**
 * The one child of a Group copy made by [stackSlots]. `effectiveElement` (ViewModifierHelper.kt) keeps
 * this list instead of the Group's runtime `children` override, which the copy shares by id, and drops
 * the [ONCE_PER_GROUP] runtime property overrides from a copy that is not [keepsOncePerGroup].
 */
internal class GroupSlotChildren private constructor(
    private val list: List<ActionUIElement>,
    val keepsOncePerGroup: Boolean,
    /** For a copy standing for one of the Group's template rows: that row (Group builds only it). */
    val templateRow: TemplateRowSlot?,
) : List<ActionUIElement> by list {
    constructor(child: ActionUIElement, keepsOncePerGroup: Boolean = true, templateRow: TemplateRowSlot? = null) :
        this(listOf(child), keepsOncePerGroup, templateRow)

    // Equal as a list, as the listOf it stands for: interface delegation leaves equals to identity. Two
    // copies of template rows are equal only for the same row.
    override fun equals(other: Any?): Boolean =
        list == other && (other !is GroupSlotChildren || other.templateRow == templateRow)
    override fun hashCode(): Int = list.hashCode()
    override fun toString(): String = list.toString()
}

/**
 * A Group's live children for [stackSlots]: the host's runtime `children` override if there is one
 * (reading it subscribes the calling stack, which must re-slot), else the authored children; none of them collapsed.
 */
@Composable
internal fun liveGroupChildren(): (ActionUIElement) -> List<ActionUIElement> {
    val viewModels = LocalWindowModel.current?.viewModels
    val laidOut = laidOut()
    return { group ->
        @Suppress("UNCHECKED_CAST")
        val live = if (group.id > 0) viewModels?.get(group.id)?.dynamicSubviews?.get("children") as? List<ActionUIElement> else null
        (live ?: group.children.orEmpty()).map(laidOut).filterNot { it.isCollapsed() }
    }
}

/**
 * Transparent grouping container. Mirror of the Apple `Group` element
 * (`ActionUI/Views/Group.swift`), which wraps `SwiftUI.Group`.
 *
 * **No layout of its own (the load-bearing property).** A SwiftUI `Group` does
 * not lay out its children; whatever container encloses the Group arranges the
 * children as if they were declared inline. Compose has the same property for a
 * composable that emits several children without wrapping them in a layout node:
 * the emissions land in the *caller's* scope. So this builder simply iterates the
 * children and builds each one - when a Group sits inside a [VStack]/[HStack]/
 * [ZStack], its children are placed by that parent directly, matching SwiftUI.
 *
 * **Group modifiers apply to each child.** In SwiftUI a modifier attached to a
 * Group is applied to each of its subviews, not to a wrapping node. Because there
 * is no wrapping node here either, the group-level [modifier] (the Group's own
 * resolved common properties, fused by `BuildViewWithModifiers`) is composed onto each
 * child ahead of that child's own modifier, reproducing that semantics. For the
 * common empty-modifier Group this is a clean passthrough.
 *
 * Each child is wrapped in [ProvideTextStyleEnvironment] so its own
 * `font`/`foregroundStyle`/`tint` apply, consistent with the layout containers.
 *
 * The Group also supports the data-driven `template` mode: when
 * [ActionUIElement.template] is present, one substituted template instance per
 * row in `states[`[ActionUIModel.ROWS_STATE_KEY]`]` (set via the rows API) is
 * emitted into the caller's scope, each carrying the group-level [modifier] the
 * way static children do. See `Helpers/TemplateHelper.kt`.
 *
 * **Deferred vs. Apple.** Children of a Group receive only the base
 * `applyCommonProperties` modifier, so the scope-restricted `weight`/`align`
 * child modifiers are not propagated through a Group (same limitation as the
 * lazy stacks).
 */
object Group : ActionUIViewConstruction {

    override val insertableContainers = mapOf("children" to ContainerShape.FLAT)

    override fun initialStates(element: ActionUIElement): Map<String, Any> =
        mapOf(ActionUIModel.ROWS_STATE_KEY to emptyList<List<String>>())

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        val logger = LocalActionUILogger.current
        // Template (data-driven) mode wins over children, as on Apple.
        val template = element.template
        // A stack's copy for one template row (stackSlots) builds that row only.
        val rowSlot = (element.children as? GroupSlotChildren)?.templateRow
        if (template != null && rowSlot != null) {
            TemplateHelper.BuildTemplateRow(
                template = template, row = rowSlot.row, parentID = element.id, rowIndex = rowSlot.index,
                baseModifier = modifier,
            )
        } else if (template != null) {
            templateRows(element.id).forEachIndexed { rowIndex, row ->
                TemplateHelper.BuildTemplateRow(
                    template = template, row = row, parentID = element.id, rowIndex = rowIndex,
                    baseModifier = modifier,
                )
            }
        } else element.children.orEmpty().forEach { child ->
            val builder = ActionUIRegistry.lookup(child.type) ?: return@forEach
            // The group-level modifier leads; BuildViewWithModifiers resolves
            // the child's own common properties after it.
            ProvideTextStyleEnvironment(child.properties, logger) {
                builder.BuildViewWithModifiers(child, modifier)
            }
        }
    }
}
