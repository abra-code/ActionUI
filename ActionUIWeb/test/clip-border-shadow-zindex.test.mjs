// Tests for the clipShape, border, shadow and zIndex modifiers on the web renderer
// (src/Common/ModifierResolver.js applyBoxPaint and applyShadow, src/Common/ActionUIRegistry.js),
// in the order SwiftUI applies them (View+SwiftUI.swift): the clip and the border on the view or
// its frame box, the shadow on its outermost decoration, the zIndex on the node its parent holds.

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement;
before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return { node: buildElementView(element, ctx), logger };
}
const text = (properties) => build({ type: "Text", id: 1, properties: { text: "A", ...properties } });

test("a clip shape rounds the view as SwiftUI clips it", () => {
    assert.equal(text({ clipShape: "capsule" }).node.style.borderRadius, "9999px");
    assert.ok(text({ clipShape: "capsule" }).node.classList.contains("aui-clip-shape"));
    assert.equal(text({ clipShape: "ellipse" }).node.style.borderRadius, "50%");
    assert.ok(text({ clipShape: "rectangle" }).node.classList.contains("aui-clip-shape"));
    assert.equal(text({ clipShape: { type: "roundedRectangle", cornerRadius: 20 } }).node.style.borderRadius, "20px");
    assert.equal(text({ clipShape: { type: "roundedRectangle", cornerRadiusX: 24, cornerRadiusY: 8 } }).node.style.borderRadius, "24px / 8px");
    assert.equal(text({ clipShape: "circle" }).node.style.clipPath, "circle(closest-side)");
});

test("a rectangle clip keeps the corner radius, as SwiftUI clips a rounded view to its rectangle", () => {
    const { node } = text({ cornerRadius: 12, clipShape: "rectangle" });
    assert.equal(node.style.borderRadius, "12px");
    assert.ok(node.classList.contains("aui-clip-shape"));
});

test("a clip shape on a ScrollView keeps it scrolling", () => {
    const { node } = build({ type: "ScrollView", id: 1, properties: { clipShape: "capsule", cornerRadius: 8 },
        children: [{ type: "Text", id: 2, properties: { text: "A" } }] });
    assert.equal(node.style.borderRadius, "9999px");
    assert.equal(node.style.overflowY, "auto");
    assert.ok(!node.style.overflow, "no overflow hidden over the scrolling axis");
});

test("a corner radius set at run time on a ScrollView keeps it scrolling", async () => {
    const { applyElementProperty } = await import("../src/Common/ModifierResolver.js");
    const { node, logger } = build({ type: "ScrollView", id: 1, children: [{ type: "Text", id: 2, properties: { text: "A" } }] });
    applyElementProperty(node, "cornerRadius", 8, logger);
    assert.equal(node.style.borderRadius, "8px");
    assert.equal(node.style.overflowY, "auto");
    assert.ok(!node.style.overflow, "the overflow shorthand would reset both axes and stop the scrolling");
    applyElementProperty(node, "cornerRadius", null, logger);
    assert.equal(node.style.overflowY, "auto", "clearing it keeps the scrolling too");
    assert.ok(!node.classList.contains("aui-clip-corners"));
});

test("a run-time corner radius leaves a rounded clip shape as it is", async () => {
    const { applyElementProperty } = await import("../src/Common/ModifierResolver.js");
    const { node, logger } = text({ clipShape: "capsule" });
    applyElementProperty(node, "cornerRadius", 4, logger);
    assert.equal(node.style.borderRadius, "9999px", "the clip shape keeps its radius, as when the view is built");
    applyElementProperty(node, "cornerRadius", null, logger);
    assert.equal(node.style.borderRadius, "9999px", "the capsule radius comes back");
    assert.ok(node.classList.contains("aui-clip-shape"), "and its clip stays");
});

test("the clip class yields to the overflow of a view that scrolls", async () => {
    const { readFileSync } = await import("node:fs");
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    assert.match(css, /\n:where\(\.aui-clip-corners, \.aui-clip-shape\)\s*\{\s*overflow:\s*hidden;?\s*\}/,
        "zero specificity: a phone List keeps its overflow-y auto under a corner radius");
});

test("an unknown clip shape clips nothing", () => {
    for (const shape of ["star", { type: "roundedRectangle" }, { type: "roundedRectangle", cornerRadiusX: 4 }, 3]) {
        const { node } = text({ clipShape: shape });
        assert.ok(!node.style.borderRadius, JSON.stringify(shape));
        assert.ok(!node.style.clipPath, JSON.stringify(shape));
    }
});

test("a clip shape with a frame clips the frame box, which holds the background", () => {
    const { node } = text({ clipShape: "capsule", background: "orange", padding: 8 });
    assert.equal(node.classList.contains("aui-frame-box") || node.className.includes("aui-frame-box"), true);
    assert.equal(node.style.borderRadius, "9999px");
});

test("a border is a line inside the edge of the view, black and 1 point when not given", () => {
    const plain = text({ border: {} }).node;
    assert.equal(plain.style.outline, "1px solid #000");
    assert.equal(plain.style.outlineOffset, "-1px");
    const red = text({ border: { color: "red", width: 2 } }).node;
    assert.match(red.style.outline, /^2px solid var\(--aui-color-red\)/);
    assert.equal(red.style.outlineOffset, "-2px");
});

test("a border with a field of the wrong type draws nothing", () => {
    assert.ok(!text({ border: { width: "2" } }).node.style.outline);
    assert.ok(!text({ border: { color: 5 } }).node.style.outline);
    assert.ok(!text({ border: "red" }).node.style.outline);
});

test("a shadow is a drop shadow, black at a third opacity when no color is named", () => {
    const { node } = text({ shadow: { radius: 5, y: 2 } });
    assert.equal(node.style.filter, "drop-shadow(0px 2px 5px rgba(0, 0, 0, 0.33))");
    assert.match(text({ shadow: { color: "red", radius: 3, x: 1, y: 1 } }).node.style.filter, /^drop-shadow\(1px 1px 3px var\(--aui-color-red\)/);
});

test("an empty or wrongly typed shadow draws nothing", () => {
    assert.ok(!text({ shadow: {} }).node.style.filter);
    assert.ok(!text({ shadow: { radius: "5" } }).node.style.filter);
    assert.ok(!text({ shadow: 5 }).node.style.filter);
});

test("a shadow goes around an overlay too, as SwiftUI applies it after the overlay", () => {
    const { node } = build({ type: "Text", id: 1, properties: { text: "A", shadow: { radius: 4 } },
        overlay: { type: "Text", id: 2, properties: { text: "B" } } });
    assert.match(node.style.filter, /^drop-shadow/, "the outermost wrapper has the shadow");
    const inner = [...node.children].find((child) => child.dataset?.auiId === "1");
    assert.ok(inner, "the view is inside the decoration wrapper");
    assert.ok(!inner.style.filter, "not a second shadow on the view");
});

test("a zIndex goes on the node the parent holds, and marks it for the parent to isolate", () => {
    const { node } = build({ type: "ZStack", id: 1, children: [
        { type: "Capsule", id: 2, properties: { fill: "green", zIndex: 2, frame: { width: 60, height: 40 } } },
        { type: "Circle", id: 3, properties: { fill: "red", zIndex: 1 } },
        { type: "Rectangle", id: 4, properties: { fill: "blue" } },
    ] });
    const [first, second, third] = node.children;
    assert.equal(first.style.zIndex, "2");
    assert.ok(first.classList.contains("aui-zindexed"));
    assert.equal(second.style.zIndex, "1");
    assert.ok(!third.style.zIndex);
    assert.ok(!third.classList.contains("aui-zindexed"));
});

test("a color that does not resolve falls back as on Apple: black for a border, the default for a shadow", () => {
    assert.equal(text({ border: { color: "chartreuse" } }).node.style.outline, "1px solid #000");
    assert.equal(text({ shadow: { color: "chartreuse", radius: 2 } }).node.style.filter, "drop-shadow(0px 0px 2px rgba(0, 0, 0, 0.33))");
});
