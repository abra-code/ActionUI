package com.abracode.actionui.Views

import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.width
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text as M3Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.Layout
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.ContainerShape
import com.abracode.actionui.Common.DEFAULT_STACK_SPACING
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalStackAxis
import com.abracode.actionui.Common.StackAxis
import com.abracode.actionui.Common.StackSlot
import com.abracode.actionui.Common.expandsAlong
import com.abracode.actionui.Common.frameCap
import com.abracode.actionui.Common.stackChildDataFor
import com.abracode.actionui.Common.stackMeasurePolicy
import com.abracode.actionui.Helpers.BuildViewWithModifiers
import com.abracode.actionui.Helpers.LocalActionUIForegroundStyled
import com.abracode.actionui.Helpers.LocalActionUILabelsHidden
import com.abracode.actionui.Helpers.ProvideTextStyleEnvironment
import com.abracode.actionui.Helpers.stringProperty

/**
 * Pairs a `title` label with content. Mirror of the Apple `LabeledContent`
 * element (`ActionUI/Views/LabeledContent.swift`), which wraps
 * `SwiftUI.LabeledContent` - a leading label and trailing content that stays
 * visible in any container (unlike a control's built-in, often-hidden label).
 *
 * Rendered as a full-width [Row] (a Material 3 list item's look): the `title` leads, 8 before the
 * content (also when the title is empty, as on iOS; none when labels are hidden). The content is laid
 * out as an [HStack]'s children are (StackLayout.kt), 8 apart, as SwiftUI lays it out (measured on iOS
 * and macOS, fixtures labeledcontent-*): where a child expands without a cap (a TextField, a Color, a
 * Spacer) the content takes the rest of the row and its flexible children share it; otherwise it sits
 * at the trailing edge. The cross axis is centered.
 *
 * **Supported properties.**
 *   * `title` - the leading label String (defaults to `""`).
 *   * `children` - one or more views after the label.
 *   * plus the universal modifiers resolved by `applyCommonProperties` (via
 *     [modifier]).
 */
object LabeledContent : ActionUIViewConstruction {

    override val insertableContainers = mapOf("children" to ContainerShape.FLAT)

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        val logger = LocalActionUILogger.current
        // SwiftUI `.labelsHidden()` (set here or on any ancestor) hides the
        // leading label; the trailing content stays.
        val labelsHidden = LocalActionUILabelsHidden.current
        val title = element.properties?.stringProperty("title") ?: ""
        // One slot per child, as in HStack: a Group's children take one each, an EmptyView none.
        val slots = stackSlots(element.children.orEmpty(), liveGroupChildren())
            .filter { ActionUIRegistry.lookup(it.type) != null }
        val contentFills = slots.any { expandsAlong(it, horizontal = true, stackHorizontal = true) && frameCap(it, horizontal = true) == null }

        // As wide as it is offered, as SwiftUI's LabeledContent (measured on iOS, labeledcontent-*: in a
        // VStack its content sits at the trailing edge, in an HStack it shares the room like a filling view).
        // The look is a Material 3 list item's: the label in the body style, a value in onSurfaceVariant (the
        // trailing supporting text; iOS draws the value in its secondary color too) unless it sets its own
        // foregroundStyle.
        Row(
            modifier = modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (!labelsHidden) {
                if (title.isNotEmpty()) M3Text(title)
                Spacer(Modifier.width(DEFAULT_STACK_SPACING))
            }
            if (!contentFills) Spacer(Modifier.weight(1f))
            // An author's foregroundStyle on the LabeledContent or an ancestor keeps its color for the value.
            val valueColor = if (LocalActionUIForegroundStyled.current) LocalContentColor.current
                else MaterialTheme.colorScheme.onSurfaceVariant
            CompositionLocalProvider(LocalContentColor provides valueColor, LocalStackAxis provides StackAxis.Horizontal) {
                // No weight when the content fills: offered the rest of a bounded row, its flexible children
                // take all of it anyway. A weight in an unbounded row (a horizontal ScrollView) is 0 wide and
                // hid a TextField; without one the content takes its natural width there.
                Layout(
                    modifier = Modifier,
                    content = {
                        slots.forEach { child ->
                            val builder = ActionUIRegistry.lookup(child.type) ?: return@forEach
                            StackSlot(stackChildDataFor(child, horizontal = true)) {
                                ProvideTextStyleEnvironment(child.properties, logger) {
                                    builder.BuildViewWithModifiers(child, Modifier)
                                }
                            }
                        }
                    },
                    measurePolicy = stackMeasurePolicy(
                        horizontal = true,
                        spacing = DEFAULT_STACK_SPACING,
                        isDefaultSpacing = true,
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalAlignment = null,
                    ),
                )
            }
        }
    }
}
