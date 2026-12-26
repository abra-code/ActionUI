package com.abracode.actionui.Common

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredHeight
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.GenericShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ColorScheme
import androidx.compose.ui.Alignment
import androidx.compose.ui.BiasAlignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.scale
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.layout
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.hideFromAccessibility
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.constrainHeight
import androidx.compose.ui.unit.constrainWidth
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import com.abracode.actionui.Helpers.ElementAnimator
import com.abracode.actionui.Helpers.MAX_LENGTH_DP
import com.abracode.actionui.Helpers.booleanProperty
import com.abracode.actionui.Helpers.clampFrameLength
import com.abracode.actionui.Helpers.dpProperty
import com.abracode.actionui.Helpers.floatProperty
import com.abracode.actionui.Helpers.frameLengthProperty
import com.abracode.actionui.Helpers.lengthProperty
import com.abracode.actionui.Helpers.numberProperty
import com.abracode.actionui.Helpers.parseColor
import com.abracode.actionui.Helpers.resolveColorOrSemantic
import com.abracode.actionui.Helpers.stringProperty
import com.abracode.actionui.Helpers.primitiveOrNull
import com.abracode.actionui.Views.ScrollAxis
import com.abracode.actionui.Views.scalesToItsFrame
import com.abracode.actionui.Views.selfScrollingAxis
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull

/**
 * Translates an [ActionUIElement]'s `properties` JSON into a Compose [Modifier]
 * chain. Mirrors the role of `View.swift`'s shared modifier pipeline on the
 * Apple side - properties common to every element type are resolved once here
 * so individual element builders stay focused on their type-specific Composable.
 *
 * Compose has no inheritance equivalent to SwiftUI's `View` base class; instead,
 * universal modifiers chain on `Modifier.Companion` from any context, and a
 * second set is scope-restricted at compile time (e.g. `weight` only exists on
 * `RowScope`/`ColumnScope`, `align` is scope-specific). The resolver mirrors
 * that split:
 *
 *   * [applyCommonProperties] - extension on [Modifier], callable anywhere.
 *     Handles `zIndex`, `rotationEffect`, `scaleEffect`, `offset`, `frame`
 *     (SwiftUI sizing - fixed `{width,height}` or flexible `{minWidth,maxWidth,
 *     ...}` plus `alignment`), `opacity`, `hidden`, `shadow`, `border`,
 *     `clipShape`, `cornerRadius`, `background`, `padding`
 *     (number / EdgeInsets `{top,leading,bottom,trailing}` / `"default"`), and
 *     the four accessibility properties (`accessibilityLabel`,
 *     `accessibilityHint`, `accessibilityHidden`, `accessibilityIdentifier`)
 *     mapped to a single semantics block.
 *   * [buildChildModifier] - overloads on each layout scope receiver, applied
 *     inside the container's content lambda where `weight`/`align` are in
 *     scope. They resolve ONLY the scope-restricted parent data; the element's
 *     own common properties are applied by `BuildViewWithModifiers`
 *     (`Helpers/ViewModifierHelper.kt`), which needs
 *     the chain unfused so it can split it around a decoration `Box`.
 *
 * **Chain order** (universal). Modifiers earlier in the chain are outer for
 * layout, later are inner. Picked to make the most common combination behave
 * intuitively - a "card" with a background, rounded corners, and inner content
 * padding. The chain is split into two halves so the `overlay` / `background`
 * decoration subviews (`Helpers/ViewModifierHelper.kt`) can wrap a `Box`
 * between them - [applyOuterProperties] lands on the decoration `Box`,
 * [applyInnerProperties] on the element inside it, and [applyCommonProperties]
 * is simply their composition for the (overwhelmingly common) undecorated
 * element:
 *
 * ```
 *   outer:  accessibility semantics
 *          -> zIndex -> rotationEffect -> scaleEffect -> offset
 *          -> opacity -> hidden
 *   inner:  frame SIZING
 *          -> shadow -> border -> clipShape -> cornerRadius -> background
 *          -> frame CONTENT-ALIGNMENT (wrapContentSize)
 *          -> [a control's minimum size, in a fixed frame] -> padding
 * ```
 *
 * Frame is split: its SIZING (the width/height constraints) is OUTER so the
 * decoration (`background`/`border`/`clipShape`/`cornerRadius`) FILLS the framed
 * box, and its CONTENT ALIGNMENT (`wrapContentSize`, which positions a smaller
 * content within the box) is INNER, after the decoration. That is what keeps a
 * styled fixed/flex box filled when its content is empty or short, matching the
 * (reordered, frame-before-background) Apple pipeline and the Web single-node
 * renderer - the cross-platform FILLS contract.
 *
 * The cut sits between the whole-subtree wrappers and the element's own
 * size-and-decoration: a decoration subview must cover the element's
 * frame-plus-padding box (a `Capsule` background behind a padded `Text` covers
 * the padding - the SwiftUI badge idiom) and must move/fade with the carrier
 * (`offset`, `opacity` wrap the decorated unit). `clipShape`/`cornerRadius`
 * stay inner so a corner badge overlay is not clipped by the carrier's
 * rounding, as on Apple.
 *
 * Opacity (and `hidden`, which is `alpha(0)` plus an input block and an
 * accessibility hide - see [hiddenSubtree]) sit outside the decoration so they
 * fade the entire visual subtree including the background, not just inner
 * content; alpha is a draw-layer effect, so its position relative to the pure
 * layout modifiers (`frame`/`padding`) is visually inert - only its place
 * outside `shadow` matters (the shadow fades with the element). Padding is
 * innermost so the background fills the full size and the inner element sits
 * in a padded area inside the colored region, and inside a fixed frame, as
 * SwiftUI's `.padding().frame()` (measured on iOS, padding-in-frame: a Color
 * padded 10/5/20/15 in a 120x80 frame is 90x60). `border` is outside `clipShape` because
 * SwiftUI's `.border` is a rectangular stroke that is not clipped by a later
 * `.clipShape`.
 *
 * **Known divergences from SwiftUI** (Compose has no direct equivalent):
 *   * Compose constraints are hard caps, not SwiftUI's soft proposals a child
 *     may refuse: content larger than a fixed `frame` is capped to the box
 *     (SwiftUI lets it overflow at natural size). Where this bites is
 *     handled: a fixed frame always `wrapContentSize`s its content, defaulting
 *     to center like Swift, and a Material control keeps its minimum size in
 *     a fixed frame too short for it (padding included) and overflows it.
 *   * `shadow` maps to Compose's elevation shadow - `radius` becomes elevation
 *     and `color` becomes the ambient/spot color; the `x`/`y` offset is ignored.
 *   * `frame` `idealWidth`/`idealHeight` (SwiftUI's preferred size) is ignored
 *     with a warning - Compose has no preferred-size constraint, only min/max.
 *   * `clipShape` per-axis `cornerRadiusX`/`cornerRadiusY` (elliptical corners)
 *     is approximated with a single circular radius.
 *
 * Unknown values (e.g. `background: "not-a-color"`, `align: "wat"`) are skipped
 * and a warning is sent through the optional [logger]. Unrecognized property
 * names are ignored silently - they may be element-specific (e.g. `text` on
 * `Text`, `spacing` on `VStack`) and the element's own builder will pick them
 * up.
 *
 * [colorScheme] is the active `MaterialTheme.colorScheme`, captured at the
 * (composition) call site and passed down so color properties (`background`,
 * `shadow.color`, `border.color`) can resolve Apple **semantic** color names
 * (`secondary`, `fill.tertiary`, `tint`, ...) to adaptive Material roles via
 * [resolveColorOrSemantic]. `null` resolves literal colors only (the pure
 * `parseColor` vocabulary) - the pre-semantic behavior, kept for callers with no
 * theme in scope.
 */
fun Modifier.applyCommonProperties(
    properties: JsonObject?,
    logger: ActionUILogger? = null,
    colorScheme: ColorScheme? = null
): Modifier =
    applyOuterProperties(properties, logger)
        .applyInnerProperties(properties, logger, colorScheme = colorScheme)

/**
 * The outer half of the common-property chain - the wrappers that act on the
 * whole decorated unit (see the chain-order section in the file header):
 * accessibility semantics, `zIndex`, `rotationEffect`, `scaleEffect`, `offset`,
 * `opacity`, and `hidden`. `BuildViewWithModifiers` puts this half on the decoration
 * `Box` when an element declares an `overlay`/`background` subview, so the
 * decorations move, fade, and stack with their carrier.
 */
fun Modifier.applyOuterProperties(
    properties: JsonObject?,
    logger: ActionUILogger? = null,
    animator: ElementAnimator? = null
): Modifier {
    if (properties == null) return this
    var m: Modifier = this

    // ---- Accessibility semantics (outermost - Apple applies them last) ----
    m = m.applyAccessibility(properties, logger)

    // ---- Outer wrappers: draw ordering, transforms, position ----
    properties.numberProperty("zIndex")?.let { m = m.zIndex(it.toFloat()) }
    properties.numberProperty("rotationEffect")?.let {
        val degrees = it.toFloat()
        m = m.rotate(animator?.float("rotationEffect", degrees) ?: degrees)
    }
    m = m.applyScaleEffect(properties, animator)
    (properties["offset"] as? JsonObject)?.let { offset ->
        val x = (offset.numberProperty("x")?.toFloat() ?: 0f).dp
        val y = (offset.numberProperty("y")?.toFloat() ?: 0f).dp
        m = m.offset(
            x = animator?.dp("offset.x", x) ?: x,
            y = animator?.dp("offset.y", y) ?: y
        )
    }

    // ---- Opacity / visibility (outside decoration so the whole subtree fades) ----
    properties.floatProperty("opacity")?.let { m = m.alpha(animator?.float("opacity", it) ?: it) }
    if (properties.booleanProperty("hidden") == true) m = m.hiddenSubtree()
    return m
}

/**
 * `hidden: true`: invisible, NON-INTERACTIVE, and absent from the accessibility
 * tree - while still occupying its layout space, which is the behaviour Apple's
 * `.hidden()` defines and that authors write against.
 *
 * `alpha(0f)` alone was only the first of those three. A hidden element stayed
 * fully laid out AND fully hit-testable, so a hidden Button sitting over visible
 * content silently swallowed taps meant for what was underneath, and TalkBack
 * still announced controls that were not on screen. Apple's `.hidden()` and web's
 * `visibility: hidden` both take the view out of hit testing and out of accessibility,
 * so this was a real cross-platform divergence rather than a cosmetic one:
 * identical JSON behaved differently on Android in a way no author could see.
 *
 * Found in an app whose screen had two hidden interactive elements over visible
 * content - a "Clear filters" Button centred in a feed's own space, and a
 * full-width "Show earlier" Button pinned across the bottom of a section body,
 * which overlapped another section's body in the same ZStack. Both intercepted
 * taps meant for what was underneath.
 *
 * Input is suppressed CO-OPERATIVELY, through the environment: `hidden` narrows
 * both [com.abracode.actionui.Helpers.LocalActionUIEnabled] and
 * [com.abracode.actionui.Helpers.LocalActionUIInputEnabled] to `false` for the
 * subtree (see `ProvideReactiveEnvironment`), so every control inside is disabled
 * and every scroll container renders a bare Box - the same route `disabled`
 * already takes to every clickable in the library.
 *
 * It is NOT suppressed by consuming pointer events, which is what this did first
 * and which was wrong in a way the original fix's own test could not see. Consuming
 * on the INITIAL pass does stop the hidden element's own action from firing - but
 * consuming IS swallowing, so the press never reaches what is BEHIND the hidden
 * element either. That is the very bug the fix was written for: a hidden view
 * stacked over live content (an `overlay` subview, or a sibling in a `ZStack`)
 * still ate its taps, only now silently rather than by firing. Measured on a Pixel
 * 7a: a screen with an always-present hidden states overlay, and with
 * the consuming version NOTHING on that screen could be tapped - on Apple and web,
 * where `.hidden()` and `visibility: hidden` both leave hit testing entirely, the same
 * JSON worked.
 */
private fun Modifier.hiddenSubtree(): Modifier = this
    .alpha(0f)
    .semantics { hideFromAccessibility() }

/**
 * The inner half of the common-property chain - the element's own size and
 * decoration (see the chain-order section in the file header): `frame` and
 * `padding` (innermost, inside the frame), `shadow`, `border`, `clipShape`,
 * `cornerRadius`, and the `background` color. `BuildViewWithModifiers` puts this half on
 * the element inside the decoration `Box`, so an `overlay`/`background`
 * subview covers the frame-plus-padding box and is not clipped by the
 * carrier's `clipShape`/`cornerRadius`.
 */
fun Modifier.applyInnerProperties(
    properties: JsonObject?,
    logger: ActionUILogger? = null,
    animator: ElementAnimator? = null,
    colorScheme: ColorScheme? = null,
    element: ActionUIElement? = null,
    stackHorizontal: Boolean? = null,
): Modifier {
    if (properties == null) return this
    var m: Modifier = this

    // ---- Sizing (OUTER, so the decoration below fills the framed box) ----
    // Only the SIZING goes here; the frame's content-alignment wrapContentSize is
    // applied AFTER the decoration (below), so `background`/`border`/`clip` fill
    // the framed size instead of hugging the (possibly empty/short) content - the
    // Android side of the cross-platform FILLS contract that the Apple pipeline
    // now shares.
    val frameObj = properties["frame"] as? JsonObject
    frameObj?.let { m = m.applyFrameSizing(it, logger, animator) }

    // ---- Decoration: shadow, border, clip, background - fills the framed box ----
    m = m.applyShadow(properties, colorScheme)
    m = m.applyBorder(properties, colorScheme)
    m = m.applyClipShape(properties, logger)
    properties.dpProperty("cornerRadius")?.let { m = m.clip(RoundedCornerShape(it)) }
    properties.stringProperty("background")?.let { name ->
        // Semantic names (e.g. "fill.tertiary", "background.secondary") resolve to
        // adaptive Material roles when a colorScheme is in scope; otherwise the
        // literal parseColor vocabulary. See resolveColorOrSemantic.
        val c = resolveColorOrSemantic(name, colorScheme)
        if (c != null) m = m.background(animator?.color("background", c) ?: c)
        else logger?.log(
            "Unknown color '$name' for property 'background'. Property ignored.",
            LoggerLevel.warning
        )
    }

    // ---- Frame content alignment (INNER: positions the content within the
    //      framed box, AFTER the decoration so the background filled the box) ----
    frameObj?.let { m = m.applyFrameContentAlignment(it, logger, element, stackHorizontal) }

    // ---- A control's (a Text's) minimum size in a fixed frame ----
    // A Compose constraint is a hard limit, where SwiftUI's proposal is one a view may refuse: a
    // Material control offered less than its minimum (an M3 Button under `frame {height: 44}` and
    // `padding 12` is offered 20 of height) was crushed and its title vanished, where SwiftUI's keeps
    // its size and overflows the frame. Such a control keeps its minimum, and a Text one line, and
    // overflows the frame at the frame's alignment.
    if (frameObj != null && element != null) {
        keptMinimumIn(frameObj, element)?.let { m = m.keepMinimumSize(it) }
    }

    // ---- Padding (innermost, as SwiftUI's: inside the frame) ----
    m = m.applyPadding(properties, scrolls = selfScrollingAxis(element?.type))
    return m
}

/**
 * Material controls with a minimum height of their own (an M3 Button is at least 40 tall, a text field
 * 56, a switch's touch target 48), which [keepMinimumSize] lets overflow a fixed frame too short for
 * them instead of crushing them.
 */
private val CONTROLS_WITH_MINIMUM_HEIGHT = setOf(
    "Button", "Link", "Menu", "ShareLink", "TextField", "SecureField", "Toggle", "Slider", "Stepper",
    "Picker", "DatePicker", "ColorPicker",
)

/**
 * The buttons among [CONTROLS_WITH_MINIMUM_HEIGHT], which also keep their minimum width: an M3 Button's
 * own 24 of padding on each side and its title's longest word (a "Cancel" offered 80 wrapped to two
 * lines). The other controls fill a frame's width, or spread across it, as SwiftUI's do.
 */
private val CONTROLS_WITH_MINIMUM_WIDTH = setOf("Button", "Link", "Menu", "ShareLink")

/**
 * What [keepMinimumSize] keeps: the axes, and the frame's alignment the content overflows at. With
 * [oneLine] (a Text) the minimum height is the content's on one line: SwiftUI's Text is never shorter
 * than a line, but truncates the lines below it, where its minimum intrinsic height counts every line.
 */
private class KeptMinimum(val width: Boolean, val height: Boolean, val alignment: Alignment, val oneLine: Boolean)

/**
 * The minimum a fixed frame lets a control (see [CONTROLS_WITH_MINIMUM_HEIGHT],
 * [CONTROLS_WITH_MINIMUM_WIDTH]) or a Text (one line) keep along the axes the frame sets; null for
 * another frame or element.
 */
private fun keptMinimumIn(frame: JsonObject, element: ActionUIElement): KeptMinimum? {
    if (!frame.isFixedFrame() || element.type !in ActionUIRegistry.coreTypes) return null
    val oneLine = element.type == "Text"
    val width = frame["width"] != null && element.type in CONTROLS_WITH_MINIMUM_WIDTH
    val height = frame["height"] != null && (oneLine || element.type in CONTROLS_WITH_MINIMUM_HEIGHT)
    if (!width && !height) return null
    // No logger: applyFrameContentAlignment has warned about an unknown alignment already.
    val alignment = frame.stringProperty("alignment")?.let { parseFrameAlignment(it) } ?: Alignment.Center
    return KeptMinimum(width, height, alignment, oneLine)
}

/**
 * Measures the content no smaller than its minimum intrinsic size along the [kept] axes, so a control
 * offered less than its minimum keeps it, and reports at most the offered size: the content overflows
 * at the frame's alignment, as SwiftUI's overflows its frame.
 */
private fun Modifier.keepMinimumSize(kept: KeptMinimum): Modifier = layout { measurable, constraints ->
    var childConstraints = constraints
    // A minimum is at most the layout's length limit: a title of one 100,000-letter word or a font size
    // of a million asked for more than Constraints can hold (StackLayout.kt caps a stack's share alike).
    val longest = MAX_LENGTH_DP.dp.roundToPx()
    if (kept.width && constraints.hasBoundedWidth) {
        val minimum = minOf(measurable.minIntrinsicWidth(Constraints.Infinity), longest)
        if (minimum > constraints.maxWidth) childConstraints = childConstraints.copy(maxWidth = minimum)
    }
    if (kept.height && constraints.hasBoundedHeight) {
        // Offered no width limit, a text lays out on one line (its own line breaks aside).
        val width = if (childConstraints.hasBoundedWidth && !kept.oneLine) childConstraints.maxWidth else Constraints.Infinity
        val minimum = minOf(measurable.minIntrinsicHeight(width), longest)
        if (minimum > constraints.maxHeight) childConstraints = childConstraints.copy(maxHeight = minimum)
    }
    val placeable = measurable.measure(childConstraints)
    val width = placeable.width.coerceIn(constraints.minWidth, constraints.maxWidth)
    val height = placeable.height.coerceIn(constraints.minHeight, constraints.maxHeight)
    layout(width, height) {
        // Alignment.align takes the layout direction: place, not placeRelative, so it is not mirrored twice.
        placeable.place(kept.alignment.align(IntSize(placeable.width, placeable.height), IntSize(width, height), layoutDirection))
    }
}

/**
 * Builds a Modifier for a child rendered inside a [androidx.compose.foundation.layout.Row].
 * Resolves `weight` (proportional sizing) and `align` (vertical positioning) -
 * the scope-restricted parent data only; the child's common properties are
 * applied by the `BuildViewWithModifiers` call it is passed to (see the file header).
 *
 * Recognized `align` values: `top`, `center` / `centerVertically`, `bottom`.
 */
fun RowScope.buildChildModifier(
    properties: JsonObject?,
    logger: ActionUILogger? = null
): Modifier {
    var m: Modifier = Modifier
    if (properties != null) {
        properties.floatProperty("weight")?.let { m = m.weight(it) }
        properties.stringProperty("align")?.let { name ->
            val a = parseVerticalAlignment(name)
            if (a != null) m = m.align(a)
            else logger?.log(
                "Unknown vertical alignment '$name' for Row child. Property ignored.",
                LoggerLevel.warning
            )
        }
    }
    return m
}

/**
 * Builds a Modifier for a child rendered inside a [androidx.compose.foundation.layout.Column].
 * Resolves `weight` and `align` (horizontal positioning) - the scope-restricted
 * parent data only; the child's common properties are applied by the
 * `BuildViewWithModifiers` call it is passed to (see the file header).
 *
 * Recognized `align` values: `start` / `leading`, `center` / `centerHorizontally`,
 * `end` / `trailing`.
 */
fun ColumnScope.buildChildModifier(
    properties: JsonObject?,
    logger: ActionUILogger? = null
): Modifier {
    var m: Modifier = Modifier
    if (properties != null) {
        properties.floatProperty("weight")?.let { m = m.weight(it) }
        properties.stringProperty("align")?.let { name ->
            val a = parseHorizontalAlignment(name)
            if (a != null) m = m.align(a)
            else logger?.log(
                "Unknown horizontal alignment '$name' for Column child. Property ignored.",
                LoggerLevel.warning
            )
        }
    }
    return m
}

/**
 * Builds a Modifier for a child rendered inside a [androidx.compose.foundation.layout.Box].
 * Resolves `align` (2D positioning) - the scope-restricted parent data only;
 * the child's common properties are applied by the `BuildViewWithModifiers`
 * call it is passed to (see the file header).
 *
 * Recognized `align` values: `topStart` / `topLeading`, `topCenter` / `top`,
 * `topEnd` / `topTrailing`, `centerStart` / `centerLeading`, `center`,
 * `centerEnd` / `centerTrailing`, `bottomStart` / `bottomLeading`,
 * `bottomCenter` / `bottom`, `bottomEnd` / `bottomTrailing`.
 */
fun BoxScope.buildChildModifier(
    properties: JsonObject?,
    logger: ActionUILogger? = null
): Modifier {
    var m: Modifier = Modifier
    if (properties != null) {
        properties.stringProperty("align")?.let { name ->
            val a = parseAlignment(name)
            if (a != null) m = m.align(a)
            else logger?.log(
                "Unknown alignment '$name' for Box child. Property ignored.",
                LoggerLevel.warning
            )
        }
    }
    return m
}

// ---------------------------------------------------------------------------
// Parsing helpers (internal so unit tests in the same package can reach them).
// Generic JSON accessors and color parsing live in `Helpers` (JsonProperty.kt,
// ColorHelper.kt); what stays here is the modifier-pipeline-specific parsing.
// ---------------------------------------------------------------------------

/**
 * Applies one axis of a SwiftUI `frame` to the Modifier. `frame` is ActionUI's
 * canonical, SwiftUI-named sizing property - `{ "width": N, "height": M }` -
 * mapped to `.frame(width:height:)` on Apple and to Compose `width`/`height`
 * here. There is deliberately no top-level `width`/`height` property; that is
 * not a SwiftUI modifier. The `"infinity"` sentinel fills the available axis.
 */
internal fun Modifier.applySizeAxis(
    value: JsonElement?,
    horizontal: Boolean,
    logger: ActionUILogger? = null,
    animator: ElementAnimator? = null
): Modifier {
    if (value == null) return this
    val prim = value.primitiveOrNull
    prim?.doubleOrNull?.let { n ->
        val target = clampFrameLength(n).toFloat().dp
        val size = animator?.dp(if (horizontal) "frame.width" else "frame.height", target) ?: target
        // Kept whatever the room, as SwiftUI's frame(width:) is: wider than its parent's room it
        // overflows it, centered (measured on iOS, frame-wider-than-room-overflows); Compose's width()
        // gave way to the parent's maximum.
        return if (horizontal) this.requiredWidth(size) else this.requiredHeight(size)
    }
    if (prim?.contentOrNull == "infinity") {
        return if (horizontal) this.fillMaxWidth() else this.fillMaxHeight()
    }
    // An object or an array is logged as it is written, as a wrong string is.
    logger?.log(
        "Unsupported frame.${if (horizontal) "width" else "height"} value " +
            "'${prim?.contentOrNull ?: value}'. Expected a number or 'infinity'. Ignored.",
        LoggerLevel.warning
    )
    return this
}

/**
 * SwiftUI's `.padding()` with no argument uses a system-adaptive default
 * (roughly 16pt on iOS). Compose has no equivalent constant, so the `"default"`
 * string maps to this fixed approximation.
 */
private val DEFAULT_PADDING: Dp = 16.dp

/** A full-bounds oval, the Compose `Shape` analog of SwiftUI's `Ellipse`. */
private val EllipseShape: Shape = GenericShape { size, _ ->
    addOval(Rect(0f, 0f, size.width, size.height))
}

/**
 * The four universal accessibility properties, mapped to one semantics block
 * (`View.swift` applies them at the end of its pipeline, i.e. outermost - the
 * front of a Compose chain):
 *
 *   * `accessibilityLabel` -> `contentDescription` (TalkBack announces it in
 *     place of the node's own text, like VoiceOver with `.accessibilityLabel`).
 *   * `accessibilityHint` -> appended to the description after the label.
 *     TalkBack has no separate hint slot (VoiceOver reads the hint after a
 *     pause), so the hint joins the spoken description - a documented
 *     approximation, not a dropped property. A description replaces the view's
 *     own text, so without a label the `title` goes before the hint, and a view
 *     with a `text` gets the hint as its state description, which is read
 *     beside that text.
 *   * `help` is the hint of a view that has none, as SwiftUI's `.help` is, and
 *     is read after the hint of a disabled view: it says why it is disabled.
 *   * `accessibilityHidden: true` -> the view and everything in it leaves the
 *     semantics tree, but for the view's own identifier. `false` is a no-op, as
 *     on Apple.
 *   * `accessibilityIdentifier` -> the semantics `testTag`, Compose's UI-test
 *     handle (matched by `onNodeWithTag`), the same role the identifier plays
 *     for XCUITest.
 *
 * Types are validated warn-and-skip (`View.swift` parity). Elements whose icon
 * needs a glyph-level description and that render outside this pipeline
 * (toolbar chrome, tab items, menu items) keep their own `accessibilityLabel`
 * reads; elements rendered through it must NOT also set `contentDescription`
 * from the same property or TalkBack would announce the label twice
 * (`ContentDescription` semantics merge by list concatenation).
 */
internal fun Modifier.applyAccessibility(
    properties: JsonObject,
    logger: ActionUILogger?
): Modifier {
    val label = properties.accessibilityString("accessibilityLabel", logger)?.ifEmpty { null }
    val hint = spokenHint(properties, logger)
    val identifier = properties.accessibilityString("accessibilityIdentifier", logger)
    val hidden = properties["accessibilityHidden"]?.let { raw ->
        val value = (raw as? JsonPrimitive)?.let { properties.booleanProperty("accessibilityHidden") }
        if (value == null) {
            logger?.log(
                "Invalid type for accessibilityHidden: expected Bool, ignoring",
                LoggerLevel.warning
            )
        }
        value
    } == true

    if (label == null && hint == null && identifier == null && !hidden) return this

    if (hidden) {
        return this.clearAndSetSemantics {
            identifier?.let { testTag = it }
            hideFromAccessibility()
        }
    }
    val name = label ?: hint?.let { properties.stringProperty("title")?.ifEmpty { null } }
    val besideText = name == null && (properties.containsKey("text") || properties.containsKey("markdown"))
    return this.semantics {
        if (besideText) {
            hint?.let { stateDescription = it }
        } else {
            joinSentences(name, hint)?.let { contentDescription = it }
        }
        identifier?.let { testTag = it }
    }
}

/**
 * What a screen reader says after the view's name: the hint, else the help; both for a disabled view, whose
 * help says why it is disabled. Null when there is nothing to say.
 */
internal fun spokenHint(properties: JsonObject, logger: ActionUILogger? = null): String? {
    val hint = properties.accessibilityString("accessibilityHint", logger)?.ifEmpty { null }
    val help = properties.stringProperty("help")?.ifEmpty { null }
    return if (properties.booleanProperty("disabled") == true && hint != help) joinSentences(hint, help) else hint ?: help
}

/**
 * For a view whose [name] is not in its properties (a value set by the host, a chart's marks) or that hides its
 * title from the semantics: names it by that and what [spokenHint] says. On one node the outermost description
 * replaces the others, so this goes first in the view's chain, before what [applyAccessibility] added. Nothing
 * when there is no name or an accessibilityLabel takes its place; and, [onlyWithHint], when the view's own text
 * is read as it is because there is nothing to say after it.
 */
internal fun ownNameModifier(properties: JsonObject?, name: String?, onlyWithHint: Boolean = false): Modifier {
    if (name.isNullOrEmpty() || !properties?.accessibilityString("accessibilityLabel", null).isNullOrEmpty()) return Modifier
    val hint = properties?.let { spokenHint(it) }
    if (onlyWithHint && hint == null) return Modifier
    return Modifier.semantics { joinSentences(name, hint)?.let { contentDescription = it } }
}

/**
 * A bar or menu item, which takes no other semantics from its properties (see [applyAccessibility]), is read
 * by [name] and what [spokenHint] says; without that, by its own content.
 */
internal fun Modifier.itemHint(properties: JsonObject?, name: String?, logger: ActionUILogger?): Modifier {
    val hint = properties?.let { spokenHint(it, logger) } ?: return this
    return semantics { joinSentences(name?.ifEmpty { null }, hint)?.let { contentDescription = it } }
}

/** The texts one after another, with a period between them unless the first ends its own sentence. */
internal fun joinSentences(first: String?, second: String?): String? = when {
    first == null || second == null -> first ?: second
    first.lastOrNull() in listOf('.', '!', '?') -> "$first $second"
    else -> "$first. $second"
}

/** A present-but-non-String accessibility property warns and reads as absent. */
private fun JsonObject.accessibilityString(key: String, logger: ActionUILogger?): String? {
    val raw = this[key] ?: return null
    if ((raw as? JsonPrimitive)?.isString != true) {
        logger?.log("Invalid type for $key: expected String, ignoring", LoggerLevel.warning)
        return null
    }
    return raw.content
}

/**
 * `scaleEffect` - uniform `Number` or `{ x, y, anchor }`. The uniform form uses
 * Compose's `scale` (center anchor); the dict form goes through `graphicsLayer`
 * so the `anchor` maps to a [TransformOrigin].
 */
private fun Modifier.applyScaleEffect(properties: JsonObject, animator: ElementAnimator? = null): Modifier {
    (properties["scaleEffect"] as? JsonObject)?.let { obj ->
        val sx = obj.numberProperty("x")?.toFloat() ?: 1f
        val sy = obj.numberProperty("y")?.toFloat() ?: 1f
        val animatedX = animator?.float("scaleEffect.x", sx) ?: sx
        val animatedY = animator?.float("scaleEffect.y", sy) ?: sy
        val origin = parseTransformOrigin(obj.stringProperty("anchor"))
        return this.graphicsLayer {
            scaleX = animatedX
            scaleY = animatedY
            transformOrigin = origin
        }
    }
    properties.numberProperty("scaleEffect")?.let {
        val s = it.toFloat()
        return this.scale(animator?.float("scaleEffect", s) ?: s)
    }
    return this
}

/** The flexible `frame` keys (min/ideal/max width/height). */
private val FLEX_FRAME_KEYS = listOf(
    "minWidth", "idealWidth", "maxWidth",
    "minHeight", "idealHeight", "maxHeight"
)

/** The fixed `frame` form: `{ width, height }` (either may be the `"infinity"` sentinel). */
private fun JsonObject.isFixedFrame(): Boolean = this["width"] != null || this["height"] != null

/** The flexible `frame` form: any of `min/ideal/max width/height`. */
private fun JsonObject.isFlexibleFrame(): Boolean = FLEX_FRAME_KEYS.any { this[it] != null }

/**
 * Frame SIZING - the width/height constraints ONLY, applied OUTER (before the
 * decoration) so `background`/`border`/`clip`/`cornerRadius` fill the framed
 * size. `frame` has two mutually exclusive forms:
 *   * Fixed: `{ width, height }` (each a number or the `"infinity"` sentinel).
 *   * Flexible: `{ minWidth, idealWidth, maxWidth, minHeight, idealHeight,
 *     maxHeight }` mapped to Compose `widthIn`/`heightIn` (ideal ignored - see
 *     the file header divergence note); `maxWidth/maxHeight: "infinity"` fills
 *     the axis, and a FINITE `maxWidth/maxHeight` grows the view UP TO the cap.
 *
 * The content-alignment `wrapContentSize` is applied separately, AFTER the
 * decoration, by [applyFrameContentAlignment]. Splitting sizing from alignment
 * is what lets a styled fixed/flex box keep its fill when its content is empty
 * or short, matching the reordered Apple pipeline (`View.swift`) and the Web
 * single-node renderer.
 */
private fun Modifier.applyFrameSizing(frame: JsonObject, logger: ActionUILogger?, animator: ElementAnimator? = null): Modifier {
    var m: Modifier = this
    if (frame.isFixedFrame()) {
        // A size modifier reports its content's size cut to its own constraints, so an inner fixed axis
        // larger than the room was hidden from the parent (overflowing unseen by a stack): both numbers
        // go in one requiredSize, and a numeric height alone goes outside the width's fill.
        val width = (frame["width"] as? JsonPrimitive)?.doubleOrNull?.let(::clampFrameLength)
        val height = (frame["height"] as? JsonPrimitive)?.doubleOrNull?.let(::clampFrameLength)
        if (width != null && height != null) {
            val w = width.toFloat().dp
            val h = height.toFloat().dp
            m = m.requiredSize(animator?.dp("frame.width", w) ?: w, animator?.dp("frame.height", h) ?: h)
        } else if (height != null) {
            m = m.applySizeAxis(frame["height"], horizontal = false, logger, animator)
            m = m.applySizeAxis(frame["width"], horizontal = true, logger, animator)
        } else {
            m = m.applySizeAxis(frame["width"], horizontal = true, logger, animator)
            m = m.applySizeAxis(frame["height"], horizontal = false, logger, animator)
        }
    } else if (frame.isFlexibleFrame()) {
        m = m.applyFlexibleAxis(frame, horizontal = true, logger)
        m = m.applyFlexibleAxis(frame, horizontal = false, logger)
    }
    return m
}

/**
 * Frame CONTENT ALIGNMENT - the `wrapContentSize` that positions the (possibly
 * smaller) content WITHIN the framed box. Applied INNER, after the decoration,
 * so the background has already filled the box. A fixed frame wraps, defaulting
 * to center - Swift resolves a missing `alignment` to `.center` (`View.swift`),
 * and without the wrap the hard size would propagate INTO the content and
 * stretch/crush it, which SwiftUI's soft proposals never do - except on an axis
 * where the content (the [element] without its frame) takes the room it is
 * offered, which it is then handed, as in SwiftUI.
 * (Content larger than the box is still capped - a Compose constraint,
 * divergence-noted in the header.) A flexible frame wraps when `alignment` is
 * given; without one it centers its content, as SwiftUI's does, on each axis
 * where the content (the [element] without its own frame) does not take the room
 * it is offered (measured on iOS, cap-in-wider-frame: a VStack holding a Color
 * capped at 200 in a 500-wide `maxWidth` frame is 200 wide and centered). Where
 * the content does take the room (a Color, a TextField's width), the frame keeps
 * handing it its size: a Compose control offered loose constraints would shrink
 * to its own default size, where SwiftUI's fills. Without an [element] (a caller
 * that has none), or for a LoadableView, an add-on's element or a labeled control
 * (FRAME_KEEPS_SIZE), a flexible frame
 * without `alignment` does not wrap.
 *
 * A picture that scales (scalesToItsFrame) is handed the whole frame, and aligns itself in it: wrapped, it was
 * never larger than its file, where SwiftUI's grows to its frame.
 */
private fun Modifier.applyFrameContentAlignment(
    frame: JsonObject,
    logger: ActionUILogger?,
    element: ActionUIElement? = null,
    stackHorizontal: Boolean? = null,
): Modifier {
    if (element != null && scalesToItsFrame(element)) return this
    // A Divider's orientation follows the stack it is in (Divider.kt): in an HStack it is a vertical line, which
    // fills its frame's height only and is centered across, as SwiftUI's is. Asked with no stack, it filled the
    // frame's width and was drawn at its leading edge. Other content keeps the stack-less question.
    val axis = if (element?.type == "Divider") stackHorizontal else null
    if (frame.isFixedFrame()) {
        val alignment = frame.stringProperty("alignment")
            ?.let { parseFrameAlignment(it, logger) } ?: Alignment.Center
        // An axis where the content takes the room it is offered (a TextField's or a TextEditor's width
        // with only frame.height, a TextEditor's framed height): the frame hands it that room, as
        // SwiftUI's does (measured on iOS, textfield-fixed-height-fills-width,
        // texteditor-fixed-height-fills-width); wrapped, a Compose text field shrank to its default
        // width, and a TextEditor framed 100 tall to one line (56). Same content rule as the flexible
        // frame below.
        val content = element
            ?.takeIf { it.type in ActionUIRegistry.coreTypes && !keepsFrameSize(it) }
            ?.let { it.copy(properties = it.properties?.let { props -> JsonObject(props - "frame") }) }
        // A labeled control in a frame with a width is handed that width, so it spreads as a Material list
        // item, as with a flexible frame below; a frame with only a height leaves it compact.
        val labeled = element != null && element.type in ActionUIRegistry.coreTypes && isLabeledControl(element)
        val keepWidth = (content != null && !sharesOfferedRoom(content) && expandsAlong(content, horizontal = true, stackHorizontal = axis)) ||
            (labeled && frame["width"] != null)
        val keepHeight = content != null && !sharesOfferedRoom(content) && expandsAlong(content, horizontal = false, stackHorizontal = axis)
        val bias = alignment as? BiasAlignment
        return when {
            keepWidth && keepHeight -> this
            keepWidth && bias != null -> this.wrapContentHeight(BiasAlignment.Vertical(bias.verticalBias))
            keepHeight && bias != null -> this.wrapContentWidth(BiasAlignment.Horizontal(bias.horizontalBias))
            else -> this.wrapContentSize(alignment)
        }
    } else if (frame.isFlexibleFrame()) {
        frame.stringProperty("alignment")?.let { name ->
            parseFrameAlignment(name, logger)?.let { return this.wrapContentSize(it) }
        }
        // Only where the tree tells the content's size: a LoadableView's content is loaded later, and
        // an add-on's element (a HostSurface fills a frame with a maximum) sizes itself its own way.
        // The labeled controls are handed the frame's width: given it, they spread as a Material list item, label
        // leading and control trailing (Helpers/LabeledControlRow.kt), as SwiftUI spreads them across the
        // frame; centered they would be compact in a wide frame (owner, 2026-12-03: Material look throughout).
        if (element != null && element.type in ActionUIRegistry.coreTypes && !keepsFrameSize(element)) {
            val content = element.copy(properties = element.properties?.let { JsonObject(it - "frame") })
            var m: Modifier = this
            val shares = sharesOfferedRoom(content)
            if (shares || !expandsAlong(content, horizontal = true, stackHorizontal = axis)) m = m.wrapContentWidth()
            if (shares || !expandsAlong(content, horizontal = false, stackHorizontal = axis)) m = m.wrapContentHeight()
            return m
        }
    }
    return this
}

/**
 * An HStack or VStack: offered the frame's room with no minimum, its stack layout shares that room among
 * its children and is as large as they take, filling it when they fill it - so the frame wraps it and
 * places it at the frame's alignment. Handed the room exactly, it was that large even where its children
 * left some unused (measured on iOS, lazyvgrid-fixed-column-in-hstack-beside-capped: a lazy grid shared first, the
 * capped Color beside it leaves room, and the stack is centered in its frame).
 */
private fun sharesOfferedRoom(content: ActionUIElement): Boolean = content.type == "HStack" || content.type == "VStack"

/** Types a flexible frame without `alignment` keeps handing its size to (see applyFrameContentAlignment). */
private val FRAME_KEEPS_SIZE = setOf("LoadableView", "Toggle", "Stepper", "DatePicker", "ColorPicker")

/**
 * [FRAME_KEEPS_SIZE], and a menu Picker (any style but segmented and radioGroup falls back to menu,
 * Views/Picker.kt): a labeled control too, which spreads when handed the frame's width.
 */
private fun keepsFrameSize(element: ActionUIElement): Boolean = element.type in FRAME_KEEPS_SIZE || isMenuPicker(element)

/** A Picker drawn as a menu: any style but segmented and radioGroup falls back to menu (Views/Picker.kt). */
internal fun isMenuPicker(element: ActionUIElement): Boolean =
    element.type == "Picker" && element.properties?.stringProperty("pickerStyle") !in setOf("segmented", "radioGroup")

/** A labeled control: spreads as a Material list item when handed a width (Helpers/LabeledControlRow.kt). */
private fun isLabeledControl(element: ActionUIElement): Boolean = keepsFrameSize(element) && element.type != "LoadableView"

/** One axis of the flexible `frame` form - `min`/`max` to `widthIn`/`heightIn`. */
private fun Modifier.applyFlexibleAxis(
    frame: JsonObject,
    horizontal: Boolean,
    logger: ActionUILogger?
): Modifier {
    val minKey = if (horizontal) "minWidth" else "minHeight"
    val idealKey = if (horizontal) "idealWidth" else "idealHeight"
    val maxKey = if (horizontal) "maxWidth" else "maxHeight"

    if (frame[idealKey] != null) {
        logger?.log(
            "frame.$idealKey has no direct Compose equivalent (no preferred-size " +
                "constraint); ignored. Use min/max.",
            LoggerLevel.warning
        )
    }

    val minDp = frame.frameLengthProperty(minKey)?.toFloat()?.dp
    val maxPrim = frame[maxKey]?.primitiveOrNull
    val maxInfinity = maxPrim?.contentOrNull == "infinity"
    val maxDp = maxPrim?.doubleOrNull?.let(::clampFrameLength)?.toFloat()?.dp

    var m: Modifier = this
    if (minDp != null || maxDp != null) {
        m = if (horizontal) {
            m.widthIn(min = minDp ?: Dp.Unspecified, max = maxDp ?: Dp.Unspecified)
        } else {
            m.heightIn(min = minDp ?: Dp.Unspecified, max = maxDp ?: Dp.Unspecified)
        }
    }
    // A present max GROWS the view to fill UP TO that bound: "infinity" fills the
    // axis, and a FINITE cap fills up to the cap (bounded by the widthIn/heightIn
    // above, so fillMax resolves to min(parent, cap)). This matches SwiftUI
    // `.frame(maxWidth:)`, which grows to its cap - a bare `widthIn` only bounds
    // and leaves the view content-sized (the Issue B divergence). A min-only frame
    // does NOT grow (SwiftUI keeps it content-sized above the floor), so the fill
    // is gated on a max being present. As a stack MAIN-axis child the custom stack
    // layout (StackLayout.kt) sizes the slot and this fill just fills it.
    if (maxInfinity || maxDp != null) {
        m = if (horizontal) m.fillMaxWidth() else m.fillMaxHeight()
    }
    return m
}

/**
 * `shadow` - `{ color, radius, x, y }`. Maps to Compose's elevation shadow:
 * `radius` -> elevation, `color` -> ambient/spot color. The `x`/`y` offset has
 * no elevation-shadow equivalent and is ignored (see file header divergences).
 */
private fun Modifier.applyShadow(properties: JsonObject, colorScheme: ColorScheme? = null): Modifier {
    val shadow = properties["shadow"] as? JsonObject ?: return this
    val radius = (shadow.numberProperty("radius") ?: 0.0).toFloat()
    val color = shadow.stringProperty("color")?.let { resolveColorOrSemantic(it, colorScheme) } ?: Color.Black
    return this.shadow(
        elevation = radius.dp,
        shape = RectangleShape,
        clip = false,
        ambientColor = color,
        spotColor = color
    )
}

/**
 * `border` - `{ color, width }`. SwiftUI's `.border` is a rectangular stroke, so
 * the Compose mapping uses [RectangleShape] regardless of any `clipShape`.
 */
private fun Modifier.applyBorder(properties: JsonObject, colorScheme: ColorScheme? = null): Modifier {
    val border = properties["border"] as? JsonObject ?: return this
    val color = border.stringProperty("color")?.let { resolveColorOrSemantic(it, colorScheme) } ?: Color.Black
    val width = (border.numberProperty("width") ?: 1.0).toFloat()
    return this.border(width.dp, color, RectangleShape)
}

/** `clipShape` - named shape string or a `{ type: "roundedRectangle", ... }` dict. */
private fun Modifier.applyClipShape(properties: JsonObject, logger: ActionUILogger?): Modifier {
    val element = properties["clipShape"] ?: return this
    val shape = parseClipShape(element, logger) ?: return this
    return this.clip(shape)
}

/** The four edges of a `padding`, which may be negative. */
private class PaddingEdges(val start: Dp, val top: Dp, val end: Dp, val bottom: Dp)

/** `padding` - uniform `Number`, EdgeInsets `{top,leading,bottom,trailing}`, or `"default"`; null without padding. */
private fun paddingEdges(properties: JsonObject): PaddingEdges? {
    (properties["padding"] as? JsonObject)?.let { insets ->
        val edge = { key: String -> (insets.lengthProperty(key) ?: 0.0).toFloat().dp }
        return PaddingEdges(edge("leading"), edge("top"), edge("trailing"), edge("bottom"))
    }
    val all = properties.dpProperty("padding")
        ?: DEFAULT_PADDING.takeIf { properties.stringProperty("padding")?.lowercase() == "default" }
        ?: return null
    return PaddingEdges(all, all, all, all)
}

/**
 * Applies the `padding`, all of it but what a container that scrolls itself along [scrolls] (a `Lazy*` one) takes
 * into its content ([scrollingPadding]).
 */
private fun Modifier.applyPadding(properties: JsonObject, scrolls: ScrollAxis?): Modifier {
    val edges = paddingEdges(properties) ?: return this
    return when (scrolls) {
        ScrollAxis.Horizontal -> this.edgePadding(edges.start.coerceAtMost(0.dp), edges.top, edges.end.coerceAtMost(0.dp), edges.bottom)
        ScrollAxis.Vertical -> this.edgePadding(edges.start, edges.top.coerceAtMost(0.dp), edges.end, edges.bottom.coerceAtMost(0.dp))
        else -> this.edgePadding(edges.start, edges.top, edges.end, edges.bottom)
    }
}

/**
 * Compose's `padding`, with negative edges as in SwiftUI (Compose throws "Padding must be non-negative"): the content
 * is offered that much more room, takes that much less in its parent, and reaches past the edge (measured on iOS,
 * NegativePaddingTest).
 */
private fun Modifier.edgePadding(start: Dp, top: Dp, end: Dp, bottom: Dp): Modifier {
    if (minOf(start, top, end, bottom) >= 0.dp) return this.padding(start = start, top = top, end = end, bottom = bottom)
    return layout { measurable, constraints ->
        val across = start.roundToPx() + end.roundToPx()
        val down = top.roundToPx() + bottom.roundToPx()
        val less = { size: Int, padding: Int -> if (size == Constraints.Infinity) size else (size - padding).coerceAtLeast(0) }
        // No minimum stays none: a view that may be as small as it likes is not made to fill the added room. A
        // maximum of 0 grows as any other does: a frame 0 wide with a padding of -10 offers its content 20.
        val least = { size: Int, padding: Int -> if (size == 0) 0 else less(size, padding) }
        val placeable = measurable.measure(
            Constraints.fitPrioritizingWidth(
                least(constraints.minWidth, across), less(constraints.maxWidth, across),
                least(constraints.minHeight, down), less(constraints.maxHeight, down),
            ),
        )
        layout(constraints.constrainWidth(placeable.width + across), constraints.constrainHeight(placeable.height + down)) {
            placeable.placeRelative(start.roundToPx(), top.roundToPx())
        }
    }
}

/**
 * The `padding` of a `Lazy*` container along the axis it scrolls, for its list to scroll with the items. On Apple the
 * ScrollView around the container scrolls it with its padding, so an item goes on to the ScrollView's edge; as padding
 * around the list, which is what scrolls here, it cut the items off at the padding. A list takes no negative padding of
 * its content, so a negative edge stays around the list ([applyPadding]).
 */
internal fun scrollingPadding(properties: JsonObject?, axis: ScrollAxis): PaddingValues {
    val edges = properties?.let(::paddingEdges) ?: return PaddingValues(0.dp)
    return if (axis == ScrollAxis.Horizontal) PaddingValues(start = edges.start.coerceAtLeast(0.dp), end = edges.end.coerceAtLeast(0.dp))
    else PaddingValues(top = edges.top.coerceAtLeast(0.dp), bottom = edges.bottom.coerceAtLeast(0.dp))
}

/** How much room the `padding` takes along an axis (dp), both edges; 0 without padding. */
internal fun paddingAlong(properties: JsonObject, horizontal: Boolean): Float {
    val edges = paddingEdges(properties) ?: return 0f
    return if (horizontal) edges.start.value + edges.end.value else edges.top.value + edges.bottom.value
}

/**
 * Resolves a SwiftUI `frame` alignment name into a Compose 2D [Alignment].
 * SwiftUI's edge names (`leading`/`trailing`/`top`/`bottom`) center on the other
 * axis, matching `.frame(alignment:)` semantics.
 */
internal fun parseFrameAlignment(name: String, logger: ActionUILogger? = null): Alignment? =
    when (name) {
        "leading"        -> Alignment.CenterStart
        "trailing"       -> Alignment.CenterEnd
        "top"            -> Alignment.TopCenter
        "bottom"         -> Alignment.BottomCenter
        "center"         -> Alignment.Center
        "topLeading"     -> Alignment.TopStart
        "topTrailing"    -> Alignment.TopEnd
        "bottomLeading"  -> Alignment.BottomStart
        "bottomTrailing" -> Alignment.BottomEnd
        else -> {
            logger?.log(
                "Unknown frame alignment '$name'. Property ignored.",
                LoggerLevel.warning
            )
            null
        }
    }

/**
 * Resolves a `clipShape` value into a Compose [Shape]. String form accepts
 * `circle`/`capsule`/`ellipse`/`rectangle`; dict form accepts
 * `{ type: "roundedRectangle", cornerRadius }` or per-axis
 * `cornerRadiusX`/`cornerRadiusY` (approximated - see file header divergences).
 * Returns `null` (with a warning) for unrecognized input.
 */
internal fun parseClipShape(element: JsonElement, logger: ActionUILogger? = null): Shape? {
    (element as? JsonPrimitive)?.let { prim ->
        if (prim.isString) {
            return when (prim.content.lowercase()) {
                "circle"    -> CircleShape
                "capsule"   -> RoundedCornerShape(percent = 50)
                "ellipse"   -> EllipseShape
                "rectangle" -> RectangleShape
                else -> {
                    logger?.log(
                        "Unknown clipShape '${prim.content}'. Property ignored.",
                        LoggerLevel.warning
                    )
                    null
                }
            }
        }
    }
    (element as? JsonObject)?.let { obj ->
        if (obj.stringProperty("type") == "roundedRectangle") {
            obj.lengthProperty("cornerRadius")?.let {
                return RoundedCornerShape(it.toFloat().dp)
            }
            val rx = obj.lengthProperty("cornerRadiusX")
            val ry = obj.lengthProperty("cornerRadiusY")
            if (rx != null && ry != null) {
                logger?.log(
                    "clipShape per-axis cornerRadiusX/cornerRadiusY (elliptical " +
                        "corners) is approximated with a single radius on Android.",
                    LoggerLevel.warning
                )
                return RoundedCornerShape(rx.toFloat().dp)
            }
        }
        logger?.log("Unsupported clipShape object. Property ignored.", LoggerLevel.warning)
        return null
    }
    return null
}

/** Maps a SwiftUI `scaleEffect` anchor name to a Compose [TransformOrigin]; defaults to center. */
internal fun parseTransformOrigin(name: String?): TransformOrigin =
    when (name) {
        "leading"        -> TransformOrigin(0f, 0.5f)
        "trailing"       -> TransformOrigin(1f, 0.5f)
        "top"            -> TransformOrigin(0.5f, 0f)
        "bottom"         -> TransformOrigin(0.5f, 1f)
        "topLeading"     -> TransformOrigin(0f, 0f)
        "topTrailing"    -> TransformOrigin(1f, 0f)
        "bottomLeading"  -> TransformOrigin(0f, 1f)
        "bottomTrailing" -> TransformOrigin(1f, 1f)
        else             -> TransformOrigin.Center
    }

internal fun parseVerticalAlignment(name: String): Alignment.Vertical? =
    when (name.lowercase()) {
        "top"                          -> Alignment.Top
        "center", "centervertically"   -> Alignment.CenterVertically
        "bottom"                       -> Alignment.Bottom
        else                           -> null
    }

internal fun parseHorizontalAlignment(name: String): Alignment.Horizontal? =
    when (name.lowercase()) {
        "start", "leading"              -> Alignment.Start
        "center", "centerhorizontally"  -> Alignment.CenterHorizontally
        "end", "trailing"               -> Alignment.End
        else                            -> null
    }

/**
 * Resolves a Row/HStack parent-level alignment name into the Compose value.
 * Accepts SwiftUI vocabulary so a single JSON file works on both platforms:
 *
 *   * `top`                                    -> [Alignment.Top]
 *   * `center` / `centerVertically`            -> [Alignment.CenterVertically]
 *   * `bottom`                                 -> [Alignment.Bottom]
 *   * `firstTextBaseline` / `lastTextBaseline` -> `null` (no direct Compose
 *     equivalent) + warning through [logger]. The caller's default alignment
 *     applies - matches "ignore unrecognized" semantics and avoids visually
 *     misleading the reader with an artificial Top fallback that doesn't
 *     reflect the SwiftUI intent.
 *
 * Returns `null` for unknown or unsupported names; the call site picks a
 * default and the warning is emitted here.
 *
 * Mapping baseline alignment to Compose's per-child `alignByBaseline()` is a
 * deferred decision.
 */
internal fun parseRowAlignment(
    name: String,
    logger: ActionUILogger? = null
): Alignment.Vertical? {
    parseVerticalAlignment(name)?.let { return it }
    if (isBaselineAlignmentName(name)) {
        logger?.log(
            "Row/HStack alignment '$name' has no direct Compose equivalent; " +
                "default alignment will be used. (SwiftUI baseline alignment " +
                "is Compose-incompatible at the parent level.)",
            LoggerLevel.warning
        )
        return null
    }
    logger?.log(
        "Unknown alignment '$name' for Row/HStack. Falling back to default.",
        LoggerLevel.warning
    )
    return null
}

/**
 * Resolves a Column/VStack parent-level alignment name. SwiftUI's
 * `HorizontalAlignment` only has `.leading` / `.center` / `.trailing` -
 * no baseline variants - so this is a thin wrapper that adds logging on
 * unknown values.
 *
 * Accepts: `start` / `leading`, `center` / `centerHorizontally`,
 * `end` / `trailing`.
 */
internal fun parseColumnAlignment(
    name: String,
    logger: ActionUILogger? = null
): Alignment.Horizontal? {
    parseHorizontalAlignment(name)?.let { return it }
    logger?.log(
        "Unknown alignment '$name' for Column/VStack. Falling back to default.",
        LoggerLevel.warning
    )
    return null
}

private fun isBaselineAlignmentName(name: String): Boolean =
    name.lowercase() in setOf("firsttextbaseline", "lasttextbaseline")

internal fun parseAlignment(name: String): Alignment? =
    when (name.lowercase()) {
        "topstart", "topleading"                   -> Alignment.TopStart
        "topcenter", "top"                         -> Alignment.TopCenter
        "topend", "toptrailing"                    -> Alignment.TopEnd
        // SwiftUI's plain `.leading`/`.trailing` are vertically centered.
        "centerstart", "centerleading", "leading"  -> Alignment.CenterStart
        "center"                                   -> Alignment.Center
        "centerend", "centertrailing", "trailing"  -> Alignment.CenterEnd
        "bottomstart", "bottomleading"             -> Alignment.BottomStart
        "bottomcenter", "bottom"                   -> Alignment.BottomCenter
        "bottomend", "bottomtrailing"              -> Alignment.BottomEnd
        else                                       -> null
    }
