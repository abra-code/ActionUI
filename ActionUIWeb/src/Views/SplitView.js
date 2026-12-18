// SplitView.js - HSplitView and VSplitView elements.
// Web analog of ActionUI/Views/HSplitView+SwiftUI.swift and VSplitView+SwiftUI.swift.
//
// On a desktop the panes sit side by side (or stacked) as an HStack (or VStack) with no spacing lays them out, with a
// 1 pixel divider between each pair that the user drags, as macOS draws a split view (macOS 27: the HSplitView demo
// draws its List 200 wide, from its frame idealWidth, then a light gray line, then the detail). The frame ideal size of
// the first pane sets the first divider, as ActionUI does on macOS. On a phone a split view is the stack alone, with no
// divider and no ideal size, as iOS draws it (ActionUI falls back to an HStack or VStack with no spacing there).
//
// The dividers are not elements: the stack rules of theme.css count the children of a stack, so a line is painted in
// the 1 pixel gap between two panes (a background image the view places) and a press within 4 pixels of a gap drags
// it. A drag moves space between the two panes next to the divider, each kept within its minimum and maximum; after a
// drag every pane but the last keeps its size, and the last takes what the split view gains or loses.

import { register } from "../Common/ActionUIRegistry.js";
import { ROW_ALIGN, COLUMN_ALIGN, StackAxis } from "../Common/StackAxis.js";
import { ContainerShape } from "../Common/ActionUIInsertion.js";
import { buildFlatChildren } from "../Helpers/InsertionHelper.js";
import { onCompactWidthChange } from "../Helpers/Modality.js";

const GRAB_DISTANCE = 4;

// The boxes laid out as panes: the children shown, a Group (display: contents) giving its own children, as a Group in
// a split view does on macOS.
function panesOf(node) {
    const panes = [];
    const collect = (parent) => {
        for (const child of parent.children) {
            const display = getComputedStyle(child).display;
            if (display === "none") continue;
            if (display === "contents") collect(child);
            else panes.push(child);
        }
    };
    collect(node);
    return panes;
}

// A computed min or max size in pixels; anything else (none, auto, a percentage of the split view) is no limit.
function pixels(value, fallback) {
    if (typeof value !== "string" || !value.endsWith("px")) return fallback;
    const number = parseFloat(value);
    return Number.isFinite(number) ? number : fallback;
}

function attachDividers(node, horizontal) {
    const onPhone = () => node.closest(".aui-size-compact") !== null;
    // The position of each divider along the axis, inside the split view, after the pane before it.
    const dividerPositions = () => {
        const box = node.getBoundingClientRect();
        return panesOf(node).slice(0, -1).map((pane) => {
            const rect = pane.getBoundingClientRect();
            return horizontal ? rect.right - box.left : rect.bottom - box.top;
        });
    };
    const paint = () => {
        if (onPhone()) {
            node.style.backgroundImage = "";
            return;
        }
        const positions = dividerPositions();
        const line = "linear-gradient(var(--aui-split-divider), var(--aui-split-divider))";
        node.style.backgroundImage = positions.map(() => line).join(", ");
        node.style.backgroundSize = positions.map(() => (horizontal ? "1px 100%" : "100% 1px")).join(", ");
        node.style.backgroundPosition = positions.map((at) => (horizontal ? `${at}px 0` : `0 ${at}px`)).join(", ");
        node.style.backgroundRepeat = "no-repeat";
    };
    const nearDivider = (event) => {
        if (onPhone()) return -1;
        const box = node.getBoundingClientRect();
        const along = horizontal ? event.clientX - box.left : event.clientY - box.top;
        return dividerPositions().findIndex((at) => Math.abs(along - (at + 0.5)) <= GRAB_DISTANCE);
    };

    let drag = null;
    // The panes a drag has sized, each with the inline flex and min size it had before, which a change of the size
    // class puts back: a phone lays the panes out as a stack, and a desktop starts again from the ideal size.
    const minKey = horizontal ? "minWidth" : "minHeight";
    const sized = new Map();
    node.auiSplitSizeClassChanged = () => {
        drag = null;
        for (const [pane, saved] of sized) {
            pane.style.flex = saved.flex;
            pane.style[minKey] = saved.min;
        }
        sized.clear();
        paint();
    };
    node.addEventListener("pointermove", (event) => {
        if (drag) {
            const delta = (horizontal ? event.clientX : event.clientY) - drag.start;
            const { panes, sizes, limits, index } = drag;
            const total = sizes[index] + sizes[index + 1];
            let before = sizes[index] + delta;
            before = Math.min(before, limits[index].max, total - limits[index + 1].min);
            before = Math.max(before, limits[index].min, total - limits[index + 1].max);
            const next = sizes.slice();
            next[index] = before;
            next[index + 1] = total - before;
            panes.forEach((pane, i) => {
                if (!sized.has(pane)) sized.set(pane, { flex: pane.style.flex, min: pane.style[minKey] });
                pane.style.flex = i === panes.length - 1 ? "1 1 0px" : `0 0 ${next[i]}px`;
                if (i === panes.length - 1) pane.style[minKey] = `${limits[i].min}px`;
            });
            paint();
            event.preventDefault();
            return;
        }
        node.style.cursor = nearDivider(event) >= 0 ? (horizontal ? "col-resize" : "row-resize") : "";
    });
    node.addEventListener("pointerdown", (event) => {
        if (event.button !== 0) return;
        const index = nearDivider(event);
        if (index < 0) return;
        const panes = panesOf(node);
        const sizes = panes.map((pane) => {
            const rect = pane.getBoundingClientRect();
            return horizontal ? rect.width : rect.height;
        });
        const limits = panes.map((pane) => {
            const style = getComputedStyle(pane);
            // A pane (border-box) is never narrower than its padding and border, whatever its min size says: the
            // VStack of the HSplitView demo keeps 32 of padding, and a clamp at 0 pushed it past the split view.
            const insets = horizontal
                ? [style.paddingLeft, style.paddingRight, style.borderLeftWidth, style.borderRightWidth]
                : [style.paddingTop, style.paddingBottom, style.borderTopWidth, style.borderBottomWidth];
            const inset = insets.reduce((sum, value) => sum + (parseFloat(value) || 0), 0);
            return {
                min: Math.max(pixels(horizontal ? style.minWidth : style.minHeight, 0), inset),
                max: pixels(horizontal ? style.maxWidth : style.maxHeight, Infinity),
            };
        });
        drag = { panes, sizes, limits, index, start: horizontal ? event.clientX : event.clientY };
        try { node.setPointerCapture?.(event.pointerId); } catch { /* not an active pointer: the drag still follows moves over the view */ }
        event.preventDefault();
        event.stopPropagation();
    }, true);
    const endDrag = (event) => {
        if (!drag) return;
        drag = null;
        try { node.releasePointerCapture?.(event.pointerId); } catch { /* no capture to release */ }
    };
    node.addEventListener("pointerup", endDrag);
    node.addEventListener("pointercancel", endDrag);
    // Capture lost without a pointerup (the window lost focus): the drag ends, so a plain hover does not go on resizing.
    node.addEventListener("lostpointercapture", endDrag);
    node.addEventListener("pointerleave", () => { if (!drag) node.style.cursor = ""; });

    // Paint again whenever the split view or a pane changes size, a pane comes or goes, or the size class changes.
    if (typeof ResizeObserver === "function") {
        const observer = new ResizeObserver(paint);
        observer.observe(node);
        const observePanes = () => { for (const child of node.children) observer.observe(child); };
        observePanes();
        if (typeof MutationObserver === "function") {
            new MutationObserver((records) => {
                // A pane taken out is no longer watched or remembered, so it can be freed.
                for (const record of records) {
                    for (const removed of record.removedNodes) {
                        if (removed.nodeType !== 1) continue;
                        observer.unobserve(removed);
                        sized.delete(removed);
                    }
                }
                observePanes();
                paint();
            }).observe(node, { childList: true });
        }
    }
}

// A change of the size class need not change the size of a split view or a pane, and the sizes a drag set must go on a
// phone, so every split view hears of it (one listener for all, as List.js and ControlGroup.js do).
let watchingSizeClass = false;
function watchSizeClass() {
    if (watchingSizeClass) return;
    watchingSizeClass = true;
    onCompactWidthChange(() => {
        for (const split of document.querySelectorAll?.(".aui-split") ?? []) split.auiSplitSizeClassChanged?.();
    });
}

function makeSplitView(type, horizontal) {
    const idealKey = horizontal ? "idealWidth" : "idealHeight";
    register(type, {
        valueType: "none",
        insertableContainers: { children: ContainerShape.FLAT },
        // No properties of its own (HSplitView.swift and VSplitView.swift validate none).
        validateProperties: (properties) => ({ ...properties }),
        buildView: (element, properties, ctx) => {
            const node = document.createElement("div");
            node.className = `aui-stack ${horizontal ? "aui-hstack" : "aui-vstack"} aui-split`;
            node.dataset.auiAxis = horizontal ? StackAxis.Horizontal : StackAxis.Vertical;
            node.style.alignItems = horizontal ? ROW_ALIGN.center : COLUMN_ALIGN.center;
            buildFlatChildren(node, element, ctx);
            // The frame ideal size of the first pane sets the first divider on a desktop (theme.css applies it only
            // there, and only until a drag sizes the panes).
            const first = element.children()[0];
            const ideal = first?.properties?.frame?.[idealKey];
            const firstNode = node.children[0];
            if (typeof ideal === "number" && ideal > 0 && firstNode) {
                firstNode.classList.add("aui-split-ideal");
                firstNode.style.setProperty("--aui-split-ideal", `${ideal}px`);
            }
            attachDividers(node, horizontal);
            watchSizeClass();
            return node;
        },
    });
}

makeSplitView("HSplitView", true);
makeSplitView("VSplitView", false);
