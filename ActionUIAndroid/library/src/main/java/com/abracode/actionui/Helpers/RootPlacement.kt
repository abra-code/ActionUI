package com.abracode.actionui.Helpers

import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.constrainHeight
import androidx.compose.ui.unit.constrainWidth
import androidx.compose.ui.unit.dp
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.expandsAlong
import com.abracode.actionui.Common.frameCap

/**
 * Places a window's root [element] the way SwiftUI places a window's content: the root is offered the
 * room [modifier] gives (the host's `fillMaxSize()`, the safe area taken off), and is centered in it.
 * A root that expands along an axis (a List, a NavigationStack, a frame with a maximum: [expandsAlong])
 * takes that room, up to its frame's cap; one that hugs keeps its size, centered. The placement is as
 * large as the host makes it (its minimum) or else as the root, so a host that wraps its content still
 * gets the root's own size. Along an unbounded axis (a scrolling host) nothing is forced: the root
 * takes its own size there.
 *
 * A root that is several views (a Group's children) has them one under another, centered as a block, as
 * SwiftUI lays a window's several views out in a column (not measured); none is forced to the full
 * height then.
 */
@Composable
internal fun RootPlacement(element: ActionUIElement, modifier: Modifier, content: @Composable () -> Unit) {
    Layout(content = content, modifier = modifier) { measurables, constraints ->
        fun offered(horizontal: Boolean): Int {
            val max = if (horizontal) constraints.maxWidth else constraints.maxHeight
            if (max == Constraints.Infinity || !expandsAlong(element, horizontal, stackHorizontal = null)) return 0
            val cap = frameCap(element, horizontal)?.dp?.roundToPx() ?: return max
            // A negative cap is clamped to 0 as the frame's own widthIn does; a negative minimum throws.
            return cap.coerceIn(0, max)
        }
        val child = Constraints(
            minWidth = offered(horizontal = true), maxWidth = constraints.maxWidth,
            minHeight = if (measurables.size == 1) offered(horizontal = false) else 0, maxHeight = constraints.maxHeight,
        )
        val placeables = measurables.map { it.measure(child) }
        val width = constraints.constrainWidth(placeables.maxOfOrNull { it.width } ?: 0)
        val height = constraints.constrainHeight(placeables.sumOf { it.height })
        layout(width, height) {
            var y = (height - placeables.sumOf { it.height }) / 2
            placeables.forEach {
                it.place((width - it.width) / 2, y)
                y += it.height
            }
        }
    }
}
