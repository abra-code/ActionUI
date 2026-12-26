// ActionUIRegistry.js — maps element type strings to view constructions.
// Web analog of ActionUI/Common/ActionUIRegistry.swift (PoC subset).
//
// A view construction is an object:
// {
//   valueType:           "none" | "string" | "boolean" | "int" | "double",
//   validateProperties:  (properties, logger) => validatedProperties,
//   buildView:           (element, ctx) => HTMLElement,
//   initialValue:        (element, validatedProperties) => any | undefined,
//   initialStates:       (element, validatedProperties) => { key: value } | undefined,
//   insertableContainers:{ <containerName>: ContainerShape } | undefined,
//   handledBaseModifiers:{ <propertyName>: (node, value, logger) => void } | undefined,
//   liveProperties:      { <propertyName>: (node, value, logger) => void } | undefined,
// }
// ctx = { model, windowUUID, logger, build } where build(childElement) recurses.
//
// `insertableContainers` is the web analog of Swift's
// ActionUIViewConstruction.insertableContainers - it declares which subview
// arrays accept runtime insertions (insertElement / insertRow) and their shape.
// A view that declares one also registers a matching container binding at build
// time (Helpers/InsertionHelper.js); the model reads the declaration via
// getInsertableContainers to resolve/validate the target container.
//
// `handledBaseModifiers` names the base View properties a view applies itself (Swift's set of the same name): its
// buildView reads them, and the base modifiers skip them. The function applies a value the host sets later
// (setElementProperty), with undefined or null to clear it.
//
// `liveProperties` names the properties of its own that a view can change while it is shown; the function applies the
// value the host sets, which it checks itself. Any other property of its own is read only when the view is built.
//
// Unknown types degrade gracefully: a warning is logged and a placeholder
// element is rendered, mirroring the fail-gracefully design principle.

import { applyShadow, applyViewModifiers, finishFrameBox, makeFrameBox, markExpansion, markGreedy, needsFrameBox } from "./ModifierResolver.js";
import { wrapWithToolbar } from "../Helpers/ToolbarHelper.js";
import { isNavigationContainer } from "./ActionUIElement.js";
import { applyAccessibility } from "../Helpers/AccessibilityModifier.js";
import { applyPresentationModifiers } from "../Helpers/PresentationModifier.js";
import { applyDecorations } from "../Helpers/DecorationModifier.js";
import { wrapWithSearchable } from "../Helpers/SearchableModifier.js";
import { applyAnimation } from "../Helpers/AnimationModifier.js";
import { wrapWithPullToRefresh } from "../Helpers/PullToRefreshHelper.js";
import { wrapWithSwipeActions } from "../Helpers/SwipeActionsModifier.js";
import { wrapWithSafeAreaInset } from "../Helpers/SafeAreaModifier.js";
import { HOST_ORIGIN } from "./TrustPolicy.js";
import { withValidFrame } from "./FrameValidity.js";
import { COLLAPSED_CLASS } from "./Collapse.js";

const constructions = new Map();

// The buttonStyle and controlSize values a view passes to the views in it. "automatic", an unknown value or a non-string
// sets nothing on Apple (View+SwiftUI.swift applies no modifier), so the value from further out stays in effect.
export const ENVIRONMENT_BUTTON_STYLES = new Set(["plain", "bordered", "borderless", "borderedProminent"]);
export const ENVIRONMENT_CONTROL_SIZES = new Set(["mini", "small", "regular", "large", "extraLarge"]);

export function register(type, construction) {
    constructions.set(type, construction);
}

// The registered construction for a type (or undefined). Exposed for tests so a
// view's validateProperties / initialValue / initialStates can be exercised without
// going through the full DOM build; the renderer itself uses buildElementView.
export function getConstruction(type) {
    return constructions.get(type);
}

// The container declarations for a type, or null when it accepts no insertions.
// Mirrors ActionUIRegistry.getInsertableContainers(forElementType:).
export function getInsertableContainers(type) {
    return constructions.get(type)?.insertableContainers ?? null;
}

// The properties the base modifiers apply: all but those the view applies itself.
function baseModifierProperties(properties, handled) {
    if (!handled) return properties;
    return Object.fromEntries(Object.entries(properties).filter(([name]) => !Object.hasOwn(handled, name)));
}

// Gives a node its element's id, so the host can address it, and records where its content came from (Window.
// getElementOrigin) and, inside a LoadableView, that its content brought the id in. An id already recorded keeps its
// record: it is another element's, which later content must not relabel (a trusted file reusing a less-trusted element's
// id would make it read as trusted), nor forget on a reload. An element with no id of its own is left alone.
export function recordElementID(node, element, ctx) {
    if (!(element.id > 0)) return;
    node.dataset.auiId = String(element.id);
    if (ctx.model.origins.has(element.id)) return;
    ctx.model.origins.set(element.id, ctx.origin ?? HOST_ORIGIN);
    if (ctx.loadedIDSets) for (const ids of ctx.loadedIDSets) ids.add(element.id);
}

export function buildElementView(element, ctx) {
    const construction = constructions.get(element.type);
    if (!construction) {
        ctx.logger.log(`Unknown element type "${element.type}" — rendering placeholder`, "warning");
        const placeholder = document.createElement("div");
        placeholder.className = "aui-unknown";
        placeholder.textContent = `⚠ ${element.type}`;
        return placeholder;
    }
    if (element.origin !== undefined && element.origin !== ctx.origin) {
        const ownCtx = { ...ctx, origin: element.origin };
        ownCtx.build = (child) => buildElementView(child, ownCtx);
        ctx = ownCtx;
    }

    const ownProperties = withValidFrame(construction.validateProperties(element.properties, ctx.logger), ctx.logger, element);
    const properties = baseModifierProperties(ownProperties, construction.handledBaseModifiers);
    // The view learns the type of the view that holds it (ctx.viewParentType), so it can follow its parent's layout,
    // as a headerless Section in a stack does; its children learn its own (ctx.parentType). A Group passes its own
    // parent's on: it lays out nothing itself.
    const childCtx = {
        ...ctx,
        viewParentType: ctx.parentType,
        parentType: element.type === "Group" ? ctx.parentType : element.type,
        // The rows of a Form are the views in it, or in a Section or Group in it (formRows); the view learns whether it
        // is one (viewInFormRow). On macOS a row's title (a Picker or TextField's, empty too) goes in the Form's label
        // column (ModifierResolver.placeFormRows).
        viewInFormRow: ctx.formRows === true,
        // labelsHidden reaches the view's own label and every one inside it, as SwiftUI's environment value does.
        labelsHidden: ctx.labelsHidden === true || properties.labelsHidden === true,
        // buttonStyle and controlSize reach the view and every Button and ShareLink inside it, as SwiftUI's environment
        // values do; the nearest one that sets a value wins.
        buttonStyle: ENVIRONMENT_BUTTON_STYLES.has(properties.buttonStyle) ? properties.buttonStyle : ctx.buttonStyle,
        controlSize: ENVIRONMENT_CONTROL_SIZES.has(properties.controlSize) ? properties.controlSize : ctx.controlSize,
        // Inside a Form, at any depth, a TextField's title is a label (macOS); outside one it shows nowhere.
        inForm: ctx.inForm === true || element.type === "Form",
        formRows: element.type === "Form" || ((element.type === "Section" || element.type === "Group") && ctx.formRows === true),
        // The screen whose bar takes the title and toolbar of a view inside it (ToolbarHelper.js wrapWithToolbar): a
        // navigation container gives each of its panes its own. A TabView keeps each tab apart: the bar of the screen
        // would show the toolbar items of every tab, and the title of the first, whichever tab is selected.
        screenChrome: isNavigationContainer(element.type) || element.type === "TabView" ? undefined : ctx.screenChrome,
    };
    childCtx.build = (child) => buildElementView(child, childCtx);
    const node = construction.buildView(element, ownProperties, childCtx);
    node.dataset.auiType = element.type;
    // The element's id, generated (negative) ones too, for a List that selects a row inside a child (List.js).
    node.auiElementID = element.id;
    // A control that fills its proposal in SwiftUI (a TextField's width, a List) fills its stack,
    // framed or not; a stack expands where its children do (SwiftUI's propagation).
    markGreedy(node, element.type, ownProperties);
    markExpansion(node);
    if (element.id > 0) {
        recordElementID(node, element, ctx);
        const initial = construction.initialValue?.(element, ownProperties);
        if (construction.valueType !== "none" && initial !== undefined) {
            ctx.model.seedValue(element.id, initial);
        }
        const states = construction.initialStates?.(element, ownProperties);
        if (states !== undefined) {
            ctx.model.seedStates(element.id, states);
        }
    }
    // What a modifier builds from a subview (an overlay or background, a sheet, a safe-area inset bar, a toolbar
    // item, a context menu preview) is not held by this view's parent, so it learns no parent type: a Section in
    // it stays a column wherever this view sits.
    if (element.subviews && ctx.parentType !== undefined) {
        const modifierCtx = { ...ctx, viewParentType: undefined, parentType: undefined };
        modifierCtx.build = (child) => buildElementView(child, modifierCtx);
        ctx = modifierCtx;
    }
    // The overlay, background and safe-area inset bar take the labelsHidden, buttonStyle and controlSize the view sets
    // itself: SwiftUI applies those three after them, so around them (View+SwiftUI.swift). The context menu, swipe
    // actions, sheets and toolbar come after, around those three, and take what is set around the view.
    let decorationCtx = ctx;
    if (element.subviews && (childCtx.labelsHidden !== ctx.labelsHidden || childCtx.buttonStyle !== ctx.buttonStyle || childCtx.controlSize !== ctx.controlSize)) {
        decorationCtx = { ...ctx, labelsHidden: childCtx.labelsHidden, buttonStyle: childCtx.buttonStyle, controlSize: childCtx.controlSize };
        decorationCtx.build = (child) => buildElementView(child, decorationCtx);
    }
    // The frame box first (padding, frame, background), so the interactions applyViewModifiers
    // wires cover it; it takes the element once the element's own wrappers are made.
    // A Group's padding and frame go on each of its children instead (Group.js).
    const box = needsFrameBox(properties) && element.type !== "Group" ? makeFrameBox(node, properties, ctx.logger) : null;
    applyViewModifiers(node, element, properties, ctx);
    // The `animation` modifier: arm a CSS transition on the element node so a later
    // visual mutation (e.g. setElementProperty, which mutates this same node) eases
    // to the new value. After the decorative modifiers, before the structural
    // wrappers - the element node, not a wrapper, is what carries the visual style.
    applyAnimation(node, properties, ctx.logger);
    // Element-level presentation modifiers (sheet / fullScreenCover / popover):
    // attaches the presented surface + its visibility state binding to the carrier
    // node. A no-op unless one of those subviews is declared.
    // A sheet, cover or popover is its own window: its content is in no Form, even when the carrier is.
    // A sheet, cover or popover is its own screen too: its title and toolbar stay with it.
    const presentedCtx = ctx.inForm || ctx.formRows || ctx.screenChrome ? { ...ctx, inForm: false, formRows: false, screenChrome: undefined } : ctx;
    if (presentedCtx !== ctx) presentedCtx.build = (child) => buildElementView(child, presentedCtx);
    applyPresentationModifiers(node, element, properties, presentedCtx);
    // Pull-to-refresh (List / ScrollView, which opt in via `construction.refreshable`):
    // wraps the scroll viewport in an indicator + pull gesture when the element carries
    // an `onRefreshActionID`. Innermost of the wrappers so the indicator sits inside any
    // searchable field / toolbar chrome (the iOS placement). A no-op otherwise; the
    // data-aui-id stays on the inner node, so host addressing is unaffected.
    const refreshed = construction.refreshable
        ? wrapWithPullToRefresh(node, element, properties, ctx)
        : node;
    // The pull-to-refresh wrapper is what the frame box or the stack holds: it fills as the
    // element does.
    if (refreshed !== node) markGreedy(refreshed, element.type, ownProperties);
    // The frame box (padding, frame, background, corner radius) around the element and its
    // pull-to-refresh wrapper; a no-op without a frame or padding. data-aui-id stays on the
    // inner node.
    const framed = box ? finishFrameBox(box, refreshed, node, properties) : refreshed;
    // View-valued overlay / background decorations: wraps the node in a decoration
    // box (the element + absolute decoration layers behind/above it). A no-op
    // unless an overlay/background subview is declared; the data-aui-id stays on
    // the inner node, so host addressing is unaffected (like the toolbar wrap).
    const decorated = applyDecorations(framed, element, properties, decorationCtx);
    // swipeActions (List rows): wraps the node in a swipe-to-reveal container - the edge
    // action panels behind an opaque, translating content layer. A no-op unless a
    // swipeActions subview is declared; the data-aui-id stays on the inner node, so host
    // addressing is unaffected (like the decoration/toolbar wraps).
    const swiped = wrapWithSwipeActions(decorated, element, properties, ctx);
    // safeAreaInset: wraps the node so the inset subview sits at an edge (with that edge's safe-area
    // padding) and the content takes the rest. A no-op unless a safeAreaInset subview is declared;
    // data-aui-id stays on the inner node, like the other wraps.
    const safeAreaInset = wrapWithSafeAreaInset(swiped, element, properties, decorationCtx);
    // `hidden` hides the whole element, as on Apple, Android and Linux: the view-valued
    // background/overlay and the safe-area inset bar around the node too, not only the node.
    // The outermost of those wrappers takes `visibility: hidden` (which its descendants
    // inherit); the search field and toolbar chrome outside it stay, as they do on Apple. The
    // node remembers that wrapper so a runtime setElementProperty("hidden") reaches it.
    // The shadow, after the overlay and the safe-area inset, as SwiftUI applies it.
    applyShadow(safeAreaInset, properties.shadow, ctx.logger);
    if (safeAreaInset !== node) {
        node.auiHiddenRoot = safeAreaInset;
        if (properties.hidden === true) safeAreaInset.style.visibility = "hidden";
    }
    // What a screen reader says for the view; it covers the same wrappers as `hidden`.
    applyAccessibility(node, properties, ctx.logger);
    // The `searchable` modifier (List / NavigationStack) wraps the node with a
    // search field above its content. Inside the toolbar wrap, so on a List with a
    // navigationTitle the field sits below the title bar (the iOS placement). A
    // no-op unless a valid `searchable` is declared; data-aui-id stays on the inner
    // node, so host addressing is unaffected.
    const searched = wrapWithSearchable(safeAreaInset, element, properties, ctx);
    // A `toolbar` / `navigationTitle` wraps the node in screen chrome (a top bar
    // + optional bottom bar). The data-aui-id stays on the inner node, so host
    // addressing (value/state/scroll) is unaffected by the wrap.
    const outer = wrapWithToolbar(searched, element, properties, ctx);
    // An EmptyView (or a Link / ShareLink with nothing to show) stays empty with a frame or padding around it: in a
    // Grid it takes no cell (measured on macOS 27.2 by a reviewer, grid-emptyview-takes-no-cell with a frame or padding
    // added). The outermost wrapper says so, for the Grid's placement and theme.css.
    if (outer !== node && node.classList.contains("aui-empty")) outer.classList.add("aui-wraps-empty");
    // The outermost wrapper carries the id too: its first child may be another element's view (a background layer)
    // or none (the swipe panels), so a List reads the id of a row it holds here (List.js firstElementID).
    outer.auiElementID = element.id;
    // `collapsed` takes the whole element out of the layout, its wrappers too, and keeps it built, so its value and
    // properties can be read and set, and a runtime setElementProperty("collapsed") can show it: the node remembers the
    // outermost wrapper.
    node.auiOuterNode = outer;
    if (properties.collapsed === true) {
        node.auiIsCollapsed = true;
        outer.classList.add(COLLAPSED_CLASS);
    }
    // zIndex orders the view among its siblings, over the views after it in the stack when it is higher, as SwiftUI
    // .zIndex does; the parent isolates the order (theme.css), so a negative one stays above the parent background.
    if (typeof properties.zIndex === "number" && Number.isFinite(properties.zIndex)) {
        outer.style.zIndex = String(properties.zIndex);
        outer.classList.add("aui-zindexed");
    }
    return outer;
}
