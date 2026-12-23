// Tests for the Spacer edges of a nested stack on the web renderer (markSpacerEdges in ModifierResolver.js,
// theme.css): SwiftUI puts no spacing next to a Spacer, and a stack's edge along its axis is its first (last)
// view's, so an HStack whose first view is a Spacer gets none before it in an HStack given no spacing (measured on
// macOS and iOS: hstack-nested-spacer-leading-edge, hstack-nested-spacer-trailing-edge,
// hstack-spacer-only-stack-no-spacing). Padding or a frame hides the edge; a background keeps it.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeElement, makeLogger } from "./dom-stub.mjs";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

let buildElementView, ActionUIModel, ActionUIElement, Window, Application;

before(async () => {
    installDom();
    ({ Window, Application } = await import("../src/ActionUI.js")); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => { installDom(); });

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx);
}

const color = (id, properties = {}) => ({ type: "Color", id, properties: { color: "red", ...properties } });
const spacer = (id) => ({ type: "Spacer", id, properties: { minLength: 0 } });
const marks = (node) => ["aui-spacer-leading", "aui-spacer-trailing", "aui-spacer-top", "aui-spacer-bottom"]
    .filter((name) => node.classList.contains(name));

test("an HStack's Spacer edges: first view, last view, or both", () => {
    assert.deepEqual(marks(build({ type: "HStack", id: 1, children: [spacer(2), color(3)] })), ["aui-spacer-leading"]);
    assert.deepEqual(marks(build({ type: "HStack", id: 1, children: [color(3), spacer(2)] })), ["aui-spacer-trailing"]);
    assert.deepEqual(marks(build({ type: "HStack", id: 1, children: [spacer(2)] })),
        ["aui-spacer-leading", "aui-spacer-trailing"]);
    assert.deepEqual(marks(build({ type: "HStack", id: 1, children: [color(3)] })), []);
    assert.deepEqual(marks(build({ type: "HStack", id: 1, children: [] })), []);
});

test("a VStack's Spacer edges are along its own axis only", () => {
    assert.deepEqual(marks(build({ type: "VStack", id: 1, children: [spacer(2)] })), ["aui-spacer-top", "aui-spacer-bottom"]);
});

test("the edge passes up through a nested stack and a Group, and past an EmptyView", () => {
    const nested = { type: "HStack", id: 2, children: [spacer(3), color(4)] };
    assert.deepEqual(marks(build({ type: "HStack", id: 1, children: [nested, color(5)] })), ["aui-spacer-leading"]);
    const grouped = { type: "Group", id: 2, children: [spacer(3)] };
    assert.deepEqual(marks(build({ type: "HStack", id: 1, children: [grouped, color(5)] })), ["aui-spacer-leading"]);
    const empty = { type: "EmptyView", id: 2 };
    assert.deepEqual(marks(build({ type: "HStack", id: 1, children: [empty, spacer(3), color(4)] })), ["aui-spacer-leading"]);
    // A VStack's Spacer is no HStack edge (hstack-vstack-spacer-gets-spacing).
    const column = { type: "VStack", id: 2, children: [spacer(3)] };
    assert.deepEqual(marks(build({ type: "HStack", id: 1, children: [column, color(5)] })), []);
});

test("padding or a frame hides the edge; a background keeps it", () => {
    const children = [spacer(2), color(3)];
    for (const properties of [{ padding: 4 }, { frame: { width: 50 } }]) {
        const outer = build({ type: "HStack", id: 1, properties, children });
        assert.ok(outer.classList.contains("aui-frame-box"), JSON.stringify(properties));
        assert.deepEqual(marks(outer), [], JSON.stringify(properties));
    }
    assert.deepEqual(marks(build({ type: "HStack", id: 1, properties: { background: "#FFFF00" }, children })),
        ["aui-spacer-leading"]);
    // A view background puts a decoration wrapper in the stack's place, which carries the mark.
    const decorated = build({ type: "HStack", id: 1, background: color(9), children });
    assert.ok(decorated.auiCarrier, "the decoration wrapper");
    assert.deepEqual(marks(decorated), ["aui-spacer-leading"]);
});

test("a lazy stack is not marked", () => {
    assert.deepEqual(marks(build({ type: "LazyHStack", id: 1, children: [spacer(2)] })), []);
});

test("an insertion at run time updates the marks", () => {
    const win = Window.fromJSON({ type: "HStack", id: 1, children: [spacer(2)] }, undefined, makeLogger());
    const mount = makeElement();
    new Application({ name: "T" }).presentWindow(win, mount);
    const stack = (function find(node) {
        if (node?.dataset?.auiId === "1") return node;
        for (const child of node?.children ?? []) {
            const found = find(child);
            if (found) return found;
        }
        return null;
    })(mount);
    assert.deepEqual(marks(stack), ["aui-spacer-leading", "aui-spacer-trailing"]);
    win.insertElement(1, color(3));
    assert.deepEqual(marks(stack), ["aui-spacer-leading"]);
});

test("the default spacing cancels the gap on a marked side, once between two", () => {
    assert.match(css, /\.aui-hstack\.aui-default-spacing > :is\(\.aui-spacer, \.aui-spacer-trailing\) \+ :is\(\.aui-spacer, \.aui-spacer-leading\),/);
    assert.match(css, /\.aui-vstack\.aui-default-spacing > :is\(\.aui-spacer, \.aui-spacer-top\),[^{]*\{ margin-block-start: -8px; \}/);
});

test("a framed Spacer, also one framed through its Group, is a Spacer edge on every side", () => {
    const all = ["aui-spacer-leading", "aui-spacer-trailing", "aui-spacer-top", "aui-spacer-bottom"];
    assert.deepEqual(marks(build({ type: "Spacer", id: 1, properties: { frame: { width: 50 } } })), all);
    // A Group's frame goes on each child (Group.js), so each child's box is marked on its own.
    const group = build({ type: "Group", id: 1, properties: { frame: { width: 50 } }, children: [spacer(2)] });
    assert.deepEqual(marks(group), [], "the Group has no box of its own");
    assert.deepEqual(marks(group.children[0]), all);
    const mixed = build({ type: "Group", id: 1, properties: { frame: { width: 50 } }, children: [spacer(2), color(3)] });
    assert.deepEqual(marks(mixed.children[0]), all);
    assert.deepEqual(marks(mixed.children[1]), [], "the other view's box is not");
    const withEmpty = build({ type: "Group", id: 1, properties: { frame: { width: 50 } }, children: [spacer(2), { type: "EmptyView", id: 3 }] });
    assert.deepEqual(marks(withEmpty.children[0]), all);
    assert.ok(withEmpty.children[1].classList.contains("aui-wraps-empty"), "a framed EmptyView stays empty");
    const padded = build({ type: "Spacer", id: 1, properties: { padding: 4, frame: { width: 50 } } });
    assert.deepEqual(marks(padded), [], "padding gives a Spacer the default spacing again");
});

test("a stack's known length counts no gap beside a framed Spacer", () => {
    const children = [color(2, { frame: { width: 20, height: 10 } }), { type: "Spacer", id: 3, properties: { frame: { width: 50 } } },
        color(4, { frame: { width: 30, height: 10 } })];
    assert.deepEqual(build({ type: "HStack", id: 1, children }).auiExtent.w, { kind: "fixed", value: 100 });
    assert.deepEqual(build({ type: "HStack", id: 1, properties: { spacing: 4 }, children }).auiExtent.w,
        { kind: "fixed", value: 108 }, "a given spacing goes between every two");
    const plain = [color(2, { frame: { width: 20, height: 10 } }), color(4, { frame: { width: 30, height: 10 } })];
    assert.deepEqual(build({ type: "HStack", id: 1, children: plain }).auiExtent.w, { kind: "fixed", value: 58 });
});

// A ZStack holding only a Spacer takes the Spacer's minimum length where nothing makes it fill (theme.css; measured on
// macOS: zstack-spacer-in-scrollview gives it 8 in a ScrollView).
test("a ZStack's only Spacer keeps its minimum length", () => {
    assert.match(css, /\.aui-zstack > \.aui-spacer:only-child \{ min-width: var\(--aui-spacer-min, 8px\); min-height: var\(--aui-spacer-min, 8px\); \}/);
});

// A sheet, an alert, a popover or a toast is appended to the window's root view after its views (aui-overlay, out of
// flow), so a Spacer that ends a root stack is no longer :last-child; the rule that takes its gap away must skip them.
test("a Spacer that ends a stack takes no gap after it even with an overlay appended", () => {
    assert.match(css, /\.aui-vstack\.aui-default-spacing > :is\(\.aui-spacer, \.aui-spacer-bottom\):nth-last-child\(1 of :not\(\.aui-overlay, \.aui-empty, \.aui-wraps-empty, \.aui-collapsed\)\) \{ margin-block-end: 0; \}/);
    assert.match(css, /\.aui-hstack\.aui-default-spacing > :is\(\.aui-spacer, \.aui-spacer-trailing\):nth-last-child\(1 of :not\(\.aui-overlay, \.aui-empty, \.aui-wraps-empty, \.aui-collapsed\)\) \{ margin-inline-end: 0; \}/);
    // An EmptyView before a Spacer (display: none, framed or not) takes no gap either, so the Spacer still starts the stack.
    assert.match(css, /\.aui-vstack\.aui-default-spacing > :is\(\.aui-spacer, \.aui-spacer-top\):nth-child\(1 of :not\(\.aui-empty, \.aui-wraps-empty, \.aui-collapsed\)\),/);
    assert.match(css, /\.aui-hstack\.aui-default-spacing > :is\(\.aui-spacer, \.aui-spacer-leading\):nth-child\(1 of :not\(\.aui-empty, \.aui-wraps-empty, \.aui-collapsed\)\),/);
});
