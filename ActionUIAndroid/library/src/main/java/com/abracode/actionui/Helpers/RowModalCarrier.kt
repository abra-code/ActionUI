package com.abracode.actionui.Helpers

import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUICapability
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.LocalJSONContentOrigin
import com.abracode.actionui.Common.LocalWindowModel
import com.abracode.actionui.Common.ViewModel

/*
 * A sheet, full-screen cover or popover carried by an element in a `template` row.
 *
 * Template elements have no view model in the window (WindowModel registers none for them), so a row's
 * carrier gets one of its own, remembered in the row's composition at (container, row index, carrier): it
 * holds the shown flags that the tap (presentButtonModals, PopoverHelper) writes and the presenters read.
 * Rows are composed by index, so the model outlives a change of the row's data. Like the Apple renderer:
 * - an open modal stays open while the container composes again (another row changes);
 * - it closes when the host gives its row other data, but not when the row's own control writes the row
 *   (a row-bound Toggle in the row's sheet: TemplateHelper.writeRowCell records the write);
 * - it goes away with its row (the model leaves composition with it);
 * - its actions name the container and the row.
 * The sheet and cover are presented in place, in the row (ElementModalContent); the popover, as everywhere,
 * by its carrier (PopoverHelper). Their content is the row's substituted subview, composed with the row's
 * context. The host cannot open a row's modal (rows have no ids).
 */

/** The model a carrier in a template row keeps its shown flags in, for that carrier only. */
internal class RowCarrier(val elementID: Int, val model: ViewModel)

/** The innermost template-row carrier around; a carrier reads it only when it names its own id. */
internal val LocalRowCarrier = staticCompositionLocalOf<RowCarrier?> { null }

private class RowCarrierHolder(val model: ViewModel, var row: List<String>)

internal val PRESENTATION_FLAGS = listOf(SHEET_VISIBLE_STATE_KEY, FULL_SCREEN_COVER_VISIBLE_STATE_KEY, POPOVER_VISIBLE_STATE_KEY)

/** Whether [element] carries a sheet, full-screen cover or popover. */
internal fun ActionUIElement.carriesModal(): Boolean = sheet != null || fullScreenCover != null || popover != null

/**
 * The shown-flag model of [element] when it is a modal carrier in a template row, else null. Call it where the
 * carrier is composed, before its own environment is provided, and pass the result to [RowModalCarrier].
 */
@Composable
internal fun rememberRowCarrierModel(element: ActionUIElement): ViewModel? {
    val row = LocalTemplateContext.current ?: return null
    if (!element.carriesModal()) return null
    // An element with a view model in the window is not a template element, though it sits in a row: content a
    // LoadableView in the row loaded. Its flags stay in that model, where the host reads and sets them.
    val windowModel = LocalWindowModel.current
    if (windowModel?.viewModels?.get(element.id) != null) return null
    val holder = remember(row.parentID, row.rowIndex, element.id) { RowCarrierHolder(ViewModel(), row.row) }
    val container = windowModel?.viewModels?.get(row.parentID)
    SideEffect {
        if (holder.row != row.row) {
            // The row shows other data: a modal opened for the old data closes, unless the row's own control
            // wrote it: that very change, from the data this modal was shown for (the record outlives the write, so
            // a later host change to the same data is not taken for it).
            val ownWrite = container?.lastRowWrite == ViewModel.RowWrite(row.rowIndex, holder.row, row.row)
            holder.row = row.row
            if (!ownWrite) PRESENTATION_FLAGS.forEach { holder.model.states.remove(it) }
        }
    }
    return holder.model
}

/**
 * Gives [content] the row carrier [model] (from [rememberRowCarrierModel]) and presents the carrier's sheet and
 * cover in place. With no model (not a carrier in a row) it is [content] alone.
 */
@Composable
internal fun RowModalCarrier(element: ActionUIElement, model: ViewModel?, content: @Composable () -> Unit) {
    if (model == null) {
        content()
        return
    }
    val carrier = remember(element.id, model) { RowCarrier(element.id, model) }
    CompositionLocalProvider(LocalRowCarrier provides carrier) { content() }
    if ((element.sheet != null || element.fullScreenCover != null) &&
        ActionUIModel.allows(ActionUICapability.PresentModal, LocalJSONContentOrigin.current)
    ) {
        ElementModalContent(element, model, LocalTemplateContext.current)
    }
}

/**
 * The model holding [element]'s shown flags: in a template row its row carrier model, else its view model in the
 * window; null when it has neither.
 */
@Composable
internal fun carrierModel(element: ActionUIElement): ViewModel? =
    LocalRowCarrier.current?.takeIf { it.elementID == element.id }?.model
        ?: LocalWindowModel.current?.viewModels?.get(element.id)
