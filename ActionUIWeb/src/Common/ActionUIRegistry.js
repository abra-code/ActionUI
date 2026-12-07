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
// Unknown types degrade gracefully: a warning is logged and a placeholder
// element is rendered, mirroring the fail-gracefully design principle.

import { applyViewModifiers, finishFrameBox, makeFrameBox, markExpansion, markGreedy, needsFrameBox } from "./ModifierResolver.js";
import { wrapWithToolbar } from "../Helpers/ToolbarHelper.js";
import { applyPresentationModifiers } from "../Helpers/PresentationModifier.js";
import { applyDecorations } from "../Helpers/DecorationModifier.js";
import { wrapWithSearchable } from "../Helpers/SearchableModifier.js";
import { applyAnimation } from "../Helpers/AnimationModifier.js";
import { wrapWithPullToRefresh } from "../Helpers/PullToRefreshHelper.js";
import { wrapWithSwipeActions } from "../Helpers/SwipeActionsModifier.js";
import { wrapWithSafeAreaInset } from "../Helpers/SafeAreaModifier.js";
import { HOST_ORIGIN } from "./TrustPolicy.js";

const constructions = new Map();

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

// The frame's sizes as SwiftUI takes them: it warns of a negative one and lays it out as 0 (measured on iOS and
// macOS, frame-negative-size), where CSS drops a negative length as invalid.
const FRAME_SIZES = ["width", "height", "minWidth", "idealWidth", "maxWidth", "minHeight", "idealHeight", "maxHeight"];

// A frame SwiftUI's renderer ignores as a whole (ModifierParsing.frame): one that mixes keys of the fixed form
// (width, height) with keys of the flexible form, or whose size is not a number or "inf" / "infinity" (any case).
const FIXED_FRAME_SIZES = ["width", "height"];

function invalidFrameReason(frame) {
    const has = (key) => Object.prototype.hasOwnProperty.call(frame, key);
    const flexible = FRAME_SIZES.filter((key) => !FIXED_FRAME_SIZES.includes(key));
    if (FIXED_FRAME_SIZES.some(has) && flexible.some(has)) {
        return "it mixes the fixed form (width, height) with the flexible form (minimum, ideal and maximum sizes)";
    }
    const isLength = (value) => typeof value === "number"
        || (typeof value === "string" && ["inf", "infinity"].includes(value.toLowerCase()));
    const wrong = FRAME_SIZES.find((key) => has(key) && !isLength(frame[key]));
    return wrong === undefined ? null : `its "${wrong}" is not a number or "infinity"`;
}

function withValidFrame(properties, logger) {
    const frame = properties?.frame;
    if (typeof frame !== "object" || frame === null || Array.isArray(frame)) return properties;
    const reason = invalidFrameReason(frame);
    if (reason !== null) {
        logger.log(`Ignoring the frame: ${reason}`, "warning");
        const { frame: _ignored, ...rest } = properties;
        return rest;
    }
    const negative = FRAME_SIZES.filter((key) => typeof frame[key] === "number" && frame[key] < 0);
    if (negative.length === 0) return properties;
    logger.log(`Invalid frame dimension (negative): ${negative.join(", ")} laid out as 0`, "warning");
    const fixed = { ...frame };
    for (const key of negative) fixed[key] = 0;
    return { ...properties, frame: fixed };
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

    const properties = withValidFrame(construction.validateProperties(element.properties, ctx.logger), ctx.logger);
    const node = construction.buildView(element, properties, ctx);
    node.dataset.auiType = element.type;
    // A control that fills its proposal in SwiftUI (a TextField's width, a List) fills its stack,
    // framed or not; a stack expands where its children do (SwiftUI's propagation).
    markGreedy(node, element.type, properties);
    markExpansion(node);
    if (element.id > 0) {
        node.dataset.auiId = String(element.id);
        // Where its content came from, for the host (Window.getElementOrigin); and, inside a
        // LoadableView, among the ids its content brought in. An id already recorded keeps its
        // record: it is another element's, which later content must not relabel (a trusted
        // file reusing a less-trusted element's id would make it read as trusted), nor
        // forget on a reload.
        if (!ctx.model.origins.has(element.id)) {
            ctx.model.origins.set(element.id, ctx.origin ?? HOST_ORIGIN);
            if (ctx.loadedIDSets) for (const ids of ctx.loadedIDSets) ids.add(element.id);
        }
        const initial = construction.initialValue?.(element, properties);
        if (construction.valueType !== "none" && initial !== undefined) {
            ctx.model.seedValue(element.id, initial);
        }
        const states = construction.initialStates?.(element, properties);
        if (states !== undefined) {
            ctx.model.seedStates(element.id, states);
        }
    }
    // The frame box first (padding, frame, background), so the interactions applyViewModifiers
    // wires cover it; it takes the element once the element's own wrappers are made.
    const box = needsFrameBox(properties) ? makeFrameBox(node, properties, ctx.logger) : null;
    applyViewModifiers(node, element, properties, ctx);
    // The `animation` modifier: arm a CSS transition on the element node so a later
    // visual mutation (e.g. setElementProperty, which mutates this same node) eases
    // to the new value. After the decorative modifiers, before the structural
    // wrappers - the element node, not a wrapper, is what carries the visual style.
    applyAnimation(node, properties, ctx.logger);
    // Element-level presentation modifiers (sheet / fullScreenCover / popover):
    // attaches the presented surface + its visibility state binding to the carrier
    // node. A no-op unless one of those subviews is declared.
    applyPresentationModifiers(node, element, properties, ctx);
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
    if (refreshed !== node) markGreedy(refreshed, element.type, properties);
    // The frame box (padding, frame, background, corner radius) around the element and its
    // pull-to-refresh wrapper; a no-op without a frame or padding. data-aui-id stays on the
    // inner node.
    const framed = box ? finishFrameBox(box, refreshed, node, properties) : refreshed;
    // View-valued overlay / background decorations: wraps the node in a decoration
    // box (the element + absolute decoration layers behind/above it). A no-op
    // unless an overlay/background subview is declared; the data-aui-id stays on
    // the inner node, so host addressing is unaffected (like the toolbar wrap).
    const decorated = applyDecorations(framed, element, properties, ctx);
    // swipeActions (List rows): wraps the node in a swipe-to-reveal container - the edge
    // action panels behind an opaque, translating content layer. A no-op unless a
    // swipeActions subview is declared; the data-aui-id stays on the inner node, so host
    // addressing is unaffected (like the decoration/toolbar wraps).
    const swiped = wrapWithSwipeActions(decorated, element, properties, ctx);
    // safeAreaInset: wraps the node so the inset subview sits at an edge (with that edge's safe-area
    // padding) and the content takes the rest. A no-op unless a safeAreaInset subview is declared;
    // data-aui-id stays on the inner node, like the other wraps.
    const safeAreaInset = wrapWithSafeAreaInset(swiped, element, properties, ctx);
    // `hidden` hides the whole element, as on Apple, Android and Linux: the view-valued
    // background/overlay and the safe-area inset bar around the node too, not only the node.
    // The outermost of those wrappers takes `visibility: hidden` (which its descendants
    // inherit); the search field and toolbar chrome outside it stay, as they do on Apple. The
    // node remembers that wrapper so a runtime setElementProperty("hidden") reaches it.
    if (safeAreaInset !== node) {
        node.auiHiddenRoot = safeAreaInset;
        if (properties.hidden === true) safeAreaInset.style.visibility = "hidden";
    }
    // The `searchable` modifier (List / NavigationStack) wraps the node with a
    // search field above its content. Inside the toolbar wrap, so on a List with a
    // navigationTitle the field sits below the title bar (the iOS placement). A
    // no-op unless a valid `searchable` is declared; data-aui-id stays on the inner
    // node, so host addressing is unaffected.
    const searched = wrapWithSearchable(safeAreaInset, element, properties, ctx);
    // A `toolbar` / `navigationTitle` wraps the node in screen chrome (a top bar
    // + optional bottom bar). The data-aui-id stays on the inner node, so host
    // addressing (value/state/scroll) is unaffected by the wrap.
    return wrapWithToolbar(searched, element, properties, ctx);
}
