package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIModel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * An element with an `animation` that sets its own foregroundStyle animates a change of that color,
 * as SwiftUI's `.animation(_:value:)` does (Helpers/ViewModifierHelper.kt): a shape filled with the
 * foreground passes through colors between the old and the new one.
 */
@RunWith(AndroidJUnit4::class)
class ForegroundStyleAnimationTest {
    @get:Rule
    val rule = createComposeRule()

    private val window = "foreground-animation-${System.nanoTime()}"

    private fun centerColor(): Color {
        val pixels = rule.onNodeWithTag("root").captureToImage().toPixelMap()
        return pixels[pixels.width / 2, pixels.height / 2]
    }

    private fun render(animation: String) {
        val json = """{"type": "Capsule", "id": 1, "properties": {"foregroundStyle": "#FF0000",
            "frame": {"width": 100, "height": 100}, "animation": $animation}}"""
        rule.setContent {
            Box(Modifier.size(100.dp, 100.dp).consumeWindowInsets(WindowInsets.safeDrawing).testTag("root")) {
                ActionUI.Render(json, windowUUID = window)
            }
        }
        rule.waitForIdle()
        assertEquals(Color.Red, centerColor())
        rule.mainClock.autoAdvance = false
        rule.runOnIdle { ActionUIModel.setElementProperty(window, 1, "foregroundStyle", "#0000FF") }
        rule.mainClock.advanceTimeByFrame()
    }

    @Test
    fun aWatchedForegroundStyleChangeAnimates() {
        render("""{"curve": "linear", "duration": 1.0, "value": "foregroundStyle"}""")
        rule.mainClock.advanceTimeBy(500)
        val middle = centerColor()
        assertNotEquals(Color.Red, middle)
        assertNotEquals(Color.Blue, middle)
        // A blend of both, not some other color (a dropped content color would also differ from each).
        assertTrue("middle $middle", middle.red > 0.2f && middle.blue > 0.2f && middle.alpha == 1f)
        rule.mainClock.advanceTimeBy(1000)
        assertEquals(Color.Blue, centerColor())
    }

    @Test
    fun anUnwatchedForegroundStyleChangeSnaps() {
        render("""{"curve": "linear", "duration": 1.0, "value": "opacity"}""")
        // A few frames for the snap to land; a 1 s fade would still be nearly red.
        rule.mainClock.advanceTimeBy(50)
        assertEquals(Color.Blue, centerColor())
    }
}
