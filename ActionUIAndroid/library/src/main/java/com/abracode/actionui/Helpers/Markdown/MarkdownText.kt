package com.abracode.actionui.Helpers.Markdown

import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import com.abracode.actionui.Helpers.Markdown.RichText.RichTextBlock
import com.abracode.actionui.Helpers.Markdown.RichText.RichTextInline
import com.abracode.actionui.Helpers.Markdown.RichText.RichTextMarkdownParser
import com.abracode.actionui.Views.LinkDestination
import com.abracode.actionui.Views.linkDestination

/*
 Markdown as SwiftUI's Text shows it, for Text on Android: the port of
 ActionUIRendererShared/Sources/Markdown/MarkdownText.swift, which Linux and Windows use. The source
 is parsed with RichText's parser (copied into Helpers/Markdown/RichText by
 Scripts/sync-richtext-markdown.sh), which follows Apple's parser (cmark-gfm, behind
 AttributedString(markdown:)) for common input, so the text has the same characters as Apple's.

 - Inline styles only, as SwiftUI's Text draws: bold, italic, strikethrough, code (monospaced) and
   links, autolinks included. Blocks run together with no separator, as in Apple's
   AttributedString(markdown:): a soft line break is a space, a hard one a new line, a code block
   keeps its text and ends in a new line, a thematic break is U+2E3B, an image shows its alt text.
 - The text of a link has no styles of its own (a bold word in a link is drawn plain), as in
   AttributedString(markdown:) on Apple; a style around the link stays.
 - A link is a LinkAnnotation made by the caller from its URL (the Text opens it through
   LocalUriHandler), or, where the caller makes none, only a style.
*/

/** The inline styles of markdown text. */
internal data class MarkdownStyle(
    val bold: Boolean = false,
    val italic: Boolean = false,
    val strikethrough: Boolean = false,
    val code: Boolean = false,
) {
    val isPlain: Boolean get() = !bold && !italic && !strikethrough && !code

    /** The style drawn: bold, italic, struck through and monospaced as SwiftUI's Text draws them. */
    fun spanStyle(): SpanStyle = SpanStyle(
        fontWeight = if (bold) FontWeight.Bold else null,
        fontStyle = if (italic) FontStyle.Italic else null,
        fontFamily = if (code) FontFamily.Monospace else null,
        textDecoration = if (strikethrough) TextDecoration.LineThrough else null,
    )
}

internal object MarkdownText {
    /**
     * The markdown as the text SwiftUI's Text shows; each link's run carries what `link` makes of its
     * URL. Where that is null there is no link, and the text is drawn in `linkStyle`, if given.
     */
    fun annotatedString(markdown: String, linkStyle: SpanStyle? = null, link: (String) -> LinkAnnotation?): AnnotatedString {
        val runs = mutableListOf<Run>()
        append(RichTextMarkdownParser.parse(markdown), runs)
        val builder = AnnotatedString.Builder()
        var start = 0
        while (start < runs.size) {
            // The runs that go to one URL are one link, as they are one link run in Apple's AttributedString: a
            // link with a bold word in it is a single link to tap and for TalkBack to read.
            val url = runs[start].url
            var end = start + 1
            while (end < runs.size && runs[end].url == url) end += 1
            val annotation = url?.let(link)
            val styleOnly = if (annotation == null && url != null) linkStyle else null
            if (annotation != null) builder.pushLink(annotation)
            if (styleOnly != null) builder.pushStyle(styleOnly)
            for (run in runs.subList(start, end)) {
                if (!run.style.isPlain) builder.pushStyle(run.style.spanStyle())
                builder.append(run.text)
                if (!run.style.isPlain) builder.pop()
            }
            if (styleOnly != null) builder.pop()
            if (annotation != null) builder.pop()
            start = end
        }
        return builder.toAnnotatedString()
    }

    /** A piece of the text with one style and link destination. */
    private data class Run(val text: String, val style: MarkdownStyle, val url: String?)

    private fun append(blocks: List<RichTextBlock>, runs: MutableList<Run>) {
        for (block in blocks) {
            when (block) {
                is RichTextBlock.Heading -> append(block.inlines, MarkdownStyle(), null, runs)
                is RichTextBlock.Paragraph -> append(block.inlines, MarkdownStyle(), null, runs)
                is RichTextBlock.CodeBlock -> runs += Run(if (block.code.endsWith("\n")) block.code else block.code + "\n", MarkdownStyle(), null)
                is RichTextBlock.BlockQuote -> append(block.blocks, runs)
                is RichTextBlock.ListBlock -> for (item in block.items) append(item, runs)
                RichTextBlock.ThematicBreak -> runs += Run("\u2E3B", MarkdownStyle(), null)
                is RichTextBlock.Table -> {
                    for (cell in block.headers) append(cell, MarkdownStyle(), null, runs)
                    for (row in block.rows) for (cell in row) append(cell, MarkdownStyle(), null, runs)
                }
            }
        }
    }

    private fun append(inlines: List<RichTextInline>, style: MarkdownStyle, url: String?, runs: MutableList<Run>,
                       inLink: Boolean = false) {
        fun run(text: String, style: MarkdownStyle) {
            if (text.isNotEmpty()) runs += Run(text, style, url)
        }
        // Inside a link, the Apple parser drops the styles of the link text (a bold word in a link is drawn plain); a
        // style around the link stays. (Measured: AttributedString(markdown:) and Text on macOS 27 and iOS 27.2, also
        // for a URL it refuses.)
        fun adding(added: MarkdownStyle): MarkdownStyle = if (inLink) style else added
        for (inline in inlines) {
            when (inline) {
                is RichTextInline.Text -> run(inline.value, style)
                is RichTextInline.Emphasis -> append(inline.children, adding(style.copy(italic = true)), url, runs, inLink)
                is RichTextInline.Strong -> append(inline.children, adding(style.copy(bold = true)), url, runs, inLink)
                is RichTextInline.Strikethrough -> append(inline.children, adding(style.copy(strikethrough = true)), url, runs, inLink)
                is RichTextInline.Code -> run(inline.value, adding(style.copy(code = true)))
                // A URL that Apple's URL(string:) refuses leaves the text in the link around it, if any.
                is RichTextInline.Link -> append(inline.text, style,
                                                 if (linkDestination(inline.url) != LinkDestination.NONE) inline.url else url, runs, true)
                is RichTextInline.Image -> run(inline.alt, style)
                RichTextInline.LineBreak -> run("\n", style)
            }
        }
    }
}
