package com.abracode.actionui.Helpers.Markdown

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Markdown as SwiftUI's Text shows it on Android: the characters, inline styles and links of the
 * text, against what Apple's AttributedString(markdown:) gives on macOS 27 for the same source
 * (measured). The cases are those of MarkdownTextTests in ActionUIRendererShared, which Linux and
 * Windows pass.
 */
class MarkdownTextTest {
    private data class Run(val text: String, val style: MarkdownStyle = MarkdownStyle(), val link: String? = null)

    private fun annotated(markdown: String): AnnotatedString =
        MarkdownText.annotatedString(markdown) { url -> LinkAnnotation.Url(url) }

    /** The text cut where its style or link changes, as Apple's AttributedString runs are. */
    private fun runs(markdown: String): List<Run> {
        val text = annotated(markdown)
        val cuts = sortedSetOf(0, text.length)
        text.spanStyles.forEach { cuts += it.start; cuts += it.end }
        text.getLinkAnnotations(0, text.length).forEach { cuts += it.start; cuts += it.end }
        val runs = mutableListOf<Run>()
        for ((start, end) in cuts.zipWithNext()) {
            val spans = text.spanStyles.filter { it.start <= start && end <= it.end }.map { it.item }
            val style = MarkdownStyle(
                bold = spans.any { it.fontWeight == FontWeight.Bold },
                italic = spans.any { it.fontStyle == FontStyle.Italic },
                strikethrough = spans.any { it.textDecoration == TextDecoration.LineThrough },
                code = spans.any { it.fontFamily == FontFamily.Monospace },
            )
            val link = text.getLinkAnnotations(start, end).firstOrNull { it.start <= start && end <= it.end }
                ?.let { (it.item as LinkAnnotation.Url).url }
            val piece = text.text.substring(start, end)
            val last = runs.lastOrNull()
            if (last != null && last.style == style && last.link == link) {
                runs[runs.size - 1] = last.copy(text = last.text + piece)
            } else {
                runs += Run(piece, style, link)
            }
        }
        return runs
    }

    @Test
    fun blocksRunTogetherAsInApplesAttributedString() {
        val source = "# Title\nFirst line\nsame paragraph  \nnew line\n\n- one\n- **two**\n\n```\ncode\n```\n---\n> quoted"
        assertEquals("TitleFirst line same paragraph\nnew lineonetwocode\n\u2E3Bquoted", annotated(source).text)
    }

    @Test
    fun inlineStylesAndLinks() {
        assertEquals(listOf(
            Run("Plain "), Run("bold", MarkdownStyle(bold = true)), Run(" "), Run("italic", MarkdownStyle(italic = true)),
            Run(" "), Run("gone", MarkdownStyle(strikethrough = true)), Run(" "), Run("code", MarkdownStyle(code = true)),
            Run(" "), Run("link", link = "https://example.com"), Run(" and snake_case_word"),
        ), runs("Plain **bold** *italic* ~~gone~~ `code` [link](https://example.com) and snake_case_word"))
        assertEquals(listOf(
            Run("both", MarkdownStyle(bold = true, italic = true)), Run(" and "), Run("**not bold**", MarkdownStyle(code = true)),
        ), runs("***both*** and `**not bold**`"))
    }

    @Test
    fun theTextOfALinkHasNoStylesOfItsOwn() {
        // AttributedString(markdown:) on macOS 27 drops the styles inside a link, also for a URL it refuses; a style
        // around the link stays.
        for (source in listOf("[x **b** y](https://example.com)", "[x _b_ y](https://example.com)",
                              "[x `b` y](https://example.com)", "[x ~~b~~ y](https://example.com)")) {
            assertEquals(source, listOf(Run("x b y", link = "https://example.com")), runs(source))
        }
        assertEquals(listOf(
            Run("A "), Run("x ", MarkdownStyle(bold = true)),
            Run("bold link", MarkdownStyle(bold = true), "https://example.com"),
            Run(" y", MarkdownStyle(bold = true)), Run(" B"),
        ), runs("A **x [bold link](https://example.com) y** B"))
    }

    @Test
    fun aBareURLLinks() {
        assertEquals(listOf(
            Run("a < b & \"c\" 'd' "),
            Run("https://example.com/x?a=1&b=2", link = "https://example.com/x?a=1&b=2"),
            Run("."),
        ), runs("a < b & \"c\" 'd' https://example.com/x?a=1&b=2."))
    }

    /**
     * The text that goes to one URL is one link, as it is one link run in Apple's AttributedString: one link to
     * tap and for TalkBack to read. The bold word in it is drawn plain, as Apple draws it (measured on macOS 27).
     */
    @Test
    fun aLinkWithStyledWordsIsOneLink() {
        val text = annotated("[**NOAA** CO-OPS](https://example.com) and [a](https://x.org)[b](https://x.org)")
        assertEquals(listOf("NOAA CO-OPS" to "https://example.com", "ab" to "https://x.org"),
                     text.getLinkAnnotations(0, text.length).map { text.text.substring(it.start, it.end) to (it.item as LinkAnnotation.Url).url })
        assertEquals(listOf(
            Run("NOAA CO-OPS", link = "https://example.com"), Run(" and "), Run("ab", link = "https://x.org"),
        ), runs("[**NOAA** CO-OPS](https://example.com) and [a](https://x.org)[b](https://x.org)"))
    }

    /** A URL that Apple's URL(string:) refuses ("1abc" is no scheme) makes no link. */
    @Test
    fun aRefusedURLMakesNoLink() {
        assertEquals(listOf(Run("see x")), runs("see [x](1abc:x)"))
    }

    /** The data credits of the Tides app's About sheet, which showed their markdown as typed. */
    @Test
    fun aBoldNameAndALinkInParentheses() {
        assertEquals(listOf(
            Run("NOAA CO-OPS", MarkdownStyle(bold = true)), Run(": data ("),
            Run("tidesandcurrents.noaa.gov", link = "https://tidesandcurrents.noaa.gov"), Run("). Public domain."),
        ), runs("**NOAA CO-OPS**: data ([tidesandcurrents.noaa.gov](https://tidesandcurrents.noaa.gov)). Public domain."))
    }

    /** A disabled Text makes no link: its text keeps only the link's style, so nothing offers itself as a link. */
    @Test
    fun withNoLinkMadeTheTextTakesTheLinkStyle() {
        val style = SpanStyle(color = Color.Red)
        val text = MarkdownText.annotatedString("see [the **site**](https://example.com).", linkStyle = style) { null }
        assertEquals("see the site.", text.text)
        assertEquals(0, text.getLinkAnnotations(0, text.length).size)
        assertEquals(listOf(4 to 12), text.spanStyles.filter { it.item == style }.map { it.start to it.end })
    }
}
