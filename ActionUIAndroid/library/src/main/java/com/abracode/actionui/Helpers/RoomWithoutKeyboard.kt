package com.abracode.actionui.Helpers

import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.onConsumedWindowInsetsChanged
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.union
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.Density
import kotlin.math.max
import kotlin.math.min

@Composable
internal fun rememberRoomWithoutKeyboard(): RoomWithoutKeyboard {
    val ime = WindowInsets.ime
    val bars = WindowInsets.systemBars.union(WindowInsets.displayCutout)
    return remember(ime) { RoomWithoutKeyboard(ime, bars) }
}

/**
 * The height that the on-screen keyboard takes from an element, in pixels: the part of its bottom inset
 * [ime] that the element's containers made room for ([consumed]), beyond the system bars' own [bars].
 */
internal fun keyboardHeight(ime: Int, consumed: Int, bars: Int): Int = max(0, min(ime, consumed) - bars)

/**
 * The height an element has while the on-screen keyboard is hidden. An element's containers may have made room for the
 * keyboard without making the element itself shorter (it has a fixed height, or a Spacer gave up the room), so the
 * height seen before the keyboard came is the limit of what is added back. Pixels.
 */
internal class RoomWithoutKeyboard(private val ime: WindowInsets, private val bars: WindowInsets) {
    private var width = -1
    private var height = 0
    private var consumed by mutableStateOf(WindowInsets(0, 0, 0, 0))

    /** For the element, outside its own size: it tells what the containers made room for. */
    @OptIn(ExperimentalLayoutApi::class)
    val modifier: Modifier = Modifier.onConsumedWindowInsetsChanged { consumed = it }

    /** For an element measured [height] tall now; the pass that calls it runs again as the keyboard moves. */
    fun height(width: Int, height: Int, density: Density): Int =
        height(width, height, keyboardHeight(ime.getBottom(density), consumed.getBottom(density), bars.getBottom(density)))

    /** For an element [height] tall now, with [keyboard] taken by the keyboard ([keyboardHeight]). */
    fun height(width: Int, height: Int, keyboard: Int): Int {
        if (keyboard == 0) {
            // A size with no area (a closed pane) says nothing of the room.
            if (width <= 0 || height <= 0) return height
            this.width = width
            this.height = height
            return height
        }
        val most = height + keyboard
        return if (width == this.width) min(most, max(height, this.height)) else most
    }
}
