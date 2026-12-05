package com.abracode.actionui.Views

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text as M3Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import com.abracode.actionui.Helpers.rememberActionDispatch
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalWindowModel
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.actionui.Helpers.LocalActionUIEnabled
import com.abracode.actionui.Helpers.stringProperty
import com.abracode.actionui.Helpers.primitiveOrNull
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull

/**
 * Which flavor of text input to render. [Plain] is the analog of Apple's
 * `TextField`; [Secure] of `SecureField` (masked input).
 */
internal enum class TextInputKind { Plain, Secure }

/**
 * Shared renderer for the two single-value text-input elements, the Android
 * counterpart of the work Apple shares through `TextFieldFocusContainer.swift`.
 * [TextField] and [SecureField] are thin builders over this, mirroring how the
 * shape elements share [ShapeView].
 *
 * Both fields map onto a Material3 [OutlinedTextField] - the closest Material
 * analog to the bordered/rounded style SwiftUI uses by default - with:
 *
 *   * `title`  -> floating label (SwiftUI's Form/LabeledContent label).
 *   * `prompt` -> placeholder shown while empty.
 *   * `text`   -> initial value (for [Plain], also falls back to a stringified
 *     `value` so format-authored JSON still shows something - see deferral note).
 *   * `actionID` -> dispatched through [ActionUIModel] on keyboard submit
 *     (the IME "Done" action), matching SwiftUI's `onSubmit`.
 *   * `valueChangeActionID` -> dispatched on every text change, matching the
 *     Apple binding's `set` closure.
 *
 * [Plain] additionally honors `axis: "vertical"` (multi-line, growing) and
 * `lineLimit` (exact `N` or `{min?, max?}`); [Secure] is always single-line and
 * masks input with a [PasswordVisualTransformation].
 *
 * **State.** When a [com.abracode.actionui.Common.WindowModel] is in scope (the
 * normal case under `ActionUI.Render`), the value is owned by this element's
 * [com.abracode.actionui.Common.ViewModel], looked up via [LocalWindowModel] by
 * element id. That ViewModel value is Compose snapshot state, so a host
 * `ActionUIModel.setElementValue(...)` recomposes the field, and an edit writes
 * back so `getElementValue(...)` reads the live text - the bidirectional bridge
 * Apple exposes. Host binding requires the element to carry a positive `id`.
 * Absent a window (e.g. a control rendered standalone), the value falls back to
 * local [rememberSaveable] state, preserving the earlier Phase-1 behavior.
 *
 * **Deferred vs. Apple.** For [Plain], numeric `format`/`fractionLength`/
 * `currencyCode` (Apple's `NumberFormatSpec`) are not ported; such a field
 * renders as plain text and any `value` is shown as its string form. For both,
 * `textContentType` (an iOS autofill hint) has no portable Compose equivalent and
 * is ignored after validation, consistent with the resolver's "unrecognized
 * properties are ignored" rule.
 */
@Composable
internal fun TextInputField(
    element: ActionUIElement,
    modifier: Modifier,
    kind: TextInputKind,
) {
    val props = element.properties
    val logger = LocalActionUILogger.current
    val dispatch = rememberActionDispatch()

    val title = props?.stringProperty("title") ?: ""
    val prompt = props?.stringProperty("prompt")
    val actionID = props?.stringProperty("actionID")
    val valueChangeActionID = props?.stringProperty("valueChangeActionID")

    val initialValue = textInputInitialValue(props, kind)

    // textContentType is an iOS autofill hint with no portable Compose mapping;
    // validate the Secure vocabulary (parity with the Apple side) then ignore.
    props?.stringProperty("textContentType")?.let { type ->
        if (kind == TextInputKind.Secure &&
            type !in setOf("password", "newPassword", "oneTimeCode")
        ) {
            logger.log(
                "SecureField textContentType must be 'password', 'newPassword', " +
                    "or 'oneTimeCode'; ignoring '$type'",
                LoggerLevel.warning
            )
        }
    }

    val isVertical = kind == TextInputKind.Plain && props?.let { p ->
        p.stringProperty("axis")?.let { axis ->
            if (axis != "vertical" && axis != "horizontal") {
                logger.log(
                    "TextField axis must be \"vertical\" or \"horizontal\"; ignoring '$axis'",
                    LoggerLevel.warning
                )
            }
            axis == "vertical"
        }
    } == true

    val (minLines, maxLines) =
        if (isVertical) parseLineLimit(props?.get("lineLimit")) else 1 to 1

    // Bind to this element's ViewModel value when a window is in scope (enables
    // the host get/setElementValue bridge); otherwise hold the value locally.
    // rememberSaveable is called unconditionally (hook rule) and only read on the
    // fallback path; the model was seeded with the same initial value at populate.
    val viewModel = LocalWindowModel.current?.viewModels?.get(element.id)
    var localText by rememberSaveable(element.id) { mutableStateOf(initialValue) }
    val text = if (viewModel != null) (viewModel.value as? String) ?: "" else localText

    val keyboardType = if (kind == TextInputKind.Secure) KeyboardType.Password else KeyboardType.Text
    val visualTransformation =
        if (kind == TextInputKind.Secure) PasswordVisualTransformation() else VisualTransformation.None

    val fireAction: (String?) -> Unit = { id ->
        if (id != null) dispatch.fire(id, viewID = element.id, viewPartID = 0)
    }
    val onValueChange: (String) -> Unit = { new ->
        if (new != text) {
            if (viewModel != null) viewModel.value = new else localText = new
            fireAction(valueChangeActionID)
        }
    }
    val keyboardOptions = KeyboardOptions(
        keyboardType = keyboardType,
        imeAction = if (isVertical) ImeAction.Default else ImeAction.Done,
    )

    // A field the author gave its own background (a `background` color or view) is drawn plain, as
    // SwiftUI's plain field style draws only what the JSON asks for (owner, 2026-12-04): the Material
    // outline inside the author's box was a second frame. Its placeholder is the prompt, else the title,
    // as SwiftUI shows a plain field's title while it is empty.
    if (hasOwnBackground(element)) {
        PlainTextInput(
            text = text,
            onValueChange = onValueChange,
            modifier = modifier,
            placeholder = prompt ?: title.takeIf { it.isNotEmpty() },
            singleLine = !isVertical,
            minLines = minLines,
            maxLines = maxLines,
            visualTransformation = visualTransformation,
            keyboardOptions = keyboardOptions,
            onDone = { fireAction(actionID) },
        )
        return
    }

    OutlinedTextField(
        value = text,
        onValueChange = onValueChange,
        modifier = modifier,
        // SwiftUI `.disabled` (set here or on any ancestor) -> M3 `enabled`.
        enabled = LocalActionUIEnabled.current,
        label = if (title.isNotEmpty()) ({ M3Text(title) }) else null,
        placeholder = prompt?.let { { M3Text(it) } },
        singleLine = !isVertical,
        minLines = minLines,
        maxLines = maxLines,
        visualTransformation = visualTransformation,
        keyboardOptions = keyboardOptions,
        keyboardActions = KeyboardActions(onDone = { fireAction(actionID) }),
    )
}

/** Whether the author gave the field its own background: a `background` color, or a background view. */
internal fun hasOwnBackground(element: ActionUIElement): Boolean =
    element.properties?.get("background") != null || element.background != null

/**
 * A text input with no chrome of its own, SwiftUI's plain field style: the text, or [placeholder] in the
 * secondary color while it is empty, in the body style with the inherited font over it and the current content color; the cursor in the
 * theme's primary color. Its frame, padding and background come from the element's own properties.
 */
@Composable
private fun PlainTextInput(
    text: String,
    onValueChange: (String) -> Unit,
    modifier: Modifier,
    placeholder: String?,
    singleLine: Boolean,
    minLines: Int,
    maxLines: Int,
    visualTransformation: VisualTransformation,
    keyboardOptions: KeyboardOptions,
    onDone: () -> Unit,
) {
    val enabled = LocalActionUIEnabled.current
    val colors = MaterialTheme.colorScheme
    val baseColor = LocalContentColor.current.takeIf { it != Color.Unspecified } ?: colors.onSurface
    // The body style with LocalTextStyle over it: LocalTextStyle carries the author's `font` and
    // multilineTextAlignment (OutlinedTextField's default textStyle is LocalTextStyle too); under
    // MaterialTheme it already is bodyLarge, so the merge only matters where no theme provides one.
    val textStyle = MaterialTheme.typography.bodyLarge.merge(LocalTextStyle.current)
        .copy(color = if (enabled) baseColor else baseColor.copy(alpha = 0.38f))
    BasicTextField(
        value = text,
        onValueChange = onValueChange,
        modifier = modifier,
        enabled = enabled,
        textStyle = textStyle,
        singleLine = singleLine,
        minLines = minLines,
        maxLines = maxLines,
        visualTransformation = visualTransformation,
        keyboardOptions = keyboardOptions,
        keyboardActions = KeyboardActions(onDone = { onDone() }),
        cursorBrush = SolidColor(colors.primary),
        decorationBox = { inner ->
            // The field's width reaches the text and the placeholder, so a centered or trailing
            // multilineTextAlignment lines up across the whole field, not within the text's own width.
            Box(propagateMinConstraints = true) {
                if (text.isEmpty() && placeholder != null) {
                    M3Text(placeholder, style = textStyle.copy(color = colors.onSurfaceVariant))
                }
                inner()
            }
        },
    )
}

/**
 * The initial string value for a text-input element, used both to seed the
 * element's [com.abracode.actionui.Common.ViewModel] at window populate time and
 * as the local-fallback value. `text` wins; for [TextInputKind.Plain] a
 * stringified `value` is the fallback so format-authored JSON still shows its
 * number (numeric formatting itself is deferred). [TextInputKind.Secure] only
 * honors `text`.
 */
internal fun textInputInitialValue(props: JsonObject?, kind: TextInputKind): String =
    props?.stringProperty("text")
        ?: (props?.get("value")?.primitiveOrNull?.contentOrNull?.takeIf { kind == TextInputKind.Plain })
        ?: ""

/**
 * Resolves a `lineLimit` property into Compose `(minLines, maxLines)`.
 *
 *   * exact `N`        -> `(1, N)`  (cap at N lines, like SwiftUI `.lineLimit(N)`).
 *   * `{min, max}`     -> `(min, max)`.
 *   * `{min}`          -> `(min, MAX_VALUE)` (grows without an upper bound).
 *   * `{max}`          -> `(1, max)`.
 *   * absent / invalid -> `(1, MAX_VALUE)` (the OutlinedTextField default range).
 */
private fun parseLineLimit(element: JsonElement?): Pair<Int, Int> {
    if (element == null) return 1 to Int.MAX_VALUE
    (element as? JsonPrimitive)?.intOrNull?.let { exact -> return 1 to exact }
    (element as? JsonObject)?.let { obj ->
        val min = (obj["min"] as? JsonPrimitive)?.intOrNull ?: 1
        val max = (obj["max"] as? JsonPrimitive)?.intOrNull ?: Int.MAX_VALUE
        return min to max
    }
    return 1 to Int.MAX_VALUE
}
