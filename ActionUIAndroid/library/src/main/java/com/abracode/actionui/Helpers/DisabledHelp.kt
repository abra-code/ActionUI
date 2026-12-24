package com.abracode.actionui.Helpers

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.graphics.drawable.GradientDrawable
import android.os.IBinder
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.PopupWindow
import android.widget.TextView
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.input.pointer.AwaitPointerEventScope
import androidx.compose.ui.input.pointer.PointerEvent
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.input.pointer.SuspendingPointerInputModifierNode
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.node.CompositionLocalConsumerModifierNode
import androidx.compose.ui.node.DelegatingNode
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.node.PointerInputModifierNode
import androidx.compose.ui.node.currentValueOf
import androidx.compose.ui.node.requireLayoutCoordinates
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import kotlinx.serialization.json.JsonObject

/**
 * The `help` of a disabled view, which says why it is disabled: a long press shows it in a tooltip, the
 * Android gesture for one. (A screen reader says it after the view's name: `applyAccessibility`.) An
 * enabled view keeps its long press for itself: a Button's release fires it, a text field selects.
 *
 * The tooltip is a platform popup, not a Compose one: a Compose popup is a child in the layout it is
 * composed in, where a stack would give it a place. It belongs to the window the view is in, so it also
 * shows over a sheet or a dialog, and over a popover.
 */
@Composable
internal fun disabledHelpModifier(properties: JsonObject?, enabled: Boolean = LocalActionUIEnabled.current): Modifier {
    val help = properties?.stringProperty("help")
    // Hidden (LocalActionUIInputEnabled) is disabled too, but there is nothing on screen to explain.
    if (help.isNullOrEmpty() || enabled || !LocalActionUIInputEnabled.current) return Modifier
    val colors = MaterialTheme.colorScheme
    return DisabledHelpElement(help, colors.inverseSurface.toArgb(), colors.inverseOnSurface.toArgb())
}

/** Whether the help of a disabled view has taken the long press of the press that is going down now. */
private var longPressTaken = false

/**
 * Waits for a press; null when the help of a disabled view inside this one has taken its long press. A press
 * reaches every view from the outside in first (Initial), which starts it untaken, then from the inside out
 * (Main), so the innermost view is the first that can take it.
 */
internal suspend fun AwaitPointerEventScope.awaitLongPressDown(taking: Boolean): PointerInputChange? {
    awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
    longPressTaken = false
    val down = awaitFirstDown(requireUnconsumed = false)
    if (longPressTaken) return null
    longPressTaken = taking
    return down
}

private data class DisabledHelpElement(val help: String, val background: Int, val foreground: Int) :
    ModifierNodeElement<DisabledHelpNode>() {
    override fun create() = DisabledHelpNode(help, background, foreground)
    override fun update(node: DisabledHelpNode) {
        node.help = help
        node.background = background
        node.foreground = foreground
    }
}

private class DisabledHelpNode(var help: String, var background: Int, var foreground: Int) :
    DelegatingNode(), PointerInputModifierNode, CompositionLocalConsumerModifierNode {

    private var tooltip: PopupWindow? = null

    private val gestures = delegate(
        SuspendingPointerInputModifierNode {
            awaitEachGesture {
                val down = awaitLongPressDown(taking = true)
                hide()
                if (down == null) return@awaitEachGesture
                // A release or a move past the touch slop first is no long press.
                val endedEarly = withTimeoutOrNull(viewConfiguration.longPressTimeoutMillis) {
                    while (true) {
                        val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                        if (!change.pressed || (change.position - down.position).getDistance() > viewConfiguration.touchSlop) break
                    }
                    true
                }
                if (endedEarly != null) return@awaitEachGesture
                show()
                // The rest of the press is the tooltip's: a row around the view is not also selected.
                do {
                    val event = awaitPointerEvent(PointerEventPass.Initial)
                    event.changes.forEach { it.consume() }
                } while (event.changes.any { it.pressed })
                hideLater()
            }
        }
    )

    override fun onPointerEvent(pointerEvent: PointerEvent, pass: PointerEventPass, bounds: IntSize) =
        gestures.onPointerEvent(pointerEvent, pass, bounds)

    override fun onCancelPointerInput() {
        gestures.onCancelPointerInput()
        hideLater()
    }

    // A tap still reaches what is behind the view, as it does without a help.
    override fun sharePointerInputWithSiblings() = true

    override fun onDetach() = hide()

    private fun show() {
        val view = currentValueOf(LocalView)
        val density = view.resources.displayMetrics.density
        fun px(dp: Int) = (dp * density).toInt()
        val text = TextView(view.context).apply {
            text = help
            textSize = 14f
            maxWidth = px(280)
            setTextColor(this@DisabledHelpNode.foreground)
            setPadding(px(12), px(8), px(12), px(8))
            background = GradientDrawable().apply {
                setColor(this@DisabledHelpNode.background)
                cornerRadius = px(4).toFloat()
            }
            // Spoken with the view already.
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }
        text.measure(View.MeasureSpec.UNSPECIFIED, View.MeasureSpec.UNSPECIFIED)
        // A popover is a window in the app's (or the sheet's) window, where no other window can be put: the
        // tooltip goes in that one too, and is placed from its corner.
        val inPopover = view.windowToken != view.applicationWindowToken
        val parent = (if (inPopover) activityOf(view.context)?.window?.decorView else null) ?: view.rootView
        val from = screenPosition(view.rootView) - screenPosition(parent)
        val place = tooltipPlace(
            requireLayoutCoordinates().boundsInWindow().translate(from.x.toFloat(), from.y.toFloat()),
            IntSize(text.measuredWidth, text.measuredHeight), IntSize(parent.width, parent.height), gap = px(8),
        )
        val anchor = if (!inPopover) view else object : View(view.context) {
            override fun getWindowToken(): IBinder? = view.applicationWindowToken
        }
        tooltip = PopupWindow(text, ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
            isTouchable = false
            // Above a popover, which is a panel.
            windowLayoutType = WindowManager.LayoutParams.TYPE_APPLICATION_SUB_PANEL
            showAtLocation(anchor, Gravity.NO_GRAVITY, place.first, place.second)
        }
    }

    private fun hideLater() {
        val shown = tooltip ?: return
        currentValueOf(LocalView).postDelayed({ if (tooltip === shown) hide() }, SHOWN_AFTER_RELEASE_MILLIS)
    }

    private fun hide() {
        tooltip?.dismiss()
        tooltip = null
    }
}

private fun activityOf(context: Context): Activity? =
    generateSequence(context) { (it as? ContextWrapper)?.baseContext }.firstNotNullOfOrNull { it as? Activity }

private fun screenPosition(view: View): IntOffset = IntArray(2).let { view.getLocationOnScreen(it); IntOffset(it[0], it[1]) }

private const val SHOWN_AFTER_RELEASE_MILLIS = 1500L

/** Where the tooltip's top left corner goes: above the view and centered on it, below it with no room above, and [gap] from the window's edges. */
internal fun tooltipPlace(view: Rect, tooltip: IntSize, window: IntSize, gap: Int): Pair<Int, Int> {
    val x = (view.center.x - tooltip.width / 2f).toInt().coerceIn(gap, maxOf(gap, window.width - tooltip.width - gap))
    val above = view.top.toInt() - gap - tooltip.height
    val y = if (above >= gap) above else view.bottom.toInt() + gap
    return x to y.coerceIn(gap, maxOf(gap, window.height - tooltip.height - gap))
}
