package com.abracode.actionui.Helpers

import androidx.compose.animation.core.animate
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.hideFromAccessibility
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.LocalActionUIImageRegistry
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.applyAccessibility
import com.abracode.actionui.Common.applyOuterProperties
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

/**
 * The `swipeActions` modifier - the Android mirror of Apple's `.swipeActions`
 * (`View.swift` applyModifiers, `Helpers/SwipeActionsHelper.swift`).
 *
 * **Why a subview slot, not a property array.** SwiftUI's
 * `.swipeActions(edge:allowsFullSwipe:)` is a ViewBuilder of Buttons. ActionUI models
 * it like `contextMenu`: `swipeActions` is an array subview of real `Button` elements,
 * each carrying its own title / systemImage / role / tint / actionID plus an optional
 * `edge` ("leading"/"trailing", default trailing) and `allowsFullSwipe` (default true).
 * Each button reads the host's runtime changes (setElementProperty) through [effectiveElement], as
 * Apple builds each one as an ActionUIView with its view model.
 *
 * **Gesture is the platform idiom, not a port.** Apple reveals the buttons on a
 * horizontal swipe of a List row; the Android idiom is the same swipe-to-reveal
 * (Gmail-style), built on the first-party [draggable] gesture: the row content
 * translates with the drag, the edge's action Buttons sit behind it (leading pinned to
 * the start, trailing to the end) and are revealed as the row slides. Tapping a revealed
 * Button fires its `actionID` and closes the row; a full swipe of an `allowsFullSwipe`
 * edge (past half the row width) fires that edge's first Button, unless it is disabled or hidden - the iOS
 * full-swipe shortcut. The host decides what the action does (delete the row, etc.); the row itself
 * snaps closed, never self-removing.
 *
 * Apple honors `.swipeActions` only inside a List; here the wrapper applies wherever the
 * element declares it, so a swipeable row works through the normal List child path.
 */
@Composable
internal fun ActionUIViewConstruction.BuildViewWithSwipeActions(
    element: ActionUIElement,
    modifier: Modifier,
    animator: ElementAnimator?,
    outer: Boolean,
    content: WrappedContent,
) {
    val logger = LocalActionUILogger.current
    val dispatch = rememberActionDispatch()
    // Each button's live properties (a host's title, disabled or actionID), as Apple builds each as an ActionUIView.
    // A collapsed button is left out.
    val all = element.swipeActions.orEmpty().map { effectiveElement(it) }.filterNot { it.isCollapsed() }
    val leading = all.filter { swipeEdge(it) == "leading" }
    val trailing = all.filter { swipeEdge(it) == "trailing" }
    if (leading.isEmpty() && trailing.isEmpty()) {
        content(modifier.outerPropertiesIf(outer, element.properties, logger, animator))
        return
    }

    // A full swipe fires that edge's first button, so allowsFullSwipe for an edge is read
    // from the first button declaring it on that edge (default true), mirroring the Swift side.
    val leadingFull = leading.firstNotNullOfOrNull { it.properties?.booleanProperty("allowsFullSwipe") } ?: true
    val trailingFull = trailing.firstNotNullOfOrNull { it.properties?.booleanProperty("allowsFullSwipe") } ?: true

    val density = LocalDensity.current
    val actionWidthPx = with(density) { ACTION_WIDTH.toPx() }
    val leadingRevealPx = actionWidthPx * leading.size
    val trailingRevealPx = actionWidthPx * trailing.size

    var offsetX by remember { mutableFloatStateOf(0f) }
    var rowWidthPx by remember { mutableFloatStateOf(0f) }
    val scope = rememberCoroutineScope()
    val close: () -> Unit = { scope.launch { animate(offsetX, 0f) { v, _ -> offsetX = v } } }

    fun fire(button: ActionUIElement) {
        button.properties?.stringProperty("actionID")?.let {
            dispatch.fire(it, viewID = button.id, viewPartID = 0)
        }
    }

    val rowEnabled = LocalActionUIEnabled.current
    // A disabled or hidden button offers no action, as on Apple, where each swipe action is a Button: not to a
    // screen reader, and not to a full swipe.
    fun usable(button: ActionUIElement) = disabledLocalOverride(button.properties, logger) != false
    // The row is one screen-reader item (a control in it stays an item of its own) carrying its swipe
    // actions as custom actions, which TalkBack lists in its actions menu. The merge sits on this outer
    // Box, the node that carries the row's own accessibilityLabel (applyOuterProperties): on the inner
    // content Box the label stayed on a non-merging parent that TalkBack never reads.
    val customActions = if (rowEnabled) {
        (leading + trailing).filter(::usable).map { button ->
            CustomAccessibilityAction(swipeActionName(button)) { fire(button); close(); true }
        }
    } else {
        emptyList()
    }
    // Read through derivedStateOf so a drag recomposes only when an edge is covered or uncovered, not on
    // every frame of offsetX. The other edge's buttons stay covered while one edge is open.
    val leadingCovered by remember { derivedStateOf { offsetX <= 0f } }
    val trailingCovered by remember { derivedStateOf { offsetX >= 0f } }
    // A Form or List row's insets (Form.kt, FormRow) go inside the sliding surface, so the surface and the
    // revealed buttons span the whole row. Not passed on to the content.
    val rowPadding = LocalSwipeRowPadding.current ?: PaddingValues(0.dp)

    Box(
        modifier
            .fillMaxWidth()
            .outerPropertiesIf(outer, element.properties, logger, animator)
            .semantics(mergeDescendants = true) {
                if (customActions.isNotEmpty()) this.customActions = customActions
            }
            .onSizeChanged { rowWidthPx = it.width.toFloat() }
    ) {
        // Behind the row: the edge's action buttons, revealed as the row slides off them.
        // While covered they are out of screen readers' reach: the row offers them as custom actions
        // instead (above), as VoiceOver offers a swipe action under "Actions available".
        if (leading.isNotEmpty()) {
            Row(Modifier.matchParentSize(), horizontalArrangement = Arrangement.Start) {
                leading.forEach { SwipeActionButton(it, logger, ::fire, close, leadingCovered) }
            }
        }
        if (trailing.isNotEmpty()) {
            Row(Modifier.matchParentSize(), horizontalArrangement = Arrangement.End) {
                swipeDisplayOrder(trailing, "trailing").forEach { SwipeActionButton(it, logger, ::fire, close, trailingCovered) }
            }
        }
        // The row content: opaque (so the buttons hide when closed) and translated by the drag.
        // A comfortable minimum height gives the revealed action buttons room for their icon
        // over the title (a one-line Label alone is too short - the glyph would clip); the
        // content is centered in it so the row text still sits on the vertical midline.
        Box(
            Modifier
                .fillMaxWidth()
                .heightIn(min = ROW_MIN_HEIGHT)
                .offset { IntOffset(offsetX.roundToInt(), 0) }
                .background(MaterialTheme.colorScheme.surface)
                .background(LocalSelectedRowHighlight.current ?: Color.Transparent)
                .draggable(
                    // A hidden or disabled row must not claim the horizontal drag - it
                    // would swipe invisibly AND swallow the gesture meant for whatever
                    // is behind it (Helpers/ControlEnvironment.kt narrows this local for
                    // both `disabled` and `hidden`).
                    enabled = rowEnabled,
                    orientation = Orientation.Horizontal,
                    state = rememberDraggableState { delta ->
                        val min = if (trailing.isEmpty()) 0f else -rowWidthPx
                        val max = if (leading.isEmpty()) 0f else rowWidthPx
                        offsetX = (offsetX + delta).coerceIn(min, max)
                    },
                    onDragStopped = {
                        val x = offsetX
                        val target = when {
                            x > 0f -> when { // leading side
                                leadingFull && usable(leading.first()) && rowWidthPx > 0f && x > rowWidthPx * FULL_SWIPE_FRACTION -> {
                                    fire(leading.first()); 0f
                                }
                                x > leadingRevealPx * 0.5f -> leadingRevealPx
                                else -> 0f
                            }
                            x < 0f -> when { // trailing side
                                trailingFull && usable(trailing.first()) && rowWidthPx > 0f && -x > rowWidthPx * FULL_SWIPE_FRACTION -> {
                                    fire(trailing.first()); 0f
                                }
                                -x > trailingRevealPx * 0.5f -> -trailingRevealPx
                                else -> 0f
                            }
                            else -> 0f
                        }
                        animate(offsetX, target) { v, _ -> offsetX = v }
                    },
                )
                .padding(rowPadding),
            contentAlignment = Alignment.CenterStart,
        ) {
            CompositionLocalProvider(LocalSwipeRowPadding provides null) {
                content(Modifier)
            }
        }
    }
}

/** One revealed swipe-action button: a tinted, full-height column with the icon over the title. */
@Composable
private fun SwipeActionButton(
    button: ActionUIElement,
    logger: ActionUILogger,
    fire: (ActionUIElement) -> Unit,
    close: () -> Unit,
    covered: Boolean,
) {
    val props = button.properties
    val title = props?.stringProperty("title").orEmpty()
    val role = props?.stringProperty("role")
    val tintName = props?.stringProperty("tint")
    // role:destructive paints the Material error color (the red destructive swipe); an explicit
    // tint paints that color (named/hex OR an Apple semantic style via resolveColorOrSemantic);
    // otherwise the secondary container, like a neutral Material action.
    val background = when {
        role == "destructive" -> MaterialTheme.colorScheme.error
        tintName != null -> resolveColorOrSemantic(tintName, MaterialTheme.colorScheme) ?: MaterialTheme.colorScheme.secondary
        else -> MaterialTheme.colorScheme.secondary
    }
    val imageRegistry = LocalActionUIImageRegistry.current
    val iconSource = remember(props, imageRegistry) { selectLabelIcon(props, "assetImage", "Swipe action", logger, imageRegistry) }

    Column(
        // The button's own accessibilityLabel, hint and identifier, as on Apple, where a swipe action is a
        // Button (an icon-only action is named only this way).
        Modifier
            .then(props?.let { Modifier.applyAccessibility(it, logger) } ?: Modifier)
            .semantics { if (covered) hideFromAccessibility() }
            .width(ACTION_WIDTH)
            .fillMaxHeight()
            .background(background)
            // The row's enabled state and the button's own `disabled`/`hidden` (Apple's Button honors both).
            .clickable(enabled = LocalActionUIEnabled.current && disabledLocalOverride(props, logger) != false, role = Role.Button) {
                // The row's fire, shared with the full swipe and the screen-reader actions.
                fire(button)
                close()
            }
            .padding(4.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        iconSource?.let {
            LabelIcon(
                source = it,
                imageScale = props?.stringProperty("imageScale"),
                // The title under it names the action: a description here would read it twice.
                contentDescription = null,
                elementName = "Swipe action",
                tint = Color.White,
                logger = logger,
            )
        }
        if (title.isNotEmpty()) {
            Text(title, color = Color.White, fontSize = 12.sp, textAlign = TextAlign.Center)
        }
    }
}

/**
 * A swipe action's name for screen readers: its accessibilityLabel, else its title, else its symbol's name
 * (VoiceOver reads an unlabeled symbol by its name).
 */
private fun swipeActionName(button: ActionUIElement): String {
    val props = button.properties
    return listOf("accessibilityLabel", "title", "systemImage")
        .firstNotNullOfOrNull { key -> props?.stringProperty(key)?.takeIf { it.isNotEmpty() } } ?: "Action"
}

/**
 * The order in which an edge shows its buttons, from left to right. The first button sits at the edge on either side, as
 * on iOS 27.2 (trailing "Delete" then "Flag" show Flag, Delete from left to right), so a trailing edge shows its buttons
 * from the last. A full swipe fires the first button of the list.
 */
internal fun <T> swipeDisplayOrder(buttons: List<T>, edge: String): List<T> =
    if (edge == "trailing") buttons.asReversed() else buttons

/** The button's declared swipe edge, defaulting to trailing (SwiftUI's default). */
private fun swipeEdge(button: ActionUIElement): String =
    if (button.properties?.stringProperty("edge") == "leading") "leading" else "trailing"

private val ACTION_WIDTH = 84.dp
/** Minimum row height, so a revealed action's icon-over-title has room (a one-line Label clips it). */
private val ROW_MIN_HEIGHT = 56.dp

/**
 * Set by a Form or List row (Form.kt, FormRow) whose element has swipe actions: the row's insets, which the swipe
 * surface puts inside itself (around the content) in place of the row box around the whole. Null elsewhere.
 */
internal val LocalSwipeRowPadding = staticCompositionLocalOf<PaddingValues?> { null }

/**
 * Set by a List row (List.kt, SelectableRow): its highlight when selected, else null. The swipe surface is opaque, so it
 * draws the highlight itself; drawn behind the surface, it did not show. A swipe element nested in the row draws it
 * too, matching the highlight around it; the rows of a List inside set their own. Null in a sheet or popover
 * (ReactiveEnvironment).
 */
internal val LocalSelectedRowHighlight = compositionLocalOf<Color?> { null }
/** Drag past this fraction of the row width on an allowsFullSwipe edge fires its first button, if usable. */
private const val FULL_SWIPE_FRACTION = 0.5f
