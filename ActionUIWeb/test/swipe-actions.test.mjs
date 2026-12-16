// Tests for the `swipeActions` View modifier (src/Helpers/SwipeActionsModifier.js),
// the web side of Apple's `.swipeActions` / Android's swipe-to-reveal.
//
// swipeActions is a TOP-LEVEL subview key holding real Button elements (not a property
// descriptor array), mirroring SwiftUI's `.swipeActions(edge:allowsFullSwipe:)`. So these
// exercise: the pure settle decision (the threshold math, no layout needed - the pure/DOM
// test split), the wrapping DOM build (edge panels behind a translating content layer), and
// an action tap dispatching that Button's own actionID. The pointer gesture itself is
// verified by running the app (it needs real layout/pointer events).

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { installDom, makeElement, makeLogger } from "./dom-stub.mjs";
import { wrapWithSwipeActions, swipeSettleTarget, swipeEdge, swipeIsStacked } from "../src/Helpers/SwipeActionsModifier.js";
import { ActionUIElement } from "../src/Common/ActionUIElement.js";

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers views; SymbolIcon helpers load
});

// Parses an element so its swipeActions subviews are real ActionUIElement subtrees, then
// wraps it with a dispatch spy. Returns the wrapper, its panels, and the dispatched calls.
function wired(raw) {
    const dom = installDom();
    const logger = makeLogger();
    const element = ActionUIElement.fromObject({ type: "Text", id: 7, ...raw }, logger);
    const node = makeElement("div");
    node.dataset.auiId = "7";
    const dispatched = [];
    const ctx = { logger, model: { dispatchAction: (...args) => dispatched.push(args) } };
    const wrapped = wrapWithSwipeActions(node, element, element.properties, ctx);
    const panels = (wrapped.children ?? []).filter(
        (c) => typeof c.className === "string" && c.className.includes("aui-swipe-actions"),
    );
    const leadingPanel = panels.find((p) => p.className.includes("leading"));
    const trailingPanel = panels.find((p) => p.className.includes("trailing"));
    return { wrapped, node, leadingPanel, trailingPanel, dispatched, dom };
}

const GEOM = { leadingWidth: 80, trailingWidth: 160, rowWidth: 400, leadingFull: true, trailingFull: true };

test("swipeEdge defaults to trailing; honors a declared leading", () => {
    assert.equal(swipeEdge({ properties: { edge: "leading" } }), "leading");
    assert.equal(swipeEdge({ properties: { edge: "trailing" } }), "trailing");
    assert.equal(swipeEdge({ properties: {} }), "trailing");
    assert.equal(swipeEdge({}), "trailing");
});

test("settle: a small drag snaps closed", () => {
    assert.deepEqual(swipeSettleTarget(20, GEOM), { target: 0, fire: null });   // < leadingWidth/2
    assert.deepEqual(swipeSettleTarget(-50, GEOM), { target: 0, fire: null });  // < trailingWidth/2
});

test("settle: past half the edge width reveals (opens) that edge", () => {
    assert.deepEqual(swipeSettleTarget(60, GEOM), { target: 80, fire: null });    // leading reveal
    assert.deepEqual(swipeSettleTarget(-120, GEOM), { target: -160, fire: null }); // trailing reveal
});

test("settle: a full swipe (past half the row) fires that edge's first button and closes", () => {
    assert.deepEqual(swipeSettleTarget(250, GEOM), { target: 0, fire: "leadingFirst" });
    assert.deepEqual(swipeSettleTarget(-250, GEOM), { target: 0, fire: "trailingFirst" });
});

test("settle: allowsFullSwipe=false reveals instead of firing on a full swipe", () => {
    const g = { ...GEOM, trailingFull: false };
    assert.deepEqual(swipeSettleTarget(-250, g), { target: -160, fire: null });
});

test("no swipeActions subview is a no-op (returns the node unchanged)", () => {
    const { wrapped, node } = wired({});
    assert.equal(wrapped, node, "same node, no wrapper");
});

test("builds leading + trailing panels with one button each per edge", () => {
    const { wrapped, leadingPanel, trailingPanel, node } = wired({
        swipeActions: [
            { type: "Button", id: 2, properties: { title: "Flag", systemImage: "flag", tint: "orange", edge: "leading", actionID: "row.flag" } },
            { type: "Button", id: 3, properties: { title: "Archive", systemImage: "archivebox", edge: "trailing", actionID: "row.archive" } },
            { type: "Button", id: 4, properties: { title: "Delete", role: "destructive", edge: "trailing", actionID: "row.delete" } },
        ],
    });
    assert.notEqual(wrapped, node, "node is wrapped");
    assert.ok(wrapped.className.includes("aui-swipe-row"));
    assert.equal(leadingPanel.children.length, 1, "one leading action");
    assert.equal(trailingPanel.children.length, 2, "two trailing actions");
});

test("swipeIsStacked: a tall row stacks (icon over label); a short row goes inline", () => {
    // A phone as iOS 27.2 (Nav.swipeHeightProbe): content 28 tall (34 with 3 above and below) is inline, 32 (38) stacks.
    assert.equal(swipeIsStacked(38, true), true);
    assert.equal(swipeIsStacked(34, true), false);
    // The desktop keeps its own height, not measured on macOS.
    assert.equal(swipeIsStacked(50), true);
    assert.equal(swipeIsStacked(49), false);
});

test("a destructive action publishes red; an explicit tint publishes that color (--aui-swipe-color)", () => {
    const { leadingPanel, trailingPanel } = wired({
        swipeActions: [
            { type: "Button", id: 2, properties: { title: "Flag", tint: "orange", edge: "leading", actionID: "row.flag" } },
            { type: "Button", id: 4, properties: { title: "Delete", role: "destructive", edge: "trailing", actionID: "row.delete" } },
        ],
    });
    // The action color is published as a custom property; CSS paints the pill or the circle with it.
    assert.match(leadingPanel.children[0].style.getPropertyValue("--aui-swipe-color"), /orange/i);
    assert.match(trailingPanel.children[0].style.getPropertyValue("--aui-swipe-color"), /aui-color-red/);
    // The icon lives in a glyph wrapper (the circle in stacked mode); the title is a sibling.
    const btn = trailingPanel.children[0];
    assert.ok(btn.children.some((c) => typeof c.className === "string" && c.className.includes("aui-swipe-action-glyph")));
});

test("tapping a revealed action dispatches that Button's own actionID (viewID = the Button id)", () => {
    const { trailingPanel, dispatched } = wired({
        swipeActions: [
            { type: "Button", id: 4, properties: { title: "Delete", role: "destructive", edge: "trailing", actionID: "row.delete" } },
        ],
    });
    trailingPanel.children[0].fire("click", { stopPropagation() {} });
    assert.deepEqual(dispatched.map((args) => args.slice(0, 2)), [["row.delete", 4]]);
});

test("a dragged swipe row is marked while it moves, so it drops the pressed row look, and unmarked on release", () => {
    const { wrapped } = wired({
        properties: { text: "Row" },
        swipeActions: [{ type: "Button", id: 4, properties: { title: "Delete", actionID: "row.delete" } }],
    });
    const content = wrapped.children.find((c) => c.className.includes("aui-swipe-content"));
    const dragging = () => wrapped.classList.contains("aui-swipe-dragging");
    content.fire("pointerdown", { pointerType: "touch", pointerId: 1, clientX: 200 });
    content.fire("pointermove", { pointerType: "touch", pointerId: 1, clientX: 198 });
    assert.equal(dragging(), false, "a move inside the slop is still a press");
    content.fire("pointermove", { pointerType: "touch", pointerId: 1, clientX: 150 });
    assert.equal(dragging(), true);
    content.fire("pointerup", { pointerType: "touch", pointerId: 1, clientX: 150 });
    assert.equal(dragging(), false);
    const dragged = () => wrapped.classList.contains("aui-swipe-dragged");
    assert.equal(dragged(), true, "until the next press, so the click after the drag runs no row control");
    // A drag that never sees pointerup (the capture lost) is unmarked by the next press.
    content.fire("pointerdown", { pointerType: "touch", pointerId: 2, clientX: 200 });
    content.fire("pointermove", { pointerType: "touch", pointerId: 2, clientX: 150 });
    assert.equal(dragging(), true);
    content.fire("pointerdown", { pointerType: "touch", pointerId: 3, clientX: 200 });
    assert.equal(dragging(), false, "a new press is a press, not a drag");
    assert.equal(dragged(), false);
    content.fire("pointerup", { pointerType: "touch", pointerId: 3, clientX: 200 });
    assert.equal(dragged(), false, "a tap is not a drag");
});

test("a touch drag with no click after it is ended by the next press, also one outside the swipe content", () => {
    const { wrapped, dom } = wired({
        properties: { text: "Row" },
        swipeActions: [{ type: "Button", id: 4, properties: { title: "Delete", actionID: "row.delete" } }],
    });
    const content = wrapped.children.find((c) => c.className.includes("aui-swipe-content"));
    content.fire("pointerdown", { pointerType: "touch", pointerId: 1, clientX: 200 });
    content.fire("pointermove", { pointerType: "touch", pointerId: 1, clientX: 150 });
    content.fire("pointerup", { pointerType: "touch", pointerId: 1, clientX: 150 });
    assert.equal(wrapped.classList.contains("aui-swipe-dragged"), true);
    // Mobile Safari sends no click after the swipe. The next touch lands on the row padding, which holds the content.
    dom.fireDocument("pointerdown", { pointerType: "touch", pointerId: 2, clientX: 200 });
    assert.equal(wrapped.classList.contains("aui-swipe-dragged"), false, "a tap on the row padding reaches its control");
    assert.equal(dom.documentListenerCount("pointerdown"), 0, "the document listens only until that press");
    const click = content.fire("click", { detail: 1 });
    assert.equal(click.defaultPrevented, false, "the click of that tap is not swallowed as the click of the drag");
});

test("a pressed phone List swipe row is gray only while it is not dragged", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    const rule = css.slice(css.indexOf("/* A pressed row is as a selected one (iOS 27.2: Nav.rowPressProbe"));
    assert.equal(rule.slice(0, 2000).match(/> \.aui-swipe-row:not\(\.aui-swipe-dragging, \.aui-swipe-open\) > \.aui-swipe-content > /g)?.length, 3);
    assert.equal(rule.slice(0, 2000).match(/> \.aui-swipe-row > \.aui-swipe-content > /g), null);
});

// iOS 27.2 (Nav.swipeMixedProbe): the first action sits at the edge on either side, so trailing "Delete" then "Flag"
// show Flag, Delete from left to right; a full swipe still fires the first one, Delete.
test("the first swipe action sits at the edge on either side, and a full swipe fires it", () => {
    const parts = wired({
        properties: { text: "Row" },
        swipeActions: [
            { type: "Button", id: 4, properties: { title: "Delete", actionID: "row.delete" } },
            { type: "Button", id: 5, properties: { title: "Flag", actionID: "row.flag" } },
            { type: "Button", id: 6, properties: { title: "Pin", edge: "leading", actionID: "row.pin" } },
            { type: "Button", id: 7, properties: { title: "Mark", edge: "leading", actionID: "row.mark" } },
        ],
    });
    const titles = (panel) => panel.children.map((action) => action.children.find((c) => c.className === "aui-swipe-action-title")?.textContent);
    assert.deepEqual(titles(parts.trailingPanel), ["Flag", "Delete"]);
    assert.deepEqual(titles(parts.leadingPanel), ["Pin", "Mark"]);
    const content = parts.wrapped.children.find((c) => c.className.includes("aui-swipe-content"));
    parts.trailingPanel.offsetWidth = 160;
    parts.leadingPanel.offsetWidth = 160;
    parts.wrapped.offsetWidth = 370;
    content.fire("pointerdown", { pointerType: "touch", pointerId: 1, clientX: 350 });
    content.fire("pointermove", { pointerType: "touch", pointerId: 1, clientX: 50 });
    content.fire("pointerup", { pointerType: "touch", pointerId: 1, clientX: 50 });
    assert.equal(parts.dispatched[0]?.[0], "row.delete");
});

// A row with one trailing action, swiped open by a touch drag (the panel 80 wide in a 370 row).
function openRow() {
    const parts = wired({
        properties: { text: "Row" },
        swipeActions: [{ type: "Button", id: 4, properties: { title: "Delete", actionID: "row.delete" } }],
    });
    const content = parts.wrapped.children.find((c) => c.className.includes("aui-swipe-content"));
    parts.trailingPanel.offsetWidth = 80;
    parts.wrapped.offsetWidth = 370;
    content.fire("pointerdown", { pointerType: "touch", pointerId: 1, clientX: 300 });
    content.fire("pointermove", { pointerType: "touch", pointerId: 1, clientX: 200 });
    content.fire("pointerup", { pointerType: "touch", pointerId: 1, clientX: 200 });
    return { ...parts, content, open: () => parts.wrapped.classList.contains("aui-swipe-open") };
}

test("a swiped open row is marked open, and a press anywhere else closes it and goes no further", () => {
    const { content, open, dom } = openRow();
    assert.equal(open(), true);
    assert.equal(content.style.transform, "translateX(-80px)");
    const press = { pointerType: "touch", pointerId: 2, clientX: 100, target: makeElement("div"), stopped: false, prevented: false,
        stopPropagation() { this.stopped = true; }, preventDefault() { this.prevented = true; } };
    dom.fireDocument("pointerdown", press);
    assert.equal(open(), false);
    assert.equal(content.style.transform, "translateX(0px)");
    assert.ok(press.stopped && press.prevented, "the press does nothing else (another row does not open its link)");
});

test("a tap on an open row closes it and its click goes no further; a drag on it still moves it", () => {
    {
        const { content, open, wrapped } = openRow();
        content.fire("pointerdown", { pointerType: "touch", pointerId: 2, clientX: 100, target: content });
        content.fire("pointerup", { pointerType: "touch", pointerId: 2, clientX: 100 });
        assert.equal(open(), false);
        assert.equal(wrapped.classList.contains("aui-swipe-dragged"), true, "its click runs no row control");
        let prevented = false;
        content.fire("click", { detail: 1, preventDefault() { prevented = true; } });
        assert.equal(prevented, true);
    }
    {
        const { content, open } = openRow();
        content.fire("pointerdown", { pointerType: "touch", pointerId: 2, clientX: 200 });
        content.fire("pointermove", { pointerType: "touch", pointerId: 2, clientX: 290 });
        content.fire("pointerup", { pointerType: "touch", pointerId: 2, clientX: 290 });
        assert.equal(open(), false, "dragged back shut");
        assert.equal(content.style.transform, "translateX(0px)");
    }
});

// iOS 27.2 (Nav.swipeMoreProbe): an open row hides the separator of the row above it too. The row above is marked
// (theme.css hides its line), also when it is across the edge of a Group, where the two rows are not siblings.
test("the List row above a swiped row is marked while it is dragged, open or closing, also across a Group edge", (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const parts = wired({
        properties: { text: "Row" },
        swipeActions: [{ type: "Button", id: 4, properties: { title: "Delete", actionID: "row.delete" } }],
    });
    const list = makeElement("div");
    list.className = "aui-list";
    const above = makeElement("div");
    above.className = "aui-list-row";
    const group = makeElement("div");
    group.className = "aui-list-group";
    const row = makeElement("div");
    row.className = "aui-list-row";
    list.appendChild(above);
    list.appendChild(group);
    group.appendChild(row);
    row.appendChild(parts.wrapped);
    const marked = () => above.classList.contains("aui-list-row-before-swiped");
    const content = parts.wrapped.children.find((c) => c.className.includes("aui-swipe-content"));
    parts.trailingPanel.offsetWidth = 80;
    parts.wrapped.offsetWidth = 370;
    assert.equal(marked(), false);
    content.fire("pointerdown", { pointerType: "touch", pointerId: 1, clientX: 300 });
    content.fire("pointermove", { pointerType: "touch", pointerId: 1, clientX: 200 });
    assert.equal(marked(), true, "while dragged");
    content.fire("pointerup", { pointerType: "touch", pointerId: 1, clientX: 200 });
    assert.equal(marked(), true, "while open");
    content.fire("pointerdown", { pointerType: "touch", pointerId: 2, clientX: 100, target: content });
    content.fire("pointerup", { pointerType: "touch", pointerId: 2, clientX: 100 });
    assert.equal(marked(), true, "while it slides back");
    t.mock.timers.tick(200);
    assert.equal(marked(), false, "closed");
});

// A DisclosureGroup child with swipe actions is a line inside a List row: the line beside it is that of the child
// above, so the List row above the DisclosureGroup keeps its separator.
test("a swiped DisclosureGroup child marks no List row above", () => {
    const parts = wired({
        properties: { text: "Child" },
        swipeActions: [{ type: "Button", id: 4, properties: { title: "Delete", actionID: "row.delete" } }],
    });
    const list = makeElement("div");
    list.className = "aui-list";
    const above = makeElement("div");
    above.className = "aui-list-row";
    const row = makeElement("div");
    row.className = "aui-list-row";
    const disclosure = makeElement("details");
    disclosure.className = "aui-form-disclosure";
    const childLines = makeElement("div");
    childLines.className = "aui-disclosure-content";
    list.appendChild(above);
    list.appendChild(row);
    row.appendChild(disclosure);
    disclosure.appendChild(childLines);
    childLines.appendChild(parts.wrapped);
    const content = parts.wrapped.children.find((c) => c.className.includes("aui-swipe-content"));
    parts.trailingPanel.offsetWidth = 80;
    parts.wrapped.offsetWidth = 370;
    content.fire("pointerdown", { pointerType: "touch", pointerId: 1, clientX: 300 });
    content.fire("pointermove", { pointerType: "touch", pointerId: 1, clientX: 200 });
    content.fire("pointerup", { pointerType: "touch", pointerId: 1, clientX: 200 });
    assert.ok(parts.wrapped.classList.contains("aui-swipe-open"), "the child is open");
    assert.equal(above.classList.contains("aui-list-row-before-swiped"), false);
    assert.equal(row.classList.contains("aui-list-row-before-swiped"), false);
});

test("a row that closes is marked as closing until it has slid back, so it keeps the open look meanwhile", (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { content, open, wrapped } = openRow();
    assert.equal(wrapped.classList.contains("aui-swipe-closing"), false, "not while it opens");
    content.fire("pointerdown", { pointerType: "touch", pointerId: 2, clientX: 100, target: content });
    content.fire("pointerup", { pointerType: "touch", pointerId: 2, clientX: 100 });
    assert.equal(open(), false);
    assert.equal(wrapped.classList.contains("aui-swipe-closing"), true);
    t.mock.timers.tick(199);
    assert.equal(wrapped.classList.contains("aui-swipe-closing"), true);
    t.mock.timers.tick(1);
    assert.equal(wrapped.classList.contains("aui-swipe-closing"), false, "gone once the 0.2 s slide is over");
});

test("an action of an open row runs and closes the row", () => {
    const { open, trailingPanel, dispatched, dom } = openRow();
    dom.fireDocument("pointerdown", { pointerType: "touch", pointerId: 2, target: trailingPanel.children[0] });
    assert.equal(open(), true, "a press on the action is its own");
    trailingPanel.children[0].fire("click", { stopPropagation() {} });
    assert.deepEqual(dispatched.map((args) => args.slice(0, 2)), [["row.delete", 4]]);
    assert.equal(open(), false);
    assert.equal(dom.documentListenerCount("pointerdown"), 0, "the closed row no longer listens");
});

test("a press stopped before the content of a row (it closed an open menu or row) does not move that row", () => {
    const { content, wrapped } = openRow();
    content.fire("pointerdown", { pointerType: "touch", pointerId: 2, clientX: 200, target: content });
    content.fire("pointerup", { pointerType: "touch", pointerId: 2, clientX: 200 });
    // The swallowed press sends no pointerdown here, only its moves, far from where the last press started.
    content.fire("pointermove", { pointerType: "touch", pointerId: 3, clientX: 60 });
    assert.equal(content.style.transform, "translateX(0px)");
    assert.equal(wrapped.classList.contains("aui-swipe-dragging"), false);
});

test("a right press on an open row closes it, so the context menu it opens takes the next press", () => {
    const { content, open, dom } = openRow();
    content.fire("pointerdown", { pointerType: "mouse", pointerId: 1, button: 2, clientX: 100 });
    assert.equal(open(), false);
    assert.equal(dom.documentListenerCount("pointerdown"), 1, "only the end of the opening drag listens");
});

test("an open row taken out of the page stops listening at the next press, and the press goes on", () => {
    const { wrapped, open, dom } = openRow();
    wrapped.isConnected = false;
    const press = { pointerType: "touch", pointerId: 2, clientX: 100, target: makeElement("div"), stopped: false,
        stopPropagation() { this.stopped = true; }, preventDefault() {} };
    dom.fireDocument("pointerdown", press);
    assert.equal(open(), false);
    assert.equal(press.stopped, false);
    assert.equal(dom.documentListenerCount("pointerdown"), 0);
});

test("a press on another swipe row closes the open one and goes on to that row, which can swipe but runs nothing on a tap", () => {
    const a = openRow();
    const b = openRow();
    b.content.fire("pointerdown", { pointerType: "touch", pointerId: 9, clientX: 200, target: b.content });
    b.content.fire("pointermove", { pointerType: "touch", pointerId: 9, clientX: 290 });
    b.content.fire("pointerup", { pointerType: "touch", pointerId: 9, clientX: 290 });
    assert.equal(b.open(), false, "b closed again by a drag back");
    assert.equal(a.open(), true);
    // A press on the content of b while a is open: the document sees it first.
    const press = { pointerType: "touch", pointerId: 2, clientX: 300, target: b.content, stopped: false,
        stopPropagation() { this.stopped = true; }, preventDefault() {} };
    a.dom.fireDocument("pointerdown", press);
    assert.equal(a.open(), false);
    assert.equal(press.stopped, false, "the press goes on to b");
    assert.equal(press.auiClosedSwipeRow, true);
    b.content.fire("pointerdown", { pointerType: "touch", pointerId: 2, clientX: 300, auiClosedSwipeRow: true });
    assert.equal(b.wrapped.classList.contains("aui-swipe-dragged"), true, "no gray, and no row control runs");
    b.content.fire("pointerup", { pointerType: "touch", pointerId: 2, clientX: 300 });
    let prevented = false;
    b.content.fire("click", { detail: 1, preventDefault() { prevented = true; } });
    assert.equal(prevented, true, "a tap runs nothing");
    // The same press can swipe b open.
    b.content.fire("pointerdown", { pointerType: "touch", pointerId: 3, clientX: 300, auiClosedSwipeRow: true });
    b.content.fire("pointermove", { pointerType: "touch", pointerId: 3, clientX: 200 });
    b.content.fire("pointerup", { pointerType: "touch", pointerId: 3, clientX: 200 });
    assert.equal(b.open(), true);
});

test("the actions stack by the content height with at most 3 of its padding above and below", () => {
    const saved = globalThis.getComputedStyle;
    try {
        const parts = wired({
            properties: { text: "Row" },
            swipeActions: [{ type: "Button", id: 4, properties: { title: "Delete", systemImage: "trash", actionID: "row.delete" } }],
        });
        const content = parts.wrapped.children.find((c) => c.className.includes("aui-swipe-content"));
        // On a phone: the List or Form is inside the root that carries the size class.
        const root = makeElement("div");
        root.className = "aui-size-compact";
        root.appendChild(parts.wrapped);
        const stackedAt = (height, padding) => {
            globalThis.getComputedStyle = () => ({ paddingTop: `${padding}px`, paddingBottom: `${padding}px` });
            content.offsetHeight = height;
            content.fire("pointerdown", { pointerType: "touch", pointerId: 1, clientX: 100 });
            content.fire("pointerup", { pointerType: "touch", pointerId: 1, clientX: 100 });
            return parts.trailingPanel.classList.contains("aui-swipe-stacked");
        };
        // A phone List row: the row padding of 15 is in the content; a line of text (52) and 28 of content (58) are
        // inline, 32 of content (62) stacks (iOS 27.2: Nav.swipeHeightProbe).
        assert.equal(stackedAt(52, 15), false);
        assert.equal(stackedAt(58, 15), false);
        assert.equal(stackedAt(62, 15), true);
        // A Form or DisclosureGroup child row, or a List row with its own insets: 3 of padding, as before.
        assert.equal(stackedAt(35, 3), false);
        assert.equal(stackedAt(36, 3), true);
        // A laid-out view in the content gives the height: a phone row with insets of 4 is 52 tall by its floor, its
        // line of text 22 (iOS 27.2: Nav.swipeBgProbe, inline).
        const view = content.children.find((child) => !child.className?.includes?.("aui-swipe"));
        view.offsetHeight = 22;
        assert.equal(stackedAt(52, 4), false);
        view.offsetHeight = 32;
        assert.equal(stackedAt(52, 4), true);
        // The desktop (no size class above, no padding): from 50 of content, as before.
        root.className = "aui-size-regular";
        view.offsetHeight = 0;
        assert.equal(stackedAt(49, 0), false);
        assert.equal(stackedAt(50, 0), true);
    } finally {
        if (saved === undefined) delete globalThis.getComputedStyle;
        else globalThis.getComputedStyle = saved;
    }
});

// The shape of a stacked action grows with the row (theme.css), so the layout hands the row height to the CSS.
test("the swipe row layout hands its row height to the CSS", () => {
    const parts = wired({
        properties: { text: "Row" },
        swipeActions: [{ type: "Button", id: 4, properties: { title: "Pin", systemImage: "pin", actionID: "row.pin" } }],
    });
    const content = parts.wrapped.children.find((c) => c.className.includes("aui-swipe-content"));
    parts.wrapped.offsetHeight = 70;
    content.fire("pointerdown", { pointerType: "touch", pointerId: 1, clientX: 100 });
    content.fire("pointerup", { pointerType: "touch", pointerId: 1, clientX: 100 });
    assert.equal(parts.wrapped.style.getPropertyValue("--aui-swipe-row-height"), "70px");
});

// iOS 27.2: a tall row stacks an icon over its title (Nav.swipeTallIconProbe), but an action with a title alone stays a
// button as tall as the row allows (Nav.swipeMoreProbe: 63 x 80 in an 88 row). Each side on its own, and only when all
// its actions have an icon (Nav.swipeMixedProbe: an icon action beside a title-only one is a button too; an icon on the
// leading side stacks while the title-only trailing side does not).
test("a side of a tall row stacks only when all its actions have an icon", () => {
    const saved = globalThis.getComputedStyle;
    try {
        globalThis.getComputedStyle = () => ({ paddingTop: "0px", paddingBottom: "0px" });
        const del = { title: "Delete", actionID: "row.delete" };
        const icon = { systemImage: "trash" };
        const pin = { title: "Pin", systemImage: "pin", edge: "leading", actionID: "row.pin" };
        const cases = [
            [[del], false, null],
            [[{ ...del, ...icon }], true, null],
            [[{ ...icon, actionID: "row.delete" }], true, null],
            [[{ ...del, ...icon }, { title: "Flag", actionID: "row.flag" }], false, null],
            [[del, pin], false, true],
        ];
        for (const [buttons, trailing, leading] of cases) {
            const parts = wired({
                properties: { text: "Row" },
                swipeActions: buttons.map((properties, index) => ({ type: "Button", id: 4 + index, properties })),
            });
            const content = parts.wrapped.children.find((c) => c.className.includes("aui-swipe-content"));
            content.offsetHeight = 88;
            content.fire("pointerdown", { pointerType: "touch", pointerId: 1, clientX: 100 });
            content.fire("pointerup", { pointerType: "touch", pointerId: 1, clientX: 100 });
            assert.equal(parts.trailingPanel.classList.contains("aui-swipe-stacked"), trailing, JSON.stringify(buttons));
            if (leading !== null) assert.equal(parts.leadingPanel.classList.contains("aui-swipe-stacked"), leading, JSON.stringify(buttons));
            assert.equal(parts.wrapped.classList.contains("aui-swipe-stacked"), false);
        }
    } finally {
        if (saved === undefined) delete globalThis.getComputedStyle;
        else globalThis.getComputedStyle = saved;
    }
});

test("a gesture on a swipe row has its List row and the row above styled again in the next frame (Safari kept the press look)", () => {
    const frames = [];
    const saved = globalThis.requestAnimationFrame;
    globalThis.requestAnimationFrame = (fn) => { frames.push(fn); return frames.length; };
    try {
        const { wrapped, content } = openRow();
        const list = makeElement("div");
        const above = makeElement("div");
        const row = makeElement("div");
        above.classList.add("aui-list-row");
        row.classList.add("aui-list-row");
        list.appendChild(above);
        list.appendChild(row);
        row.appendChild(wrapped);
        const touched = [];
        for (const [node, name] of [[row, "row"], [above, "above"]]) {
            const { setProperty, removeProperty } = node.style;
            node.style.setProperty = function (prop, value) { touched.push(`${name} set ${prop}`); return setProperty.call(this, prop, value); };
            node.style.removeProperty = function (prop) { touched.push(`${name} remove ${prop}`); return removeProperty.call(this, prop); };
        }
        frames.length = 0;
        content.fire("pointerdown", { pointerType: "touch", pointerId: 2, clientX: 200 });
        content.fire("pointermove", { pointerType: "touch", pointerId: 2, clientX: 290 });
        content.fire("pointerup", { pointerType: "touch", pointerId: 2, clientX: 290 });
        assert.deepEqual(touched, [], "not before the next frame");
        for (const fn of frames.splice(0)) fn();
        assert.deepEqual(touched, ["row set --aui-swipe-restyle", "row remove --aui-swipe-restyle",
            "above set --aui-swipe-restyle", "above remove --aui-swipe-restyle"]);
        assert.equal(row.style["--aui-swipe-restyle"], undefined, "nothing is left on the row");
    } finally {
        globalThis.requestAnimationFrame = saved;
    }
});
