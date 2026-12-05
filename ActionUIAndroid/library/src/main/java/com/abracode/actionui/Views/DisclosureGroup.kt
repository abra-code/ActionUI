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
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.abracode.actionui.Helpers.rememberActionDispatch
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUILogger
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
 * chevron) and, when expanded, the `children` laid out as a [VStack]'s (StackLayout.kt) right under
 * it: centered, 8 apart, not indented, as SwiftUI's DisclosureGroup lays them out on iOS. Template rows are
 * leading with no spacing, as on Apple. In a Form or a List each child is a row of its own, as on iOS: in a
 * Form the title and each child are Form rows, the children indented 20 dp; in a List the children are
 * leading, indented 20 dp, right under the title ([DisclosureRows]).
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

        // In a Form or a List: rows of their own (DisclosureRows). Not passed on to the content.
        val rows = LocalDisclosureRows.current
        CompositionLocalProvider(LocalDisclosureRows provides null) {
            if (rows?.inForm == true) {
                FormDisclosure(element, modifier, rows.indent, title, expanded, onToggle)
                return@CompositionLocalProvider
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
                    DisclosureContent(element, logger, inList = rows != null)
                }
            }
        }
    }

    /**
     * The expanded content under the title. As SwiftUI lays it out in a VStack (measured on iOS): the stack layout
     * the VStack uses (StackLayout.kt), right under the title row (28.5 tall on iOS, 28 here; disclosure-title-row), centered, 8 apart, not indented, as in GroupBox; one
     * slot per child, as in VStack. Template rows, and the children in a List ([inList]: rows of their own on iOS),
     * are leading with no spacing; in a List they are also indented [ROW_INDENT].
     */
    @Composable
    private fun DisclosureContent(element: ActionUIElement, logger: ActionUILogger, inList: Boolean) {
        val template = element.template
        val asRows = template != null || inList
        val slots = if (template != null) emptyList()
            else stackSlots(element.children.orEmpty(), liveGroupChildren())
        CompositionLocalProvider(LocalStackAxis provides StackAxis.Vertical) {
            Layout(
                // Offered no height limit: the content takes its own height, a Spacer its minimum and a
                // flexible Color its ideal 10 (measured on iOS), not the room the group is offered.
                modifier = Modifier.fillMaxWidth()
                    .padding(start = if (inList) ROW_INDENT else 0.dp)
                    .wrapContentHeight(align = Alignment.Top, unbounded = true),
                content = {
                    // Template (data-driven) mode wins over children, as on Apple.
                    if (template != null) {
                        templateRows(element.id).forEachIndexed { rowIndex, row ->
                            TemplateHelper.BuildTemplateRow(
                                template = template, row = row, parentID = element.id, rowIndex = rowIndex,
                            )
                        }
                    } else slots.forEach { child ->
                        val builder = ActionUIRegistry.lookup(child.type) ?: return@forEach
                        // A DisclosureGroup among the rows lays its own children out as rows too.
                        val nested = if (inList && child.type == "DisclosureGroup") DisclosureRows(inForm = false) else null
                        StackSlot(stackChildDataFor(child, horizontal = false)) {
                            CompositionLocalProvider(LocalDisclosureRows provides nested) {
                                ProvideTextStyleEnvironment(child.properties, logger) {
                                    builder.BuildViewWithModifiers(child, Modifier)
                                }
                            }
                        }
                    }
                },
                measurePolicy = stackMeasurePolicy(
                    horizontal = false,
                    spacing = if (asRows) 0.dp else DEFAULT_STACK_SPACING,
                    isDefaultSpacing = !asRows,
                    verticalAlignment = null,
                    horizontalAlignment = if (asRows) Alignment.Start else Alignment.CenterHorizontally,
                ),
            )
        }
    }

    /**
     * In a Form (the Material settings list, Form.kt): the title is a Form row, the whole row tappable, and each
     * child shown is a Form row of its own, indented [ROW_INDENT] more than the title, as iOS indents them under
     * it. The rows are [FormRows], so a Section and a nested DisclosureGroup are what they are there; a Spacer
     * is an empty row, as on iOS (disclosure-form-spacer).
     */
    @Composable
    private fun FormDisclosure(
        element: ActionUIElement,
        modifier: Modifier,
        indent: Dp,
        title: String,
        expanded: Boolean,
        onToggle: () -> Unit,
    ) {
        val logger = LocalActionUILogger.current
        Column(modifier = modifier.fillMaxWidth()) {
            FormRow(element, Modifier.clickable(enabled = LocalActionUIEnabled.current, onClick = onToggle), indent) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    M3Text(title, modifier = Modifier.weight(1f))
                    DisclosureChevron(expanded)
                }
            }
            if (!expanded) return@Column
            val template = element.template
            if (template != null) {
                templateRows(element.id).forEachIndexed { rowIndex, row ->
                    FormRow(template, indent = indent + ROW_INDENT) {
                        TemplateHelper.BuildTemplateRow(
                            template = template, row = row, parentID = element.id, rowIndex = rowIndex,
                            baseModifier = if (formRowFills(template)) Modifier.fillMaxWidth() else Modifier,
                        )
                    }
                }
            } else {
                // Offered no height limit, as the content in a VStack (DisclosureContent): a child with a weight among
                // the rows takes its minimum, not the Form's remaining room. (A Spacer is an empty row, FormRows.)
                Column(Modifier.fillMaxWidth().wrapContentHeight(align = Alignment.Top, unbounded = true)) {
                    FormRows(element.children.orEmpty(), logger, indent = indent + ROW_INDENT) { section ->
                        // A Section among the rows is one row, drawn as a Section outside a Form, as in a Form's Section.
                        FormRow(section, indent = indent + ROW_INDENT) {
                            val builder = ActionUIRegistry.lookup(section.type) ?: return@FormRow
                            ProvideTextStyleEnvironment(section.properties, logger) {
                                builder.BuildViewWithModifiers(section, Modifier.fillMaxWidth())
                            }
                        }
                    }
                }
            }
        }
    }

    /** How far a DisclosureGroup's rows are indented under its title in a Form or a List: iOS's 20 points. */
    private val ROW_INDENT = 20.dp
}

/**
 * Set for a DisclosureGroup that is a row of a Form ([inForm]; [indent]: how far its title row's content is in
 * from the row's own) or of a List: its title and each child it shows are rows of their own, as on iOS, not one
 * row holding a VStack. Null elsewhere, and for the group's own content.
 */
internal data class DisclosureRows(val inForm: Boolean, val indent: Dp = 0.dp)

internal val LocalDisclosureRows = staticCompositionLocalOf<DisclosureRows?> { null }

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
