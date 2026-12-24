package com.abracode.actionui.Helpers

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.core.MutableTransitionState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.ui.BiasAlignment
import androidx.compose.ui.layout.IntrinsicMeasurable
import androidx.compose.ui.layout.IntrinsicMeasureScope
import androidx.compose.ui.layout.Measurable
import androidx.compose.ui.layout.MeasureResult
import androidx.compose.ui.layout.MeasureScope
import androidx.compose.ui.node.LayoutModifierNode
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.unit.Constraints
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalStackAxis
import com.abracode.actionui.Common.ViewModel
import com.abracode.actionui.Common.LocalWindowModel
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.actionui.Common.StackAxis
import com.abracode.actionui.Common.applyInnerProperties
import com.abracode.actionui.Common.applyOuterProperties
import com.abracode.actionui.Common.parseAlignment
import com.abracode.actionui.Views.GroupSlotChildren
import com.abracode.actionui.Views.ONCE_PER_GROUP
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject

/**
 * The shared build entry point: every container child loop (and every root-like context -
 * window root, navigation screen, modal, toolbar item) calls
 * [BuildViewWithModifiers] instead of `BuildView`. It resolves the element's
 * full modifier pipeline - the common properties (`ModifierResolver`) plus the
 * subview-carrying modifiers, the Android mirror of the view-based modifiers
 * in Apple's `View.swift`:
 *
 *   * `searchable` - the List / NavigationStack search field; wrapped outermost
 *     in a `Column` above the content ([BuildViewWithSearchable],
 *     `SearchableHelper.kt`).
 *   * `popover` - the anchored presentation; wrapped because a Compose `Popup`
 *     anchors to the layout node it is composed in (`PopoverHelper.kt`).
 *   * `overlay` / `background` - the decoration subviews, composed here in a
 *     `Box` around the element ([BuildViewWithDecorations]).
 *
 * Four runtime concerns also resolve here, before anything else, because
 * this is the one place every rendered element passes through:
 *
 *   * **Property overrides** - `ActionUIModel.setElementProperty` writes merge
 *     over the authored properties ([effectiveElement]), so host mutations
 *     reach the chain and the builder; Apple's equivalent is views reading the
 *     mutated `validatedProperties`.
 *   * **The `animation` modifier** - [rememberElementAnimator]
 *     (`AnimationHelper.kt`) turns the element's `animation` declaration into
 *     an [ElementAnimator] threaded through the chain halves, animating their
 *     visual values toward host-mutated targets.
 *   * **The lifecycle action hooks** - [ElementActionHooks]
 *     (`ActionHookHelper.kt`): `onAppearActionID` / `onDisappearActionID`
 *     fire on composition entry/exit (SwiftUI `.onAppear`/`.onDisappear`),
 *     `openURLActionID` registers for host-delivered URLs
 *     (`ActionUIModel.onOpenURL`, SwiftUI `.onOpenURL`).
 *   * **Scroll targets** - inside a `ScrollViewReader`, every element with a
 *     positive id registers its coordinates ([scrollTargetModifier],
 *     `ScrollReaderHelper.kt`) so the reader's `scrollTo` can address it.
 *
 * Callers pass only the scope-restricted parent data (`weight`/`align`, via
 * `buildChildModifier`) or `Modifier`; the element's own properties are
 * resolved HERE, not at the call site, because the decoration wrap must split
 * the chain around its `Box`: the outer half (`applyOuterProperties` -
 * transforms, offset, opacity) lands on the `Box` so decorations move and fade
 * with the carrier, the inner half (`applyInnerProperties` - frame, padding,
 * clip, background color) lands on the element inside so decorations cover
 * the frame-plus-padding box and are not clipped by the carrier's rounding.
 *
 * **Decoration semantics - Apple's `.overlay(alignment:)` / `.background(alignment:)`.**
 * A decoration never affects the carrier's layout size (`matchParentSize`);
 * it is positioned by the `overlayAlignment` / `backgroundAlignment` property
 * (default `center`) against the carrier's box and may overflow it
 * (unbounded on each axis its frame fixes - a 56dp `Circle` behind a 44dp `Text`
 * sticks out on both sides, as SwiftUI's soft proposals allow). Draw order is
 * background, element, overlay - so a `background` sits behind the element's
 * own `background` color fill, exactly Apple's modifier order.
 *
 * Known divergences (documented, demo-invisible):
 *   * The carrier's `cornerRadius`/`clipShape` does not clip the `background`
 *     subview (on Apple it does; the `overlay` is unclipped on both, which is
 *     the visible case - corner badges). Background subviews are typically
 *     self-shaped (`Capsule`, `RoundedRectangle`), where this cannot show.
 *   * Decorations on a `Group` wrap the group as one unit, except in a VStack or HStack and as a
 *     template row's root (TemplateHelper.BuildTemplateRow), where
 *     each child is its own copy of the Group (Views/Group.kt, stackSlots); Apple applies a `Group`'s
 *     layout and decorations to each child separately, its actions and search field once.
 *
 * A `template` row's root takes the same chain through [BuildTemplateRowWithModifiers], without
 * the view-model merge and the insertion transition (a template id names no single row).
 */
@Composable
fun ActionUIViewConstruction.BuildViewWithModifiers(element: ActionUIElement, modifier: Modifier) {
    val now = effectiveElement(element)
    // Out of the layout, as an EmptyView (CollapsedHelper.kt): nothing is composed, its wrappers included.
    if (now.isCollapsed()) return
    // Runtime property overrides (ActionUIModel.setElementProperty) merge into
    // the element here, so every consumer below - the modifier chain and the
    // element builder - sees host mutations; reading the override map
    // subscribes this composition to future writes. The element's `animation`
    // declaration (if any) is resolved against the same effective element, so
    // chain targets and the watched trigger move in one recomposition.
    // A ControlGroup segment shows no padding, authored or set at runtime, as on iOS (ControlGroup.kt).
    val effective = now.let { merged ->
        if (LocalPendingControlGroupSegment.current != null && merged.properties?.containsKey("padding") == true) {
            merged.copy(properties = JsonObject(merged.properties - "padding"))
        } else {
            merged
        }
    }
    // The `transition` modifier (TransitionHelper.kt): a freshly-inserted element with a
    // `transition` plays its entrance once via AnimatedVisibility (gated by wasDynamicallyInserted
    // so initial-load views do not animate in). Removal/exit is instant - documented divergence
    // from Apple (the diff drops the node before an exit can play).
    //
    // The entrance plays AT MOST ONCE per element: AnimatedVisibility's remember/LaunchedEffect state
    // is keyed by composition position, so reordering the container (e.g. a later prepend that shifts
    // this row down a slot) would otherwise re-init that state and replay the entrance. The
    // WindowModel.transitionPlayed ledger (not composition-scoped) gates that off once the entrance
    // has run, so a row animates in only when it is first inserted.
    val windowModel = LocalWindowModel.current
    val enter = if (effective.id > 0 && effective.properties?.get("transition") != null &&
        windowModel?.wasDynamicallyInserted(effective.id) == true &&
        windowModel.hasPlayedTransition(effective.id) == false
    ) {
        resolveEnterTransition(effective.properties?.get("transition"))
    } else {
        null
    }
    // Runtime-reactive environment for this element's subtree, resolved on the
    // effective (host-merged) element so setElementProperty writes reach it:
    // foregroundStyle/tint (-> LocalContentColor/LocalActionUITint, OVERRIDE) and
    // disabled/hidden (-> LocalActionUIEnabled/LocalActionUIInputEnabled, NARROW).
    // One provider carries them all off effective.properties (ReactiveEnvironment.kt);
    // the parent's static ProvideTextStyleEnvironment still carries the non-reactive
    // font/alignment/selection/control style. See ReactiveEnvironment.kt for why the
    // reactive environment is one provider bounded by axis, not one per property.
    // The environment around this element, read outside its own: what its sheet, cover or popover takes (ModalEnvironment).
    // In a template row a carrier has no view model in the window; it gets one for the row (RowModalCarrier.kt).
    val rowCarrierModel = rememberRowCarrierModel(effective)
    if (effective.carriesModal()) {
        RecordModalEnvironment(rowCarrierModel ?: windowModel?.viewModels?.get(effective.id), element.properties)
    }
    val logger = LocalActionUILogger.current
    // A hidden searchable element keeps its search field usable: its `hidden` narrows only
    // the content (SearchableHelper.kt), not this environment around the field.
    RowModalCarrier(effective, rowCarrierModel) {
        ProvideReactiveEnvironment(searchableEnvironmentProperties(effective.properties), logger, entersElement = true) {
            if (enter != null) {
                val visibleState = remember(effective.id) { MutableTransitionState(false) }
                LaunchedEffect(effective.id) { visibleState.targetState = true }
                // Record the entrance as played once it settles, so it is not replayed on a later reorder.
                LaunchedEffect(visibleState.isIdle) {
                    if (visibleState.isIdle && visibleState.currentState) {
                        windowModel?.markTransitionPlayed(effective.id)
                    }
                }
                AnimatedVisibility(visibleState = visibleState, enter = enter, exit = ExitTransition.None) {
                    this@BuildViewWithModifiers.BuildViewModifierChain(effective, modifier)
                }
            } else {
                this@BuildViewWithModifiers.BuildViewModifierChain(effective, modifier)
            }
        }
    }
}

/**
 * A template row's substituted root through the same modifier pipeline as any element (decorations,
 * contextMenu, swipeActions, safeAreaInset, searchable, the outer and inner properties), as Apple
 * builds each row as a view of its own. Not through [BuildViewWithModifiers]: the row is not merged with
 * a view model (a template id names the template, not a row) and plays no insertion transition. The
 * caller (TemplateHelper.BuildTemplateRow) provides the row's reactive environment and, for a carrier of a
 * sheet, cover or popover, the row's carrier model (RowModalCarrier.kt).
 */
@Composable
internal fun ActionUIViewConstruction.BuildTemplateRowWithModifiers(row: ActionUIElement, modifier: Modifier) =
    BuildViewModifierChain(row, modifier)

/**
 * The resolved modifier pipeline for [effective] (the host-merged element from
 * [effectiveElement]). Split from [BuildViewWithModifiers] so the `transition`
 * entrance can wrap it in an `AnimatedVisibility` without re-merging the element.
 */
@Composable
private fun ActionUIViewConstruction.BuildViewModifierChain(effective: ActionUIElement, modifier: Modifier) {
    // The lifecycle action hooks (onAppearActionID / onDisappearActionID /
    // openURLActionID - ActionHookHelper.kt) attach here so they cover both
    // the popover route and the plain one.
    ElementActionHooks(effective)
    // Inside a ScrollViewReader, an element with a positive id is a scroll
    // target: its coordinates register with the reader (ScrollReaderHelper.kt).
    // Identity modifier outside a reader.
    // ignoresSafeArea folds into the carrier: it consumes the chosen safe-drawing edges so a
    // descendant safeAreaInset no longer pads for them (Android is edge-to-edge by default).
    val targeted = scrollTargetModifier(effective, modifier).then(ignoresSafeAreaModifier(effective.properties))
    val animator = rememberElementAnimator(effective)
    // An element that animates and sets its own foregroundStyle animates that color, as SwiftUI's
    // `.animation(_:value:)` does: its subtree reads the animated content color (a shape's fill, a
    // text's color). The element's own color is already provided (ProvideReactiveEnvironment). Always
    // one provider, empty when nothing animates, so a runtime foregroundStyle write keeps the subtree's
    // composition (ReactivePropertyKeepsCompositionTest), and the content color is read only here.
    val provided = if (animator != null && effective.properties?.containsKey("foregroundStyle") == true &&
        LocalActionUIForegroundStyled.current
    ) {
        arrayOf(LocalContentColor provides animator.color("foregroundStyle", LocalContentColor.current))
    } else {
        emptyArray()
    }
    CompositionLocalProvider(*provided) {
        BuildViewModifierChainBody(effective, targeted, animator)
    }
}

/**
 * What a wrapping modifier builds inside itself, given the modifier for it: the next wrapper in, or the
 * decorated view. The element's outer half (accessibility, transforms, offset, opacity, hidden) goes on the
 * outermost wrapper only, so a wrapper that is not outermost is passed `outer = false`.
 */
internal typealias WrappedContent = @Composable (Modifier) -> Unit

/** [applyOuterProperties] when [outer], else this modifier as it is (a wrapper inside another). */
internal fun Modifier.outerPropertiesIf(
    outer: Boolean,
    properties: JsonObject?,
    logger: ActionUILogger?,
    animator: ElementAnimator?,
): Modifier = if (outer) applyOuterProperties(properties, logger, animator) else this

/** The wrapping modifiers an element carries, outermost first. */
private enum class Wrapper { Popover, Searchable, SwipeActions, ContextMenu, SafeAreaInset }

/**
 * The rest of [BuildViewModifierChain]: the wrapping modifiers, each inside the one before, then the
 * decorations and the view. Apple applies them in this order, innermost first (View+SwiftUI.swift):
 * safeAreaInset, contextMenu, swipeActions, searchable, popover. Each wrapper builds the next one inside
 * itself, so an element keeps all of them; each used to build the view itself, and the first one found
 * was the only one drawn (a row with swipe actions and a contextMenu lost its swipe actions).
 */
@Composable
private fun ActionUIViewConstruction.BuildViewModifierChainBody(
    effective: ActionUIElement,
    targeted: Modifier,
    animator: ElementAnimator?,
) {
    val logger = LocalActionUILogger.current
    // The `searchable` modifier (List / NavigationStack): a search field above the content
    // (SearchableHelper.kt). The `popover` modifier: an anchored surface toggled by a tap (PopoverHelper.kt).
    // The `swipeActions` modifier (List rows): a horizontal swipe reveals the row's leading/trailing action
    // Buttons; a full swipe of an `allowsFullSwipe` edge fires that edge's first Button if usable
    // (SwipeActionsHelper.kt). The `contextMenu` modifier (any view): a long press floats a Material
    // DropdownMenu of the element's `contextMenu` items, plus the optional `contextMenuPreview`
    // (ContextMenuHelper.kt); it needs at least one item (a preview alone is no menu). The `safeAreaInset`
    // modifier: a view in the safe area on an edge, the content taking the rest (SafeAreaHelper.kt).
    val searchable = resolveSearchable(effective.properties, logger)
    val wrappers = buildList {
        if (effective.popover != null) add(Wrapper.Popover)
        if (searchable != null) add(Wrapper.Searchable)
        if (effective.swipeActions?.isNotEmpty() == true) add(Wrapper.SwipeActions)
        if (effective.contextMenu?.isNotEmpty() == true) add(Wrapper.ContextMenu)
        if (effective.safeAreaInset != null) add(Wrapper.SafeAreaInset)
    }
    BuildWrapped(effective, wrappers, 0, targeted, outer = true, animator, searchable)
}

/** Wrapper [index] of [wrappers] around the rest, with [modifier]; past the last, the decorated view. */
@Composable
private fun ActionUIViewConstruction.BuildWrapped(
    effective: ActionUIElement,
    wrappers: List<Wrapper>,
    index: Int,
    modifier: Modifier,
    outer: Boolean,
    animator: ElementAnimator?,
    searchable: SearchableConfig?,
) {
    val logger = LocalActionUILogger.current
    val inner: WrappedContent = { contentModifier ->
        BuildWrapped(effective, wrappers, index + 1, contentModifier, outer = false, animator, searchable)
    }
    when (wrappers.getOrNull(index)) {
        null -> BuildViewWithDecorations(
            effective,
            modifier.outerPropertiesIf(outer, effective.properties, logger, animator).then(disabledHelpModifier(effective.properties)),
            animator,
        )
        // A hidden searchable element keeps its search field visible: `hidden` goes to the content inside the
        // search wrapper (SearchableHelper.kt), so the popover anchor around the field takes the rest.
        Wrapper.Popover -> if (outer && searchable != null) {
            BuildViewWithPopover(
                effective,
                modifier.applyOuterProperties(searchableOuterProperties(effective.properties), logger, animator),
                animator, outer = false, inner,
            )
        } else {
            BuildViewWithPopover(effective, modifier, animator, outer, inner)
        }
        Wrapper.Searchable -> BuildViewWithSearchable(effective, searchable!!, modifier, animator, outer, inner)
        Wrapper.SwipeActions -> BuildViewWithSwipeActions(effective, modifier, animator, outer, inner)
        Wrapper.ContextMenu -> BuildViewWithContextMenu(effective, modifier, animator, outer, inner)
        // Innermost on Apple: it lays out the view itself (SafeAreaHelper.kt).
        Wrapper.SafeAreaInset -> BuildViewWithSafeAreaInset(effective, modifier, animator, outer)
    }
}

/**
 * [element] with the host's runtime overrides merged in - the Android analog of
 * Apple's views reading the mutated `validatedProperties` plus the
 * `applyDynamicSubviews` merge in `ActionUIRegistry.buildView`:
 *
 *   * **Property overrides** ([com.abracode.actionui.Common.ViewModel.propertyOverrides],
 *     written by `ActionUIModel.setElementProperty`) layer over the authored
 *     `properties`.
 *   * **Structural mutations** ([com.abracode.actionui.Common.ViewModel.dynamicSubviews],
 *     written by `WindowModel.insertElement` / `insertRow` / `removeElement`)
 *     replace the `children` / `destinations` / `rows` container the host has
 *     mutated. The declaring view's existing container read then sees the live
 *     list with no per-view wiring.
 *
 *   * **Collapsed descendants** (authored, or by the host) are left out, so a container
 *     neither builds them nor counts them when it sizes its children (CollapsedHelper.kt).
 *
 * Reading both snapshot maps subscribes this composition, so a host mutation
 * recomposes the element. Identity when the element has no registered ViewModel
 * or no overrides, and nothing in it is collapsed (the overwhelmingly common case).
 */
@Composable
internal fun effectiveElement(element: ActionUIElement): ActionUIElement = laidOut()(withOverrides(element))

/** [effectiveElement] before the collapsed views in it are left out. */
@Composable
private fun withOverrides(element: ActionUIElement): ActionUIElement {
    if (element.id <= 0) return element
    val viewModel = LocalWindowModel.current?.viewModels?.get(element.id) ?: return element
    val overrides = viewModel.propertyOverrides
    val dynamic = viewModel.dynamicSubviews
    if (overrides.isEmpty() && dynamic.isEmpty()) return element
    // A Group's later per-slot copy in a stack does not take back what acts once per Group.
    val slot = element.children as? GroupSlotChildren
    return element.copy(
        properties = if (overrides.isEmpty()) element.properties
            else if (slot?.keepsOncePerGroup == false)
                mergeProperties(element.properties, overrides.filterKeys { it !in ONCE_PER_GROUP })
            else mergeProperties(element.properties, overrides),
        // A Group's per-slot copy in a stack keeps its one child (Views/Group.kt, stackSlots).
        children = if (element.children is GroupSlotChildren) element.children
            else dynamic.flatContainer("children") ?: element.children,
        destinations = dynamic.flatContainer("destinations") ?: element.destinations,
        rows = dynamic.rowsContainer("rows") ?: element.rows,
    )
}

/** A flat-container override (`children` / `destinations`) from [dynamicSubviews], or null. */
@Suppress("UNCHECKED_CAST")
private fun Map<String, Any>.flatContainer(key: String): List<ActionUIElement>? =
    this[key] as? List<ActionUIElement>

/** The `rows` 2-D override from [dynamicSubviews], or null. */
@Suppress("UNCHECKED_CAST")
private fun Map<String, Any>.rowsContainer(key: String): List<List<ActionUIElement>>? =
    this[key] as? List<List<ActionUIElement>>

/** [overrides] layered over [authored], later writes winning per key. */
internal fun mergeProperties(
    authored: JsonObject?,
    overrides: Map<String, JsonElement>,
): JsonObject = JsonObject(
    buildMap {
        authored?.forEach { (key, value) -> put(key, value) }
        putAll(overrides)
    }
)

/**
 * Composes the element's `overlay` / `background` decoration subviews around
 * it (see [BuildViewWithModifiers]); the exact `BuildView` pass-through, plus
 * the inner property half, for the undecorated element. [modifier] must
 * already carry the parent data and the outer property half.
 */
@Composable
internal fun ActionUIViewConstruction.BuildViewWithDecorations(
    element: ActionUIElement,
    modifier: Modifier,
    animator: ElementAnimator? = null,
) {
    val logger = LocalActionUILogger.current
    // Captured here (in composition) so the inner-property appliers can resolve
    // Apple semantic color names to adaptive Material roles - see applyInnerProperties.
    val colorScheme = MaterialTheme.colorScheme
    // A Divider's frame aligns it across the stack it is in (applyFrameContentAlignment).
    val stackHorizontal = LocalStackAxis.current == StackAxis.Horizontal
    DecorationsAround(element, modifier) { carrier ->
        BuildView(element, carrier.applyInnerProperties(element.properties, logger, animator, colorScheme, element, stackHorizontal))
    }
}

/**
 * Draws [element]'s `background` and `overlay` views around [body], which is handed the modifier to
 * carry: [modifier] itself when the element has neither (no extra node), else a Box carrying [modifier]
 * with the decorations sized against [body] (BuildViewWithDecorations; the safe-area layout decorates the
 * content and its inset view together, as SwiftUI does).
 */
@Composable
internal fun DecorationsAround(element: ActionUIElement, modifier: Modifier, body: @Composable (Modifier) -> Unit) {
    val logger = LocalActionUILogger.current
    val overlayElement = element.overlay
    val backgroundElement = element.background
    if (overlayElement == null && backgroundElement == null) {
        body(modifier)
        return
    }

    // The Box sizes to the element alone (matchParentSize children are
    // excluded from its measurement), so decorations never change layout.
    // A ControlGroup segment is stretched to its row's height through this Box (ControlGroup.kt).
    Box(modifier, propagateMinConstraints = LocalControlGroupSegment.current != null) {
        backgroundElement?.let {
            ElementContent(it, logger, decorationModifier(element.properties, "backgroundAlignment", it, logger))
        }
        body(Modifier)
        overlayElement?.let {
            ElementContent(it, logger, decorationModifier(element.properties, "overlayAlignment", it, logger))
        }
    }
}

/**
 * Sizes a decoration against the carrier's box and positions it by the
 * alignment property. SwiftUI *proposes* the carrier's size and the decoration
 * may refuse it; Compose constraints are hard caps, so the refusal must be
 * read off the decoration itself:
 *
 *   * No fixed `frame` -> the decoration accepts the proposal: measured with
 *     the carrier's box as its bounds, so a greedy bare shape (`Capsule`,
 *     `RoundedRectangle` - `fillOfferedOrIdeal`, see `ShapeView.kt`) fills the
 *     decorated box exactly. The badge/card background idiom.
 *   * A fixed `frame` -> the decoration refuses on each axis the frame fixes:
 *     measured unbounded there so its own size wins and may overflow the
 *     carrier, positioned by the alignment (a 56dp `Circle` behind a 44dp `Text`
 *     sticks out, as on Apple). The oversized-badge idiom. (Greedy content
 *     offered no limit takes its ideal size, 10, not the carrier's, which is why
 *     this path is opt-in by frame rather than the default.) On an axis the frame
 *     leaves open the decoration is offered the carrier's size, as SwiftUI
 *     proposes it: a `Color` framed `width: 40` behind a 100 x 30 carrier is
 *     40 x 30, one framed `height: 10` over it 100 x 10 (measured on iOS and
 *     macOS, decoration-background-width-only, decoration-overlay-height-only).
 */
private fun BoxScope.decorationModifier(
    properties: JsonObject?,
    key: String,
    decoration: ActionUIElement,
    logger: ActionUILogger?,
): Modifier {
    val alignment = resolveDecorationAlignment(properties, key, logger) as? BiasAlignment ?: BiasAlignment(0f, 0f)
    val frame = decoration.properties?.get("frame") as? JsonObject
    return Modifier.matchParentSize().then(NoDecorationIntrinsics)
        .wrapContentWidth(BiasAlignment.Horizontal(alignment.horizontalBias), unbounded = frame?.get("width") != null)
        .wrapContentHeight(BiasAlignment.Vertical(alignment.verticalBias), unbounded = frame?.get("height") != null)
}

/**
 * A decoration answers every intrinsic query with 0 without asking its content. The Box measures it at
 * the carrier's size (matchParentSize) and never sizes itself by it, so the answer is discarded anyway;
 * but Compose's default Box intrinsics still query it, and a lazy list or another subcomposed layout in
 * it (an `overlay` List) threw when an HStack read a decorated Text's or Button's intrinsic widths to
 * wrap it (StackLayout.kt, compressible children).
 */
private object NoDecorationIntrinsics : ModifierNodeElement<NoIntrinsicsNode>() {
    override fun create() = NoIntrinsicsNode()
    override fun update(node: NoIntrinsicsNode) = Unit
    override fun hashCode(): Int = 0
    override fun equals(other: Any?): Boolean = other === this
}

private class NoIntrinsicsNode : Modifier.Node(), LayoutModifierNode {
    override fun MeasureScope.measure(measurable: Measurable, constraints: Constraints): MeasureResult {
        val placeable = measurable.measure(constraints)
        return layout(placeable.width, placeable.height) { placeable.place(0, 0) }
    }

    override fun IntrinsicMeasureScope.minIntrinsicWidth(measurable: IntrinsicMeasurable, height: Int): Int = 0
    override fun IntrinsicMeasureScope.maxIntrinsicWidth(measurable: IntrinsicMeasurable, height: Int): Int = 0
    override fun IntrinsicMeasureScope.minIntrinsicHeight(measurable: IntrinsicMeasurable, width: Int): Int = 0
    override fun IntrinsicMeasureScope.maxIntrinsicHeight(measurable: IntrinsicMeasurable, width: Int): Int = 0
}

/**
 * Resolves `overlayAlignment` / `backgroundAlignment` with Apple's
 * `resolveAlignment` behavior (`View.swift`): SwiftUI alignment vocabulary
 * (`center`, the four edges - centered on the cross axis - and the four
 * corners), defaulting to `center` when absent, warn-and-center when unknown.
 */
internal fun resolveDecorationAlignment(
    properties: JsonObject?,
    key: String,
    logger: ActionUILogger?,
): Alignment {
    val name = properties?.stringProperty(key) ?: return Alignment.Center
    parseAlignment(name)?.let { return it }
    logger?.log(
        "Unknown alignment '$name' for property '$key'. Defaulting to 'center'.",
        LoggerLevel.warning,
    )
    return Alignment.Center
}

/**
 * Records on a modal carrier's model the environment around it (ModalEnvironment). A function of its own, so a
 * change to that environment (each frame of an ancestor's animated color) re-runs only this read, not the
 * carrier's whole pipeline.
 */
@Composable
internal fun RecordModalEnvironment(model: ViewModel?, ownProperties: JsonObject?) {
    val around = currentModalEnvironment(ownProperties)
    SideEffect { model?.modalEnvironment = around }
}
