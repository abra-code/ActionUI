package com.abracode.actionui.Views

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text as M3Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.abracode.actionui.Helpers.LabeledControlRow
import com.abracode.actionui.Helpers.rememberActionDispatch
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIValueType
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalWindowModel
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.actionui.Helpers.LocalActionUIEnabled
import com.abracode.actionui.Helpers.LocalActionUILabelsHidden
import com.abracode.actionui.Helpers.LocalActionUITint
import com.abracode.actionui.Helpers.LocalTemplateContext
import com.abracode.actionui.Helpers.TemplateHelper
import com.abracode.actionui.Helpers.intProperty
import com.abracode.actionui.Helpers.booleanProperty
import com.abracode.actionui.Helpers.stringProperty

/**
 * On/off control. Mirror of the Apple `Toggle` element
 * (`ActionUI/Views/Toggle.swift`), which wraps `SwiftUI.Toggle`. The first
 * **Boolean**-valued control on the Android state bridge: it declares
 * [ActionUIValueType.BOOLEAN], so a host can read it with
 * `ActionUIModel.getElementValue(...)` and write it with
 * `setElementValueFromString(..., "true")`, and the control recomposes.
 *
 * Rendered as a Material3 [Switch] (default) or [Checkbox] with the `title`
 * label leading, or as a push button holding the title. Property mapping:
 *
 *   * `isOn`  - initial on/off state (defaults to `false`), seeded into the
 *     element's [com.abracode.actionui.Common.ViewModel] at populate time.
 *   * `title` - label text (defaults to `"Toggle"`, matching Apple).
 *   * `style` - `"switch"` (default), `"checkbox"` or `"button"` (a push button with the title, filled while on).
 *   * `actionID` - dispatched through [ActionUIModel] on every user change, with
 *     the new Boolean as `context` (parity with the Apple binding setter, which
 *     fires only on interaction - not on programmatic value changes).
 *
 * **State.** When a [com.abracode.actionui.Common.WindowModel] is in scope the
 * value is owned by the element's `ViewModel` (looked up via [LocalWindowModel]
 * by id); otherwise it falls back to local [rememberSaveable] state. Host binding
 * requires a positive element `id`. Same dual-path binding the text controls use.
 *
 * **In a data-driven template** the row data is the source of truth (see
 * `Helpers/TemplateHelper.kt`): `isOn` is read from the row, and when it is exactly
 * one column reference a user toggle writes "true" or "false" into that cell of the
 * container's rows, then fires `actionID` with `viewID` = the container's id,
 * `viewPartID` = the row index and `context` = the new Boolean. Any other `isOn` in a
 * template is display-only. A rows change made by the host fires nothing.
 */
object Toggle : ActionUIViewConstruction {
    override val valueType = ActionUIValueType.BOOLEAN

    override fun initialValue(element: ActionUIElement): Any? =
        element.properties?.booleanProperty("isOn") ?: false

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        val props = element.properties
        val logger = LocalActionUILogger.current

        // SwiftUI `.labelsHidden()` (set here or on any ancestor): the control
        // shows no label but keeps its value visible.
        val title = if (LocalActionUILabelsHidden.current) "" else props?.stringProperty("title") ?: "Toggle"
        val actionID = props?.stringProperty("actionID")
        val dispatch = rememberActionDispatch()
        val initial = props?.booleanProperty("isOn") ?: false
        val style = resolveToggleStyle(props?.stringProperty("style"), logger)

        // Template row: the row data holds the state (TemplateHelper has already read `isOn`
        // from the row), and a user toggle is written back into the owning container's rows.
        val templateContext = LocalTemplateContext.current
        val container = templateContext?.let { LocalWindowModel.current?.viewModels?.get(it.parentID) }
        val column = props?.intProperty(TemplateHelper.IS_ON_COLUMN_KEY)
        if (templateContext != null && column == null) {
            TemplateHelper.warnOnce(
                "Toggle isOn in a template must be a single column reference such as \"\$1\" to keep its state; this Toggle is display-only",
                logger,
            )
        }

        // Bind to the ViewModel value when a window is in scope; else local state.
        val viewModel = LocalWindowModel.current?.viewModels?.get(element.id)
        var localChecked by rememberSaveable(element.id) { mutableStateOf(initial) }
        val checked = when {
            templateContext != null -> initial
            viewModel != null -> (viewModel.value as? Boolean) ?: initial
            else -> localChecked
        }

        val onChange: (Boolean) -> Unit = { new ->
            if (new != checked) {
                if (templateContext != null) {
                    TemplateHelper.commitRowToggle(new, container, templateContext, column, actionID, dispatch)
                } else {
                    if (viewModel != null) viewModel.value = new else localChecked = new
                    if (actionID != null) {
                        dispatch.fire(actionID, viewID = element.id, viewPartID = 0, context = new)
                    }
                }
            }
        }

        // SwiftUI `.tint` colors the toggle's "on" state; an inherited tint maps
        // to the switch's checked track / the checkbox's checked box.
        val tint = LocalActionUITint.current
        // SwiftUI `.disabled` (set here or on any ancestor) -> M3 `enabled`.
        val enabled = LocalActionUIEnabled.current

        if (style == ToggleStyle.Button) {
            // The title is the button's content, not a label, so it stays with the labels hidden, as on Apple.
            ButtonToggle(props?.stringProperty("title") ?: "Toggle", checked, onChange, enabled, tint, modifier)
            return
        }

        // Compact in a stack; label leading and switch trailing when handed the width (LabeledControlRow).
        LabeledControlRow(modifier = modifier, labelChildren = if (title.isNotEmpty()) 2 else 0) {
            if (title.isNotEmpty()) {
                M3Text(title)
                Spacer(Modifier.width(8.dp))
            }
            when (style) {
                ToggleStyle.Checkbox -> Checkbox(
                    checked = checked,
                    onCheckedChange = onChange,
                    enabled = enabled,
                    colors = if (tint != null) {
                        CheckboxDefaults.colors(checkedColor = tint)
                    } else {
                        CheckboxDefaults.colors()
                    }
                )
                else -> Switch(
                    checked = checked,
                    onCheckedChange = onChange,
                    enabled = enabled,
                    colors = if (tint != null) {
                        SwitchDefaults.colors(checkedTrackColor = tint)
                    } else {
                        SwitchDefaults.colors()
                    }
                )
            }
        }
    }
}

/** The Toggle visual styles the Android renderer supports. */
internal enum class ToggleStyle { Switch, Checkbox, Button }

/**
 * Maps the JSON `style` to a [ToggleStyle]. `null`/`"switch"` -> [ToggleStyle.Switch],
 * `"checkbox"` -> [ToggleStyle.Checkbox], `"button"` -> [ToggleStyle.Button]; any other
 * value warns and falls back to switch, parity with the Apple `validateProperties` default.
 */
internal fun resolveToggleStyle(raw: String?, logger: ActionUILogger): ToggleStyle = when (raw) {
    null, "switch" -> ToggleStyle.Switch
    "checkbox" -> ToggleStyle.Checkbox
    "button" -> ToggleStyle.Button
    else -> {
        logger.log("Toggle style '$raw' is not recognized; using switch", LoggerLevel.warning)
        ToggleStyle.Switch
    }
}

/**
 * The button style: the title in a tonal pill, filled with the accent (or the tint) while on. Smaller
 * than an M3 button, so a row of them (the seven weekdays) fits a phone; the touch target keeps M3's
 * minimum where the row leaves room for it.
 */
@Composable
private fun ButtonToggle(
    title: String,
    checked: Boolean,
    onChange: (Boolean) -> Unit,
    enabled: Boolean,
    tint: Color?,
    modifier: Modifier,
) {
    val scheme = MaterialTheme.colorScheme
    val fill = if (checked) tint ?: scheme.primary else scheme.secondaryContainer
    val content = when {
        !checked -> scheme.onSecondaryContainer
        tint == null -> scheme.onPrimary
        tint.luminance() > 0.5f -> Color.Black
        else -> Color.White
    }
    Box(
        modifier = modifier
            .graphicsLayer { alpha = if (enabled) 1f else 0.38f }
            .clip(CircleShape)
            .background(fill)
            .toggleable(value = checked, enabled = enabled, role = Role.Checkbox, onValueChange = onChange)
            .defaultMinSize(minWidth = 40.dp, minHeight = 40.dp)
            .padding(horizontal = 10.dp),
        contentAlignment = Alignment.Center,
    ) {
        M3Text(title, color = content, style = MaterialTheme.typography.labelLarge, maxLines = 1)
    }
}
