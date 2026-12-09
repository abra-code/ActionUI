// SafeAreaModifier.js - the `ignoresSafeArea` / `safeAreaInset` modifiers.
// Web analog of ActionUI/Views/View.swift (.ignoresSafeArea / .safeAreaInset) and the Android
// SafeAreaHelper.kt. The web safe area is the CSS `env(safe-area-inset-*)` (the notch / home
// indicator); env() is 0 on a non-notched / desktop screen, so both are no-ops there.
//
// - ignoresSafeArea: pulls the element out by the safe-area inset on the chosen edges (negative
//   env() margins), so e.g. a background bleeds under the notch. A property on any view.
// - safeAreaInset: a WRAPPING modifier - the inset view and the content laid out as a stack along
//   the edge, as SwiftUI lays them out; the inset view keeps that edge's env() margin (so it clears
//   the notch / home indicator).

import { markExpansion, layoutChildren, expansionOf } from "../Common/ModifierResolver.js";
import { StackAxis } from "../Common/StackAxis.js";

const EDGE_TO_CSS = { top: "top", bottom: "bottom", leading: "left", trailing: "right" };

// The class that places the inset view across the stack by its safeAreaAlignment (View+SwiftUI.swift resolves
// leading / trailing for a top or bottom bar, top / bottom for a leading or trailing one; anything else is center).
const BAR_ALIGNMENT = {
    vertical: { leading: "aui-safe-area-start", trailing: "aui-safe-area-end" },
    horizontal: { top: "aui-safe-area-start", bottom: "aui-safe-area-end" },
};

// Which physical edges a safe-area `edges` token covers.
function edgesFor(token) {
    switch (token) {
        case "top": return ["top"];
        case "bottom": return ["bottom"];
        case "leading": return ["left"];
        case "trailing": return ["right"];
        case "horizontal": return ["left", "right"];
        case "vertical": return ["top", "bottom"];
        default: return ["top", "bottom", "left", "right"]; // all
    }
}

// ignoresSafeArea (any view): negative env() margins on the chosen edges so the element extends
// into the safe area. `true` = all edges; an object narrows via `edges`. Called from
// ModifierResolver.applyViewModifiers; a no-op when the property is absent/false.
export function applyIgnoresSafeArea(node, properties) {
    const value = properties.ignoresSafeArea;
    if (value === undefined || value === false) return;
    const token = (value === true) ? "all"
        : (value && typeof value === "object" && typeof value.edges === "string" ? value.edges : "all");
    const edges = edgesFor(token);
    for (const edge of edges) {
        node.style[`margin-${edge}`] = `calc(-1 * env(safe-area-inset-${edge}))`;
    }
    // For a safeAreaInset around it (extendUnderInset).
    node.auiIgnoresSafeArea = edges;
}

// The node that carries a view's own properties, under the boxes the modifiers wrap around it (a frame box, a
// decoration wrapper).
function ownNode(box) {
    let node = box;
    for (let depth = 0; node && depth < 8; depth++) {
        if (node.auiIgnoresSafeArea || node.dataset?.auiId) return node;
        if (node.auiCarrier) node = node.auiCarrier;
        else if (node.classList?.contains("aui-frame-box")) node = node.children?.[0];
        else return node;
    }
    return node;
}

// Whether the view in `box` ignores the safe area on `edge` and fills along that edge's axis.
function ignoresEdge(box, edge, vertical) {
    if (!(ownNode(box)?.auiIgnoresSafeArea?.includes(edge) ?? false)) return false;
    const [width, height] = expansionOf(box, null);
    return vertical ? height : width;
}

// Whether a background or overlay layer's content (a view of fixed size, a Text or a stack sized by its content) that
// ignores the safe area on `edge` and is aligned to that edge, when the edge is the top or the leading one. SwiftUI moves such a view
// under the inset view, to the start of the region it may extend into, where one aligned to a bottom or trailing
// edge cannot grow to reach it and stays, and a centered one stays (measured on macOS: ignoressafearea-fixed-at-edges,
// -fixed-centered, -fixed-bottom; a top-aligned background under a top inset moves to the inset's top, a
// trailing-aligned one under a trailing inset stays, and a topLeading overlay moves under a leading or a top inset).
// The layer then grows by the inset's extent on that edge, and its alignment keeps the view at the layer's start.
function alignedToStartEdge(layer, content, edge, vertical) {
    if (edge !== "top" && edge !== "left") return false;
    if (!(ownNode(content)?.auiIgnoresSafeArea?.includes(edge) ?? false)) return false;
    const align = vertical ? layer.style.alignItems : layer.style.justifyContent;
    return align === "flex-start";
}

// SwiftUI takes the inset view and the spacing out of the content's safe area, so a view in the content that ignores
// the safe area on that edge and reaches it extends under the spacing and the inset view (measured on macOS:
// ignoressafearea-background-under-inset, ignoressafearea-overlay-under-inset, ignoressafearea-child-under-inset). The views that reach the edge: the content itself, its background and
// overlay, the edge-most child of a stack along the edge's axis, every child of a stack across it or of a ZStack.
// They extend by --aui-inset-extent-<edge>, the inset view's length plus the spacing, which the wrapper measures (one
// variable per edge, so a nested safeAreaInset on another edge does not hide it). A view that extends takes what it
// holds with it, so the walk stops there. Each style it sets is pushed on `changes` with its old value, so the
// wrapper can undo the walk and walk again when the content changes. `atEdge` is false below a child of a stack across
// the edge or of a ZStack that does not fill along the edge's axis: SwiftUI centers it there, away from the edge, so
// a fixed view aligned to the edge in its background stays (measured on macOS: a 50 x 20 view beside a 50 x 50 one in
// an HStack under a top inset).
function extendUnderInset(box, edge, vertical, depth, changes, atEdge = true) {
    if (!box || depth > 32) return;
    const extent = `var(--aui-inset-extent-${edge}, 0px)`;
    const set = (style, name, value) => {
        changes.push({ style, name, prior: style[name] });
        style[name] = value;
    };
    const own = ownNode(box);
    if (ignoresEdge(box, edge, vertical)) {
        set(box.style, `margin-${edge}`, own === box
            ? `calc(-1 * env(safe-area-inset-${edge}) - ${extent})`
            : `calc(-1 * ${extent})`);
        return;
    }
    if (box.classList.contains("aui-decorated")) {
        for (const child of box.children) {
            if (child.classList.contains("aui-deco")) {
                // A background or overlay layer is placed over the view (inset 0); its content ignoring the safe
                // area moves the layer's edge.
                const content = child.children[0];
                if (content && (ignoresEdge(content, edge, vertical)
                    || (atEdge && alignedToStartEdge(child, content, edge, vertical)))) {
                    set(child.style, edge, `calc(-1 * ${extent})`);
                }
            } else {
                extendUnderInset(child, edge, vertical, depth + 1, changes, atEdge);
            }
        }
        return;
    }
    if (own !== box) return; // the content of a frame box is placed inside it
    const stackAlong = box.classList.contains(vertical ? "aui-vstack" : "aui-hstack");
    const stackAcross = box.classList.contains(vertical ? "aui-hstack" : "aui-vstack");
    if (!stackAlong && !stackAcross && !box.classList.contains("aui-zstack")) return;
    const children = layoutChildren(box);
    const reaching = stackAlong
        ? [edge === "top" || edge === "left" ? children[0] : children[children.length - 1]]
        : children;
    for (const child of reaching) {
        const fills = expansionOf(child, null)[vertical ? 1 : 0];
        extendUnderInset(child, edge, vertical, depth + 1, changes, atEdge && (stackAlong || fills));
    }
}

// safeAreaInset: SwiftUI lays the modified view and the inset view out as a stack along the edge's axis (measured on
// macOS, the safearea-* fixtures): the inset view (the bar) at the edge, before the content for top and leading,
// after it for bottom and trailing, safeAreaSpacing apart (8 by default); across the axis the content is centered and
// the bar placed by safeAreaAlignment (leading or trailing for a top or bottom bar, top or bottom for a leading or
// trailing one; center otherwise), and either fills across where it fills. The modifier is as large as the two and
// the spacing (a 100 x 50 Color with a 60 x 20 bottom bar is 100 x 78, centered in its VStack), and fills where
// either does. So the wrapper is a stack node (aui-stack and the axis class): the stack rules place and stretch the
// two, and the stack pass (markExpansion) tells the parent where the wrapper fills and how large it is. The bar
// keeps that edge's env(safe-area-inset-*) as a margin, so it clears the notch / home indicator (0 on a desktop).
// A WRAPPING modifier (returns the wrapper, keeps data-aui-id on the inner node), called from
// ActionUIRegistry.buildElementView. A no-op when absent.
export function wrapWithSafeAreaInset(node, element, properties, ctx) {
    const inset = element.subviews?.safeAreaInset;
    if (!inset) return node;
    const insetProperties = inset.properties ?? {};
    const edge = typeof insetProperties.safeAreaEdge === "string" ? insetProperties.safeAreaEdge : "bottom";
    const cssEdge = EDGE_TO_CSS[edge] ?? "bottom";
    const vertical = cssEdge === "top" || cssEdge === "bottom";
    const spacing = insetProperties.safeAreaSpacing;

    const wrapper = document.createElement("div");
    wrapper.className = `aui-stack ${vertical ? "aui-vstack" : "aui-hstack"} aui-safe-area-inset`;
    wrapper.dataset.auiAxis = vertical ? StackAxis.Vertical : StackAxis.Horizontal;
    wrapper.style.gap = `${typeof spacing === "number" && Number.isFinite(spacing) && spacing >= 0 ? spacing : 8}px`;

    const bar = ctx.build(inset);
    // An inset view that ignores the safe area on that edge keeps its own (negative) margin there.
    if (!bar.style[`margin-${cssEdge}`]) bar.style[`margin-${cssEdge}`] = `env(safe-area-inset-${cssEdge})`;
    const alignment = BAR_ALIGNMENT[vertical ? "vertical" : "horizontal"][insetProperties.safeAreaAlignment];
    if (alignment) bar.classList.add(alignment);

    if (cssEdge === "top" || cssEdge === "left") wrapper.append(bar, node);
    else wrapper.append(node, bar);
    markExpansion(wrapper);

    // The inset view is drawn over the content, its overlay included, as in SwiftUI (theme.css).
    bar.classList.add("aui-safe-area-bar");
    // Walked again when a child is inserted or removed below it (refreshExpansion), so a view that is no longer at
    // the edge does not keep its extension.
    const changes = [];
    const extend = () => {
        for (const { style, name, prior } of changes.splice(0).reverse()) style[name] = prior;
        extendUnderInset(node, cssEdge, vertical, 0, changes);
    };
    extend();
    wrapper.auiInsetPass = extend;
    const gap = parseFloat(wrapper.style.gap) || 0;
    // A framed inset view's length is known now, so the first frame is already right; the observer follows any
    // other size.
    const frameLength = insetProperties.frame?.[vertical ? "height" : "width"];
    if (typeof frameLength === "number" && Number.isFinite(frameLength) && frameLength >= 0 && insetProperties.padding === undefined) {
        wrapper.style.setProperty(`--aui-inset-extent-${cssEdge}`, `${frameLength + gap}px`);
    }
    const observer = new ResizeObserver((entries) => {
        const size = entries[0]?.borderBoxSize?.[0];
        const length = size ? size.blockSize : (vertical ? bar.offsetHeight : bar.offsetWidth);
        const along = size && !vertical ? size.inlineSize : length;
        wrapper.style.setProperty(`--aui-inset-extent-${cssEdge}`, `${along + gap}px`);
    });
    observer.observe(bar);
    return wrapper;
}
