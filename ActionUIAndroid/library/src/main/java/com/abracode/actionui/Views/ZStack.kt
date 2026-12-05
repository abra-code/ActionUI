package com.abracode.actionui.Views

import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.LocalStackAxis
import com.abracode.actionui.Common.StackAxis
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.ContainerShape
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.actionui.Common.buildChildModifier
import com.abracode.actionui.Common.parseAlignment
import com.abracode.actionui.Helpers.BuildViewWithModifiers
import com.abracode.actionui.Helpers.ProvideTextStyleEnvironment
import com.abracode.actionui.Helpers.TemplateHelper
import com.abracode.actionui.Helpers.containerActionModifier
import com.abracode.actionui.Helpers.templateRows
import com.abracode.actionui.Helpers.primitiveOrNull
import kotlinx.serialization.json.contentOrNull

/**
 * Depth stack: children overlap in z-order, earlier children behind later ones.
 * Mirror of the Apple `ZStack` element (`ActionUI/Views/ZStack.swift`), which
 * wraps `SwiftUI.ZStack`.
 *
 * Rendered as a Compose [Box], the direct analog: a Box lays its children on top
 * of one another (declaration order is back-to-front, matching SwiftUI) and
 * positions them with a single `contentAlignment`.
 *
 * **Supported properties.**
 *   * `alignment` - how children are positioned within the stack, one of
 *     `topLeading`, `top`, `topTrailing`, `leading`, `center`, `trailing`,
 *     `bottomLeading`, `bottom`, `bottomTrailing` (SwiftUI vocabulary, resolved
 *     by [parseAlignment]). Defaults to `center`; an unrecognized value warns and
 *     falls back to center.
 *   * plus the universal modifiers resolved by `applyCommonProperties` (applied
 *     via [modifier]) and per-child `align` (the [Box] overload of
 *     [buildChildModifier] lets an individual child override the stack alignment).
 *
 * Unlike [VStack]/[HStack], a ZStack has no layout axis, so a `Divider` nested
 * directly in it is a horizontal line, as SwiftUI draws it even when the ZStack
 * sits in an HStack (measured on macOS): it provides
 * [com.abracode.actionui.Common.LocalStackAxis] as vertical, the axis with no
 * enclosing stack, rather than inheriting an HStack's.
 *
 * Like its Apple counterpart, the stack also supports the data-driven `template`
 * mode: when [ActionUIElement.template] is present, one substituted template
 * instance per row in `states[`[ActionUIModel.ROWS_STATE_KEY]`]` (set via the
 * rows API) is layered into the stack. See `Helpers/TemplateHelper.kt`.
 */
object ZStack : ActionUIViewConstruction {

    override val insertableContainers = mapOf("children" to ContainerShape.FLAT)

    override fun initialStates(element: ActionUIElement): Map<String, Any> =
        mapOf(ActionUIModel.ROWS_STATE_KEY to emptyList<List<String>>())

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        // Its children are laid out with no stack axis, and a Divider among them is a horizontal line, as
        // SwiftUI draws it in a ZStack or a Grid row even inside an HStack (measured on macOS); the axis an
        // enclosing HStack provides made it a vertical line.
        CompositionLocalProvider(LocalStackAxis provides StackAxis.Vertical) { BuildContent(element, modifier) }
    }

    @Composable
    private fun BuildContent(element: ActionUIElement, modifier: Modifier) {
        val props = element.properties
        val logger = LocalActionUILogger.current

        val alignment = props?.get("alignment")?.primitiveOrNull?.contentOrNull?.let { name ->
            parseAlignment(name) ?: run {
                logger.log(
                    "ZStack alignment '$name' must be one of topLeading, top, topTrailing, " +
                        "leading, center, trailing, bottomLeading, bottom, bottomTrailing; using center",
                    LoggerLevel.warning
                )
                null
            }
        } ?: Alignment.Center

        // The container tap wraps the chain from OUTSIDE (see containerActionModifier):
        // appending it would put the tap inside the padding, leaving a dead ring.
        Box(modifier = containerActionModifier(element, modifier), contentAlignment = alignment) {
            // Template (data-driven) mode wins over children, as on Apple:
            // one substituted instance per row. See Helpers/TemplateHelper.kt.
            val template = element.template
            // A ZStack holding only Spacers fills the room it is offered both ways, as SwiftUI's does
            // (measured on iOS and macOS: spacer-in-zstack-fills, zstack-spacer-decorated, whose background
            // is drawn at the ZStack's full size): its Spacers fill it, inside their own frames (Views/Spacer.kt).
            // Beside another view a Spacer takes no room (the ZStack keeps that view's size,
            // zstack-spacer-beside-color; StackFlexibility.kt, expandsAlong). A Group's children are layers
            // of their own (Views/Group.kt, stackSlots), as SwiftUI and the web lay them out.
            val layers = if (template == null) stackSlots(element.children.orEmpty(), liveGroupChildren()) else emptyList()
            val onlySpacers = layers.isNotEmpty() && layers.all { slotLeaf(it).type == "Spacer" }
            CompositionLocalProvider(LocalSpacerFillsZStack provides onlySpacers) {
                if (template != null) {
                    templateRows(element.id).forEachIndexed { rowIndex, row ->
                        TemplateHelper.BuildTemplateRow(
                            template = template, row = row, parentID = element.id, rowIndex = rowIndex,
                        )
                    }
                } else element.children.orEmpty().forEach { child ->
                    val builder = ActionUIRegistry.lookup(child.type) ?: return@forEach
                    ProvideTextStyleEnvironment(child.properties, logger) {
                        builder.BuildViewWithModifiers(child, buildChildModifier(child.properties, logger))
                    }
                }
            }
        }
    }
}
