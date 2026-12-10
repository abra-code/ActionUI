package com.abracode.actionui.Helpers

import androidx.compose.runtime.LaunchedEffect
import com.abracode.actionui.Common.LocalJSONContentOrigin
import com.abracode.actionui.Common.ActionUICapability
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupPositionProvider
import androidx.compose.ui.window.PopupProperties
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalWindowModel
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.actionui.Common.applyOuterProperties
import kotlinx.serialization.json.JsonObject

/**
 * The element-level `popover` subview - the anchored counterpart of the
 * `sheet` / `fullScreenCover` modals in `ElementModalHost.kt` and the Android
 * mirror of Apple's `PopoverModifierView` (`ActionUI/Helpers/PopoverHelper.swift`).
 *
 * **Why this one is composed at the carrier, not in a window-level host.**
 * Unlike a sheet or a dialog, a popover is *anchored*: it positions against the
 * carrier's on-screen bounds. A Compose [Popup] anchors to the layout node it
 * is composed in - the same mechanism `DropdownMenu` uses - so the wrap must
 * happen where the carrier is built. `BuildViewWithModifiers`
 * (`ViewModifierHelper.kt`, which every container
 * child loop calls instead of `BuildView`) routes any element declaring a
 * `popover` subview through [BuildViewWithPopover]; the popover wrap is
 * outermost - its `Box` is the anchor node - and the carrier continues through
 * the decoration path (`BuildViewWithDecorations`) inside it. (`template` content keeps calling
 * `BuildView` directly - per-row instances have no registered ViewModel to
 * hold presentation state, same exclusion as the modals.)
 *
 * **Presentation state - Apple contract, key for key.** The carrier's
 * `states["popoverVisible"]` drives visibility. A tap on a non-`Button` carrier
 * toggles it (Apple's `addTapGesture: element.type != "Button"`); a `Button`
 * carrier toggles in its own `onClick` (`Views/Button.kt`), so no gesture is
 * added that could double-fire. `popoverActionID` fires when the popover is
 * *shown* (either path); hosts can also drive both directions via
 * `ActionUIModel.setElementState(viewID, "popoverVisible", ...)`. Outside-tap
 * and back-press dismiss (the popup is focusable), like tapping outside an
 * iOS popover.
 *
 * **Placement.** `popoverArrowEdge` names the *anchor's* edge the arrow
 * attaches to (SwiftUI's `arrowEdge`), so the surface sits on that side of the
 * carrier: `top` -> above it, `bottom` -> below, `leading`/`trailing` ->
 * beside it (layout-direction aware), centered on the cross axis and clamped
 * to the window ([popoverPosition], pure and unit-tested). Divergence: no arrow -
 * Android's anchored surfaces (menus, autocomplete) draw none, so the popover
 * is an elevated Material shape like a `DropdownMenu` container.
 */
@Composable
internal fun ActionUIViewConstruction.BuildViewWithPopover(
    element: ActionUIElement,
    modifier: Modifier,
    animator: ElementAnimator? = null,
    outer: Boolean,
    content: WrappedContent,
) {
    val logger = LocalActionUILogger.current
    val popoverElement = element.popover ?: run {
        // Defensive: BuildViewWithModifiers only routes here for a popover carrier.
        content(modifier.outerPropertiesIf(outer, element.properties, logger, animator))
        return
    }

    // Less-trusted content presents no popover of its own over the window: the carrier draws
    // plain, with no tap to show it, as on Apple.
    if (!ActionUIModel.allows(ActionUICapability.PresentModal, LocalJSONContentOrigin.current)) {
        LaunchedEffect(element.id) {
            logger.log("Not presenting a popover for element ${element.id}: the trust policy refuses it", LoggerLevel.warning)
        }
        content(modifier.outerPropertiesIf(outer, element.properties, logger, animator))
        return
    }

    // In a template row the flag is in the row's carrier model (RowModalCarrier.kt).
    val carrierModel = carrierModel(element)
    if (carrierModel == null) {
        // No model (no window, or an unregistered context) means no state to hold
        // the presentation flag; render the carrier plain.
        logger.log(
            "Popover on element id ${element.id} has no registered state; ignoring the subview.",
            LoggerLevel.warning,
        )
        content(modifier.outerPropertiesIf(outer, element.properties, logger, animator))
        return
    }

    val popoverActionID = element.properties?.stringProperty("popoverActionID")
    val dispatch = rememberActionDispatch()
    val arrowEdge = parsePopoverArrowEdge(element.properties, logger)
    // In a template row the popover action names the container and the row, as the row's actionID does.
    val row = LocalTemplateContext.current

    fun toggle() {
        val willShow = !(carrierModel.states[POPOVER_VISIBLE_STATE_KEY] as? Boolean ?: false)
        carrierModel.states[POPOVER_VISIBLE_STATE_KEY] = willShow
        if (willShow && popoverActionID != null) {
            dispatch.fire(popoverActionID, viewID = row?.parentID ?: element.id, viewPartID = row?.rowIndex ?: 0)
        }
    }

    // Non-Button carriers toggle on tap; pointerInput (not clickable) so there
    // is no ripple, matching SwiftUI's onTapGesture. A Button consumes its own
    // taps anyway and toggles in onClick.
    val tapModifier = if (element.type != "Button" && LocalActionUIEnabled.current) {
        Modifier.pointerInput(element.id, dispatch) { detectTapGestures { toggle() } }
    } else {
        Modifier
    }

    // The Box is the anchor node: the parent data and the outer property half
    // move onto it (so weight/align still face the real parent layout, and the
    // anchor bounds track the carrier's transforms) and the Popup anchors to
    // its bounds. The carrier continues through the decoration path inside,
    // which applies the inner half.
    // A ControlGroup segment is stretched to its row's height through the anchor (ControlGroup.kt).
    Box(modifier.outerPropertiesIf(outer, element.properties, logger, animator).then(tapModifier),
        propagateMinConstraints = LocalControlGroupSegment.current != null) {
        content(Modifier)
        val visible = carrierModel.states[POPOVER_VISIBLE_STATE_KEY] as? Boolean ?: false
        if (visible) {
            Popup(
                popupPositionProvider = remember(arrowEdge) { PopoverPositionProvider(arrowEdge) },
                onDismissRequest = { carrierModel.states[POPOVER_VISIBLE_STATE_KEY] = false },
                properties = PopupProperties(focusable = true),
            ) {
                Surface(
                    shape = MaterialTheme.shapes.medium,
                    tonalElevation = 3.dp,
                    shadowElevation = 3.dp,
                ) {
                    ProvideModalEnvironment(carrierModel.modalEnvironment) {
                        ClearPersistentToolbarItems { ElementContent(popoverElement, logger) }
                    }
                }
            }
        }
    }
}

/** The `states` key gating an element-level popover; Apple's `PopoverHelper.swift` key. */
const val POPOVER_VISIBLE_STATE_KEY = "popoverVisible"

/** The anchor edge the (conceptual) arrow attaches to - SwiftUI's `arrowEdge` vocabulary. */
internal enum class PopoverEdge { TOP, BOTTOM, LEADING, TRAILING }

/**
 * Parses `popoverArrowEdge` with Apple's validation behavior: an unrecognized
 * value warns and falls back to `top` (the SwiftUI default).
 */
internal fun parsePopoverArrowEdge(properties: JsonObject?, logger: ActionUILogger?): PopoverEdge {
    val raw = properties?.stringProperty("popoverArrowEdge") ?: return PopoverEdge.TOP
    return when (raw.lowercase()) {
        "top" -> PopoverEdge.TOP
        "bottom" -> PopoverEdge.BOTTOM
        "leading" -> PopoverEdge.LEADING
        "trailing" -> PopoverEdge.TRAILING
        else -> {
            logger?.log(
                "Invalid popoverArrowEdge '$raw'; expected one of [top, bottom, leading, trailing], defaulting to 'top'",
                LoggerLevel.warning,
            )
            PopoverEdge.TOP
        }
    }
}

/** Positions the popup per [popoverPosition]; the [PopupPositionProvider] shim. */
internal class PopoverPositionProvider(private val edge: PopoverEdge) : PopupPositionProvider {
    override fun calculatePosition(
        anchorBounds: IntRect,
        windowSize: IntSize,
        layoutDirection: LayoutDirection,
        popupContentSize: IntSize,
    ): IntOffset = popoverPosition(anchorBounds, windowSize, layoutDirection, popupContentSize, edge)
}

/**
 * The popover's window position for an anchor and arrow edge. The edge names
 * the anchor's side the arrow attaches to, so the popover lands on *that*
 * side: `top` -> above the anchor, `bottom` -> below, `leading` -> before it
 * in the layout direction, `trailing` -> after it. Centered on the cross axis,
 * then clamped into the window (an off-screen popover slides in rather than
 * clipping). When the preferred side has no room and the opposite side has, the
 * popover opens on the opposite side, as UIKit's popovers and Android's menus do.
 */
internal fun popoverPosition(
    anchorBounds: IntRect,
    windowSize: IntSize,
    layoutDirection: LayoutDirection,
    popupSize: IntSize,
    edge: PopoverEdge,
): IntOffset {
    val ltr = layoutDirection == LayoutDirection.Ltr
    val preferred = when (edge) {
        PopoverEdge.LEADING -> if (ltr) PopoverEdge.LEADING else PopoverEdge.TRAILING
        PopoverEdge.TRAILING -> if (ltr) PopoverEdge.TRAILING else PopoverEdge.LEADING
        else -> edge
    }
    // Room on each side of the anchor (LEADING is the left side here, TRAILING the right).
    fun fits(side: PopoverEdge): Boolean = when (side) {
        PopoverEdge.TOP -> anchorBounds.top >= popupSize.height
        PopoverEdge.BOTTOM -> windowSize.height - anchorBounds.bottom >= popupSize.height
        PopoverEdge.LEADING -> anchorBounds.left >= popupSize.width
        PopoverEdge.TRAILING -> windowSize.width - anchorBounds.right >= popupSize.width
    }
    val opposite = when (preferred) {
        PopoverEdge.TOP -> PopoverEdge.BOTTOM
        PopoverEdge.BOTTOM -> PopoverEdge.TOP
        PopoverEdge.LEADING -> PopoverEdge.TRAILING
        PopoverEdge.TRAILING -> PopoverEdge.LEADING
    }
    // No room on the preferred side but room on the other: the popover opens there, so it does not cover its
    // anchor (a top-bar button's popover opens below it, as on iOS).
    val resolved = if (!fits(preferred) && fits(opposite)) opposite else preferred
    val centeredX = anchorBounds.left + (anchorBounds.width - popupSize.width) / 2
    val centeredY = anchorBounds.top + (anchorBounds.height - popupSize.height) / 2
    val (x, y) = when (resolved) {
        PopoverEdge.TOP -> centeredX to anchorBounds.top - popupSize.height
        PopoverEdge.BOTTOM -> centeredX to anchorBounds.bottom
        PopoverEdge.LEADING -> anchorBounds.left - popupSize.width to centeredY
        PopoverEdge.TRAILING -> anchorBounds.right to centeredY
    }
    return IntOffset(
        x.coerceIn(0, maxOf(0, windowSize.width - popupSize.width)),
        y.coerceIn(0, maxOf(0, windowSize.height - popupSize.height)),
    )
}
