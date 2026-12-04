package com.abracode.actionui.Views

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedCard
import androidx.compose.material3.Text as M3Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.unit.dp
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.ContainerShape
import com.abracode.actionui.Common.DEFAULT_STACK_SPACING
import com.abracode.actionui.Common.GROUP_BOX_INSET
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalStackAxis
import com.abracode.actionui.Common.StackAxis
import com.abracode.actionui.Common.StackSlot
import com.abracode.actionui.Common.stackChild
import com.abracode.actionui.Common.stackChildDataFor
import com.abracode.actionui.Common.stackMeasurePolicy
import com.abracode.actionui.Helpers.BuildViewWithModifiers
import com.abracode.actionui.Helpers.ProvideTextStyleEnvironment
import com.abracode.actionui.Helpers.TemplateHelper
import com.abracode.actionui.Helpers.stringProperty
import com.abracode.actionui.Helpers.templateRows

/**
 * Titled, visually grouped container around a set of children. Mirror of the
 * Apple `GroupBox` element (`ActionUI/Views/GroupBox.swift`), which wraps
 * `SwiftUI.GroupBox`.
 *
 * Compose has no `GroupBox`, so it is rendered as a Material3 [OutlinedCard]: an
 * optional `title` label at the top, then the `children` laid out vertically -
 * the default SwiftUI `GroupBoxStyle` shape (bordered box, label above content).
 *
 * Its width follows SwiftUI's on iOS (fixtures groupbox-untitled-hugs, groupbox-titled-in-hstack): a
 * box with a title takes the width it is offered (Common/StackFlexibility.kt counts it as expanding
 * across), one without a title is as wide as its content and the inset.
 *
 * **Supported properties.**
 *   * `title` - optional String shown above the content; absent / non-string
 *     omits the label (matching the Apple validator's warn-and-nil).
 *   * `children` - the grouped views, laid out as a [VStack]'s are (StackLayout.kt), centered
 *     and 8 apart with none next to a Spacer, as SwiftUI's GroupBox lays them out on iOS.
 *   * plus the universal modifiers resolved by `applyCommonProperties` (via
 *     [modifier]).
 *
 * The box also supports the data-driven `template` mode: when
 * [ActionUIElement.template] is present, one substituted template instance per
 * row in `states[`[ActionUIModel.ROWS_STATE_KEY]`]` (set via the rows API)
 * fills the content column. See `Helpers/TemplateHelper.kt`.
 */
object GroupBox : ActionUIViewConstruction {

    override val insertableContainers = mapOf("children" to ContainerShape.FLAT)

    override fun initialStates(element: ActionUIElement): Map<String, Any> =
        mapOf(ActionUIModel.ROWS_STATE_KEY to emptyList<List<String>>())

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        val logger = LocalActionUILogger.current
        val title = element.properties?.stringProperty("title")

        // The content stack is a layout child even when it holds nothing (no rows yet, only
        // EmptyViews): no gap under the title then, as before the content became one stack.
        // One slot per child, as in VStack: a Group's children take one each, an EmptyView none.
        val slots = if (element.template != null) emptyList()
            else stackSlots(element.children.orEmpty(), liveGroupChildren())
        val hasContent = if (element.template != null) templateRows(element.id).isNotEmpty()
            else slots.any { ActionUIRegistry.lookup(it.type) != null }
        val width = if (title != null) Modifier.fillMaxWidth() else Modifier
        OutlinedCard(modifier = modifier) {
            Column(
                modifier = width.padding(GROUP_BOX_INSET.dp),
                verticalArrangement = Arrangement.spacedBy(if (hasContent) 8.dp else 0.dp),
            ) {
                if (!title.isNullOrEmpty()) {
                    M3Text(title, style = MaterialTheme.typography.titleSmall)
                }
                // The content is a VStack as SwiftUI's GroupBox lays it out (measured on iOS: children
                // centered, 8 apart, none next to a Spacer, flexible children sharing the room): the
                // stack layout the VStack uses (StackLayout.kt), not a Column, which put the children at
                // the leading edge and let a Color take all of the box.
                CompositionLocalProvider(LocalStackAxis provides StackAxis.Vertical) {
                    Layout(
                        modifier = width,
                        content = {
                            // Template (data-driven) mode wins over children, as on Apple.
                            val template = element.template
                            if (template != null) {
                                templateRows(element.id).forEachIndexed { rowIndex, row ->
                                    TemplateHelper.BuildTemplateRow(
                                        template = template, row = row, parentID = element.id, rowIndex = rowIndex,
                                    )
                                }
                            } else slots.forEach { child ->
                                val builder = ActionUIRegistry.lookup(child.type) ?: return@forEach
                                StackSlot(stackChildDataFor(child, horizontal = false)) {
                                    ProvideTextStyleEnvironment(child.properties, logger) {
                                        builder.BuildViewWithModifiers(child, Modifier)
                                    }
                                }
                            }
                        },
                        measurePolicy = stackMeasurePolicy(
                            horizontal = false,
                            spacing = DEFAULT_STACK_SPACING,
                            isDefaultSpacing = true,
                            verticalAlignment = null,
                            horizontalAlignment = Alignment.CenterHorizontally,
                        ),
                    )
                }
            }
        }
    }
}
