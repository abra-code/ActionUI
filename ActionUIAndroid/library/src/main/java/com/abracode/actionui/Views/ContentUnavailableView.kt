package com.abracode.actionui.Views

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text as M3Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIValueType
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.LocalActionUIImageRegistry
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalWindowModel
import com.abracode.actionui.Common.ownNameModifier
import com.abracode.actionui.Helpers.ChromeSymbolIcon
import com.abracode.actionui.Helpers.LabelIcon
import com.abracode.actionui.Helpers.booleanProperty
import com.abracode.actionui.Helpers.selectLabelIcon
import com.abracode.actionui.Helpers.stringProperty

/**
 * Standard empty-state placeholder: a title with an optional description. Mirror
 * of the Apple `ContentUnavailableView` element
 * (`ActionUI/Views/ContentUnavailableView.swift`), which wraps
 * `SwiftUI.ContentUnavailableView`.
 *
 * **Value-bearing.** Like Apple, it declares [ActionUIValueType.STRING]: the
 * primary message is the [com.abracode.actionui.Common.ViewModel] value, so a
 * host can update the title (or the search query) at runtime via
 * `ActionUIModel.setElementValue(...)` and it recomposes.
 *
 * **Supported properties.**
 *   * `title` - primary message (defaults to `"No Content"`); overridden by the
 *     runtime value when set.
 *   * `description` - optional secondary text.
 *   * `search` - when `true`, shows the search empty-state message built by
 *     [contentUnavailableSearchText] and SwiftUI's description under it
 *     ([CONTENT_UNAVAILABLE_SEARCH_DESCRIPTION]); `title`/`description` are then ignored.
 *   * `query` - the search term shown in the search message (also settable via
 *     the runtime value).
 *   * `systemImage` - a large hero SF Symbol above the title, drawn through the
 *     shared `SymbolIcon` helper ([LabelIcon]); `materialName:android` is the
 *     explicit-glyph escape hatch. Ignored in the `search` variant (matching
 *     Apple). Tinted `onSurfaceVariant` to read as the secondary empty-state icon.
 *   * plus the universal modifiers resolved by `applyCommonProperties` (via
 *     [modifier]).
 *
 * The content is centered horizontally; vertical centering depends on the height
 * the parent gives it (no greedy fill, the stance the shapes take).
 */
object ContentUnavailableView : ActionUIViewConstruction {
    override val valueType = ActionUIValueType.STRING

    /** Hero symbol size (sp) when JSON gives no explicit `materialSize`. */
    private const val HERO_ICON_SIZE_SP = 48f

    override fun initialValue(element: ActionUIElement): Any? {
        val props = element.properties
        return if (props?.booleanProperty("search") == true) {
            props.stringProperty("query") ?: ""
        } else {
            props?.stringProperty("title") ?: "No Content"
        }
    }

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        val logger = LocalActionUILogger.current
        val props = element.properties
        val viewModel = LocalWindowModel.current?.viewModels?.get(element.id)
        val runtimeValue = viewModel?.value as? String

        val isSearch = props?.booleanProperty("search") == true
        val title: String
        val description: String?
        if (isSearch) {
            title = contentUnavailableSearchText(runtimeValue ?: props?.stringProperty("query") ?: "")
            description = CONTENT_UNAVAILABLE_SEARCH_DESCRIPTION
        } else {
            title = runtimeValue ?: props?.stringProperty("title") ?: "No Content"
            description = props?.stringProperty("description")
        }

        // Hero icon. The search variant shows the built-in magnifier (Apple's
        // ContentUnavailableView.search), the custom variant its authored symbol.
        val imageScale = props?.stringProperty("imageScale")
        val imageRegistry = LocalActionUIImageRegistry.current
        val iconSource = remember(props, imageRegistry) {
            if (isSearch) null else selectLabelIcon(props, "imageName", "ContentUnavailableView", logger, imageRegistry)
        }

        Column(
            modifier = ownNameModifier(props, title, onlyWithHint = true).then(modifier).fillMaxWidth().padding(16.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            // Large secondary symbol above the message (sized for a hero, not a font run).
            // accessibilityLabel rides [modifier] as semantics via the shared
            // pipeline; a glyph-level copy would be announced twice.
            if (isSearch) {
                ChromeSymbolIcon(
                    name = "search",
                    contentDescription = null,
                    sizeSp = HERO_ICON_SIZE_SP,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            } else {
                LabelIcon(
                    source = iconSource,
                    imageScale = imageScale,
                    contentDescription = null,
                    elementName = "ContentUnavailableView",
                    defaultSizeSp = HERO_ICON_SIZE_SP,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    logger = logger,
                )
            }
            M3Text(title, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
            if (!description.isNullOrEmpty()) {
                M3Text(
                    description,
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = TextAlign.Center,
                )
            }
        }
    }
}

/**
 * The search empty-state message: `"No Results"` when [query] is empty, else
 * "No Results for" the query in curly quotes, as SwiftUI's
 * `ContentUnavailableView.search` / `.search(text:)` titles it (the Linux renderer does the same).
 * Pure and unit-testable.
 */
internal fun contentUnavailableSearchText(query: String): String =
    if (query.isEmpty()) "No Results" else "No Results for \u201C$query\u201D"

/** The search variant's description, as SwiftUI shows it under the title (English, as on Linux). */
internal const val CONTENT_UNAVAILABLE_SEARCH_DESCRIPTION = "Check the spelling or try a new search."
