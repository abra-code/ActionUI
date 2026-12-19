// Tests for the ScrollView layout on the web renderer (ScrollView.js, ModifierResolver.markScrollContent, theme.css).

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeLogger } from "./dom-stub.mjs";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

let buildElementView, ActionUIModel, ActionUIElement, refreshExpansion;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ refreshExpansion } = await import("../src/Common/ModifierResolver.js"));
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

// A ScrollView (ScrollView.js, ModifierResolver.markScrollContent, theme.css): it fills along its axis with an equal
// share of its stack, takes its content's size across unless the content fills that way, and places its content at
// the start, centered across; a Color in it takes its ideal length, 10 (measured on macOS: the scrollview-* fixtures).
test("a ScrollView fills across only when its content does, and places its content", () => {
    const hugging = build({ type: "ScrollView", id: 1, content: { type: "Color", id: 2, properties: { color: "red", frame: { width: 100, height: 50 } } } });
    assert.ok(hugging.classList.contains("aui-scroll-vertical"));
    assert.ok(hugging.classList.contains("aui-expands-h") && !hugging.classList.contains("aui-expands-w"));
    const filling = build({ type: "ScrollView", id: 1, content: { type: "Color", id: 2, properties: { color: "red", frame: { height: 50 } } } });
    assert.ok(filling.classList.contains("aui-expands-w"), "content that fills the width");
    const horizontal = build({ type: "ScrollView", id: 1, properties: { axis: "horizontal" }, content: { type: "Color", id: 2, properties: { color: "red" } } });
    assert.ok(horizontal.classList.contains("aui-scroll-horizontal") && horizontal.classList.contains("aui-expands-w") && horizontal.classList.contains("aui-expands-h"));
    // So does its frame box (a frame or padding on it): the box grew to the content and pushed the window past the screen.
    assert.match(css, /\.aui-vstack > :is\(\.aui-scroll-vertical, :is\(\.aui-frame-box, \.aui-scroll-reader\)\.aui-expands-h:where\(:has\(> \.aui-scroll-vertical, > \.aui-scroll-reader > \.aui-scroll-vertical\)\)\):not\(\.aui-scroll:not\(\.aui-scroll-horizontal\) \*, :is\(\.aui-modal, \.aui-popover-panel\) \*\),[^{]*\{ flex-basis: 0; \}/);
    assert.match(css, /\.aui-scroll-vertical \{ display: flex; flex-direction: column; align-items: safe center; \}/);
    assert.match(css, /\.aui-scroll-vertical \.aui-shape:not\(\[style\*="height"\]\):not\(\.aui-deco \.aui-shape, \.aui-scroll-vertical \[style\*="height"\] \.aui-shape\) \{ min-height: 10px; \}/);
});

// A view inserted into or removed from the content at run time changes whether it fills across, so the ScrollView's
// mark follows (refreshExpansion runs markScrollContent again), as it would had the content been built that way.
// (The stub's querySelector finds nothing, so the model cannot insert below the root: the node is placed by hand.)
test("an insertion at run time updates whether a ScrollView fills across", () => {
    const scroll = build({ type: "ScrollView", id: 1, content: { type: "VStack", id: 2, children: [
        { type: "Color", id: 3, properties: { color: "red", frame: { width: 100, height: 50 } } }] } });
    const stack = scroll.children[0];
    assert.ok(stack.classList.contains("aui-vstack") && !scroll.classList.contains("aui-expands-w"));
    const row = build({ type: "Color", id: 4, properties: { color: "blue", frame: { height: 50 } } });
    stack.appendChild(row);
    refreshExpansion(stack);
    assert.ok(scroll.classList.contains("aui-expands-w"), "a row that fills the width");
    row.remove();
    refreshExpansion(stack);
    assert.ok(!scroll.classList.contains("aui-expands-w"), "the filling row removed");
});

// A ScrollViewReader takes the marks of the ScrollView it holds, so in a frame it still fills its stack and scrolls:
// it grew to its content and pushed the window past the screen (the ScrollViewReader demo, 200 wide).
test("a ScrollViewReader takes the expansion of its ScrollView, and so does its frame box", () => {
    const node = build({ type: "VStack", id: 1, children: [
        { type: "ScrollViewReader", id: 2, properties: { frame: { width: 200 } },
          content: { type: "ScrollView", id: 3, content: { type: "Text", id: 4, properties: { text: "Long" } } } }] });
    const box = node.children[0];
    const reader = box.classList.contains("aui-scroll-reader") ? box : box.children[0];
    assert.ok(reader.classList.contains("aui-scroll-reader"));
    assert.ok(reader.classList.contains("aui-expands-h"), "the reader expands as its ScrollView does");
    assert.ok(box.classList.contains("aui-expands-h"), "and so does the frame box around it");
    // Its view fills it from its content length, not 0: a reader sized by its content (a Form row, a VStack in a
    // vertical ScrollView) was 0 tall.
    assert.match(css, /\.aui-scroll-reader > :is\(\.aui-scroll-vertical, \.aui-expands-h, \.aui-cap-height\) \{ flex: 1 1 auto; min-height: 0; \}/);
});
