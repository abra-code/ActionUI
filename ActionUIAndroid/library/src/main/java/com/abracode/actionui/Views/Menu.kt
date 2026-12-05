package com.abracode.actionui.Views

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.RowScope
import androidx.compose.material3.Button as M3Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text as M3Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import com.abracode.actionui.Helpers.rememberActionDispatch
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.ContainerShape
import com.abracode.actionui.Common.LocalActionUIImageRegistry
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.actionui.Helpers.ActionUIButtonStyle
import com.abracode.actionui.Helpers.BuildViewWithModifiers
import com.abracode.actionui.Helpers.effectiveElement
import com.abracode.actionui.Helpers.ChromeSymbolIcon
import com.abracode.actionui.Helpers.LabelIcon
import com.abracode.actionui.Helpers.LocalActionUIButtonStyle
import com.abracode.actionui.Helpers.LocalActionUIEnabled
import com.abracode.actionui.Helpers.LocalActionUITint
import com.abracode.actionui.Helpers.LocalControlGroupSegment
import com.abracode.actionui.Helpers.ProvideTextStyleEnvironment
import com.abracode.actionui.Helpers.selectLabelIcon
import com.abracode.actionui.Helpers.booleanProperty
import com.abracode.actionui.Helpers.disabledLocalOverride
import com.abracode.actionui.Helpers.stringProperty

/**
 * Pull-down menu. Mirror of the Apple `Menu` element (`ActionUI/Views/Menu.swift`),
 * which wraps `SwiftUI.Menu`. Rendered with the native Material3 [DropdownMenu]:
 * a trigger button opens a dropdown whose items are built from the `children`. The
 * trigger shows the `label` view when there is one, else the `title`, else Material's
 * dropdown arrow; it is borderless by default as SwiftUI's Menu is, and takes the
 * inherited `buttonStyle` and `tint` as a Button does ([MenuTrigger]).
 *
 * Children are interpreted as menu items (not rendered as standalone views):
 *   * `Button`  -> a [DropdownMenuItem] showing the button's `title`; tapping it
 *     dispatches the button's `actionID` and dismisses the menu. An icon
 *     (`systemImage` / `materialName:android`, resolved through the shared
 *     `SymbolIcon` helper like `Button`) renders in the Material leading-icon slot.
 *   * `Divider` -> a [HorizontalDivider] between items.
 *   * `Section` -> its `header` as a (disabled) label item, then its `children` as
 *     nested items - a named group.
 *   * anything else -> a best-effort label item (warns); arbitrary view content in
 *     a menu has no Material analog.
 *
 * **Deferred vs. Apple.** Nested submenus collapse to inline items.
 */
object Menu : ActionUIViewConstruction {

    override val insertableContainers = mapOf("children" to ContainerShape.FLAT)

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        val logger = LocalActionUILogger.current
        val title = element.properties?.stringProperty("title").orEmpty()
        val items = element.children.orEmpty()
        var expanded by remember { mutableStateOf(false) }
        // SwiftUI `.disabled` (set here or on any ancestor) -> M3 `enabled`.
        val enabled = LocalActionUIEnabled.current
        val open = { expanded = true }

        // What the trigger shows, as in SwiftUI: the `label` view, else the title; with neither, Material's
        // dropdown arrow (SwiftUI draws nothing there, which would leave a control nobody can see; GTK
        // shows its arrow too).
        // A label of a type nothing registered falls back to the title, with a warning.
        val label = element.label
        val labelBuilder = label?.let { ActionUIRegistry.lookup(it.type) }
        if (label != null && labelBuilder == null) {
            remember(label.type) {
                logger.log("Menu ${element.id}: its label is a '${label.type}', which is not available; showing the title", LoggerLevel.warning)
            }
        }
        val trigger: @Composable RowScope.() -> Unit = {
            when {
                label != null && labelBuilder != null -> ProvideTextStyleEnvironment(label.properties, logger) {
                    labelBuilder.BuildViewWithModifiers(label, Modifier)
                }
                title.isNotEmpty() -> M3Text(title)
                else -> ChromeSymbolIcon(MENU_ARROW_SYMBOL, contentDescription = MENU_FALLBACK_NAME)
            }
        }

        val segment = LocalControlGroupSegment.current
        // As a segment the Box passes the segment's size down as a minimum (ControlGroup.kt).
        Box(modifier = modifier, propagateMinConstraints = segment != null) {
            if (segment != null) {
                // A ControlGroup segment (ControlGroup.kt), filling the segment's width.
                ControlGroupSegmentButton(
                    segment = segment,
                    onClick = open,
                    enabled = enabled,
                    modifier = Modifier,
                    contentColor = MaterialTheme.colorScheme.onSurface,
                    content = trigger,
                )
            } else {
                MenuTrigger(onClick = open, enabled = enabled, content = trigger)
            }
            DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
                items.forEach { child -> MenuChild(child, logger) { expanded = false } }
            }
        }
    }
}

/** The Material Symbol a Menu with neither a title nor a label shows. */
internal const val MENU_ARROW_SYMBOL = "arrow_drop_down"

/** What accessibility tools read for a Menu with neither a title nor a label. */
internal const val MENU_FALLBACK_NAME = "Menu"

/**
 * A Menu's trigger in the inherited `buttonStyle`, as SwiftUI styles a Menu: borderless by default (tinted
 * text, a Material [TextButton]), `plain` in the text color, `bordered` tonal, `borderedProminent` filled.
 * A tint colors it as it does a Button (Views/Button.kt).
 */
@Composable
private fun MenuTrigger(onClick: () -> Unit, enabled: Boolean, content: @Composable RowScope.() -> Unit) {
    val tint = LocalActionUITint.current
    when (LocalActionUIButtonStyle.current) {
        ActionUIButtonStyle.BORDERED_PROMINENT -> M3Button(
            onClick = onClick, enabled = enabled, content = content,
            colors = if (tint != null) ButtonDefaults.buttonColors(containerColor = tint) else ButtonDefaults.buttonColors(),
        )
        ActionUIButtonStyle.BORDERED -> FilledTonalButton(
            onClick = onClick, enabled = enabled, content = content,
            colors = if (tint != null) {
                ButtonDefaults.filledTonalButtonColors(containerColor = tint.copy(alpha = 0.15f), contentColor = tint)
            } else {
                ButtonDefaults.filledTonalButtonColors()
            },
        )
        ActionUIButtonStyle.PLAIN -> TextButton(
            onClick = onClick, enabled = enabled, content = content,
            colors = ButtonDefaults.textButtonColors(contentColor = tint ?: LocalContentColor.current),
        )
        else -> TextButton(
            onClick = onClick, enabled = enabled, content = content,
            colors = if (tint != null) ButtonDefaults.textButtonColors(contentColor = tint) else ButtonDefaults.textButtonColors(),
        )
    }
}

/** Classifies a `Menu` child into the kind of menu item it produces. Pure, testable. */
internal enum class MenuItemKind { Action, Divider, Section, Other }

internal fun menuItemKind(child: ActionUIElement): MenuItemKind = when (child.type) {
    "Button" -> MenuItemKind.Action
    "Divider" -> MenuItemKind.Divider
    "Section" -> MenuItemKind.Section
    else -> MenuItemKind.Other
}

/**
 * Renders one menu child as item(s); [dismiss] closes the menu after an action.
 * Internal so the toolbar `secondaryAction` overflow can reuse it.
 *
 * Children are interpreted, not registry-built: a `Button` here is a semantic
 * action declaration (title / icon / `actionID`) whose presentation the menu
 * owns - a [DropdownMenuItem], not the filled `M3Button` the registry would
 * render. Same pattern as the toolbar chrome's `RenderChrome`
 * (`Helpers/ToolbarHelper.kt`), which documents the rationale. Not being built through
 * BuildViewWithModifiers, an item reads the host's runtime changes here (effectiveElement): a
 * Section's inserted or removed items, and an item's changed properties.
 */
@Composable
internal fun MenuChild(authored: ActionUIElement, logger: ActionUILogger, dismiss: () -> Unit) {
    val child = effectiveElement(authored)
    // A hidden item is left out: a menu has no layout to keep its place in. A disabled one is drawn grayed
    // and does nothing, as Apple draws a disabled menu Button; a disabled Section disables its items.
    if (child.properties?.booleanProperty("hidden") == true) return
    val enabled = LocalActionUIEnabled.current && disabledLocalOverride(child.properties, logger) != false
    when (menuItemKind(child)) {
        MenuItemKind.Action -> {
            val props = child.properties
            val label = props?.stringProperty("title").orEmpty()
            val actionID = props?.stringProperty("actionID")
            val dispatch = rememberActionDispatch()
            // A Button's icon (`systemImage` / `materialName:android`) renders in the
            // Material leading-icon slot, through the same glyph helper as `Button`.
            val imageRegistry = LocalActionUIImageRegistry.current
            val iconSource = remember(props, imageRegistry) { selectLabelIcon(props, "assetImage", "Menu item", logger, imageRegistry) }
            DropdownMenuItem(
                text = { M3Text(label) },
                leadingIcon = iconSource?.let { source ->
                    {
                        LabelIcon(
                            source = source,
                            imageScale = props?.stringProperty("imageScale"),
                            contentDescription = props?.stringProperty("accessibilityLabel"),
                            elementName = "Menu item",
                            logger = logger,
                        )
                    }
                },
                onClick = {
                    dismiss()
                    actionID?.let { dispatch.fire(it, viewID = child.id, viewPartID = 0) }
                },
                enabled = enabled,
            )
        }
        MenuItemKind.Divider -> HorizontalDivider()
        MenuItemKind.Section -> {
            child.properties?.stringProperty("header")?.let { header ->
                DropdownMenuItem(
                    text = { M3Text(header, style = MaterialTheme.typography.labelMedium) },
                    onClick = {},
                    enabled = false,
                )
            }
            CompositionLocalProvider(LocalActionUIEnabled provides enabled) {
                child.children.orEmpty().forEach { MenuChild(it, logger, dismiss) }
            }
        }
        MenuItemKind.Other -> {
            logger.log("Menu child '${child.type}' is not a menu item; showing a plain label", LoggerLevel.warning)
            val label = child.properties?.stringProperty("title")
                ?: child.properties?.stringProperty("text")
                ?: child.type
            DropdownMenuItem(text = { M3Text(label) }, onClick = { dismiss() }, enabled = enabled)
        }
    }
}
