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
import com.abracode.actionui.Helpers.templateRows

/**
 * A stack's children as the stack's slots, as SwiftUI lays out a Group's subviews in a stack: each child
 * of a Group takes a slot of its own (its own place and spacing), as a single-child copy of the Group so
 * the Group's modifiers apply to it alone; recursively for a Group in a Group. A Group with no children
 * takes no slot, and neither does an EmptyView: it makes no layout node, and a wrapping Box would be a
 * child of its own. A Group in template mode stays one slot (its rows are state, read when composed).
 *
 * Needed because a stack wraps each slot in a Box carrying its stack data: a Group emitting several
 * children into one Box would stack them on top of each other.
 *
 * [liveChildren] gives a Group's children with the host's runtime insertions and removals
 * ([liveGroupChildren] in a composition), and each copy carries its one child as [GroupSlotChildren],
 * so the build entry point does not put the Group's whole live list back into every copy.
 */
internal fun stackSlots(
    children: List<ActionUIElement>,
    liveChildren: (ActionUIElement) -> List<ActionUIElement> = { it.children.orEmpty() },
): List<ActionUIElement> = children.flatMap { child ->
    when {
        child.type == "EmptyView" -> emptyList()
        child.type == "Group" && child.template == null ->
            stackSlots(liveChildren(child), liveChildren).map { child.copy(children = GroupSlotChildren(it)) }
        else -> listOf(child)
    }
}

/**
 * The one child of a Group copy made by [stackSlots]. `effectiveElement` (ViewModifierHelper.kt) keeps
 * this list instead of the Group's runtime `children` override, which the copy shares by id.
 */
internal class GroupSlotChildren private constructor(private val list: List<ActionUIElement>) : List<ActionUIElement> by list {
    constructor(child: ActionUIElement) : this(listOf(child))

    // Equal as a list, as the listOf it stands for: interface delegation leaves equals to identity.
    override fun equals(other: Any?): Boolean = list == other
    override fun hashCode(): Int = list.hashCode()
    override fun toString(): String = list.toString()
}

/**
 * A Group's live children for [stackSlots]: the host's runtime `children` override if there is one
 * (reading it subscribes the calling stack, which must re-slot), else the authored children.
 */
@Composable
internal fun liveGroupChildren(): (ActionUIElement) -> List<ActionUIElement> {
    val viewModels = LocalWindowModel.current?.viewModels
    return { group ->
        @Suppress("UNCHECKED_CAST")
        val live = if (group.id > 0) viewModels?.get(group.id)?.dynamicSubviews?.get("children") as? List<ActionUIElement> else null
        live ?: group.children.orEmpty()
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
        if (template != null) {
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
