// Tests for a lazy stack's children on the web renderer (ModifierResolver.markExpansion, theme.css), as SwiftUI lays
// them out (measured on macOS: lazyvstack-expanding-child): a child that fills along the stack's axis takes its ideal
// length (a Color is 10) and does not make the lazy stack fill.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeLogger } from "./dom-stub.mjs";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
let buildElementView, ActionUIModel, ActionUIElement;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => installDom());

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx);
}

test("a filling child does not make a lazy stack fill along its axis", () => {
    const lazy = build({ type: "LazyVStack", id: 1, children: [{ type: "Color", id: 2, properties: { color: "red" } }] });
    assert.ok(!lazy.classList.contains("aui-expands-h"), "a LazyVStack does not grow");
    const stack = build({ type: "VStack", id: 1, children: [{ type: "Color", id: 2, properties: { color: "red" } }] });
    assert.ok(stack.classList.contains("aui-expands-h"), "a VStack still does");
    const horizontal = build({ type: "LazyHStack", id: 1, children: [{ type: "Color", id: 2, properties: { color: "red" } }] });
    assert.ok(!horizontal.classList.contains("aui-expands-w"));
});

test("a lazy stack's filling child takes its ideal length", () => {
    assert.match(css, /\.aui-lazyvstack\.aui-lazyvstack > \.aui-group > :is\(\.aui-expands-h, \.aui-fill-height, \.aui-cap-height, \.aui-shape:not\(\[style\*="height"\]\)\) \{ flex-grow: 0; flex-basis: auto; \}/);
    assert.match(css, /\.aui-lazyhstack\.aui-lazyhstack > \.aui-group > :is\(\.aui-expands-w, \.aui-fill-width, \.aui-cap-width, \.aui-shape:not\(\[style\*="width"\]\)\) \{ flex-grow: 0; flex-basis: auto; \}/);
    assert.match(css, /\.aui-lazyvstack \.aui-shape:not\(\[style\*="height"\]\):not\([^)]*\) \{ min-height: 10px; \}/);
});

test("a capped Color in a lazy stack takes 10, not 0 (measured on macOS: a maxHeight 50 frame)", () => {
    // The cap box has a 0 basis in a stack (it grows to its cap) and the Color in it has no length of its own, so
    // without these it is 0 long in a lazy stack sized by its content.
    assert.match(css, /\.aui-lazyvstack\.aui-lazyvstack > \.aui-group > \.aui-cap-height:has\(> \.aui-shape:not\(\[style\*="height"\]\)\) \{ height: 10px; \}/);
    assert.match(css, /\.aui-lazyhstack\.aui-lazyhstack > \.aui-group > \.aui-cap-width:has\(> \.aui-shape:not\(\[style\*="width"\]\)\) \{ width: 10px; \}/);
});
