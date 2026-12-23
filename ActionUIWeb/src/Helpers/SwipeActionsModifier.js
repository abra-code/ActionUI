// SwipeActionsModifier.js - the `swipeActions` View modifier.
// Web analog of Apple's `.swipeActions` (View.swift applyModifiers) and Android's
// swipe-to-reveal (Helpers/SwipeActionsHelper.kt). Honored on List rows.
//
// Why a subview slot, not a property array:
// SwiftUI's `.swipeActions(edge:allowsFullSwipe:)` is a ViewBuilder of Buttons. ActionUI
// models it like `contextMenu`: `swipeActions` is an ARRAY subview of real `Button`
// elements, each carrying its own title / systemImage / role / tint / actionID plus an
// optional `edge` ("leading"/"trailing", default trailing) and `allowsFullSwipe` (default
// true). Real Button subtrees let a designer reuse the Button surface (role colors the
// action, tint sets its background), not a bespoke descriptor array.
//
// Gesture is the platform idiom, not a port. Apple reveals the buttons on a horizontal
// swipe of a List row; the web idiom is the same swipe-to-reveal, on Pointer Events (mouse
// drag + touch). This is a WRAPPING modifier (like overlay/background decorations): it
// returns a wrapper holding the edge action panels behind an opaque, translating content
// layer that carries the original row node. The data-aui-id stays on the inner node, so
// host addressing is unaffected. Tapping a revealed Button fires its actionID and closes
// the row; a full swipe of an `allowsFullSwipe` edge fires that edge's first Button.

import { selectLabelIcon, labelIcon } from "./SymbolIcon.js";
import { resolveColor } from "../Common/ModifierResolver.js";
import { swallowPress } from "./PopoverPlacement.js";
import { applyAccessibility } from "./AccessibilityModifier.js";

const FULL_SWIPE_FRACTION = 0.5;  // drag past this fraction of the row width fires the first button
const DRAG_SLOP = 6;              // px before a press is treated as a swipe (not a click)
// Content height (with at most 3 of padding above and below) from which a side whose actions all have an icon stacks
// (icon circle over the label), else inline pills. On a phone as on iOS 27.2 (Nav.swipeHeightProbe: content 28 tall is
// inline, 32 stacks); the desktop keeps its own, not measured on macOS.
const STACK_MIN_HEIGHT = 50;
const STACK_MIN_HEIGHT_COMPACT = 36;

// Pure layout choice by row height, mirroring iOS: a tall row stacks the icon circle over the
// label (applyLayout stacks only a side whose actions all have an icon); a short row puts icon + label
// inline in a pill. Factored out so it is unit-testable without layout (the pure/DOM test split).
export function swipeIsStacked(rowHeightPx, compact = false) {
    return rowHeightPx >= (compact ? STACK_MIN_HEIGHT_COMPACT : STACK_MIN_HEIGHT);
}

/** The button's declared swipe edge, defaulting to trailing (SwiftUI's default). */
export function swipeEdge(button) {
    return button?.properties?.edge === "leading" ? "leading" : "trailing";
}

/** allowsFullSwipe for an edge: the first button declaring it (the full-swipe target), default true. */
function edgeAllowsFullSwipe(buttons) {
    for (const b of buttons) {
        const v = b?.properties?.allowsFullSwipe;
        if (typeof v === "boolean") return v;
    }
    return true;
}

// Pure settle decision: given the released drag offset and the row geometry, returns the
// offset to animate to and which button (if any) a full swipe fires. Positive offset =
// leading revealed (swiped right); negative = trailing (swiped left). Factored out of the
// DOM so the threshold logic is unit-testable without layout (the pure/DOM test split).
export function swipeSettleTarget(offset, geom) {
    const { leadingWidth, trailingWidth, rowWidth, leadingFull, trailingFull } = geom;
    if (offset > 0) { // leading side
        if (leadingFull && rowWidth > 0 && offset > rowWidth * FULL_SWIPE_FRACTION) {
            return { target: 0, fire: "leadingFirst" };
        }
        if (offset > leadingWidth * 0.5) return { target: leadingWidth, fire: null };
        return { target: 0, fire: null };
    }
    if (offset < 0) { // trailing side
        if (trailingFull && rowWidth > 0 && -offset > rowWidth * FULL_SWIPE_FRACTION) {
            return { target: 0, fire: "trailingFirst" };
        }
        if (-offset > trailingWidth * 0.5) return { target: -trailingWidth, fire: null };
        return { target: 0, fire: null };
    }
    return { target: 0, fire: null };
}

// Wraps `node` in a swipe-to-reveal container when the element declares a non-empty
// `swipeActions` subview array; otherwise returns `node` unchanged (a no-op, like the
// other wrapping modifiers). Called from ActionUIRegistry.buildElement.
export function wrapWithSwipeActions(node, element, properties, ctx) {
    const all = element.subviews?.swipeActions;
    if (!Array.isArray(all) || all.length === 0) return node;
    // A collapsed button is left out, as on Apple. The buttons have no ids on the page, so it stays out (Menu items too).
    const shown = all.filter((b) => b.properties?.collapsed !== true);
    const leading = shown.filter((b) => swipeEdge(b) === "leading");
    const trailing = shown.filter((b) => swipeEdge(b) === "trailing");
    if (leading.length === 0 && trailing.length === 0) return node;

    const wrapper = document.createElement("div");
    wrapper.className = "aui-swipe-row";

    const content = document.createElement("div");
    content.className = "aui-swipe-content";
    content.appendChild(node);

    // Pick inline vs stacked from the actual row height (iOS adapts the same way). The actions
    // are hidden until a swipe, so measuring lazily on the first drag is in time; a proactive
    // rAF pass sets it earlier when available. Guarded for the headless test DOM.
    const applyLayout = () => {
        // The padding beyond 3 above and below is left out, so a phone List row, whose content holds the row padding
        // (theme.css), stacks at the same content height as a Form row. The height is that of the tallest view in the
        // content when it has one laid out: the 52 floor of a phone row with small insets makes the content taller.
        const style = typeof getComputedStyle === "function" ? getComputedStyle(content) : null;
        const top = parseFloat(style?.paddingTop) || 0, bottom = parseFloat(style?.paddingBottom) || 0;
        const views = Math.max(0, ...[...(content.children ?? [])].map((view) => view.offsetHeight || 0));
        const inner = views > 0 ? views : (content.offsetHeight || 0) - top - bottom;
        const h = inner + Math.min(top, 3) + Math.min(bottom, 3);
        // Each side on its own, and only when all its actions have an icon: a side with an action that has a title alone
        // keeps its buttons, as tall as the row allows, the icon beside the title (iOS 27.2: Nav.swipeMoreProbe, 63 x 80 in
        // an 88 row; Nav.swipeMixedProbe, an icon action beside a title-only one, and an icon on one side only;
        // Nav.swipeTallIconProbe, an icon in a circle over its title).
        const stacked = swipeIsStacked(h, wrapper.closest?.(".aui-size-compact") != null);
        for (const panel of wrapper.children) {
            if (!panel.classList?.contains("aui-swipe-actions")) continue;
            const actions = [...panel.children];
            const icons = actions.length > 0 && actions.every((action) => action.classList?.contains("aui-swipe-action-has-icon"));
            panel.classList.toggle("aui-swipe-stacked", stacked && icons);
        }
        // The shape of a stacked action grows with the row (theme.css): handed over as the row height.
        if (wrapper.offsetHeight > 0) wrapper.style.setProperty("--aui-swipe-row-height", `${wrapper.offsetHeight}px`);
    };
    if (typeof requestAnimationFrame === "function") requestAnimationFrame(applyLayout);

    // currentOffset is the live transform; close() and the action taps animate it back.
    let currentOffset = 0;
    const setOffset = (x) => { currentOffset = x; content.style.transform = `translateX(${x}px)`; };
    const animateTo = (x) => { content.style.transition = "transform 0.2s ease"; setOffset(x); };
    // An open row (its actions showing) is marked, and while it is open a press anywhere else closes it and does nothing
    // else, as on iOS (Nav.swipeOpenProbe: a tap on another row closes the open one and does not open its link). A press
    // on the row itself is its own: a drag moves it, a tap closes it (below). A press on an action runs the action.
    // A press on another swipe row goes on to that row, marked: it can swipe that row in the same gesture, as on iOS
    // (Nav.swipeOpen2Probe), and a tap there runs nothing.
    const doc = wrapper.ownerDocument ?? document;
    // The List row above this one: the row before it among the rows of its List, also across the edge of a Group, where
    // the two are not siblings.
    const rowAbove = (row) => {
        const list = row?.closest?.(".aui-list");
        if (!list?.querySelectorAll) return row?.previousElementSibling ?? null;
        const rows = [...list.querySelectorAll(".aui-list-row")].filter((other) => other.closest?.(".aui-list") === list);
        const index = rows.indexOf(row);
        return index > 0 ? rows[index - 1] : (index < 0 ? row?.previousElementSibling ?? null : null);
    };
    // While the row is open, dragged or closing, the row above it is marked, so its separator hides too (theme.css), as
    // on iOS (Nav.swipeMoreProbe). A class, not a CSS rule from this row: the row above may be across a Group edge.
    // Only a swipe row that is the List row marks one: a swipe row deeper in a List row (a DisclosureGroup child) has
    // the line of the child above it beside it, not that of the List row above.
    let markedAbove = null;
    const syncRowAbove = () => {
        const shown = wrapper.classList.contains("aui-swipe-open") || wrapper.classList.contains("aui-swipe-dragging")
            || wrapper.classList.contains("aui-swipe-closing");
        const parent = wrapper.parentNode;
        const row = parent?.classList?.contains("aui-list-row") ? parent : null;
        const above = shown && row ? rowAbove(row) : null;
        if (markedAbove && markedAbove !== above) markedAbove.classList.remove("aui-list-row-before-swiped");
        above?.classList?.add("aui-list-row-before-swiped");
        markedAbove = above ?? null;
    };
    // Safari kept the pressed gray of a List row after a drag on it, with no rule matching it any more, until the next
    // touch elsewhere: the row is styled again in the frame after a gesture, and the row above it too, whose separator
    // the same press hides.
    const restyleRow = () => {
        const row = wrapper.closest?.(".aui-list-row") ?? wrapper.parentElement;
        if (!row?.style || typeof requestAnimationFrame !== "function") return;
        requestAnimationFrame(() => {
            for (const node of [row, rowAbove(row)]) {
                if (!node?.style) continue;
                node.style.setProperty("--aui-swipe-restyle", "1");
                node.style.removeProperty("--aui-swipe-restyle");
            }
        });
    };
    const onPressElsewhere = (event) => {
        if (wrapper.contains(event.target)) return;
        if (event.target?.closest?.(".aui-swipe-content")) event.auiClosedSwipeRow = true;
        // A row taken out of the page while open (its list rebuilt) only stops listening: no open row is in sight.
        else if (wrapper.isConnected !== false) swallowPress(event);
        settle(0);
    };
    // A row that closes is marked until it has slid back, so a phone List row keeps the look of an open row (a gray
    // card, theme.css) while it slides and does not turn white with the actions still showing beside it.
    let closingTimer = null;
    const settle = (x) => {
        const open = x !== 0;
        const closing = !open && currentOffset !== 0;
        animateTo(x);
        clearTimeout(closingTimer);
        wrapper.classList.toggle("aui-swipe-closing", closing);
        if (closing) {
            closingTimer = setTimeout(() => {
                wrapper.classList.remove("aui-swipe-closing");
                syncRowAbove();
            }, 200);
        }
        wrapper.classList.toggle("aui-swipe-open", open);
        syncRowAbove();
        if (open) doc.addEventListener("pointerdown", onPressElsewhere, true);
        else doc.removeEventListener("pointerdown", onPressElsewhere, true);
    };
    const close = () => settle(0);

    const leadingPanel = buildPanel(leading, "leading", ctx, close);
    const trailingPanel = buildPanel(trailing, "trailing", ctx, close);
    if (leadingPanel) wrapper.appendChild(leadingPanel);
    if (trailingPanel) wrapper.appendChild(trailingPanel);
    wrapper.appendChild(content);

    const leadingFull = edgeAllowsFullSwipe(leading);
    const trailingFull = edgeAllowsFullSwipe(trailing);
    const fire = (button) => {
        if (button && typeof button.properties?.actionID === "string") {
            ctx.model.dispatchAction(button.properties.actionID, button.id, 0, null, ctx.origin);
        }
    };

    // Pointer drag: translate the content layer, then settle on release. Pointer Events
    // cover mouse + touch; `touch-action: pan-y` (CSS) lets vertical list scroll through
    // while we own the horizontal axis.
    let startX = 0, baseOffset = 0, pressing = false, dragging = false, draggedThisGesture = false, pressedOpen = false;
    let leadW = 0, trailW = 0, rowW = 0;
    // The next press anywhere ends a drag. A press on the row outside the swipe content never reaches the content, and
    // Mobile Safari sends no click after a swipe: left set, the row would ignore taps on its padding, and the content
    // would swallow the next click, the one ActionUI.js passes to the row control included.
    const endDrag = () => {
        doc.removeEventListener("pointerdown", endDrag, true);
        wrapper.classList.remove("aui-swipe-dragged");
        draggedThisGesture = false;
    };

    content.addEventListener("pointerdown", (event) => {
        if (event.pointerType === "mouse" && event.button !== 0) {
            // A right press on an open row closes it too, so a context menu it opens takes the next press.
            if (wrapper.classList.contains("aui-swipe-open")) close();
            return;
        }
        pressing = true;
        startX = event.clientX;
        baseOffset = currentOffset;
        dragging = false;
        draggedThisGesture = false;
        pressedOpen = wrapper.classList.contains("aui-swipe-open");
        // A drag that ended without pointerup or pointercancel (the capture lost) must not keep the row unpressed.
        wrapper.classList.remove("aui-swipe-dragging", "aui-swipe-dragged");
        syncRowAbove();
        // A press that closed another open row: its click runs nothing here, and the row does not turn gray.
        if (event.auiClosedSwipeRow) {
            draggedThisGesture = true;
            wrapper.classList.add("aui-swipe-dragged");
            doc.addEventListener("pointerdown", endDrag, true);
        }
        // Set inline/stacked from the row height first, then measure (the layout changes the
        // panel widths), all before the actions are revealed by the drag.
        applyLayout();
        leadW = leadingPanel ? leadingPanel.offsetWidth : 0;
        trailW = trailingPanel ? trailingPanel.offsetWidth : 0;
        rowW = wrapper.offsetWidth;
        content.setPointerCapture?.(event.pointerId);
    });

    content.addEventListener("pointermove", (event) => {
        // Only a press that started here moves the row: one stopped before it got here (it closed another open row)
        // still sends its moves to this content.
        if (!pressing) return;
        if (event.pointerType === "mouse" && (event.buttons & 1) === 0) return;
        const dx = event.clientX - startX;
        if (!dragging && Math.abs(dx) < DRAG_SLOP) return;
        // A dragged row is not pressed: as on iOS it drops its pressed look once it moves (theme.css).
        if (!dragging) {
            wrapper.classList.add("aui-swipe-dragging");
            syncRowAbove();
        }
        dragging = true;
        draggedThisGesture = true;
        content.style.transition = "none";
        const min = trailingPanel ? -rowW : 0;
        const max = leadingPanel ? rowW : 0;
        setOffset(Math.max(min, Math.min(max, baseOffset + dx)));
    });

    const onUp = (event) => {
        content.releasePointerCapture?.(event.pointerId);
        restyleRow();
        const tappedOpen = pressing && pressedOpen;
        pressing = false;
        pressedOpen = false;
        if (!dragging) {
            // A tap on an open row closes it and does nothing else, as on iOS: its click belongs to the swipe.
            if (tappedOpen) {
                close();
                draggedThisGesture = true;
                wrapper.classList.add("aui-swipe-dragged");
                doc.addEventListener("pointerdown", endDrag, true);
            }
            return; // a tap on a closed row, not a swipe - leave the row as-is
        }
        dragging = false;
        wrapper.classList.remove("aui-swipe-dragging");
        syncRowAbove();
        // Until the next press: the click that may follow a drag runs no row control (ActionUI.js).
        wrapper.classList.add("aui-swipe-dragged");
        doc.addEventListener("pointerdown", endDrag, true);
        const { target, fire: which } = swipeSettleTarget(currentOffset, {
            leadingWidth: leadW, trailingWidth: trailW, rowWidth: rowW, leadingFull, trailingFull,
        });
        if (which === "leadingFirst") fire(leading[0]);
        else if (which === "trailingFirst") fire(trailing[0]);
        settle(target);
    };
    content.addEventListener("pointerup", onUp);
    content.addEventListener("pointercancel", onUp);

    // Swallow the click that follows a drag, so a horizontal swipe never also triggers the
    // row's own click handler (selection / a Label actionID). Capture phase, before it reaches them.
    content.addEventListener("click", (event) => {
        if (draggedThisGesture) {
            event.stopPropagation();
            event.preventDefault();
            draggedThisGesture = false;
        }
    }, true);

    return wrapper;
}

function buildPanel(buttons, edge, ctx, close) {
    if (buttons.length === 0) return null;
    const panel = document.createElement("div");
    panel.className = `aui-swipe-actions aui-swipe-actions-${edge}`;
    // The first action sits at the edge on either side (iOS 27.2: Nav.swipeMixedProbe, trailing "Delete" then "Flag"
    // shows Flag, Delete from left to right), so a trailing panel lists its actions from the last. A full swipe fires
    // the first action of the list, not of the panel.
    const ordered = edge === "trailing" ? [...buttons].reverse() : buttons;
    for (const button of ordered) panel.appendChild(buildSwipeButton(button, ctx, close));
    return panel;
}

function buildSwipeButton(button, ctx, close) {
    const props = button.properties ?? {};
    const el = document.createElement("button");
    el.type = "button";
    el.className = "aui-swipe-action";

    // The action color (role:destructive -> red; explicit tint -> that color; else neutral gray)
    // is published as a custom property so one DOM structure serves both layouts: the CSS paints
    // the whole pill with it (inline mode) or just the icon circle with it (stacked mode).
    const color = props.role === "destructive"
        ? "var(--aui-color-red)"
        : (typeof props.tint === "string" ? (resolveColor(props.tint, ctx.logger) ?? "var(--aui-color-gray)") : "var(--aui-color-gray)");
    el.style.setProperty("--aui-swipe-color", color);

    // icon (in its glyph wrapper) + optional title; CSS arranges them inline or stacked.
    const glyph = document.createElement("span");
    glyph.className = "aui-swipe-action-glyph";
    const icon = labelIcon(selectLabelIcon(props, "assetImage", "Swipe action", ctx.logger), props, "Swipe action", ctx.logger);
    if (icon) {
        glyph.appendChild(icon);
        el.classList.add("aui-swipe-action-has-icon");
    }
    el.appendChild(glyph);

    if (typeof props.title === "string" && props.title.length > 0) {
        const title = document.createElement("span");
        title.className = "aui-swipe-action-title";
        title.textContent = props.title;
        el.appendChild(title);
    }
    applyAccessibility(el, props, ctx.logger);

    el.addEventListener("click", (event) => {
        event.stopPropagation();
        if (typeof props.actionID === "string") ctx.model.dispatchAction(props.actionID, button.id, 0, null, ctx.origin);
        close();
    });
    return el;
}
