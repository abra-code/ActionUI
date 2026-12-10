package com.abracode.actionui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A Button with no buttonStyle draws as iOS draws one: tinted text on no background (a Material
 * TextButton), not a filled pill. A foregroundStyle colors its label over the tint, as in SwiftUI.
 */
@RunWith(AndroidJUnit4::class)
class ButtonDefaultStyleTest {
    @get:Rule
    val rule = createComposeRule()

    private var background = Color.Unspecified
    private var primary = Color.Unspecified
    private var px = 0f

    private fun render(json: String, window: String) {
        rule.setContent {
            primary = MaterialTheme.colorScheme.primary
            background = MaterialTheme.colorScheme.background
            px = with(LocalDensity.current) { 1.dp.toPx() }
            Box(Modifier.size(300.dp, 200.dp).background(background).consumeWindowInsets(WindowInsets.safeDrawing)
                .testTag("root")) {
                ActionUI.Render(json, windowUUID = window)
            }
        }
        rule.waitForIdle()
    }

    /** The colors inside [title]'s button. */
    private fun colorsIn(title: String): List<Color> {
        val bounds = rule.onNode(hasClickAction() and hasText(title)).getUnclippedBoundsInRoot()
        val pixels = rule.onNodeWithTag("root").captureToImage().toPixelMap()
        val colors = mutableListOf<Color>()
        for (x in (bounds.left.value * px).toInt() until (bounds.right.value * px).toInt()) {
            for (y in (bounds.top.value * px).toInt() until (bounds.bottom.value * px).toInt()) {
                colors.add(pixels[x, y])
            }
        }
        return colors
    }

    @Test
    fun aDefaultButtonIsTintedTextOnNoBackground() {
        render("""{"type": "Button", "id": 1, "properties": {"title": "WWW", "actionID": "a"}}""", "button-default")
        val colors = colorsIn("WWW")
        // Just inside the leading end, clear of the label: the background, not a filled container.
        val bounds = rule.onNode(hasClickAction() and hasText("WWW")).getUnclippedBoundsInRoot()
        val pixels = rule.onNodeWithTag("root").captureToImage().toPixelMap()
        val edge = pixels[((bounds.left.value + 6f) * px).toInt(), (((bounds.top.value + bounds.bottom.value) / 2) * px).toInt()]
        assertEquals(background, edge)
        assertTrue("the label is drawn in the accent color", colors.contains(primary))
    }

    @Test
    fun aForegroundStyleColorsTheLabel() {
        render("""{"type": "Button", "id": 1, "properties": {"title": "WWW", "foregroundStyle": "#FF0000", "tint": "#00AA00",
            "actionID": "a"}}""", "button-foreground")
        val colors = colorsIn("WWW")
        assertTrue("the label is red", colors.contains(Color(0xFFFF0000)))
        assertTrue("the tint does not reach the label", !colors.contains(Color(0xFF00AA00)))
    }
}
