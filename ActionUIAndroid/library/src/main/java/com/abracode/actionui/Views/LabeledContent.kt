package com.abracode.actionui.Views

import androidx.compose.foundation.layout.Arrangement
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
import androidx.compose.ui.unit.dp
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.ContainerShape
import com.abracode.actionui.Common.DEFAULT_STACK_SPACING
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.buildChildModifier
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
 * Rendered as a full-width [Row] (a Material 3 list item's look): the `title` leads, a flexible [Spacer] pushes the
 * `children` to the trailing edge (the SwiftUI label-left / content-right
 * layout). The cross axis is centered.
 *
 * **Supported properties.**
 *   * `title` - the leading label String (defaults to `""`); an empty title
 *     renders content only.
 *   * `children` - one or more trailing views; each gets the
 *     [androidx.compose.foundation.layout.RowScope] child modifier (so per-child
 *     `weight` / `align` work, as in [HStack]).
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
        val title = if (LocalActionUILabelsHidden.current) "" else element.properties?.stringProperty("title") ?: ""

        // As wide as it is offered, as SwiftUI's LabeledContent (measured on iOS, labeledcontent-*: in a
        // VStack its content sits at the trailing edge, in an HStack it shares the room like a filling view):
        // the label leads, the content trails, its views 8 apart as in an HStack. The look is a Material 3
        // list item's: the label in the body style, a value in onSurfaceVariant (the trailing supporting
        // text; iOS draws the value in its secondary color too) unless it sets its own foregroundStyle.
        Row(
            modifier = modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.Start,
        ) {
            if (title.isNotEmpty()) {
                M3Text(title)
                Spacer(Modifier.width(8.dp))
            }
            Spacer(Modifier.weight(1f))
            // An author's foregroundStyle on the LabeledContent or an ancestor keeps its color for the value.
            val valueColor = if (LocalActionUIForegroundStyled.current) LocalContentColor.current
                else MaterialTheme.colorScheme.onSurfaceVariant
            CompositionLocalProvider(LocalContentColor provides valueColor) {
                element.children.orEmpty().filter { ActionUIRegistry.lookup(it.type) != null && it.type != "EmptyView" }
                    .forEachIndexed { index, child ->
                        val builder = ActionUIRegistry.lookup(child.type) ?: return@forEachIndexed
                        if (index > 0) Spacer(Modifier.width(DEFAULT_STACK_SPACING))
                        ProvideTextStyleEnvironment(child.properties, logger) {
                            builder.BuildViewWithModifiers(child, buildChildModifier(child.properties, logger))
                        }
                    }
            }
        }
    }
}
