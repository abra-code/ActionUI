package com.abracode.actionui

import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A symbol is drawn as a private-use character of the symbol font (Helpers/MaterialSymbolFont.kt).
 * Accessibility tools must never get that character: a button with an icon is read by its title alone,
 * and a described symbol by its description, as Compose's Icon is read.
 */
@RunWith(AndroidJUnit4::class)
class SymbolGlyphSemanticsTest {
    @get:Rule
    val rule = createComposeRule()

    private fun render(json: String) {
        rule.setContent { ActionUI.Render(json, windowUUID = "symbol-glyph-semantics") }
        rule.waitForIdle()
    }

    /** Whether `text` holds a character of a private use area (the symbol fonts' glyphs). */
    private fun hasPrivateUse(text: String): Boolean = text.codePoints().anyMatch {
        it in 0xE000..0xF8FF || it in 0xF0000..0xFFFFD || it in 0x100000..0x10FFFD
    }

    @Test
    fun aButtonWithAnIconIsReadByItsTitleAlone() {
        render("""{"type": "Button", "id": 1, "properties": {"title": "Share", "systemImage": "square.and.arrow.up", "actionID": "a"}}""")
        val node = rule.onNode(hasClickAction() and hasText("Share")).fetchSemanticsNode()
        val texts = node.config.getOrNull(SemanticsProperties.Text).orEmpty().map { it.text }
        assertEquals(listOf("Share"), texts)
        assertTrue("$texts", texts.none(::hasPrivateUse))
    }

    @Test
    fun aDescribedSymbolIsReadByItsDescription() {
        render("""{"type": "Image", "id": 1, "properties": {"systemName": "star.fill", "accessibilityLabel": "Favorite"}}""")
        val node = rule.onNode(hasContentDescription("Favorite"), useUnmergedTree = true).fetchSemanticsNode()
        assertTrue("${node.config}", node.config.getOrNull(SemanticsProperties.Text).isNullOrEmpty())
    }

    // Semantics the element's own properties set (accessibilityIdentifier, accessibilityHidden) come before
    // the glyph's and survive its clearing.
    @Test
    fun theElementsOwnSemanticsSurvive() {
        render("""{"type": "Image", "id": 1, "properties": {"systemName": "star.fill", "accessibilityLabel": "Favorite",
            "accessibilityIdentifier": "img", "accessibilityHidden": true}}""")
        val node = rule.onNode(hasTestTag("img"), useUnmergedTree = true).fetchSemanticsNode()
        assertEquals(listOf("Favorite"), node.config.getOrNull(SemanticsProperties.ContentDescription))
        assertTrue("${node.config}", node.config.contains(SemanticsProperties.HideFromAccessibility))
        assertTrue("${node.config}", node.config.getOrNull(SemanticsProperties.Text).isNullOrEmpty())
    }
}
