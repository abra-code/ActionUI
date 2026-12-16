// Tests for the style of a Toggle with no style of its own (Toggle.js): the platform's default, as ActionUI's SwiftUI
// Toggle takes it, a checkbox on a desktop width as on macOS (measured on macOS 27: 39 x 16) and a switch on a compact
// width as on iOS, its title then drawn first (theme.css).

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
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
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx);
}

const classesOf = (wrapper) => ["aui-toggle-checkbox", "aui-toggle-switch", "aui-toggle-default"].filter((name) => wrapper.classList.contains(name));

test("a Toggle with no style is a checkbox on a desktop width, its box first", () => {
    installDom();
    const toggle = build({ type: "Toggle", id: 1, properties: { title: "On" } });
    assert.deepEqual(classesOf(toggle), ["aui-toggle-checkbox", "aui-toggle-default"]);
    assert.ok(toggle.children[2].classList.contains("aui-toggle-title"));
});

test("a Toggle with no style is a switch on a compact width, its title drawn first", () => {
    const dom = installDom();
    dom.setViewportWidth(390);
    const toggle = build({ type: "Toggle", id: 1, properties: { title: "On" } });
    assert.deepEqual(classesOf(toggle), ["aui-toggle-switch", "aui-toggle-default"]);
    const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
    assert.match(css, /\.aui-toggle-default\.aui-toggle-switch \.aui-toggle-title \{ order: -1; \}/);
});

// The checkbox style is macOS only: ActionUI applies no style for it elsewhere, so iOS draws a switch (Toggle.swift; the
// Toggle demo on iOS 27.2). It follows the width as a Toggle with no style does.
test("a checkbox Toggle is a checkbox on a desktop width and a switch on a compact width", () => {
    installDom();
    const desktop = build({ type: "Toggle", id: 1, properties: { title: "On", style: "checkbox" } });
    assert.deepEqual(classesOf(desktop), ["aui-toggle-checkbox", "aui-toggle-default"]);
    const dom = installDom();
    dom.setViewportWidth(390);
    const phone = build({ type: "Toggle", id: 1, properties: { title: "On", style: "checkbox" } });
    assert.deepEqual(classesOf(phone), ["aui-toggle-switch", "aui-toggle-default"]);
});

test("a Toggle with a style keeps it at any width", () => {
    installDom();
    const toggle = build({ type: "Toggle", id: 1, properties: { title: "On", style: "switch" } });
    assert.deepEqual(classesOf(toggle), ["aui-toggle-switch"]);
    assert.ok(toggle.children[0].classList.contains("aui-toggle-title"));
});
