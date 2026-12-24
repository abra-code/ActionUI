package com.abracode.actionui.Helpers

import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.unit.IntSize
import org.junit.Assert.assertEquals
import org.junit.Test

/** Where the tooltip of a disabled view goes (DisabledHelp.kt). */
class DisabledHelpTest {
    private val window = IntSize(400, 800)
    private fun place(view: Rect) = tooltipPlace(view, IntSize(100, 40), window, gap = 8)

    @Test
    fun `above the view and centered on it`() = assertEquals(150 to 252, place(Rect(180f, 300f, 220f, 340f)))

    @Test
    fun `below it with no room above`() = assertEquals(150 to 78, place(Rect(180f, 30f, 220f, 70f)))

    @Test
    fun `inside the window at its edges`() {
        assertEquals(8 to 252, place(Rect(0f, 300f, 20f, 340f)))
        assertEquals(292 to 252, place(Rect(380f, 300f, 400f, 340f)))
        assertEquals("a view as tall as the window", 150 to 752, place(Rect(0f, 0f, 400f, 800f)))
    }
}
