package com.abracode.actionui.Views

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.material3.Text as M3Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.unit.dp
import com.abracode.actionui.Helpers.rememberActionDispatch
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.ContainerShape
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalWindowModel
import com.abracode.actionui.Common.DEFAULT_STACK_SPACING
import com.abracode.actionui.Common.LocalStackAxis
import com.abracode.actionui.Common.StackAxis
import com.abracode.actionui.Common.StackSlot
import com.abracode.actionui.Common.stackChildDataFor
import com.abracode.actionui.Common.stackMeasurePolicy
import com.abracode.actionui.Helpers.BuildViewWithModifiers
import com.abracode.actionui.Helpers.ChromeSymbolIcon
import com.abracode.actionui.Helpers.LocalActionUIEnabled
import com.abracode.actionui.Helpers.ProvideTextStyleEnvironment
import com.abracode.actionui.Helpers.TemplateHelper
import com.abracode.actionui.Helpers.booleanProperty
import com.abracode.actionui.Helpers.stringProperty
import com.abracode.actionui.Helpers.templateRows

/**
 * Expand/collapse container with a clickable title header. Mirror of the Apple
 * `DisclosureGroup` element (`ActionUI/Views/DisclosureGroup.swift`), which wraps
 * `SwiftUI.DisclosureGroup`.
 *
 * The expanded/collapsed flag is **observable state** (not a value): it lives in
 * the element's [com.abracode.actionui.Common.ViewModel.states] under
 * `"isExpanded"`, seeded at load via [initialStates] so a host can read and drive
 * it through `ActionUIModel.getElementState(...)` /
 * `setElementStateFromString(..., "isExpanded", "true")`, and the control
 * recomposes. This is the first Android element to use the state (rather than
 * value) side of the bridge.
 *
 * Compose has no `DisclosureGroup`, so it is composed from a clickable header
 * [androidx.compose.foundation.layout.Row] (`title` + a rotating Material Symbols
 * chevron) and, when expanded, the `children` laid out as a [VStack]'s (StackLayout.kt) 8 dp under
 * it: centered, 8 apart, not indented, as SwiftUI's DisclosureGroup lays them out on iOS.
 *
 * **Supported properties.**
 *   * `title` - header label String (defaults to `""`).
 *   * `isExpanded` - initial expanded state (Boolean, defaults to `false`).
 *   * `valueChangeActionID` - dispatched through [ActionUIModel] on each user
 *     expand/collapse (parity with the Apple binding setter).
 *   * `children` - the disclosed views (shown only when expanded), one stack slot each (a Group's
 *     children one each, an EmptyView none), as in [VStack].
 *
 * **State.** ViewModel-backed when a [com.abracode.actionui.Common.WindowModel]
 * is in scope (host binding; needs a positive `id`), else local
 * [rememberSaveable] - the same dual-path binding the controls use.
 *
 * The disclosed content also supports the data-driven `template` mode: when
 * [ActionUIElement.template] is present, one substituted template instance per
 * row in `states[`[ActionUIModel.ROWS_STATE_KEY]`]` (set via the rows API) fills
 * the expanded column. See `Helpers/TemplateHelper.kt`.
 */
object DisclosureGroup : ActionUIViewConstruction {

    override val insertableContainers = mapOf("children" to ContainerShape.FLAT)
    override fun initialStates(element: ActionUIElement): Map<String, Any> =
        mapOf(
            "isExpanded" to (element.properties?.booleanProperty("isExpanded") ?: false),
            ActionUIModel.ROWS_STATE_KEY to emptyList<List<String>>(),
        )

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        val props = element.properties
        val logger = LocalActionUILogger.current
        val title = props?.stringProperty("title") ?: ""
        val valueChangeActionID = props?.stringProperty("valueChangeActionID")
        val dispatch = rememberActionDispatch()
        val initial = props?.booleanProperty("isExpanded") ?: false

        // Bind to the ViewModel state when a window is in scope; else local state.
        val viewModel = LocalWindowModel.current?.viewModels?.get(element.id)
        var localExpanded by rememberSaveable(element.id) { mutableStateOf(initial) }
        val expanded = if (viewModel != null) {
            (viewModel.states["isExpanded"] as? Boolean) ?: initial
        } else {
            localExpanded
        }

        val onToggle: () -> Unit = {
            val new = !expanded
            if (viewModel != null) viewModel.states["isExpanded"] = new else localExpanded = new
            if (valueChangeActionID != null) {
                dispatch.fire(valueChangeActionID, viewID = element.id, viewPartID = 0)
            }
        }

        Column(modifier = modifier) {
            Row(
                // SwiftUI `.disabled` (set here or on any ancestor) blocks expand/collapse.
                modifier = Modifier.fillMaxWidth()
                    .clickable(enabled = LocalActionUIEnabled.current, onClick = onToggle),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                M3Text(title, modifier = Modifier.weight(1f))
                DisclosureChevron(expanded)
            }
            if (expanded) {
                // The content is a VStack under the label, as SwiftUI lays it out (measured on iOS: 8 under
                // the label row, centered, 8 apart, not indented): the stack layout the VStack uses
                // (StackLayout.kt), as in GroupBox. One slot per child, as in VStack.
                val slots = if (element.template != null) emptyList()
                    else stackSlots(element.children.orEmpty(), liveGroupChildren())
                CompositionLocalProvider(LocalStackAxis provides StackAxis.Vertical) {
                    Layout(
                        // Offered no height limit: the content takes its own height, a Spacer its minimum and a
                        // flexible Color its ideal 10 (measured on iOS), not the room the group is offered.
                        modifier = Modifier.fillMaxWidth().padding(top = 8.dp)
                            .wrapContentHeight(align = Alignment.Top, unbounded = true),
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

/**
 * The native Material expand/collapse affordance: a downward chevron when
 * collapsed (tap to expand), rotated to point up when expanded. The `keyboard_arrow_down`
 * glyph comes from the Material Symbols font (the app's icon language) via
 * [ChromeSymbolIcon], tinted with the inherited content color so it follows
 * `foregroundStyle`; the up/down orientation is RTL-neutral.
 */
@Composable
private fun DisclosureChevron(expanded: Boolean) {
    ChromeSymbolIcon(
        name = "keyboard_arrow_down",
        contentDescription = null,
        modifier = Modifier.rotate(if (expanded) 180f else 0f),
    )
}
