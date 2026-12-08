// Tests for the GeometryReader layout on the web renderer (GeometryReader.js, theme.css), as SwiftUI lays it out
// (measured on macOS, the geometry-* fixtures): content that fills a way fills the reader that way, fixed content
// keeps the reader's alignment, the reader takes an equal share of its stack, and in a ScrollView its ideal 10.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeLogger } from "./dom-stub.mjs";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

let buildElementView, ActionUIModel, ActionUIElement, refreshExpansion;

before(async () => {
    installDom();
    globalThis.ResizeObserver ??= class { observe() {} disconnect() {} };
    await import("../src/ActionUI.js"); // registers every view
    ({ refreshExpansion } = await import("../src/Common/ModifierResolver.js"));
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => { installDom(); globalThis.ResizeObserver ??= class { observe() {} disconnect() {} }; });

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx);
}

test("content that fills a way fills the reader that way; fixed content keeps the alignment", () => {
    const filling = build({ type: "GeometryReader", id: 1, content: { type: "Color", id: 2, properties: { color: "red", frame: { height: 50 } } } });
    const child = filling.children[0];
    assert.equal(child.style.justifySelf, "stretch", "fills the width");
    assert.notEqual(child.style.alignSelf, "stretch", "keeps its height");
    const fixed = build({ type: "GeometryReader", id: 1, properties: { alignment: "center" }, content: { type: "Color", id: 2, properties: { color: "red", frame: { width: 100, height: 50 } } } });
    assert.notEqual(fixed.children[0].style.justifySelf, "stretch");
    assert.notEqual(fixed.children[0].style.alignSelf, "stretch");
});

test("an equal share of its stack, and its ideal 10 in a ScrollView", () => {
    assert.match(css, /\.aui-vstack > \.aui-geometry-reader:not\(\[style\*="height"\]\),[^{]*\{ flex-basis: 0; \}/);
    assert.match(css, /\.aui-hstack > \.aui-geometry-reader:not\(\[style\*="width"\]\),[^{]*\{ flex-basis: 0; \}/);
    assert.match(css, /\.aui-scroll-vertical \.aui-geometry-reader\.aui-expands-h \{ min-height: 10px; \}/);
});

// A frame's finite maxWidth grows to its cap (theme.css) and keeps the alignment, where a stretch would pin it to the
// leading edge (measured on macOS: a 200 x 50 cap in a centered 400 x 300 reader is at 100, 125).
test("content with a cap keeps the alignment", () => {
    const capped = build({ type: "GeometryReader", id: 1, properties: { alignment: "center" }, content: { type: "Color", id: 2, properties: { color: "red", frame: { maxWidth: 200, maxHeight: 50 } } } });
    const box = capped.children[0];
    assert.ok(box.classList.contains("aui-cap-width") && box.classList.contains("aui-cap-height"));
    assert.notEqual(box.style.justifySelf, "stretch");
    assert.notEqual(box.style.alignSelf, "stretch");
    assert.match(css, /\.aui-geometry-reader > \.aui-cap-width \{ width: 100%; \}/);
    assert.match(css, /\.aui-geometry-reader > \.aui-cap-height \{ height: 100%; \}/);
});

// A view inserted into or removed from the content at run time changes whether it fills, so the stretch follows
// (refreshExpansion runs markReaderContent again). (The node is placed by hand, as in scrollview-layout.test.mjs.)
test("an insertion at run time updates the stretch", () => {
    const reader = build({ type: "GeometryReader", id: 1, content: { type: "VStack", id: 2, children: [
        { type: "Color", id: 3, properties: { color: "red", frame: { width: 100, height: 50 } } }] } });
    const stack = reader.children[0];
    assert.notEqual(stack.style.justifySelf, "stretch");
    const row = build({ type: "Color", id: 4, properties: { color: "blue" } });
    stack.appendChild(row);
    refreshExpansion(stack);
    assert.equal(stack.style.justifySelf, "stretch", "a row that fills the width");
    assert.equal(stack.style.alignSelf, "stretch", "and the height");
    row.remove();
    refreshExpansion(stack);
    assert.notEqual(stack.style.justifySelf, "stretch", "the filling row removed");
    assert.notEqual(stack.style.alignSelf, "stretch");
});

// A reader with padding, or a frame that sets only the other dimension, sits in a frame box: the box takes the equal
// share (measured on macOS: 200 of 400 beside a Color for a reader padded 10 or framed 50 high in an HStack).
test("a framed or padded reader's box takes the equal share", () => {
    assert.match(css, /\.aui-vstack > :is\(\.aui-frame-box, \.aui-decorated\)\.aui-expands-h:has\(> \.aui-geometry-reader\):not\(\[style\*="height"\]\),[^{]*\{ flex-basis: 0; \}/);
    assert.match(css, /\.aui-hstack > :is\(\.aui-frame-box, \.aui-decorated\)\.aui-expands-w:has\(> \.aui-geometry-reader\):not\(\[style\*="width"\]\),[^{]*\{ flex-basis: 0; \}/);
});
