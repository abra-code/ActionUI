// Tests for the safe-area modifiers (src/Helpers/SafeAreaModifier.js) - the web side of
// SwiftUI's .ignoresSafeArea / .safeAreaInset. Covers the negative-env() ignoresSafeArea margins
// and the safeAreaInset wrapper (a stack of the content and the inset view along the edge, as SwiftUI lays them out).

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeElement, makeLogger } from "./dom-stub.mjs";
import { applyIgnoresSafeArea, wrapWithSafeAreaInset } from "../src/Helpers/SafeAreaModifier.js";
import { ActionUIElement } from "../src/Common/ActionUIElement.js";

before(async () => {
    installDom();
    await import("../src/ActionUI.js");
});

test("ignoresSafeArea: true sets negative env() margins on all edges", () => {
    installDom();
    const node = makeElement("div");
    applyIgnoresSafeArea(node, { ignoresSafeArea: true });
    assert.match(node.style["margin-top"], /-1 \* env\(safe-area-inset-top\)/);
    assert.match(node.style["margin-bottom"], /env\(safe-area-inset-bottom\)/);
    assert.match(node.style["margin-left"], /env\(safe-area-inset-left\)/);
});

test("ignoresSafeArea: an object narrows to the given edges", () => {
    installDom();
    const node = makeElement("div");
    applyIgnoresSafeArea(node, { ignoresSafeArea: { edges: "bottom" } });
    assert.match(node.style["margin-bottom"], /env\(safe-area-inset-bottom\)/);
    assert.equal(node.style["margin-top"] ?? "", "");
});

test("ignoresSafeArea: absent or false is a no-op", () => {
    installDom();
    const node = makeElement("div");
    applyIgnoresSafeArea(node, {});
    applyIgnoresSafeArea(node, { ignoresSafeArea: false });
    assert.equal(node.style["margin-bottom"] ?? "", "");
});

function wired(raw) {
    installDom();
    const logger = makeLogger();
    const element = ActionUIElement.fromObject({ type: "ScrollView", id: 1, ...raw }, logger);
    const node = makeElement("div");
    node.dataset.auiId = "1";
    const built = [];
    const ctx = { logger, build: (el) => { built.push(el); const m = makeElement("div"); m.dataset.auiId = String(el.id); return m; } };
    const wrapped = wrapWithSafeAreaInset(node, element, element.properties, ctx);
    return { node, wrapped, built };
}

test("safeAreaInset: a bottom bar and the content make a vertical stack, the bar last, 8 apart", () => {
    const { node, wrapped, built } = wired({
        safeAreaInset: { type: "Text", id: 2, properties: { safeAreaEdge: "bottom", text: "Bar" } },
    });
    assert.notEqual(wrapped, node, "node is wrapped");
    const classes = wrapped.className.split(" ");
    for (const name of ["aui-stack", "aui-vstack", "aui-safe-area-inset"]) assert.ok(classes.includes(name), name);
    assert.equal(wrapped.dataset.auiAxis, "vertical");
    assert.equal(wrapped.style.gap, "8px", "SwiftUI's default safeAreaSpacing");
    assert.deepEqual(wrapped.children.map((c) => c.dataset.auiId), ["1", "2"], "bottom edge -> bar after the content");
    assert.equal(built.length, 1);
    assert.match(wrapped.children[1].style["margin-bottom"], /env\(safe-area-inset-bottom\)/, "the bar clears the home indicator");
    assert.ok(wrapped.auiPass, "the stack pass ran, so the parent learns where it fills");
});

test("safeAreaInset: a leading edge lays out as a row with the bar first", () => {
    const { wrapped } = wired({
        safeAreaInset: { type: "Text", id: 2, properties: { safeAreaEdge: "leading", text: "Rail" } },
    });
    assert.ok(wrapped.className.split(" ").includes("aui-hstack"));
    assert.deepEqual(wrapped.children.map((c) => c.dataset.auiId), ["2", "1"], "leading -> bar first");
});

test("safeAreaInset: safeAreaSpacing and safeAreaAlignment", () => {
    const spaced = wired({ safeAreaInset: { type: "Text", id: 2, properties: { safeAreaSpacing: 0, safeAreaAlignment: "trailing" } } }).wrapped;
    assert.equal(spaced.style.gap, "0px");
    assert.ok(spaced.children[1].classList.contains("aui-safe-area-end"));
    const rail = wired({ safeAreaInset: { type: "Text", id: 2, properties: { safeAreaEdge: "trailing", safeAreaAlignment: "top" } } }).wrapped;
    assert.ok(rail.children[1].classList.contains("aui-safe-area-start"));
    // An alignment of the other axis is center, as View+SwiftUI.swift resolves it; a wrong spacing is the default.
    const other = wired({ safeAreaInset: { type: "Text", id: 2, properties: { safeAreaAlignment: "top", safeAreaSpacing: "wide" } } }).wrapped;
    assert.ok(!other.children[1].classList.contains("aui-safe-area-start"));
    assert.equal(other.style.gap, "8px");
});

test("safeAreaInset: an inset view that ignores the safe area keeps its margin on that edge", () => {
    installDom();
    const logger = makeLogger();
    const element = ActionUIElement.fromObject({ type: "ScrollView", id: 1,
        safeAreaInset: { type: "Text", id: 2, properties: { text: "Bar" } } }, logger);
    const ctx = { logger, build: () => { const m = makeElement("div"); applyIgnoresSafeArea(m, { ignoresSafeArea: true }); return m; } };
    const wrapped = wrapWithSafeAreaInset(makeElement("div"), element, element.properties, ctx);
    assert.match(wrapped.children[1].style["margin-bottom"], /-1 \* env/);
});

test("safeAreaInset: no subview is a no-op (returns the node)", () => {
    const { node, wrapped } = wired({});
    assert.equal(wrapped, node);
});
