package com.abracode.actionui.Helpers

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.movableContentOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.Placeable
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.toSize
import androidx.compose.ui.unit.dp
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalStackAxis
import com.abracode.actionui.Common.StackAxis
import com.abracode.actionui.Common.applyInnerProperties
import com.abracode.actionui.Common.applyOuterProperties
import com.abracode.actionui.Common.expandsAlong
import com.abracode.actionui.Common.stackChildDataFor
import com.abracode.actionui.Common.parseColumnAlignment
import com.abracode.actionui.Common.parseRowAlignment
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull

/**
 * Safe-area modifiers - the Android side of SwiftUI's `.ignoresSafeArea` / `.safeAreaInset`
 * (`ActionUI/Views/View.swift`).
 *
 * Android draws edge-to-edge (the host's `enableEdgeToEdge()`), so a bare view already extends
 * into the safe area - the *opposite* default to SwiftUI. So here:
 *  - **ignoresSafeArea** consumes the chosen safe-drawing edges ([consumeWindowInsets]) so a
 *    descendant that does respect the safe area (a `safeAreaInset` bar) no longer pads for them.
 *    A plain view is unaffected (it was already edge-to-edge).
 *  - **safeAreaInset** is the load-bearing half: it places the inset view at an edge and lets the
 *    main content take the rest, with the bar padded by that edge's safe-drawing inset
 *    ([windowInsetsPadding]) so it clears the system bar - the native bottom-bar idiom.
 */

/** The `ignoresSafeArea` modifier for the element's carrier: consumes the chosen safe-drawing edges.
 *  @Composable because `WindowInsets.safeDrawing` reads the composition-local insets. */
@Composable
internal fun ignoresSafeAreaModifier(properties: JsonObject?): Modifier {
    val value = properties?.get("ignoresSafeArea") ?: return Modifier
    val edges: String = when {
        value is JsonPrimitive && value.booleanOrNull == true -> "all"
        value is JsonObject -> (value["edges"] as? JsonPrimitive)?.contentOrNull ?: "all"
        else -> return Modifier   // false, or an unexpected shape -> nothing to ignore
    }
    val insets = if (edges == "all") WindowInsets.safeDrawing
    else WindowInsets.safeDrawing.only(safeAreaSides(edges))
    return Modifier.consumeWindowInsets(insets)
}

/**
 * The default safe-area inset for a CHROME-LESS JSON root (no `toolbar` /
 * `navigationTitle` - e.g. a plain `VStack` root). SwiftUI insets the root content by
 * the safe area automatically; Android draws edge-to-edge, so without this a bare root
 * sits under the status / navigation bars (and behind a display cutout). Returns the
 * `safeDrawing` padding so the root matches SwiftUI - UNLESS the root declares
 * `ignoresSafeArea` (its [ignoresSafeAreaModifier] then consumes the chosen edges). A root
 * with a `safeAreaInset` is padded on every edge but the inset's: its bar pads that edge
 * itself. A root WITH toolbar chrome is excluded by the caller - its `Scaffold`
 * already insets the system bars. `safeDrawing` includes the IME, so a focused field
 * is kept above the keyboard, matching SwiftUI's default keyboard avoidance.
 */
@Composable
internal fun rootSafeAreaModifier(element: ActionUIElement): Modifier {
    val ignores = run {
        val v = element.properties?.get("ignoresSafeArea")
        (v is JsonPrimitive && v.booleanOrNull == true) || v is JsonObject
    }
    if (ignores) return Modifier
    // A root with a safeAreaInset: its bar pads its own edge's system inset; the other edges still keep
    // the content in the safe area, as SwiftUI does (it ran under the status bar).
    val inset = element.safeAreaInset ?: return Modifier.windowInsetsPadding(WindowInsets.safeDrawing)
    val others = when (inset.properties?.stringProperty("safeAreaEdge") ?: "bottom") {
        "top" -> WindowInsetsSides.Bottom + WindowInsetsSides.Horizontal
        "leading" -> WindowInsetsSides.End + WindowInsetsSides.Vertical
        "trailing" -> WindowInsetsSides.Start + WindowInsetsSides.Vertical
        else -> WindowInsetsSides.Top + WindowInsetsSides.Horizontal
    }
    return Modifier.windowInsetsPadding(WindowInsets.safeDrawing.only(others))
}

/**
 * Lays [element] out with its `safeAreaInset` view beside it, as SwiftUI's `safeAreaInset(edge:alignment:
 * spacing:)` does (measured on iOS, fixtures safearea-*): the bar at the edge (bottom by default), its
 * `safeAreaSpacing` (8 by default) away from the content, aligned across by `safeAreaAlignment` (center by
 * default); the content offered what is left along that axis and keeping its own frame; the whole as large
 * as the content plus the spacing and the bar along the axis, and as the larger of the two across it, the
 * content centered across. The element's own frame and decorations go on the content (the inner half),
 * its outer properties on the whole. The bar clears that edge's system inset ([windowInsetsPadding]).
 */
@Composable
internal fun ActionUIViewConstruction.BuildViewWithSafeAreaInset(
    element: ActionUIElement,
    modifier: Modifier,
    animator: ElementAnimator?,
    outer: Boolean,
) {
    val logger = LocalActionUILogger.current
    val inset = element.safeAreaInset ?: run {
        BuildViewWithDecorations(element, modifier.outerPropertiesIf(outer, element.properties, logger, animator), animator)
        return
    }
    val edge = inset.properties?.stringProperty("safeAreaEdge") ?: "bottom"
    val barSide = when (edge) {
        "top" -> WindowInsetsSides.Top
        "leading" -> WindowInsetsSides.Start
        "trailing" -> WindowInsetsSides.End
        else -> WindowInsetsSides.Bottom
    }
    val vertical = edge != "leading" && edge != "trailing"
    val barFirst = edge == "top" || edge == "leading"
    val spacing = (inset.properties?.numberProperty("safeAreaSpacing") ?: SAFE_AREA_DEFAULT_SPACING).toFloat().dp
    val alignmentName = inset.properties?.stringProperty("safeAreaAlignment")
    val acrossBar = alignmentName?.let { if (vertical) parseColumnAlignment(it, logger) else null } ?: Alignment.CenterHorizontally
    val downBar = alignmentName?.let { if (!vertical) parseRowAlignment(it, logger) else null } ?: Alignment.CenterVertically
    val colorScheme = MaterialTheme.colorScheme
    // The element is still a child of its stack: a Divider's frame aligns it across that stack (as in BuildViewWithDecorations).
    val stackHorizontal = LocalStackAxis.current == StackAxis.Horizontal
    // The element's background and overlay views cover the content, the safe area the inset leaves. One that
    // ignores the safe area on the inset's edge and fills along that axis covers the bar's area too; a fixed
    // one stays aligned within the content; the bar draws above them all - as in SwiftUI (measured on iOS,
    // ignoressafearea-background-under-inset, -overlay-under-inset, -other-edge, -fixed-bottom). The
    // element's frame and padding are the content's.
    fun reaches(decoration: ActionUIElement?) = decoration != null &&
        ignoresSafeAreaEdge(decoration.properties, edge) &&
        expandsAlong(decoration, horizontal = !vertical, stackHorizontal = null)
    // A bar that takes the room it is offered along its axis beside a content that keeps its size there gets
    // what the content leaves, as in SwiftUI (measured on iOS, safearea-unframed-bar: a Color bar below a
    // Color framed 50 tall in a 170 element is 112 tall); measured first, it took all the room and crushed
    // the content. Otherwise the bar is measured first and the content gets the room it leaves.
    // The stack's own test (stackChildDataFor, as for the element in its stack: a Divider fills only across
    // the axis), with no maximum: the child takes all the room it is offered.
    fun fillsAlong(e: ActionUIElement) =
        stackChildDataFor(e, horizontal = !vertical).let { it.fill && it.maxMainDp == null && !it.isSpacer }
    val contentFirst = fillsAlong(inset) && !fillsAlong(element.copy(safeAreaInset = null))
    val wholeBackground = element.background?.takeIf { reaches(it) }
    val wholeOverlay = element.overlay?.takeIf { reaches(it) }
    val inner = element.copy(
        background = element.background?.takeIf { !reaches(it) },
        overlay = element.overlay?.takeIf { !reaches(it) },
    )
    Layout(
        // One slot each, as a slot may hold no layout node (an EmptyView) or several (a Group).
        contents = listOf(
            {
                // The element itself, with its frame, padding, paint and the decorations within the safe area.
                DecorationsAround(inner, Modifier) { contentCarrier ->
                    BuildView(element, contentCarrier.applyInnerProperties(element.properties, logger, animator, colorScheme, element, stackHorizontal))
                }
            },
            { ElementContent(inset, logger, Modifier.windowInsetsPadding(WindowInsets.safeDrawing.only(barSide))) },
            { wholeBackground?.let { ElementContent(it, logger) } },
            { wholeOverlay?.let { ElementContent(it, logger) } },
        ),
        modifier = modifier.outerPropertiesIf(outer, element.properties, logger, animator)
            .then(disabledHelpModifier(element.properties)),
    ) { slots, constraints ->
        val gap = spacing.roundToPx()
        val loose = constraints.copy(minWidth = 0, minHeight = 0)
        // What is left along the bar's axis once [used] is taken, with the spacing.
        fun less(value: Int, used: Int): Int = if (value == Constraints.Infinity) value else maxOf(0, value - used - gap)
        // The content offered the room the bar leaves along the axis (no minimum when it is measured first).
        fun contentConstraints(barMain: Int, withMinimum: Boolean): Constraints = if (vertical) {
            Constraints(
                minWidth = constraints.minWidth, maxWidth = constraints.maxWidth,
                minHeight = if (withMinimum) minOf(less(constraints.minHeight, barMain), less(constraints.maxHeight, barMain)) else 0,
                maxHeight = less(constraints.maxHeight, barMain),
            )
        } else {
            Constraints(
                minWidth = if (withMinimum) minOf(less(constraints.minWidth, barMain), less(constraints.maxWidth, barMain)) else 0,
                maxWidth = less(constraints.maxWidth, barMain),
                minHeight = constraints.minHeight, maxHeight = constraints.maxHeight,
            )
        }
        val bar: SlotPlaceables
        val content: SlotPlaceables
        if (contentFirst) {
            // A filling bar beside a content that keeps its size gets what the content leaves.
            content = SlotPlaceables(slots[0].map { it.measure(contentConstraints(barMain = 0, withMinimum = false)) })
            val contentMain = if (vertical) content.height else content.width
            bar = SlotPlaceables(slots[1].map {
                it.measure(if (vertical) loose.copy(maxHeight = less(loose.maxHeight, contentMain)) else loose.copy(maxWidth = less(loose.maxWidth, contentMain)))
            })
        } else {
            bar = SlotPlaceables(slots[1].map { it.measure(loose) })
            content = SlotPlaceables(slots[0].map { it.measure(contentConstraints(if (vertical) bar.height else bar.width, withMinimum = true)) })
        }
        val width = maxOf(constraints.minWidth, if (vertical) maxOf(content.width, bar.width) else content.width + gap + bar.width)
        val height = maxOf(constraints.minHeight, if (vertical) content.height + gap + bar.height else maxOf(content.height, bar.height))
        // The decorations that reach into the bar's area cover the whole.
        val background = slots[2].map { it.measure(Constraints.fixed(width, height)) }
        val overlay = slots[3].map { it.measure(Constraints.fixed(width, height)) }
        layout(width, height) {
            background.forEach { it.placeRelative(0, 0) }
            // The bar at its edge of the whole: a bar measured after the content that takes less than it was
            // offered (one predicted to fill that does not, a Divider) leaves the rest between the two.
            if (vertical) {
                val contentY = if (barFirst) bar.height + gap else 0
                val barY = if (barFirst) 0 else height - bar.height
                content.place(this, (width - content.width) / 2, contentY)
                overlay.forEach { it.placeRelative(0, 0) }
                // In left-to-right terms: placeRelative mirrors it in a right-to-left layout.
                bar.place(this, acrossBar.align(bar.width, width, LayoutDirection.Ltr), barY)
            } else {
                val contentX = if (barFirst) bar.width + gap else 0
                val barX = if (barFirst) 0 else width - bar.width
                content.place(this, contentX, (height - content.height) / 2)
                overlay.forEach { it.placeRelative(0, 0) }
                bar.place(this, barX, downBar.align(bar.height, height))
            }
        }
    }
}

/**
 * The nodes of one slot of the safe-area layout, measured alike: none (an EmptyView) is 0 by 0, several (a
 * Group) are as large as the largest and start at the slot's corner. A node larger than its constraints (a
 * fixed frame wider than the room keeps its size) counts at its real size, as in a stack (StackSlot).
 */
private class SlotPlaceables(private val placeables: List<Placeable>) {
    val width = placeables.maxOfOrNull { maxOf(it.width, it.measuredWidth) } ?: 0
    val height = placeables.maxOfOrNull { maxOf(it.height, it.measuredHeight) } ?: 0

    /** Places the nodes with the slot's corner at [x], [y] (in left-to-right terms, mirrored right to left). */
    fun place(scope: Placeable.PlacementScope, x: Int, y: Int) = with(scope) {
        // A node larger than its constraints is centered on its constrained box: place it half its excess on.
        placeables.forEach {
            it.placeRelative(x + maxOf(0, (it.measuredWidth - it.width) / 2), y + maxOf(0, (it.measuredHeight - it.height) / 2))
        }
    }
}

/** SwiftUI's spacing between a safe-area inset view and the content, when `safeAreaSpacing` is not given. */
internal const val SAFE_AREA_DEFAULT_SPACING = 8.0

private fun safeAreaSides(edges: String): WindowInsetsSides = when (edges) {
    "top" -> WindowInsetsSides.Top
    "bottom" -> WindowInsetsSides.Bottom
    "leading" -> WindowInsetsSides.Start
    "trailing" -> WindowInsetsSides.End
    "horizontal" -> WindowInsetsSides.Horizontal
    "vertical" -> WindowInsetsSides.Vertical
    else -> WindowInsetsSides.Horizontal + WindowInsetsSides.Vertical
}

/** Whether [properties]' `ignoresSafeArea` covers the safe-area inset's [edge] ("top", "bottom", "leading", "trailing"). */
private fun ignoresSafeAreaEdge(properties: JsonObject?, edge: String): Boolean {
    val value = properties?.get("ignoresSafeArea") ?: return false
    val edges = when {
        value is JsonPrimitive && value.booleanOrNull == true -> "all"
        value is JsonObject -> (value["edges"] as? JsonPrimitive)?.contentOrNull ?: "all"
        else -> return false
    }
    return when (edges) {
        "all" -> true
        "vertical" -> edge == "top" || edge == "bottom"
        "horizontal" -> edge == "leading" || edge == "trailing"
        else -> edges == edge
    }
}

/**
 * A chrome-less root's color `background` reaches into the safe area on each edge where the root reaches the
 * safe area's edge, as SwiftUI's background(_:) with a color does (its ignoresSafeAreaEdges is all edges by
 * default): a root that fills the window paints under the status and navigation bars, while one centered in
 * the window keeps its background to itself. The root draws its own background ([content] builds it); this
 * draws only the strips between the root and the window's edges it reaches, so a translucent color is not
 * drawn twice. [content] gets the modifier the host gave (or none, when this box takes it), one that reports
 * where the safe area is (to follow the safe-area padding) and one that reports where the root is.
 */
@Composable
internal fun RootSafeAreaBackground(
    element: ActionUIElement,
    modifier: Modifier,
    content: @Composable (outer: Modifier, area: Modifier, root: Modifier) -> Unit,
) {
    val properties = effectiveElement(element).properties
    val name = properties?.stringProperty("background")
    // Faded with the root (its opacity), and none around a hidden root, as SwiftUI's background goes with its view.
    // Not followed: the root's offset, scale and rotation (the strips stay where the root is laid out).
    val opacity = (properties?.floatProperty("opacity") ?: 1f).coerceIn(0f, 1f)
    val color = name?.takeIf { properties.booleanProperty("hidden") != true }
        ?.let { resolveColorOrSemantic(it, MaterialTheme.colorScheme) }
        ?.let { it.copy(alpha = it.alpha * opacity) }
    // The root keeps its composition (remembered state, focus, scroll positions) when a runtime `background`
    // write adds or removes the color, and with it the box below.
    val currentContent by rememberUpdatedState(content)
    val body = remember {
        movableContentOf { o: Modifier, a: Modifier, r: Modifier -> currentContent(o, a, r) }
    }
    if (color == null) {
        body(modifier, Modifier, Modifier)
        return
    }
    var window by remember { mutableStateOf(Rect.Zero) }
    var area by remember { mutableStateOf(Rect.Zero) }
    var root by remember { mutableStateOf(Rect.Zero) }
    Box(
        modifier
            .onGloballyPositioned { window = it.unclippedBoundsInRoot() }
            .drawBehind {
                val safe = area.translate(-window.topLeft)
                val placed = root.translate(-window.topLeft)
                if (placed.isEmpty) return@drawBehind
                val tolerance = 0.5f
                val top = placed.top <= safe.top + tolerance
                val bottom = placed.bottom >= safe.bottom - tolerance
                val left = placed.left <= safe.left + tolerance
                val right = placed.right >= safe.right - tolerance
                val start = if (left) 0f else placed.left
                val end = if (right) size.width else placed.right
                if (top && placed.top > 0f) drawRect(color, Offset(start, 0f), Size(end - start, placed.top))
                if (bottom && placed.bottom < size.height) {
                    drawRect(color, Offset(start, placed.bottom), Size(end - start, size.height - placed.bottom))
                }
                if (left && placed.left > 0f) drawRect(color, Offset(0f, placed.top), Size(placed.left, placed.height))
                if (right && placed.right < size.width) {
                    drawRect(color, Offset(placed.right, placed.top), Size(size.width - placed.right, placed.height))
                }
            },
        // The root's placement gets the room the host's modifier gives, as without this box.
        propagateMinConstraints = true,
    ) {
        body(
            Modifier,
            Modifier.onGloballyPositioned { area = it.unclippedBoundsInRoot() },
            Modifier.onGloballyPositioned { root = it.unclippedBoundsInRoot() },
        )
    }
}

/** Where this layout is in the root, not clipped: boundsInRoot clips to the ancestors (a scrolling host's
 *  viewport), and the strips then landed on the root's own background, which showed a translucent color twice. */
private fun LayoutCoordinates.unclippedBoundsInRoot(): Rect = Rect(positionInRoot(), size.toSize())
