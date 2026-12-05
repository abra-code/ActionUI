package com.abracode.actionui.Helpers

import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.HorizontalDivider
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.onLongClick
import androidx.compose.ui.semantics.semantics
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.applyOuterProperties
import com.abracode.actionui.Views.MenuChild

/**
 * The `contextMenu` modifier - the Android mirror of Apple's `.contextMenu`
 * (`View.swift` applyModifiers, `Helpers/ContextMenuHelper.swift`).
 *
 * **Why two subview slots, not a property array.** SwiftUI's
 * `.contextMenu(menuItems:preview:)` is itself two ViewBuilders: a menu of action
 * items, and an optional arbitrary "preview" card. ActionUI models it the same way -
 * `contextMenu` is an array subview of real menu-item elements (Button / Divider /
 * Section, each carrying its own title / systemImage / role / actionID) and
 * `contextMenuPreview` is an optional single arbitrary subview. Real element subtrees
 * let a designer place any views (an Image preview, an HStack of items), not buttons
 * synthesized from a flat descriptor array.
 *
 * **Trigger is the platform idiom, not a port.** Apple opens on a long-press (iOS) /
 * right-click (macOS); the Android idiom is a long-press that floats a Material
 * [DropdownMenu] anchored to the element ([contextMenuLongPress]). The
 * action items reuse `Menu`'s [MenuChild] interpretation (a Button becomes a native
 * `DropdownMenuItem`); the preview - which on iOS lifts above the menu - has no native
 * Android equivalent, so its subtree renders as a block atop the menu ([ElementContent]),
 * the platform-idiom adaptation.
 */
@Composable
internal fun ActionUIViewConstruction.BuildViewWithContextMenu(
    element: ActionUIElement,
    modifier: Modifier,
    animator: ElementAnimator?,
    outer: Boolean,
    content: WrappedContent,
) {
    val logger = LocalActionUILogger.current
    val items = element.contextMenu.orEmpty()
    val preview = element.contextMenuPreview
    var expanded by remember { mutableStateOf(false) }

    Box(
        modifier
            .outerPropertiesIf(outer, element.properties, logger, animator)
            // Gated so a disabled - or hidden - element does not open its menu.
            .contextMenuLongPress(enabled = LocalActionUIEnabled.current) { expanded = true },
        // A ControlGroup segment is stretched to its row's height through the anchor (ControlGroup.kt).
        propagateMinConstraints = LocalControlGroupSegment.current != null,
    ) {
        content(Modifier)
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            // The preview subtree (when present) renders above the action items - the
            // Android stand-in for the iOS lift-and-enlarge preview.
            preview?.let {
                ElementContent(it, logger)
                HorizontalDivider()
            }
            items.forEach { item ->
                MenuChild(item, logger, dismiss = { expanded = false })
            }
        }
    }
}

/**
 * A long press that opens a context menu and lets a plain tap through: a List row with a contextMenu still
 * selects on a tap, as on iOS (a combinedClickable with an empty onClick took that tap). Once the press is
 * long, the rest of the gesture is consumed, so the release does not also select the row or press a
 * control. Screen readers get the long press as the element's long-click action.
 */
private fun Modifier.contextMenuLongPress(enabled: Boolean, onLongPress: () -> Unit): Modifier = composed {
    if (!enabled) return@composed Modifier
    val open by rememberUpdatedState(onLongPress)
    Modifier
        .pointerInput(Unit) {
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false)
                // Not awaitLongPressOrCancellation: it gives up when another handler consumes the press, and
                // a selectable row's own clickable does. A release or a move past the touch slop first is no
                // long press.
                val endedEarly = withTimeoutOrNull(viewConfiguration.longPressTimeoutMillis) {
                    while (true) {
                        val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                        if (!change.pressed || (change.position - down.position).getDistance() > viewConfiguration.touchSlop) break
                    }
                    true
                }
                if (endedEarly != null) return@awaitEachGesture
                open()
                // In the Initial pass, which reaches this view before its content: a Button inside sees the
                // release already consumed and does not fire (in the Main pass it saw the release first).
                do {
                    val event = awaitPointerEvent(PointerEventPass.Initial)
                    event.changes.forEach { it.consume() }
                } while (event.changes.any { it.pressed })
            }
        }
        // One screen-reader item that reads its content and carries the long click, as the clickable was.
        .semantics(mergeDescendants = true) { onLongClick { open(); true } }
}
