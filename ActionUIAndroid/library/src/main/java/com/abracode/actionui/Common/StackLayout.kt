package com.abracode.actionui.Common

import androidx.compose.ui.Alignment
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.AlignmentLine
import androidx.compose.ui.layout.HorizontalAlignmentLine
import androidx.compose.ui.layout.Measurable
import androidx.compose.ui.layout.MeasurePolicy
import androidx.compose.ui.layout.ParentDataModifier
import androidx.compose.ui.layout.Placeable
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.abracode.actionui.Helpers.MAX_LENGTH_DP
import com.abracode.actionui.Helpers.SAFE_AREA_DEFAULT_SPACING
import com.abracode.actionui.Helpers.clampFrameLength
import com.abracode.actionui.Helpers.stringProperty
import com.abracode.actionui.Views.GroupSlotChildren
import com.abracode.actionui.Views.slotLeaf
import com.abracode.actionui.Views.stackSlots
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull

/**
 * The custom Compose layout that backs [com.abracode.actionui.Views.HStack] and
 * [com.abracode.actionui.Views.VStack], replacing Compose's `Row`/`Column` so
 * the stacks reproduce SwiftUI's distribution instead of Compose's.
 *
 * ## Why not `Row`/`Column`
 *
 * Compose's `Row` measures children against the available space in a way that
 * lets an intrinsically GREEDY child (a Material `TextField`, which fills its
 * width) take 100% and STARVE its inflexible siblings - a compact `Picker` next
 * to it collapses. SwiftUI's HStack (and CSS flexbox) instead give inflexible
 * children their size first and let the flexible ones divide what's left. The
 * layout probe (2026-06-24) confirmed Apple/Web reserve siblings and Compose did
 * not; this layout closes that gap. The space split itself is the pure, unit-
 * tested [distributeMainAxis] (`StackDistribution.kt`).
 *
 * ## How a child's flexibility is determined (no intrinsics, single measure)
 *
 * Querying Compose intrinsics is fragile (some composables throw), and Compose
 * forbids measuring a child twice in one pass. So:
 *   * A FLEXIBLE child declares itself via [StackChildData] (attached by the stack
 *     via [stackChild] from its `frame`/type): `fill` (`maxWidth: infinity`, a
 *     `Spacer`, a `weight`, or a greedy text input or segmented Picker - isWidthGreedyLeaf). These
 *     are NOT pre-measured; they are measured once, later, with the remainder.
 *   * Every other child (fixed size, or content) is measured ONCE up front to its
 *     natural size and reserved.
 *
 * Reserved children take their space first; the flexible ones split what is left
 * via [distributeMainAxis]; each child is measured exactly once. The cross axis
 * stays flexible (a child's own `frame` `maxHeight: infinity` still fills it via
 * its modifier).
 *
 * Known iteration-1 limits (revisit with screenshots): an unbounded MAIN axis (an
 * HStack inside a horizontal scroller) uses a coarse greedy fallback; per-child
 * `align` and proportional `weight` ratios are not yet honored (a `weight` reads
 * as a plain fill). These do not affect the converter / probe.
 */

/**
 * Per-child main-axis sizing the stack derives from the child's `frame`/type and
 * the [stackMeasurePolicy] reads back. dp values are kept raw and converted to
 * px inside the policy (which is a [Density]).
 */
class StackChildData(
    val fixedMainDp: Float? = null,
    val minMainDp: Float? = null,
    // The most a fill child takes along the stack: its frame's finite maximum.
    val maxMainDp: Float? = null,
    val fill: Boolean = false,
    // Fill the CROSS axis (not the main axis): a width-greedy text leaf in a VStack
    // stretches to the stack's width while hugging its (main-axis) height.
    val crossFill: Boolean = false,
    // A Spacer (a Group's copy of one too): offered room after every other child (distributeMainAxis).
    val isSpacer: Boolean = false,
    // Its leading (trailing) edge along the stack is a Spacer's (spacerAtEdge): a stack given no spacing puts
    // none before (after) it (stackGaps). Not [isSpacer]: an HStack holding only a Spacer gets no spacing in
    // an HStack, but shares the room as any flexible view (measured on macOS: beside a filling Color in a
    // 200-wide HStack with a 40-wide Color, the Color is 80 wide; beside a Spacer or a Group holding one it is
    // 160, hstack-spacer-stack-shares-room).
    val noSpacingBefore: Boolean = isSpacer,
    val noSpacingAfter: Boolean = isSpacer,
    // A fill child offered its share with the rigid ones (StackChildSizing.sharedFirst).
    val sharedFirst: Boolean = false,
    // A fill child measured as it is offered its share, taking what its own children take of it: an
    // HStack in an HStack or a VStack in a VStack, with no frame along the stack (stackMeasurePolicy).
    val takesWhatItNeeds: Boolean = false,
    // A child that can be narrower than its natural width by wrapping its text (a Text, a Button, a Label,
    // a Link in an HStack): offered its share in SwiftUI's order and measured at it, so in a row too tight
    // for every child's natural width its text wraps, as SwiftUI's does (stackMeasurePolicy).
    val compressible: Boolean = false,
)

private class StackChildDataModifier(val data: StackChildData) : ParentDataModifier {
    override fun Density.modifyParentData(parentData: Any?): Any = data
}

/** Attaches [data] as parent data so [stackMeasurePolicy] can classify the child. */
fun Modifier.stackChild(data: StackChildData): Modifier = this.then(StackChildDataModifier(data))

/** The largest width or height Compose's MeasureScope.layout accepts (16,777,215 px). */
internal const val MAX_LAYOUT_SIZE = 0xFFFFFF

/**
 * A stack child's slot: carries its [data] as parent data and lays its content out as a Box with
 * propagateMinConstraints does (the slot's constraints, the content at its top leading corner), but is
 * as large as the content when the content is larger than the constraints - a frame wider than the room
 * keeps its size, as SwiftUI's does - so the stack sees that size (stackMeasurePolicy). A Box reported
 * the constrained size and the stack laid the child out as if it fitted.
 */
@Composable
internal fun StackSlot(data: StackChildData, content: @Composable () -> Unit) {
    Layout(content = content, modifier = Modifier.stackChild(data)) { measurables, constraints ->
        val placeables = measurables.map { it.measure(constraints) }
        // At most the largest size a layout can report: asked for its intrinsic size, a text in a huge font
        // (1e7, or "Hello wide World" at 1e6 and 4 px per dp) is wider than that.
        val width = maxOf(constraints.minWidth, placeables.maxOfOrNull { maxOf(it.width, it.measuredWidth) } ?: 0)
            .coerceAtMost(MAX_LAYOUT_SIZE)
        val height = maxOf(constraints.minHeight, placeables.maxOfOrNull { maxOf(it.height, it.measuredHeight) } ?: 0)
            .coerceAtMost(MAX_LAYOUT_SIZE)
        layout(width, height) {
            // A content larger than its constraints is centered on its constrained box: place it half its
            // excess further on, so it starts at the slot's corner.
            placeables.forEach {
                it.placeRelative(maxOf(0, (it.measuredWidth - it.width) / 2), maxOf(0, (it.measuredHeight - it.height) / 2))
            }
        }
    }
}

/**
 * The greedy text-input element types. A TextField/SecureField is greedy on the WIDTH
 * axis only (fixed height, as on Apple): it fills an HStack's main axis, but in a VStack
 * it fills the CROSS axis (width) and hugs its height - it must NOT fill the vertical main
 * axis (that ballooned the field). A TextEditor is multi-line and greedy on BOTH axes, so
 * it stays main-greedy in either orientation. See stackChildDataFor.
 */
private val GREEDY_LEAF_TYPES = setOf("TextField", "SecureField", "TextEditor")

/**
 * A greedy leaf: a text input ([GREEDY_LEAF_TYPES]), or a segmented Picker, which SwiftUI stretches across
 * the width it is offered as it does a TextField (a UISegmentedControl fills its row on iOS).
 */
private fun isWidthGreedyLeaf(element: ActionUIElement): Boolean =
    element.type in GREEDY_LEAF_TYPES ||
        (element.type == "Picker" && element.properties?.stringProperty("pickerStyle") == "segmented")

/**
 * The element types whose text wraps when an HStack offers them less than their natural width, as
 * SwiftUI's do (measured on iOS: a long Text beside a Color wraps at about half the row; three bordered
 * Buttons too wide for the row share it, their titles on several lines). Their narrowest and widest sizes
 * come from Compose's intrinsic measurements, which a lazy list or a subcomposed layout would throw on,
 * so the set lists only views that support them (a decoration around one answers them without asking
 * its content: Helpers/ViewModifierHelper.kt, NoDecorationIntrinsics).
 */
private val COMPRESSIBLE_TYPES = setOf("Text", "Button", "Label", "Link")

/**
 * Builds the [StackChildData] for [element] in a stack of the given axis, by
 * reading its `frame` (the main-axis keys for that axis) and its type. A child is
 * `fill` (flexible) when its main axis is `infinity`, when it is a `Spacer`, when it
 * declares a `weight`, when it is a greedy text input with no cap, or when it takes
 * the room it is offered along the axis ([expandsAlong]: a Color, a shape, a stack of
 * them, a frame with a maximum), up to its frame's maximum. An ideal size alone does
 * not make it flexible.
 */
internal fun stackChildDataFor(element: ActionUIElement, horizontal: Boolean): StackChildData {
    // With a safeAreaInset the frame sizes the content only (Helpers/SafeAreaHelper.kt): the element is the
    // content plus the spacing and the bar, so its frame is not its size in the stack.
    element.safeAreaInset?.let { return safeAreaStackChildData(element.copy(safeAreaInset = null), it, horizontal) }
    val props = element.properties
    // A Spacer, or a Group's copy of one (stackSlots): its minLength and its fill hold either way (measured on
    // iOS and macOS: hstack-group-spacer-min-length, vstack-group-spacer-min-length keep the default 8).
    val spacer = slotLeaf(element).takeIf { it.type == "Spacer" }
    val frame = props?.get("frame") as? JsonObject
    val fixedKey = if (horizontal) "width" else "height"
    val minKey = if (horizontal) "minWidth" else "minHeight"
    val maxKey = if (horizontal) "maxWidth" else "maxHeight"

    fun num(key: String): Float? = (frame?.get(key) as? JsonPrimitive)?.doubleOrNull?.let(::clampFrameLength)?.toFloat()
    fun isInfinity(key: String): Boolean = (frame?.get(key) as? JsonPrimitive)?.contentOrNull == "infinity"

    val fixed = num(fixedKey)
    val maxFinite = num(maxKey)
    val greedyLeaf = isWidthGreedyLeaf(element)
    // A TextField/SecureField is greedy on the WIDTH axis only, so it fills the MAIN
    // axis only in a horizontal stack; in a VStack it hugs its height (handled as
    // crossFill below). A TextEditor is multi-line and fills the main axis in either
    // orientation.
    val mainGreedy = greedyLeaf && (horizontal || element.type == "TextEditor")

    // `idealWidth`/`idealHeight` does NOT itself make a child greedy: SwiftUI uses
    // the ideal only when the parent's proposal is unspecified (rare in a stack),
    // so in a stack it is a near-no-op and the child's own nature decides - a
    // greedy control (TextField) fills, a Text stays content-sized. The empirical
    // pre-measure in stackMeasurePolicy catches greedy leaves with no `frame`; the
    // GREEDY_LEAF_TYPES set covers them when a (non-cap) `frame` is also present.
    // A stack whose only flexible children are capped is flexible up to their caps, and no smaller
    // than their minimums (stackRange).
    val ownStackRange = if (fixed == null && maxFinite == null) stackRange(element, horizontal) else null
    val ownStackCap = ownStackRange?.second
    val stackCapped = ownStackRange != null
    // A child that takes the room it is offered along the stack (a Color, a shape, a Spacer with no fixed
    // length, through Group copies and at every level of their frames, a stack of
    // them, a frame with a maximum: expandsAlong) shares the stack's room with the others, up to
    // its frame's maximum, as in SwiftUI; measured first to its natural size, it took all of it.
    val fill = isInfinity(fixedKey) || isInfinity(maxKey) ||
        props?.get("weight") != null ||
        (mainGreedy && fixed == null && maxFinite == null) ||
        (fixed == null && expandsAlong(element, horizontal, stackHorizontal = horizontal)) ||
        stackCapped

    // A width-greedy text leaf (TextField/SecureField/TextEditor) in a VStack fills the CROSS
    // axis (width) when it has no explicit cross-axis frame - the SwiftUI default
    // where a TextField stretches to the stack's width while keeping its own height.
    // An explicit width/maxWidth frame (incl. maxWidth:infinity, which ModifierResolver
    // turns into fillMaxWidth) governs the cross axis instead, so skip crossFill then.
    val crossKeys = if (horizontal) listOf("height", "maxHeight", "minHeight")
                    else listOf("width", "maxWidth", "minWidth")
    val hasCrossFrame = crossKeys.any { frame?.get(it) != null }
    // Whatever its frame along the stack (a fixed or capped height, measured on iOS: a TextField with
    // only frame.height or maxHeight, a TextEditor with frame.height, fills a VStack's width).
    val crossFill = greedyLeaf && !horizontal && !hasCrossFrame

    return StackChildData(
        fixedMainDp = if (fill) null else fixed,
        // A Spacer is at least its minLength long (SwiftUI's usual spacing, 8, when not given).
        minMainDp = if (spacer != null) {
            maxOf(spacerMinLength(spacer), num(minKey) ?: 0f)
        } else {
            listOfNotNull(num(minKey), ownStackRange?.first, titledGroupBoxMinimum(element, horizontal)).maxOrNull()
        },
        maxMainDp = if (fill) frameCap(element, horizontal) ?: ownStackCap else null,
        fill = fill,
        crossFill = crossFill,
        isSpacer = spacer != null,
        noSpacingBefore = spacerAtEdge(element, horizontal, leading = true),
        noSpacingAfter = spacerAtEdge(element, horizontal, leading = false),
        // A lazy grid across its tracks: SwiftUI's stack offers it its share with the rigid children, in
        // their order, before the flexible ones (measured on iOS, lazyvgrid-in-hstack-*,
        // lazyhgrid-in-vstack-between-capped). A frame with a maximum along the stack (or an infinite
        // size) is flexible itself and is ranked as such (measured on macOS: a LazyVGrid framed
        // maxWidth infinity or 300 between two Colors capped at 50 takes the 284 they leave).
        sharedFirst = fill && element.type == (if (horizontal) "LazyVGrid" else "LazyHGrid") &&
            frame?.get(maxKey) == null && !isInfinity(fixedKey),
        // A nested HStack or VStack answers its share with what its children take of it, which can be
        // less (measured on iOS, hstack-nested-*: beside a lazy grid shared first, capped Colors leave
        // room); the rest goes to the children offered room after it. A frame along the stack sizes it
        // instead (it fills or caps by itself). Only a stack along the same axis: across, its size is its
        // largest child's, and a child that fills across only when made to (a TextEditor, a linear
        // ProgressView, a resizable Image) left it short of its share. A weight makes it fill.
        takesWhatItNeeds = fill && element.type == (if (horizontal) "HStack" else "VStack") &&
            props?.get("weight") == null && listOf(fixedKey, minKey, maxKey).none { frame?.get(it) != null },
        compressible = horizontal && !fill && fixed == null && element.type in COMPRESSIBLE_TYPES,
    )
}

/**
 * The [StackChildData] of an element with a safeAreaInset view (Helpers/SafeAreaHelper.kt): its [content] (the
 * element with its frame) and the [inset] view side by side, the content plus the spacing and the inset along
 * the inset's edge, the larger of the two across it. Flexible when either is; a size, a minimum or a cap only
 * where both give one (a child of natural size is not known here). With the content's frame alone, a capped
 * content cut the whole to its cap and the inset took its room (measured on iOS, safearea-capped-content).
 */
private fun safeAreaStackChildData(content: ActionUIElement, inset: ActionUIElement, horizontal: Boolean): StackChildData {
    val ofContent = stackChildDataFor(content, horizontal)
    val ofInset = stackChildDataFor(inset, horizontal)
    val edge = (inset.properties?.get("safeAreaEdge") as? JsonPrimitive)?.contentOrNull
    val along = (edge == "leading" || edge == "trailing") == horizontal
    val spacing = if (along) {
        ((inset.properties?.get("safeAreaSpacing") as? JsonPrimitive)?.doubleOrNull ?: SAFE_AREA_DEFAULT_SPACING).toFloat()
    } else 0f
    fun combine(a: Float?, b: Float?): Float? =
        if (a == null || b == null) null else if (along) a + spacing + b else maxOf(a, b)
    // The most each takes: a flexible one its cap (none: no limit), another its fixed size (none: not known).
    fun cap(data: StackChildData): Float? = if (data.fill) data.maxMainDp else data.fixedMainDp
    fun least(data: StackChildData): Float? = data.fixedMainDp ?: data.minMainDp
    val fill = ofContent.fill || ofInset.fill
    val leastOfContent = least(ofContent)
    val leastOfInset = least(ofInset)
    return StackChildData(
        fixedMainDp = if (fill) null else combine(ofContent.fixedMainDp, ofInset.fixedMainDp),
        minMainDp = if (leastOfContent == null && leastOfInset == null) null
            else combine(leastOfContent ?: 0f, leastOfInset ?: 0f),
        maxMainDp = if (fill) combine(cap(ofContent), cap(ofInset)) else null,
        fill = fill,
        crossFill = ofContent.crossFill || ofInset.crossFill,
    )
}

/**
 * A Spacer's `minLength` in dp: SwiftUI's usual spacing, 8, when none is given, or when it is not a
 * number (a string), not finite or negative, as Apple's renderer ignores those (an infinite minimum
 * also stopped this renderer: Compose cannot represent it).
 */
internal fun spacerMinLength(element: ActionUIElement): Float =
    (element.properties?.get("minLength") as? JsonPrimitive)
        ?.takeUnless { it.isString }?.doubleOrNull?.toFloat()
        ?.takeIf { it.isFinite() && it >= 0f }?.coerceAtMost(MAX_LENGTH_DP.toFloat()) ?: 8f

/**
 * Whether a stack child's [leading] (else trailing) edge along the stack is a Spacer's, so that a stack given
 * no spacing puts none on that side of it ([stackGaps]), as SwiftUI does: the child is a Spacer, a Group's copy
 * of one ([stackSlots]), or a stack along the same axis whose first (last) view is such. Measured on iOS and
 * macOS: an HStack holding only a Spacer gets no spacing in an HStack (hstack-spacer-only-stack-no-spacing);
 * HStack { Spacer; Color } none before it and the default after it, HStack { Color; Spacer } the reverse
 * (hstack-nested-spacer-leading-edge, hstack-nested-spacer-trailing-edge); a VStack holding a Spacer gets it
 * on both sides in an HStack (hstack-vstack-spacer-gets-spacing). Padding or a frame on the nested stack hides
 * its edge, a background does not (hstack-padded-nested-spacer-edge, hstack-framed-nested-spacer-edge,
 * hstack-background-nested-spacer-edge); a Spacer with a frame still counts (measured on macOS). Vertically
 * the same by symmetry (unmeasured: an ActionUI VStack has no default spacing, so only a GroupBox's children
 * have one).
 */
internal fun spacerAtEdge(element: ActionUIElement, horizontal: Boolean, leading: Boolean): Boolean {
    val leaf = slotLeaf(element)
    val sameAxisStack = if (horizontal) "HStack" else "VStack"
    return when (leaf.type) {
        "Spacer" -> true
        sameAxisStack -> leaf.template == null && !hidesSpacerEdge(element) && stackSlots(leaf.children.orEmpty()).let { slots ->
            (if (leading) slots.firstOrNull() else slots.lastOrNull())?.let { spacerAtEdge(it, horizontal, leading) } == true
        }
        else -> false
    }
}

/** Whether a slot, or a Group copy on the way to the view it stands for ([slotLeaf]), has padding or a frame. */
private fun hidesSpacerEdge(slot: ActionUIElement): Boolean =
    generateSequence(slot) { (it.children as? GroupSlotChildren)?.firstOrNull() }
        // A frame is an object: setElementProperty stores an ignored frame as JsonNull, which is no frame.
        .any { element -> element.properties?.let { it["padding"] != null || it["frame"] is JsonObject } == true }

/** SwiftUI's spacing between the children of an HStack given none (measured on iOS: 8 points). */
val DEFAULT_STACK_SPACING = 8.dp

/**
 * A [MeasurePolicy] implementing SwiftUI's main-axis distribution for an
 * HStack ([horizontal] = true; cross = vertical, positioned by
 * [verticalAlignment]) or a VStack ([horizontal] = false; cross = horizontal,
 * positioned by [horizontalAlignment]). See the file header. [isDefaultSpacing]: the stack was
 * given no spacing ([spacing] is then SwiftUI's default), and as in SwiftUI there is none next
 * to a Spacer.
 */
internal fun stackMeasurePolicy(
    horizontal: Boolean,
    spacing: Dp,
    isDefaultSpacing: Boolean = false,
    verticalAlignment: Alignment.Vertical?,
    horizontalAlignment: Alignment.Horizontal?,
    baseline: HorizontalAlignmentLine? = null,
): MeasurePolicy = MeasurePolicy { measurables, constraints ->
    val n = measurables.size
    if (n == 0) {
        return@MeasurePolicy layout(constraints.minWidth, constraints.minHeight) {}
    }

    val spacingPx = spacing.roundToPx()
    val spacers = BooleanArray(n) { (measurables[it].parentData as? StackChildData)?.isSpacer == true }
    val gaps = stackGaps(
        noneBefore = BooleanArray(n) { (measurables[it].parentData as? StackChildData)?.noSpacingBefore == true },
        noneAfter = BooleanArray(n) { (measurables[it].parentData as? StackChildData)?.noSpacingAfter == true },
        spacing = spacingPx, isDefaultSpacing = isDefaultSpacing,
    )
    val totalSpacing = gaps.sum()
    val mainMax = if (horizontal) constraints.maxWidth else constraints.maxHeight
    val crossMax = if (horizontal) constraints.maxHeight else constraints.maxWidth
    val mainBounded = mainMax != Constraints.Infinity
    // Loose upper bound for pre-measuring a non-greedy child to its natural size;
    // in an unbounded main axis fall back to a generous fixed extent (a child
    // cannot be measured against an infinite main-axis constraint).
    val looseMainMax = if (mainBounded) mainMax else 100_000

    // Constraints that keep the length along the stack and cut the one across it to what they can hold:
    // a length at the layout's limit (32,000 px at 4 px per dp) beside a cross of 100,000 px (the
    // fallback above, in a stack in a vertical scroll view) is more than Constraints can represent.
    // Lengths that fit are kept as they are.
    fun fit(minWidth: Int, maxWidth: Int, minHeight: Int, maxHeight: Int): Constraints =
        if (horizontal) Constraints.fitPrioritizingWidth(minWidth, maxWidth, minHeight, maxHeight)
        else Constraints.fitPrioritizingHeight(minWidth, maxWidth, minHeight, maxHeight)

    fun crossConstraints(mainSize: Int): Constraints =
        if (horizontal) fit(minWidth = mainSize, maxWidth = mainSize, minHeight = 0, maxHeight = crossMax)
        else fit(minWidth = 0, maxWidth = crossMax, minHeight = mainSize, maxHeight = mainSize)

    // A minimum longer than the room (a frame's minWidth in a narrower stack) raises the maximum to
    // it: the child overflows, as SwiftUI's does and a fixed one here does (Compose refuses a minimum
    // above the maximum).
    fun looseConstraints(minMain: Int): Constraints =
        if (horizontal) fit(minWidth = minMain, maxWidth = maxOf(minMain, looseMainMax), minHeight = 0, maxHeight = crossMax)
        else fit(minWidth = 0, maxWidth = crossMax, minHeight = minMain, maxHeight = maxOf(minMain, looseMainMax))

    // Like looseConstraints, but PINS the cross axis to crossMax - used for a
    // width-greedy text leaf (crossFill) so it stretches to the stack's width while
    // still hugging its main-axis height. Only valid when crossMax is bounded.
    fun crossFillConstraints(minMain: Int): Constraints =
        if (horizontal) fit(minWidth = minMain, maxWidth = maxOf(minMain, looseMainMax), minHeight = crossMax, maxHeight = crossMax)
        else fit(minWidth = crossMax, maxWidth = crossMax, minHeight = minMain, maxHeight = maxOf(minMain, looseMainMax))

    // A crossFill child with a size along the stack (a fixed frame, or its share as a filling child):
    // exactly that size along the stack and the stack's extent across it.
    fun pinnedConstraints(mainSize: Int): Constraints =
        if (horizontal) fit(minWidth = mainSize, maxWidth = mainSize, minHeight = crossMax, maxHeight = crossMax)
        else fit(minWidth = crossMax, maxWidth = crossMax, minHeight = mainSize, maxHeight = mainSize)

    // A child larger than its constraints (a frame wider than the room keeps its size, as SwiftUI's does)
    // counts at its real size: Compose reports it at the constrained size and centers its content on it.
    fun Placeable.mainSize() = if (horizontal) maxOf(width, measuredWidth) else maxOf(height, measuredHeight)
    fun Placeable.crossSize() = if (horizontal) maxOf(height, measuredHeight) else maxOf(width, measuredWidth)
    // Where a child's content starts relative to its placeable: a child larger than its constraints is
    // centered on its constrained box, so it is placed half its excess further on. Declared here, before
    // the stack's own `width` and `height` below, which would shadow the placeable's.
    fun Placeable.excessX() = maxOf(0, (measuredWidth - width) / 2)
    fun Placeable.excessY() = maxOf(0, (measuredHeight - height) / 2)

    val placeables = arrayOfNulls<Placeable>(n)
    val sizings = ArrayList<StackChildSizing>(n)

    for (i in 0 until n) {
        val m = measurables[i]
        val d = m.parentData as? StackChildData
        val fixedMain = d?.fixedMainDp?.let { it.dp.roundToPx() }
        val minMain = d?.minMainDp?.let { it.dp.roundToPx() } ?: 0
        when {
            d?.fill == true -> {
                // Greedy: it will take the remainder, up to its frame's maximum. Measured after
                // distribution.
                val cap = d.maxMainDp?.let { it.dp.roundToPx() } ?: UNBOUNDED
                sizings.add(StackChildSizing.of(minMain, minMain, cap, sharedFirst = d.sharedFirst))
            }
            d?.compressible == true && mainBounded -> {
                // Its text can wrap: from its narrowest (its longest word) to its natural width, read
                // from its intrinsics (no measurement), and measured at its share when it is offered
                // one below (distributeMainAxis's take), in SwiftUI's order.
                val narrowest = maxOf(m.minIntrinsicWidth(crossMax), minMain)
                val widest = maxOf(m.maxIntrinsicWidth(crossMax), narrowest)
                sizings.add(StackChildSizing.of(narrowest, widest, widest))
            }
            fixedMain != null -> {
                placeables[i] = m.measure(
                    if (d?.crossFill == true && crossMax != Constraints.Infinity) pinnedConstraints(fixedMain)
                    else crossConstraints(fixedMain),
                )
                sizings.add(StackChildSizing.of(fixedMain, fixedMain, fixedMain))
            }
            else -> {
                // A non-greedy child: measure ONCE to its natural size and reserve
                // it. Compose forbids measuring a child twice in a pass, so greedy
                // children must declare themselves (frame fill / GREEDY_LEAF_TYPES /
                // Spacer / weight) and are sized in the second pass below; we do NOT
                // re-measure here on a guessed greed. A crossFill text leaf (e.g. a
                // TextField in a VStack) is pinned to the stack width on the cross axis.
                val cons = if (d?.crossFill == true && crossMax != Constraints.Infinity)
                    crossFillConstraints(minMain) else looseConstraints(minMain)
                val p = m.measure(cons)
                placeables[i] = p
                val natural = p.mainSize()
                sizings.add(StackChildSizing.of(natural, natural, natural))
            }
        }
    }

    val mains = if (mainBounded) {
        // A nested stack (takesWhatItNeeds) is measured as it is offered its share, up to it and no
        // shorter than its minimum, and takes what its children take; the rest stays for the others.
        // A share is at least the child's minimum, which a text sets from its longest word or its
        // font size: a word of 100,000 letters asked for over a million pixels, past what Constraints
        // can hold. The share a child is measured at is capped at the layout's length limit, as authored
        // lengths are, and fit() keeps the pair of axes representable. A child measured already keeps
        // the share it was offered: it took its natural size, which can be longer than the cap.
        val longestShare = MAX_LENGTH_DP.dp.roundToPx()
        distributeMainAxis(sizings, mainMax, totalSpacing, spacers) { i, offered ->
            if (placeables[i] != null) return@distributeMainAxis offered
            val share = minOf(offered, longestShare)
            val d = measurables[i].parentData as? StackChildData
            // A child whose text can wrap is measured at its share and takes what it needs of it (its
            // wrapped width); the rest stays for the children offered room after it.
            if (d?.compressible == true) {
                val minMain = minOf(d.minMainDp?.let { it.dp.roundToPx() } ?: 0, share)
                val p = measurables[i].measure(fit(minWidth = minMain, maxWidth = share, minHeight = 0, maxHeight = crossMax))
                placeables[i] = p
                return@distributeMainAxis p.mainSize()
            }
            if (d?.takesWhatItNeeds != true) return@distributeMainAxis share
            val minMain = minOf(d.minMainDp?.let { it.dp.roundToPx() } ?: 0, share)
            val p = measurables[i].measure(
                if (horizontal) fit(minWidth = minMain, maxWidth = share, minHeight = 0, maxHeight = crossMax)
                else fit(minWidth = 0, maxWidth = crossMax, minHeight = minMain, maxHeight = share),
            )
            placeables[i] = p
            p.mainSize()
        }
    } else {
        IntArray(n) { sizings[it].ideal }
    }

    // In an unbounded main axis (a stack in a scroll view or a lazy list) there is no room to
    // share: a flexible child takes its natural size, as SwiftUI's takes its ideal size when
    // offered none. An exact 0 (its minimum) hid it and everything in it.
    // A crossFill child (a TextEditor, a TextField with a maximum height) is still pinned across.
    fun naturalConstraints(minMain: Int, crossFill: Boolean): Constraints {
        val crossMin = if (crossFill && crossMax != Constraints.Infinity) crossMax else 0
        return if (horizontal) fit(minWidth = minMain, maxWidth = Constraints.Infinity, minHeight = crossMin, maxHeight = crossMax)
        else fit(minWidth = crossMin, maxWidth = crossMax, minHeight = minMain, maxHeight = Constraints.Infinity)
    }

    // Greedy (fill) children were not pre-measured; measure each EXACTLY ONCE now
    // with the remainder the distribution handed it. Already-measured children keep
    // their single measurement (a reserved child's size is its natural size).
    for (i in 0 until n) {
        if (placeables[i] == null) {
            val crossFill = (measurables[i].parentData as? StackChildData)?.crossFill == true
            placeables[i] = measurables[i].measure(
                when {
                    !mainBounded -> naturalConstraints(mains[i], crossFill)
                    crossFill && crossMax != Constraints.Infinity -> pinnedConstraints(mains[i])
                    else -> crossConstraints(mains[i])
                },
            )
        }
    }

    var mainTotal = totalSpacing
    var crossTotal = 0
    for (i in 0 until n) {
        mainTotal += placeables[i]!!.mainSize()
        crossTotal = maxOf(crossTotal, placeables[i]!!.crossSize())
    }
    // An HStack on firstTextBaseline or lastTextBaseline lines its children's text baselines up, as
    // SwiftUI does (measured on iOS; the GTK renderer's StackLayout does the same): a child without
    // text by its bottom. The row is then as tall as the most above a baseline and the most below one.
    val baselines: IntArray? = if (horizontal && baseline != null) {
        IntArray(n) { i ->
            val p = placeables[i]!!
            // From the content's top: a child taller than its constraints reports its line from its
            // constrained box (centered on the content).
            val line = p[baseline]
            if (line == AlignmentLine.Unspecified) p.crossSize() else line + p.excessY()
        }
    } else null
    var above = 0
    if (baselines != null) {
        // Not floored at 0: a text in a frame shorter than its line has its baseline below its
        // bottom, and the row is then as tall as the children are, not as tall as the baseline.
        above = Int.MIN_VALUE
        var below = Int.MIN_VALUE
        for (i in 0 until n) {
            above = maxOf(above, baselines[i])
            below = maxOf(below, placeables[i]!!.crossSize() - baselines[i])
        }
        crossTotal = above + below
    }

    val width = if (horizontal) mainTotal else crossTotal
    val height = if (horizontal) crossTotal else mainTotal
    // At least the incoming minimum; not cut to the maximum: children that do not fit (minimums or fixed
    // frames adding up to more than the room) make the stack as large as they are, and it overflows its
    // room centered, as SwiftUI's does (measured on iOS, hstack-min-width-overflows,
    // frame-wider-than-room-overflows) - Compose reports a layout larger than its constraints at the
    // constrained size and centers it there. Clamped, the children spilled over the trailing edge only.
    val outW = maxOf(width, constraints.minWidth)
    val outH = maxOf(height, constraints.minHeight)

    layout(outW, outH) {
        var pos = 0
        // The baseline-aligned block, centered in the row as a whole.
        val blockStart = if (baselines != null) (outH - crossTotal) / 2 else 0
        for (i in 0 until n) {
            val p = placeables[i]!!
            val crossOffset = if (baselines != null) {
                blockStart + above - baselines[i]
            } else if (horizontal) {
                (verticalAlignment ?: Alignment.CenterVertically).align(p.crossSize(), outH)
            } else {
                // In left-to-right terms: placeRelative below mirrors it in a right-to-left layout.
                (horizontalAlignment ?: Alignment.Start).align(p.crossSize(), outW, LayoutDirection.Ltr)
            }
            if (horizontal) p.placeRelative(pos + p.excessX(), crossOffset + p.excessY())
            else p.placeRelative(crossOffset + p.excessX(), pos + p.excessY())
            pos += p.mainSize() + (if (i < gaps.size) gaps[i] else 0)
        }
    }
}
