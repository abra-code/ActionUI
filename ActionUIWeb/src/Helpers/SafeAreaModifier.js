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

import { markExpansion } from "../Common/ModifierResolver.js";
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
    for (const edge of edgesFor(token)) {
        node.style[`margin-${edge}`] = `calc(-1 * env(safe-area-inset-${edge}))`;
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
    return wrapper;
}
