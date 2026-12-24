package com.abracode.actionui.Views

import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text as M3Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.UriHandler
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.isSpecified
import androidx.compose.ui.unit.sp
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.ActionUIValueType
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalWindowModel
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.actionui.Common.MAX_LAYOUT_SIZE
import com.abracode.actionui.Common.ownNameModifier
import com.abracode.actionui.Helpers.LocalActionUIEnabled
import com.abracode.actionui.Helpers.LocalActionUITint
import com.abracode.actionui.Helpers.MAX_LENGTH_DP
import com.abracode.actionui.Helpers.Markdown.MarkdownText
import com.abracode.actionui.Helpers.stringProperty

/**
 * Renders a run of text - the Android mirror of the Apple `Text` element
 * (`ActionUI/Views/Text.swift`), which wraps `SwiftUI.Text`.
 *
 * **Value-bearing.** Like Apple, `Text` declares [ActionUIValueType.STRING]: its
 * displayed content is the element's
 * [com.abracode.actionui.Common.ViewModel] value, so a host can replace the text
 * at runtime via `ActionUIModel.setElementValue(id, "...")` /
 * `setElementValueFromString(...)` and the leaf recomposes (the value is Compose
 * snapshot state). When no runtime value is set the static `text` property is
 * shown, so existing static usage is unchanged.
 *
 * **Content precedence** (mirrors Apple's `buildView` / `initialValue`):
 *   1. the runtime [com.abracode.actionui.Common.ViewModel] value (a host write),
 *   2. else the `markdown` property if present: the string is the canonical
 *      content, so it is the seed and the fallback, matching Apple's seeding
 *      order. While the Text shows it, it is drawn formatted, as SwiftUI's Text
 *      draws markdown (Helpers/Markdown/MarkdownText.kt): bold, italic,
 *      strikethrough, code and links, which open through LocalUriHandler as
 *      SwiftUI's open through openURL; a value the host sets is plain text,
 *      as on Apple,
 *   3. else the `text` property (defaults to the empty string).
 *
 * The seeded initial value follows the same order, so a host that reads the
 * value before any write gets the authored content (Apple parity:
 * `initialValue` returns `model.value` or the `markdown`/`text` property).
 *
 * Inherited `font` / `foregroundStyle` and the universal modifiers arrive on
 * [modifier] / the ambient text style via the shared pipeline.
 *
 * **At least one line tall**, as SwiftUI's Text is: offered less height than its first line (a frame
 * shorter than its line), it is one line tall and overflows its room centered, as Compose places a
 * child larger than its constraints (measured on iOS: a line 20.5 tall in a frame 4 tall starts 8 above
 * it). Offered a line or more, Compose's own measure applies, showing the lines that fit.
 */
object Text : ActionUIViewConstruction {
    override val valueType = ActionUIValueType.STRING

    override fun initialValue(element: ActionUIElement): Any? = resolveStaticText(element.properties)

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        // ViewModel-backed when a window is in scope (a host write recomposes
        // this leaf); else the static property. The id-less / no-window path
        // (LocalWindowModel null or no matching ViewModel) falls back to the
        // authored content, so static usage is unaffected.
        val viewModel = LocalWindowModel.current?.viewModels?.get(element.id)
        val runtimeValue = viewModel?.value as? String
        val text = runtimeValue ?: resolveStaticText(element.properties)
        val measurer = rememberTextMeasurer(cacheSize = 1)
        val style = LocalTextStyle.current
        // The markdown property is drawn formatted while it is what the Text shows: a value the host sets is
        // plain text, as on Apple (a String value is drawn verbatim there).
        val markdown = element.properties?.stringProperty("markdown")
        if (markdown != null && text == markdown) {
            val styled = rememberMarkdown(markdown)
            M3Text(text = styled, modifier = modifier.atLeastOneLine(text, style, measurer))
        } else {
            // With neither text nor markdown authored, applyAccessibility does not know that there is a text to read.
            val authored = element.properties?.let { it.containsKey("text") || it.containsKey("markdown") } == true
            val named = if (authored) Modifier else ownNameModifier(element.properties, text, onlyWithHint = true)
            M3Text(text = text, modifier = named.then(modifier).atLeastOneLine(text, style, measurer))
        }
    }
}

/**
 * `markdown` as SwiftUI's Text draws it ([MarkdownText]): inline styles, and links in the tint (else Material's
 * primary color, as Link), not underlined, as SwiftUI's Text draws them. A disabled Text keeps the links' color,
 * dimmed, but has no links: nothing to tap, and nothing that TalkBack offers as one.
 */
@Composable
private fun rememberMarkdown(markdown: String): AnnotatedString {
    val uriHandler = LocalUriHandler.current
    val logger = LocalActionUILogger.current
    val enabled = LocalActionUIEnabled.current
    val color = (LocalActionUITint.current ?: MaterialTheme.colorScheme.primary).let { if (enabled) it else it.copy(alpha = 0.38f) }
    return remember(markdown, color, enabled, uriHandler, logger) {
        val style = SpanStyle(color = color)
        if (enabled) {
            val styles = TextLinkStyles(style = style)
            MarkdownText.annotatedString(markdown) { url -> LinkAnnotation.Clickable(url, styles) { openMarkdownLink(url, uriHandler, logger) } }
        } else {
            MarkdownText.annotatedString(markdown, linkStyle = style) { null }
        }
    }
}

/**
 * Opens a link of a Text's markdown through the window's UriHandler, as SwiftUI's Text opens one through the
 * openURL action: for less-trusted content it hands on only what the trust policy allows (uriHandlerFor), and a
 * host may provide its own. A URL without a scheme opens nothing, as on Apple, and one that no app takes is logged.
 */
private fun openMarkdownLink(url: String, uriHandler: UriHandler, logger: ActionUILogger) {
    if (linkDestination(url) != LinkDestination.ABSOLUTE) {
        logger.log("Text link '$url' has no scheme; there is nothing to open", LoggerLevel.warning)
        return
    }
    try {
        uriHandler.openUri(url)
    } catch (e: RuntimeException) {
        // Compose's handler throws when no activity takes the URL: nothing opens, as on Apple.
        logger.log("Could not open URL '$url': ${e.javaClass.simpleName}", LoggerLevel.warning)
    }
}

/**
 * Measures the text offered at least its first line's height: given less (a frame shorter than the line),
 * it is measured one line tall and reports that, larger than its constraints, so its parent centers it on
 * them. The line is measured only for a bounded height under three font sizes or line heights, whichever is
 * larger (Compose's default 14 sp with no size given, as with no theme; any bounded height for a size in em),
 * and not for a font past the longest layout length (MAX_LENGTH_DP), whose line
 * Constraints cannot hold: such a text keeps Compose's measure (HugeLengthsTest).
 */
private fun Modifier.atLeastOneLine(text: String, style: TextStyle, measurer: TextMeasurer): Modifier =
    layout { measurable, constraints ->
        var offered = constraints
        val longest = MAX_LENGTH_DP.toFloat().dp.roundToPx()
        // Only sp has a pixel size: a host style in em (relative to the default size) is measured as one not known.
        // With no size (no theme), Compose draws at its default 14 sp. A line height past the size counts too.
        val fontSize = when {
            style.fontSize.isSp -> style.fontSize.toPx()
            !style.fontSize.isSpecified -> 14.sp.toPx()
            else -> null
        }?.let { size -> if (style.lineHeight.isSp) maxOf(size, style.lineHeight.toPx()) else size }
        if (constraints.hasBoundedHeight && (fontSize == null || (constraints.maxHeight < fontSize * 3 && fontSize * 2 < longest))) {
            val width = if (constraints.hasBoundedWidth) minOf(constraints.maxWidth, longest) else longest
            val line = measurer.measure(text, style, maxLines = 1, constraints = Constraints(maxWidth = width)).size.height
            if (constraints.maxHeight < line && line <= longest) {
                // The line kept, the width cut to what Constraints can hold beside it (a row in a horizontal scroll
                // view offers 100,000 across; a line past 8,191 px leaves room for 65,535).
                offered = Constraints.fitPrioritizingHeight(constraints.minWidth, constraints.maxWidth, constraints.minHeight, line)
            }
        }
        val placeable = measurable.measure(offered)
        // At most the largest size a layout can report: asked for its intrinsic width, a text in a huge font is
        // wider than that (StackSlot caps it the same way).
        layout(placeable.width.coerceAtMost(MAX_LAYOUT_SIZE), placeable.height.coerceAtMost(MAX_LAYOUT_SIZE)) {
            placeable.place(0, 0)
        }
    }

/**
 * The authored text content for a `Text` element, before any runtime value:
 * the `markdown` property if present (Apple lets it take precedence over `text`),
 * else the `text` property, else the empty string. Pure, so it is unit-testable
 * and shared by [Text.initialValue] and the builder's fallback.
 */
internal fun resolveStaticText(
    props: kotlinx.serialization.json.JsonObject?,
): String =
    props?.stringProperty("markdown")
        ?: props?.stringProperty("text")
        ?: ""
