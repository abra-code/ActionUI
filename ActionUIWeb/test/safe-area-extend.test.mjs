// Tests for a view that ignores the safe area inside a safeAreaInset's content (SafeAreaModifier.js), as SwiftUI lays
// it out (measured on macOS, the ignoressafearea-* fixtures): a background, an overlay or a child at the inset's edge
// that fills along the edge's axis extends under the inset view and the spacing (--aui-inset-extent-<edge>); a layer's
// view of fixed size moves under a top or leading inset when aligned to that edge; otherwise it stays where it is, as
// does a view away from the edge.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeElement, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, Window, Application;
const stubObserver = () => { globalThis.ResizeObserver ??= class { observe() {} disconnect() {} }; };

before(async () => {
    installDom();
    stubObserver();
    ({ Window, Application } = await import("../src/ActionUI.js")); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => { installDom(); stubObserver(); });

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx);
}

function find(node, predicate) {
    if (predicate(node)) return node;
    for (const child of node.children ?? []) {
        const found = find(child, predicate);
        if (found) return found;
    }
    return null;
}

const bar = { type: "Color", id: 3, properties: { color: "blue", frame: { width: 20, height: 20 } } };

test("a filling background that ignores the safe area reaches under a bottom inset", () => {
    const root = build({ type: "Color", id: 2, properties: { color: "clear", frame: { width: 100, height: 50 } },
        background: { type: "Color", id: 4, properties: { color: "green", ignoresSafeArea: true } }, safeAreaInset: bar });
    const layer = find(root, (n) => n.classList?.contains("aui-deco-background"));
    assert.equal(layer.style.bottom, "calc(-1 * var(--aui-inset-extent-bottom, 0px))");
    assert.equal(layer.style.top ?? "", "", "only the inset's edge");
});

test("a fixed-size background stays where it is", () => {
    const root = build({ type: "Color", id: 2, properties: { color: "clear", frame: { width: 100, height: 50 } },
        background: { type: "Color", id: 4, properties: { color: "green", frame: { width: 40, height: 30 }, ignoresSafeArea: true } }, safeAreaInset: bar });
    const layer = find(root, (n) => n.classList?.contains("aui-deco-background"));
    assert.ok(!layer.style.bottom, "not moved");
});

// Measured on macOS: ignoressafearea-fixed-at-edges, -fixed-centered, -fixed-bottom, and a top-aligned background
// under a top inset moving to the inset's top while a trailing-aligned one under a trailing inset stays.
test("a fixed-size layer view aligned to a top or leading inset's edge moves under the inset, and only then", () => {
    const fixed = (alignment, edge) => build({ type: "Color", id: 2,
        properties: { color: "clear", frame: { width: 100, height: 50 }, backgroundAlignment: alignment },
        background: { type: "Color", id: 4, properties: { color: "green", frame: { width: 40, height: 30 }, ignoresSafeArea: true } },
        safeAreaInset: { ...bar, properties: { ...bar.properties, safeAreaEdge: edge } } });
    const layerOf = (root) => find(root, (n) => n.classList?.contains("aui-deco-background"));
    assert.equal(layerOf(fixed("leading", "leading")).style.left, "calc(-1 * var(--aui-inset-extent-left, 0px))");
    assert.equal(layerOf(fixed("top", "top")).style.top, "calc(-1 * var(--aui-inset-extent-top, 0px))");
    assert.ok(!layerOf(fixed("center", "leading")).style.left, "a centered one stays");
    assert.ok(!layerOf(fixed("trailing", "trailing")).style.right, "a trailing one stays");
    assert.ok(!layerOf(fixed("bottom", "bottom")).style.bottom, "a bottom one stays");
});

// Measured on macOS: in an HStack under a top inset, a 50 x 20 view beside a 50 x 50 one is centered away from the
// edge, so its top-aligned fixed background stays; a child that fills the height reaches the edge and moves it.
test("a fixed-size layer view moves only when its view reaches the edge of a stack across it", () => {
    const across = (childFrame) => build({ type: "HStack", id: 7, properties: { spacing: 0 }, children: [
        { type: "Color", id: 9, properties: { color: "gray", frame: { width: 50, height: 50 } } },
        { type: "Color", id: 2, properties: { color: "clear", frame: childFrame, backgroundAlignment: "top" },
            background: { type: "Color", id: 4, properties: { color: "green", frame: { width: 40, height: 10 }, ignoresSafeArea: true } } }],
        safeAreaInset: { ...bar, properties: { ...bar.properties, safeAreaEdge: "top" } } });
    const layerOf = (root) => find(root, (n) => n.classList?.contains("aui-deco-background"));
    assert.ok(!layerOf(across({ width: 50, height: 20 })).style.top, "a shorter centered view's stays");
    assert.equal(layerOf(across({ width: 50 })).style.top, "calc(-1 * var(--aui-inset-extent-top, 0px))");
});

test("only the stack child at the inset's edge extends", () => {
    const root = build({ type: "VStack", id: 2, children: [
        { type: "Color", id: 5, properties: { color: "red", ignoresSafeArea: true } },
        { type: "Color", id: 6, properties: { color: "green", ignoresSafeArea: true } },
    ], safeAreaInset: bar });
    const first = find(root, (n) => n.dataset?.auiId === "5");
    const last = find(root, (n) => n.dataset?.auiId === "6");
    assert.match(last.style["margin-bottom"], /var\(--aui-inset-extent-bottom, 0px\)/);
    assert.doesNotMatch(first.style["margin-bottom"], /aui-inset-extent/);
});

test("a view that extends takes what it holds with it: a decorated view or a stack's child does not extend again", () => {
    const decorated = build({ type: "VStack", id: 2, children: [
        { type: "Color", id: 5, properties: { color: "red", ignoresSafeArea: true }, overlay: { type: "Text", id: 6, properties: { text: "x" } } },
    ], safeAreaInset: bar });
    const color = find(decorated, (n) => n.dataset?.auiId === "5");
    const wrapper = find(decorated, (n) => n.classList?.contains("aui-decorated"));
    assert.equal(wrapper.style["margin-bottom"], "calc(-1 * var(--aui-inset-extent-bottom, 0px))");
    assert.doesNotMatch(color.style["margin-bottom"], /aui-inset-extent/, "the view fills its extended wrapper");

    const nested = build({ type: "VStack", id: 2, children: [
        { type: "VStack", id: 4, properties: { ignoresSafeArea: true }, children: [
            { type: "Color", id: 5, properties: { color: "red", ignoresSafeArea: true } }] },
    ], safeAreaInset: bar });
    assert.match(find(nested, (n) => n.dataset?.auiId === "4").style["margin-bottom"], /aui-inset-extent-bottom/);
    assert.doesNotMatch(find(nested, (n) => n.dataset?.auiId === "5").style["margin-bottom"], /aui-inset-extent/);
});

test("each edge has its own extent, so an inner inset on another edge does not hide the outer one", () => {
    const root = build({ type: "VStack", id: 2, children: [
        { type: "Color", id: 5, properties: { color: "red", ignoresSafeArea: true },
            safeAreaInset: { type: "Color", id: 7, properties: { color: "blue", safeAreaEdge: "top", frame: { width: 50, height: 50 } } } },
    ], safeAreaInset: bar });
    const color = find(root, (n) => n.dataset?.auiId === "5");
    assert.match(color.style["margin-bottom"], /var\(--aui-inset-extent-bottom, 0px\)/);
    assert.match(color.style["margin-top"], /var\(--aui-inset-extent-top, 0px\)/);
    const wrappers = [];
    find(root, (n) => { if (n.classList?.contains("aui-safe-area-inset")) wrappers.push(n); return false; });
    assert.deepEqual(wrappers.map((w) => [w.style.getPropertyValue("--aui-inset-extent-bottom"), w.style.getPropertyValue("--aui-inset-extent-top")]),
        [["28px", ""], ["", "58px"]]);
});

test("a child inserted after the extended one takes the extension over", () => {
    const win = Window.fromJSON({ type: "VStack", id: 9, children: [
        { type: "VStack", id: 1, children: [{ type: "Color", id: 5, properties: { color: "red", ignoresSafeArea: true } }], safeAreaInset: bar },
    ] }, undefined, makeLogger());
    const mount = makeElement();
    new Application({ name: "T" }).presentWindow(win, mount);
    // The stub's querySelector does not match data-aui-id below the root.
    win.model.findNode = (id) => find(mount, (n) => n.dataset?.auiId === String(id));
    const first = find(mount, (n) => n.dataset?.auiId === "5");
    assert.match(first.style["margin-bottom"], /aui-inset-extent-bottom/);
    win.insertElement(1, { type: "Color", id: 6, properties: { color: "green", ignoresSafeArea: true } });
    const added = find(mount, (n) => n.dataset?.auiId === "6");
    assert.equal(first.style["margin-bottom"], "calc(-1 * env(safe-area-inset-bottom))", "back to the safe area alone");
    assert.match(added.style["margin-bottom"], /aui-inset-extent-bottom/);
    win.removeElement(6);
    assert.match(first.style["margin-bottom"], /aui-inset-extent-bottom/, "the edge child again");
});
