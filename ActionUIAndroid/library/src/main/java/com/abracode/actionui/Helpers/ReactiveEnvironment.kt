package com.abracode.actionui.Helpers

import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.ProvidableCompositionLocal
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import com.abracode.actionui.Common.ActionUILogger
import kotlinx.serialization.json.JsonObject

/**
 * The single provider for the environment properties that must react to a host
 * `setElementProperty` write at runtime. It is applied once per element at the
 * shared build entry point (`ViewModifierHelper.BuildViewWithModifiers`) on the
 * host-merged *effective* element (`effectiveElement` / `ViewModel.propertyOverrides`),
 * and in `TemplateHelper` on a row's substituted properties, so a host mutation
 * recomposes the element and its subtree - the Apple contract (views read the
 * mutated `validatedProperties` every render) and web (its runtime applier).
 *
 * **Why one provider, not one per property.** The renderer resolves environment
 * on exactly two axes, and every environment property belongs to one:
 *
 *   * STATIC, provided by the parent off its authored child properties -
 *     [ProvideTextStyleEnvironment] (`font`, `multilineTextAlignment`,
 *     `textSelection`, `buttonStyle`, `controlSize`, `labelsHidden`).
 *   * REACTIVE, provided here off the element's own effective properties - this
 *     provider.
 *
 * So the number of providers is bounded by those two axes, NOT by the property
 * count: a new reactive property is one more entry in the [buildList] below (and
 * its pure resolver), never a new nested wrapper. Everything lands in one
 * [CompositionLocalProvider], so a leaf with several reactive properties pays for
 * one composition group, not one per property.
 *
 * **One composition shape, always.** The provider is emitted for EVERY element,
 * with an empty list when nothing applies. These properties change at runtime, and
 * Compose identifies a composable by its position in the group structure: calling
 * [content] directly for one value and inside a provider for another puts the
 * subtree in a different group, so Compose disposes it and composes it anew. Every
 * `remember` and effect below is lost, and an `AndroidView` releases its view and
 * runs its factory again - a toggle of `hidden` (or `disabled`, `tint`,
 * `foregroundStyle`) on any element destroyed the native views in its subtree.
 * The static [ProvideTextStyleEnvironment] may keep its fast path: its properties
 * are authored, not written at runtime.
 *
 * **Provided locals.**
 *
 *   * `foregroundStyle` -> [LocalContentColor] (read by `Text`)  - OVERRIDES: an
 *     element's own color replaces the inherited one for its subtree, the standard
 *     [CompositionLocalProvider] contract and SwiftUI's inner-wins environment.
 *   * `tint` -> [LocalActionUITint] (read by the controls)       - OVERRIDES.
 *   * `disabled` -> [LocalActionUIEnabled]                       - NARROWS.
 *   * `hidden` -> [LocalActionUIInputEnabled]                    - NARROWS.
 *
 * "Narrows" (`disabled` / `hidden`) means a value is provided ONLY to turn the flag
 * on, so a descendant cannot re-enable what an ancestor removed (SwiftUI AND-down),
 * while an element re-enabling its OWN authored flag inherits the ancestor value;
 * see [disabledLocalOverride] / [inputEnabledLocalOverride] (`ControlEnvironment.kt`),
 * the pure decision functions kept separate so the narrowing rule is unit-testable
 * without composition. The color resolvers ([resolveStyleColor],
 * `TextStyleEnvironment.kt`) are likewise pure.
 */
/**
 * True below an element whose `foregroundStyle` set [LocalContentColor]: a view with a Material default
 * color of its own (a LabeledContent's value in onSurfaceVariant) keeps the author's color instead.
 */
val LocalActionUIForegroundStyled: ProvidableCompositionLocal<Boolean> = compositionLocalOf { false }

/**
 * A ControlGroup child's place among the group's segments: a Button or Menu draws as segment
 * [index] of [count] (Views/ControlGroup.kt).
 */
internal data class ControlGroupSegment(val index: Int, val count: Int)

/**
 * Set by a ControlGroup around each Button or Menu child. The child's own environment (entered
 * with `entersElement`) hands it on as [LocalControlGroupSegment] for that element alone and
 * clears it, so a Button in the child's popover or overlay stays an ordinary button.
 */
internal val LocalPendingControlGroupSegment = staticCompositionLocalOf<ControlGroupSegment?> { null }

/** The ControlGroup segment this element draws as, or null; set for the element alone. */
internal val LocalControlGroupSegment = staticCompositionLocalOf<ControlGroupSegment?> { null }

/**
 * [entersElement] is true only where an element enters its modifier pipeline
 * (ViewModifierHelper.kt), so the ControlGroup segment passes to that element and no further.
 */
@Composable
fun ProvideReactiveEnvironment(
    properties: JsonObject?,
    logger: ActionUILogger? = null,
    entersElement: Boolean = false,
    content: @Composable () -> Unit,
) {
    // Static locals: reading them subscribes nothing, and a segment changes only with the group.
    val pendingSegment = if (entersElement) LocalPendingControlGroupSegment.current else null
    val ownSegment = if (entersElement) LocalControlGroupSegment.current else null
    val foregroundName = properties?.stringProperty("foregroundStyle")
    val tintName = properties?.stringProperty("tint")
    val disabled = disabledLocalOverride(properties, logger)
    val input = inputEnabledLocalOverride(properties)
    // Read only when a color name is actually present to resolve. MaterialTheme.colorScheme
    // is a @ReadOnlyComposable (it emits no group), so this conditional read is legal, keeps
    // the shape stable, and lets a color name (incl. semantic names like "secondary"/"link")
    // map to an adaptive Material role.
    val colorScheme = if (foregroundName != null || tintName != null) MaterialTheme.colorScheme else null
    val provided = buildList {
        colorScheme?.let { scheme ->
            resolveStyleColor(foregroundName, "foregroundStyle", scheme, logger)?.let {
                add(LocalContentColor provides it)
                add(LocalActionUIForegroundStyled provides true)
            }
            resolveStyleColor(tintName, "tint", scheme, logger)?.let { add(LocalActionUITint provides it) }
        }
        disabled?.let { add(LocalActionUIEnabled provides it) }
        input?.let { add(LocalActionUIInputEnabled provides it) }
        if (pendingSegment != null) {
            add(LocalPendingControlGroupSegment provides null)
            add(LocalControlGroupSegment provides pendingSegment)
        } else if (ownSegment != null) {
            add(LocalControlGroupSegment provides null)
        }
    }
    // Always the provider, even with nothing to provide (the class note: one shape).
    CompositionLocalProvider(*provided.toTypedArray()) { content() }
}

/** The foregroundStyle color in force here, or null where none was set above (the theme's text color). */
@Composable
internal fun inheritedForeground(): Color? = if (LocalActionUIForegroundStyled.current) LocalContentColor.current else null

/**
 * Gives a sheet's, full-screen cover's or popover's content the foregroundStyle around the element that
 * presents it, as on iOS, where the modal takes the style of the element's ancestors but not the element's own:
 * SwiftUI attaches it outside the element's own modifiers (measured on iOS 27.2). [color] is that style
 * (ViewModel.modalForeground), or null for none: the modal's Surface color then holds, and the styled flag is
 * cleared so a button in it takes the accent color. One provider for both cases (the class note: one shape),
 * so a style that comes or goes while the modal is open does not compose its content anew.
 */
@Composable
internal fun ProvideModalForeground(color: Color?, content: @Composable () -> Unit) {
    CompositionLocalProvider(
        LocalContentColor provides (color ?: LocalContentColor.current),
        LocalActionUIForegroundStyled provides (color != null),
        content = content,
    )
}
