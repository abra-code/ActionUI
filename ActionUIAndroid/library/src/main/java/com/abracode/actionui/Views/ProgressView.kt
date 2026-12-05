package com.abracode.actionui.Views

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text as M3Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.hideFromAccessibility
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.unit.dp
import com.abracode.actionui.Helpers.LocalActionUIForegroundStyled
import com.abracode.actionui.Helpers.rememberActionDispatch
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIValueType
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.actionui.Common.LocalWindowModel
import com.abracode.actionui.Helpers.LocalActionUITint
import com.abracode.actionui.Helpers.numberProperty
import com.abracode.actionui.Helpers.stringProperty
import com.abracode.actionui.Helpers.LocalActionUIEnabled
import com.abracode.actionui.Helpers.LocalActionUILabelsHidden
import kotlinx.serialization.json.JsonPrimitive

/**
 * Renders a determinate progress bar or an indeterminate spinner.
 *
 * Mirror of the Apple `ProgressView` element (`ActionUI/Views/ProgressView.swift`),
 * which wraps `SwiftUI.ProgressView`. The element is **determinate** when a valid
 * `value` is supplied (and `value <= total`), otherwise **indeterminate**:
 *
 *   * determinate   -> Material3 [LinearProgressIndicator] (a bar), matching
 *     SwiftUI's default `ProgressView(value:total:)` rendering.
 *     The bar, determinate or not, spans the width it is offered, as SwiftUI's
 *     does (Material's own default is a fixed 240 dp), except an automatic one
 *     with no `value` in its JSON that gets one at runtime: a stack does not
 *     know it is a bar, so it keeps the 240 dp default.
 *   * indeterminate -> Material3 [CircularProgressIndicator] (a spinner),
 *     matching SwiftUI's `ProgressView()` / iOS `.progressViewStyle(.circular)`.
 *
 * `progressViewStyle` overrides that pairing in either direction, mirroring the
 * Apple property of the same name: `"linear"` gives a bar even when the progress
 * is indeterminate - Material's indeterminate [LinearProgressIndicator], the
 * counterpart of SwiftUI's `.progressViewStyle(.linear)` - and `"circular"`
 * gives a ring even when it is determinate.
 *
 * **Supported properties.**
 *   * `value` - current progress, `0.0...total`. Omit (or supply an invalid /
 *     out-of-range value) for an indeterminate spinner.
 *   * `total` - maximum; defaults to `1.0` when `value` is present. Must be `> 0`.
 *   * `title` - optional label: above a bar, at its leading edge; under a spinner or ring, centered
 *     and in the secondary color, as SwiftUI draws them (measured on iOS: the spinner, about 6 points,
 *     then the title, the column as wide as the wider of the two). Screen readers read the view as
 *     one item named after the title, with the progress; an `accessibilityLabel` names it instead.
 *   * `progressViewStyle` - `"automatic"` (the pairing above), `"linear"` or
 *     `"circular"`. An unrecognized value warns and falls back to automatic.
 *   * `actionID` - dispatched through [ActionUIModel] on tap, like `Button`.
 *   * plus the universal modifiers resolved by `applyCommonProperties`, applied
 *     to the enclosing [Column] via [modifier].
 *
 * **Value bridge.** Like Apple, `ProgressView` declares [ActionUIValueType.DOUBLE]
 * (Apple's `Double?`): a host can drive the progress at runtime via
 * `ActionUIModel.setElementValue(id, <Double>)`. As on Apple, the
 * `states["progress"]` override (set with `setElementState`) wins over the value
 * bridge, which in turn wins over the static `value` property; setting the value
 * `null` (no override and no property) reverts to the indeterminate spinner.
 * `initialValue` seeds from a pre-set runtime value or the `value` property,
 * matching Apple's `ProgressView.swift`. Static usage is unchanged.
 *
 * Sample JSON:
 * ```
 * { "type": "ProgressView", "properties": { "value": 0.5, "total": 1.0, "title": "Loading" } }
 * { "type": "ProgressView" }   // indeterminate spinner
 * { "type": "ProgressView", "properties": { "progressViewStyle": "linear" } }  // indeterminate BAR
 * ```
 */
object ProgressView : ActionUIViewConstruction {
    /** Apple's `states["progress"]` key: a runtime override of the displayed progress. */
    private const val PROGRESS_STATE_KEY = "progress"

    override val valueType = ActionUIValueType.DOUBLE

    // Non-null only when a runtime value was set; null means "use the static
    // value property" (the builder reads it). Mirrors Apple's
    // `ProgressView.initialValue`, which returns `model.value as? Double`.
    override fun initialValue(element: ActionUIElement): Any? = null

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        val props = element.properties
        val logger = LocalActionUILogger.current
        val title = props?.stringProperty("title")
        val actionID = props?.stringProperty("actionID")
        val dispatch = rememberActionDispatch()
        // remember()ed on the properties: this composable recomposes on every
        // progress tick (that is what the value bridge and states["progress"]
        // are for), and resolving on each pass would log the invalid-style
        // warning hundreds of times for one bad string.
        val style = remember(props) {
            resolveProgressViewStyle(props?.stringProperty("progressViewStyle"), logger)
        }

        // Effective progress (Apple precedence): states["progress"] override >
        // the value bridge (a host write) > the static `value` property. Null at
        // every level -> indeterminate.
        val viewModel = LocalWindowModel.current?.viewModels?.get(element.id)
        val stateProgress = viewModel?.states?.get(PROGRESS_STATE_KEY) as? Double
        val runtimeValue = viewModel?.value as? Double
        val value = stateProgress ?: runtimeValue ?: props?.numberProperty("value")
        val total = props?.numberProperty("total") ?: if (value != null) 1.0 else null
        val determinate = value != null && value >= 0.0 &&
            total != null && total > 0.0 && value <= total
        val fraction = if (determinate) (value!! / total!!).toFloat() else 0f

        val rootModifier = if (actionID != null) {
            modifier.clickable(enabled = LocalActionUIEnabled.current) {
                dispatch.fire(actionID, viewID = element.id, viewPartID = 0)
            }
        } else {
            modifier
        }

        // SwiftUI `.tint` colors the progress indicator; an inherited tint maps
        // to the bar's / spinner's color.
        val tint = LocalActionUITint.current

        // Which SHAPE to draw is now a separate question from whether the
        // progress is known. "automatic" keeps the historical pairing.
        val linear = when (style) {
            ProgressViewStyle.Linear -> true
            ProgressViewStyle.Circular -> false
            ProgressViewStyle.Automatic -> determinate
        }

        // The bar fills only where the element tree says it is a bar (Common/StackFlexibility.kt
        // expandsAlong): one whose value arrives at runtime is not known to a stack as flexible, is
        // measured against the whole row, and would push its siblings out of an HStack.
        val barModifier = if (style == ProgressViewStyle.Linear || props?.get("value") != null) Modifier.fillMaxWidth() else Modifier
        // One screen-reader item, as on Apple, Linux and Windows: this column, named after the title and
        // carrying the progress ("Loading, 50 percent"). An accessibilityLabel, set on this same node by the
        // outer modifiers, names it instead, so the title is then left out. On one node the outermost
        // contentDescription replaces the others, so the title's goes first in the chain and carries the
        // hint the outer modifiers would otherwise have read alone (as Chart does). The title text is not
        // read again, and the Material indicator, its own merge boundary (a second item), is hidden from
        // screen readers.
        val authored = { key: String ->
            (props?.get(key) as? JsonPrimitive)?.takeIf { it.isString }?.content?.takeIf { it.isNotEmpty() }
        }
        val named = if (title == null || authored("accessibilityLabel") != null) {
            Modifier
        } else {
            val described = listOfNotNull(title, authored("accessibilityHint")).joinToString(". ")
            Modifier.semantics { contentDescription = described }
        }
        // labelsHidden hides the title, which still names the item, as SwiftUI's .labelsHidden() (measured
        // on iOS 27 and macOS 27: a titled bar or spinner is then the size of an untitled one).
        val shownTitle = if (LocalActionUILabelsHidden.current) null else title
        val rangeInfo = if (determinate) ProgressBarRangeInfo(fraction, 0f..1f) else ProgressBarRangeInfo.Indeterminate
        val indicatorModifier = Modifier.semantics {
            hideFromAccessibility()
            testTag = PROGRESS_INDICATOR_TAG
        }
        Column(
            modifier = named.then(rootModifier).semantics(mergeDescendants = true) {
                progressBarRangeInfo = rangeInfo
            },
            horizontalAlignment = if (linear) Alignment.Start else Alignment.CenterHorizontally,
        ) {
            if (shownTitle != null && linear) M3Text(text = shownTitle, modifier = Modifier.clearAndSetSemantics { testTag = PROGRESS_TITLE_TAG })
            when {
                linear && determinate && tint != null ->
                    LinearProgressIndicator(progress = { fraction }, modifier = barModifier.then(indicatorModifier), color = tint)
                linear && determinate -> LinearProgressIndicator(progress = { fraction }, modifier = barModifier.then(indicatorModifier))
                linear && tint != null -> LinearProgressIndicator(modifier = barModifier.then(indicatorModifier), color = tint)
                linear -> LinearProgressIndicator(modifier = barModifier.then(indicatorModifier))
                determinate && tint != null ->
                    CircularProgressIndicator(progress = { fraction }, modifier = indicatorModifier, color = tint)
                determinate -> CircularProgressIndicator(progress = { fraction }, modifier = indicatorModifier)
                tint != null -> CircularProgressIndicator(modifier = indicatorModifier, color = tint)
                else -> CircularProgressIndicator(modifier = indicatorModifier)
            }
            if (shownTitle != null && !linear) {
                Spacer(Modifier.height(6.dp))
                // An author's foregroundStyle on the view or an ancestor keeps its color.
                M3Text(
                    text = shownTitle,
                    modifier = Modifier.clearAndSetSemantics { testTag = PROGRESS_TITLE_TAG },
                    color = if (LocalActionUIForegroundStyled.current) LocalContentColor.current
                        else MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

/** Test tags of a ProgressView's title text and indicator, which screen readers skip (the column is read). */
internal const val PROGRESS_TITLE_TAG = "ProgressViewTitle"
internal const val PROGRESS_INDICATOR_TAG = "ProgressViewIndicator"

/** The ProgressView shapes the Android renderer supports. */
internal enum class ProgressViewStyle { Automatic, Linear, Circular }

/**
 * Maps the JSON `progressViewStyle` to a [ProgressViewStyle]. `null`/`"automatic"`
 * keeps the determinate-bar / indeterminate-spinner pairing; `"linear"` and
 * `"circular"` force the shape. Any other value warns and falls back to
 * automatic, parity with the Apple `validateProperties` default.
 */
internal fun resolveProgressViewStyle(raw: String?, logger: ActionUILogger): ProgressViewStyle = when (raw) {
    null, "automatic" -> ProgressViewStyle.Automatic
    "linear" -> ProgressViewStyle.Linear
    "circular" -> ProgressViewStyle.Circular
    else -> {
        logger.log(
            "ProgressView progressViewStyle '$raw' is not recognized; using automatic",
            LoggerLevel.warning
        )
        ProgressViewStyle.Automatic
    }
}
