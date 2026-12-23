package com.abracode.actionui.Views

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.ContainerShape
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.buildChildModifier
import com.abracode.actionui.Common.expandsAlong
import com.abracode.actionui.Common.isMenuPicker
import com.abracode.actionui.Helpers.BuildViewWithModifiers
import com.abracode.actionui.Helpers.LocalActionUIInputEnabled
import com.abracode.actionui.Helpers.LocalSwipeRowPadding
import com.abracode.actionui.Helpers.ProvideTextStyleEnvironment
import com.abracode.actionui.Helpers.applyScrollContentBackground
import com.abracode.actionui.Helpers.boundHeightIfUnbounded
import com.abracode.actionui.Helpers.rememberPlainScrollRegistration
import kotlinx.serialization.json.JsonObject

/**
 * Grouped form layout. Mirror of the Apple `Form` element
 * (`ActionUI/Views/Form.swift`), which wraps `SwiftUI.Form` - a vertically grouped
 * list of controls (typically `Section`s, `TextField`s, `Toggle`s, `Picker`s).
 *
 * **Rendered as a Material settings list** (the Android Settings app's convention;
 * the owner's choice over iOS's inset grouped cards): each child is a full-width
 * row ([FormRow]: 16 dp side padding, at least 56 dp tall, content vertically
 * centered), consecutive rows are separated by dividers, and a `Section` is a group
 * of such rows under a header in the accent color ([Section], which reads
 * [LocalInForm]). A labeled control in a row (Toggle, Stepper, DatePicker, menu
 * Picker) is given the row's width, so its label sits leading and its control
 * trailing (Helpers/LabeledControlRow.kt); a control that takes the room it is
 * offered (a TextField) fills the row. A `Spacer` child is an empty row, as on iOS
 * (not a flexible gap as in [VStack]).
 *
 * **Scrolling.** As SwiftUI's `Form`, it scrolls its rows when they are taller than the height it is offered
 * (a long form in a sheet), and hugs them otherwise. Inside another vertical scroller, which offers no height, it
 * is as tall as its rows and that scroller scrolls them ([UNBOUNDED_FORM_HEIGHT]).
 */
object Form : ActionUIViewConstruction {

    override val insertableContainers = mapOf("children" to ContainerShape.FLAT)

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        val logger = LocalActionUILogger.current
        // A hidden Form takes no touch, so it does not scroll either (see ScrollView).
        val scroll = rememberScrollState()
        val scrolls = LocalActionUIInputEnabled.current
        val reader = rememberPlainScrollRegistration(verticalState = scroll.takeIf { scrolls }, horizontalState = null)
        val rows = modifier.applyScrollContentBackground(element.properties, logger).then(reader)
        Column(modifier = if (scrolls) rows.boundHeightIfUnbounded(UNBOUNDED_FORM_HEIGHT).verticalScroll(scroll) else rows) {
            FormRows(element.children.orEmpty(), logger) { child ->
                val builder = ActionUIRegistry.lookup(child.type) ?: return@FormRows
                // A Section is a group of rows of its own (Section.kt reads LocalInForm). Its rows are this Form's,
                // not those of a List whose Section this Form is in (in the Section's overlay or sheet, say).
                CompositionLocalProvider(LocalInForm provides true, LocalListChildSelection provides null) {
                    ProvideTextStyleEnvironment(child.properties, logger) {
                        builder.BuildViewWithModifiers(child, buildChildModifier(child.properties, logger))
                    }
                }
            }
        }
    }
}

/** True for the direct children of a Form: a Section there is a settings-list group ([Section]). */
internal val LocalInForm = staticCompositionLocalOf { false }

/** The least height of a Form row: a Material one-line list item with a control. */
internal val FORM_ROW_MIN_HEIGHT = 56.dp

/** A Form row's side padding: a Material list item's. */
internal val FORM_ROW_PADDING = 16.dp

/** A Form row's padding above and below its content: a Material list item's. */
internal val FORM_ROW_VERTICAL_PADDING = 8.dp

/** Labeled controls a Form row hands its width to, so the label sits leading and the control trailing. */
private val FORM_ROW_SPREAD_TYPES = setOf("Toggle", "Stepper", "DatePicker", "Picker", "LabeledContent")

/**
 * Lays out [children] as Form rows in a Column: each child a [FormRow], with no dividers between them (the
 * Material 3 settings list; owner, 2026-12-03). A child's own `weight` and `align` (buildChildModifier) go on
 * its row. A `Spacer` is an empty row, as on iOS. A `Section` is no row:
 * [section] builds it (its own group of rows); nor is a `DisclosureGroup`, whose title and shown children are rows
 * of their own (DisclosureGroup.kt). [indent] moves the rows' content in from the leading edge: a
 * DisclosureGroup's children are indented. With a [selection] (a Section's rows in a List with an actionID,
 * List.kt) each row is selectable by its child's id, and so are a DisclosureGroup's title and rows among them.
 */
@Composable
internal fun ColumnScope.FormRows(
    children: List<ActionUIElement>,
    logger: ActionUILogger,
    indent: Dp = 0.dp,
    selection: ListChildSelection? = null,
    section: @Composable (ActionUIElement) -> Unit,
) {
    // Each child of a Group is a row of its own, as on iOS ([rowSlots]); a copy is sorted by the view it stands for.
    rowSlots(children).forEach { child ->
        val builder = ActionUIRegistry.lookup(child.type) ?: return@forEach
        when (slotLeaf(child).type) {
            // No row: an EmptyView.
            "EmptyView" -> Unit
            "Section" -> section(child)
            // No row either: its title is a row, and so is each child it shows (DisclosureGroup.kt). One a Group
            // template makes is not selectable: its rows share the template's ids ([selectableChildID]).
            "DisclosureGroup" -> CompositionLocalProvider(
                LocalDisclosureRows provides DisclosureRows(indent, selection?.takeIf { selectableChildID(child) != 0 }),
            ) {
                ProvideTextStyleEnvironment(child.properties, logger) {
                    builder.BuildViewWithModifiers(child, buildChildModifier(child.properties, logger))
                }
            }
            // Any other child is a row; a Spacer an empty one, as on iOS (form-spacer-row, form-section-spacer,
            // disclosure-form-spacer), sized by its own frame or padding as any row's content. As a weight it took the
            // Form's remaining height, and in a Section or a DisclosureGroup pushed the Form's later rows out.
            else -> SelectableChildRow(selection, selectableChildID(child)) {
                FormRow(child, buildChildModifier(child.properties, logger), indent) {
                    ProvideTextStyleEnvironment(child.properties, logger) {
                        builder.BuildViewWithModifiers(child, if (formRowFills(child)) Modifier.fillMaxWidth() else Modifier)
                    }
                }
            }
        }
    }
}

/**
 * Whether a Form row hands its width to [child]: a labeled control, or one that takes the room it is offered.
 * Not a child with its own `width` or `maxWidth` frame: that frame sizes it (a fill handed from outside
 * overrode it - a Toggle framed 200 wide was as wide as the row, a TextField capped at 200 too).
 */
internal fun formRowFills(child: ActionUIElement): Boolean {
    val frame = child.properties?.get("frame") as? JsonObject
    if (frame?.get("width") != null || frame?.get("maxWidth") != null) return false
    // A Group's copy for one of its children ([rowSlots]): the row of that child, a Toggle's spread as any Toggle's.
    (child.children as? GroupSlotChildren)?.firstOrNull()?.let { return formRowFills(it) }
    return child.type in FORM_ROW_SPREAD_TYPES || expandsAlong(child, horizontal = true, stackHorizontal = null)
}

/**
 * The row of a Form or a List holding [child], the element [content] builds (null for a List's one-column data
 * row or a DisclosureGroup's title, whose swipe actions are not this row's): full width (after [modifier], the child's own weight and align), at
 * least [FORM_ROW_MIN_HEIGHT] tall, [FORM_ROW_PADDING] at the sides and [FORM_ROW_VERTICAL_PADDING] above
 * and below, its content vertically centered at the leading edge (the content's own modifier decides whether
 * it fills it), [indent] more at the leading side. A menu Picker draws its own 8 dp padding inside its clickable area, so its row's side padding
 * is 8 less: its title and chevron line up with the other rows' content.
 */
@Composable
internal fun FormRow(child: ActionUIElement?, modifier: Modifier = Modifier, indent: Dp = 0.dp, content: @Composable () -> Unit) {
    // A Group's copy for one of its children ([rowSlots]) is the row of that child.
    val leaf = child?.let(::slotLeaf)
    val side = if (leaf?.type == "Picker" && isMenuPicker(leaf)) FORM_ROW_PADDING - 8.dp else FORM_ROW_PADDING
    val padding = PaddingValues(start = side + indent, end = side, top = FORM_ROW_VERTICAL_PADDING, bottom = FORM_ROW_VERTICAL_PADDING)
    // A row whose element has swipe actions: its insets go inside the swipe surface instead (LocalSwipeRowPadding),
    // so the surface and the revealed buttons span the row; the surface has the same 56 dp minimum height. Around
    // the surface, the row box made the row 72 tall and the buttons stopped 16 dp short of its trailing edge.
    if (!child?.swipeActions.isNullOrEmpty() || !leaf?.swipeActions.isNullOrEmpty()) {
        Box(modifier.fillMaxWidth()) {
            CompositionLocalProvider(LocalSwipeRowPadding provides padding, content = content)
        }
        return
    }
    Box(
        modifier = modifier
            .fillMaxWidth()
            .heightIn(min = FORM_ROW_MIN_HEIGHT)
            .padding(padding),
        contentAlignment = Alignment.CenterStart,
    ) {
        // Not a swipe row's insets: those stop at its own surface (a popover's content is built outside it).
        CompositionLocalProvider(LocalSwipeRowPadding provides null, content = content)
    }
}

/**
 * Taller than any form, and within what a layout constraint holds beside a screen's width: the height a Form is given
 * under an unbounded one, where Compose's own scroll modifier throws. The Form then hugs all of its rows.
 */
private val UNBOUNDED_FORM_HEIGHT = 20_000.dp
