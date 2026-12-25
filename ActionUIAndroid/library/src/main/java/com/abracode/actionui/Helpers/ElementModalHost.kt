package com.abracode.actionui.Helpers

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUICapability
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.LocalJSONContentOrigin
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalWindowModel
import com.abracode.actionui.Common.subElements
import com.abracode.actionui.Common.ViewModel

/**
 * Presents the **element-level** modal subviews - the `sheet` / `fullScreenCover`
 * keys any element may declare in JSON - the Android counterpart of the
 * `SheetModifierView` / `FullScreenCoverModifierView` wrappers Apple's
 * `View.swift` `applyModifiers` attaches (`ActionUI/Helpers/SheetHelper.swift`).
 * This is the primary authoring pattern for modals; the *window-level* host API
 * (`ActionUIModel.presentModal` -> [WindowModalHost]) remains the detached tier.
 *
 * **Why one window-level host instead of per-element wrappers.** SwiftUI's
 * `.sheet` is a view modifier, so Apple wraps each carrier view. In Compose a
 * `ModalBottomSheet` / `Dialog` is a window-scoped overlay no matter where it is
 * composed, so wrapping at each of the ~20 container child-loop call sites would buy
 * nothing. Instead `ActionUI.RenderWindow` places a single [ElementModalsHost]
 * beside [WindowDialogHost] / [WindowModalHost]; it walks the JSON once
 * ([collectModalCarriers], pure and testable) and observes every carrier's
 * presentation state. A bonus over per-element composition: a carrier inside a
 * lazy container that is scrolled out of composition can still present.
 * A LoadableView places one more for the content it loads (that content is not in
 * the window's JSON), under the loaded content's origin; while it is scrolled out
 * of composition its sheets do not present. When several hosts see one carrier
 * model (two LoadableViews showing one JSON share its models), the first to claim
 * it ([com.abracode.actionui.Common.ViewModel.modalPresenter]) presents.
 *
 * **Presentation state - Apple contract, key for key.** A carrier element's
 * [com.abracode.actionui.Common.ViewModel] holds `states["sheetVisible"]` /
 * `states["fullScreenCoverVisible"]` (Booleans, Compose snapshot state). They
 * flip true from a `Button` tap when the Button itself carries the subview
 * (`Views/Button.kt`, mirroring `Button.swift`), or from the host via
 * `ActionUIModel.setElementState(viewID, "sheetVisible", true)`. Dismissal:
 * scrim tap / swipe-down for the sheet, back press for the cover (as on iOS a
 * cover has no swipe-to-dismiss), or the host setting the state false.
 * `sheetOnDismissActionID` / `fullScreenCoverOnDismissActionID` fire on the
 * visible -> hidden transition, so user and programmatic dismissals both report,
 * like SwiftUI's `onDismiss`.
 *
 * Style mapping (native-first, same as [WindowModalHost]): `sheet` -> Material3
 * [ModalBottomSheet]; `fullScreenCover` -> a full-screen [Dialog]
 * (`usePlatformDefaultWidth = false` + a fill-size [Surface]).
 *
 * A `sheet` declared inside a `template` repeater is not walked here: template
 * elements have no registered [com.abracode.actionui.Common.ViewModel]; a row's
 * carrier presents its own, in place (RowModalCarrier.kt). A `popover` is
 * presented in place, by its carrier (PopoverHelper.kt).
 */
@Composable
fun ElementModalsHost(root: ActionUIElement) {
    val windowModel = LocalWindowModel.current
    // Again when an AdaptiveView shows another layout.
    val carriers by remember(root, windowModel) {
        derivedStateOf { collectModalCarriers(root) { windowModel?.viewModels?.get(it.id)?.layoutInUse } }
    }
    if (carriers.isEmpty()) return
    // A less-trusted window JSON (from a server, or from a file outside the app's
    // resources) presents no sheet or cover of its own over the window.
    if (!ActionUIModel.allows(ActionUICapability.PresentModal, LocalJSONContentOrigin.current)) {
        val logger = LocalActionUILogger.current
        LaunchedEffect(carriers) {
            carriers.forEach {
                logger.log("Not presenting a sheet or cover for element ${it.id}: the trust policy refuses it", LoggerLevel.warning)
            }
        }
        return
    }
    // By id: a carrier in two layouts of an AdaptiveView is one, and its open sheet stays open.
    carriers.forEach { carrier -> key(carrier.id) { ElementModal(carrier) } }
}

/** The `states` key gating an element-level sheet; Apple's `SheetHelper.swift` key. */
const val SHEET_VISIBLE_STATE_KEY = "sheetVisible"

/** The `states` key gating an element-level full-screen cover (Apple parity). */
const val FULL_SCREEN_COVER_VISIBLE_STATE_KEY = "fullScreenCoverVisible"

/** The property with the action of a dismissal, by the `states` key. A popover has none. */
internal val DISMISS_ACTION_KEYS = mapOf(
    SHEET_VISIBLE_STATE_KEY to "sheetOnDismissActionID",
    FULL_SCREEN_COVER_VISIBLE_STATE_KEY to "fullScreenCoverOnDismissActionID",
)

/**
 * Walks the JSON and returns every element carrying a `sheet` or
 * `fullScreenCover` subview, in tree order. Traverses [subElements], so modal
 * content is itself walked (a sheet may open from inside a sheet) while
 * `template` stays excluded by design. Of an AdaptiveView, only the layout in use counts, by its place,
 * which [layoutInUse] tells.
 */
internal fun collectModalCarriers(
    root: ActionUIElement,
    layoutInUse: (ActionUIElement) -> Int? = { null },
): List<ActionUIElement> = buildList {
    fun walk(element: ActionUIElement) {
        if (element.sheet != null || element.fullScreenCover != null) add(element)
        element.subElements(layouts = false).forEach { walk(it) }
        if (!element.layouts.isNullOrEmpty()) {
            layoutInUse(element)?.let { element.layouts.getOrNull(it)?.content }?.let { walk(it) }
        }
    }
    walk(root)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ElementModal(element: ActionUIElement) {
    val windowModel = LocalWindowModel.current ?: return
    val carrierModel = windowModel.viewModels[element.id] ?: return
    // One host presents a model's modals: the first to claim it. Another host seeing the same model (a second
    // LoadableView showing the same JSON, template rows sharing ids) presents nothing until the claim is let go.
    val claim = remember { Any() }
    val presenter = carrierModel.modalPresenter
    SideEffect { if (carrierModel.modalPresenter == null) carrierModel.modalPresenter = claim }
    DisposableEffect(carrierModel) {
        onDispose { if (carrierModel.modalPresenter === claim) carrierModel.modalPresenter = null }
    }
    if (presenter != null && presenter !== claim) return
    ElementModalContent(element, carrierModel, row = null)
}

/**
 * Presents [element]'s sheet and full-screen cover from the shown flags in [carrierModel]. [row] is the template
 * row the carrier is in (its dismiss actions name the container and the row), or null.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ElementModalContent(element: ActionUIElement, carrierModel: ViewModel, row: TemplateContext?) {
    val logger = LocalActionUILogger.current

    element.sheet?.let { sheetElement ->
        val visible = carrierModel.states[SHEET_VISIBLE_STATE_KEY] as? Boolean ?: false
        FireOnDismiss(visible, element, SHEET_VISIBLE_STATE_KEY, row)
        if (visible) {
            // Open at the content's height: a short sheet stays short, and a long one is not cut at half height.
            ModalBottomSheet(
                onDismissRequest = { carrierModel.states[SHEET_VISIBLE_STATE_KEY] = false },
                sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            ) {
                ProvideModalEnvironment(carrierModel.modalEnvironment) {
                    ClearPersistentToolbarItems { ElementContent(sheetElement, logger) }
                }
            }
        }
    }

    element.fullScreenCover?.let { coverElement ->
        val visible = carrierModel.states[FULL_SCREEN_COVER_VISIBLE_STATE_KEY] as? Boolean ?: false
        FireOnDismiss(visible, element, FULL_SCREEN_COVER_VISIBLE_STATE_KEY, row)
        if (visible) {
            Dialog(
                onDismissRequest = { carrierModel.states[FULL_SCREEN_COVER_VISIBLE_STATE_KEY] = false },
                properties = DialogProperties(usePlatformDefaultWidth = false),
            ) {
                Surface(Modifier.fillMaxSize()) {
                    ProvideModalEnvironment(carrierModel.modalEnvironment) {
                        ClearPersistentToolbarItems { ElementContent(coverElement, logger) }
                    }
                }
            }
        }
    }
}

/**
 * Fires the carrier's on-dismiss action on the visible -> hidden transition.
 * Watching the transition (rather than hooking only `onDismissRequest`) makes a
 * host-side `setElementState(..., false)` report too, like SwiftUI `onDismiss`.
 * In a template row it names the container and the row, as the row's actionID does.
 * A sheet that closes because an AdaptiveView leaves its layout is gone from here before that:
 * [com.abracode.actionui.Common.WindowModel.useLayout] reports it.
 */
@Composable
private fun FireOnDismiss(visible: Boolean, element: ActionUIElement, stateKey: String, row: TemplateContext?) {
    val actionID = element.properties?.stringProperty(DISMISS_ACTION_KEYS.getValue(stateKey))
    val dispatch = rememberActionDispatch()
    var wasVisible by remember { mutableStateOf(visible) }
    LaunchedEffect(visible) {
        if (wasVisible && !visible && actionID != null) {
            dispatch.fire(actionID, viewID = row?.parentID ?: element.id, viewPartID = row?.rowIndex ?: 0)
        }
        wasVisible = visible
    }
}
