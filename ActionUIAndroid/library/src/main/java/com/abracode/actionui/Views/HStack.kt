package com.abracode.actionui.Views

import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.FirstBaseline
import androidx.compose.ui.layout.LastBaseline
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.unit.dp
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.ContainerShape
import com.abracode.actionui.Common.DEFAULT_STACK_SPACING
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalStackAxis
import com.abracode.actionui.Common.StackAxis
import com.abracode.actionui.Common.parseRowAlignment
import com.abracode.actionui.Common.StackSlot
import com.abracode.actionui.Common.stackChild
import com.abracode.actionui.Common.stackChildDataFor
import com.abracode.actionui.Common.stackMeasurePolicy
import com.abracode.actionui.Helpers.BuildViewWithModifiers
import com.abracode.actionui.Helpers.ProvideTextStyleEnvironment
import com.abracode.actionui.Helpers.TemplateHelper
import com.abracode.actionui.Helpers.containerActionModifier
import com.abracode.actionui.Helpers.templateRows
import com.abracode.actionui.Helpers.primitiveOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.contentOrNull

object HStack : ActionUIViewConstruction {

    override val insertableContainers = mapOf("children" to ContainerShape.FLAT)

    override fun initialStates(element: ActionUIElement): Map<String, Any> =
        mapOf(ActionUIModel.ROWS_STATE_KEY to emptyList<List<String>>())

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        val props = element.properties
        val logger = LocalActionUILogger.current
        // No spacing given: SwiftUI's default between the children, none next to a Spacer.
        val givenSpacing = props?.get("spacing")?.primitiveOrNull?.doubleOrNull
        val spacing = givenSpacing?.toFloat()?.dp ?: DEFAULT_STACK_SPACING
        // SwiftUI HStack default alignment is .center - match it (Compose's own
        // Row default would be Top).
        val alignmentName = props?.get("alignment")?.primitiveOrNull?.contentOrNull
        // firstTextBaseline / lastTextBaseline: the stack lines its children's text baselines up
        // (stackMeasurePolicy), from Compose's FirstBaseline / LastBaseline lines.
        val baseline = when (alignmentName?.lowercase()) {
            "firsttextbaseline" -> FirstBaseline
            "lasttextbaseline" -> LastBaseline
            else -> null
        }
        val verticalAlignment = alignmentName?.takeIf { baseline == null }
            ?.let { parseRowAlignment(it, logger) }
            ?: Alignment.CenterVertically
        CompositionLocalProvider(LocalStackAxis provides StackAxis.Horizontal) {
            // Custom layout (StackLayout.kt) so the HStack reproduces SwiftUI's
            // distribution - inflexible children reserve their space, flexible
            // ones split the remainder - rather than Compose Row's, which lets a
            // greedy child (a TextField) starve a compact sibling (a Picker).
            Layout(
                // The container tap wraps the chain from OUTSIDE (see containerActionModifier):
                // appending it would put the tap inside the padding, leaving a dead ring.
                modifier = containerActionModifier(element, modifier),
                content = {
                    // Template (data-driven) mode wins over children, as on Apple:
                    // one substituted instance per row (Helpers/TemplateHelper.kt).
                    val template = element.template
                    if (template != null) {
                        // Each row is a child of the stack, with its own stack data, as a ForEach's in SwiftUI
                        // (measured on macOS: TemplateStackRowsTests).
                        templateRows(element.id).forEachIndexed { rowIndex, row ->
                            val substituted = TemplateHelper.substituteElement(template, row, logger)
                            val build = @Composable {
                                TemplateHelper.BuildTemplateRow(
                                    template = template, row = row, parentID = element.id, rowIndex = rowIndex,
                                )
                            }
                            // A row that is not one view (a Group: its children; an EmptyView: nothing) is
                            // emitted into the stack as it is: one slot would put a Group's children on top
                            // of each other, and give an EmptyView a gap.
                            if (takesOneStackSlot(substituted)) {
                                StackSlot(stackChildDataFor(substituted, horizontal = true)) { build() }
                            } else build()
                        }
                    } else stackSlots(element.children.orEmpty(), liveGroupChildren(), liveTemplateRows()).forEach { child ->
                        // One slot per child: a Group's children take one each, an EmptyView none.
                        val builder = ActionUIRegistry.lookup(child.type) ?: return@forEach
                        // Wrap each child in a StackSlot carrying its main-axis flexibility as
                        // parent data. The slot (not the element's own modifier) is the node
                        // the measure policy sees, so the data survives even when the element
                        // wraps itself in another layout node (e.g. a SelectionContainer for
                        // `textSelection`) that would otherwise hide the parent data.
                        StackSlot(stackChildDataFor(child, horizontal = true)) {
                            ProvideTextStyleEnvironment(child.properties, logger) {
                                builder.BuildViewWithModifiers(child, Modifier)
                            }
                        }
                    }
                },
                measurePolicy = stackMeasurePolicy(
                    horizontal = true,
                    spacing = spacing,
                    isDefaultSpacing = givenSpacing == null,
                    verticalAlignment = verticalAlignment,
                    horizontalAlignment = null,
                    baseline = baseline,
                ),
            )
        }
    }
}
