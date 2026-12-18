// Tests for the control size of a menu Picker (Picker.js, theme.css): on a desktop the popup takes the macOS sizes
// (the Picker demo, measured with the ActionUI preview); on a phone iOS 27.2 draws every size the same, so nothing
// changes there.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => installDom());

const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");

function picker(properties) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject({ type: "Picker", id: 1, properties: { options: ["One", "Two"], ...properties } }, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const view = buildElementView(element, ctx);
    const find = (node) => node.tagName === "SELECT" ? node : (node.children ?? []).map(find).find(Boolean);
    return find(view);
}

test("a menu Picker with a control size other than regular carries it as a class", () => {
    for (const size of ["mini", "small", "large", "extraLarge"]) {
        assert.ok(picker({ pickerStyle: "menu", controlSize: size }).classList.contains(`aui-control-${size}`), size);
    }
    const regular = picker({ pickerStyle: "menu", controlSize: "regular" });
    assert.ok(!regular.className.includes("aui-control-"), "regular keeps the shared control box");
    assert.ok(!picker({ controlSize: "huge" }).className.includes("aui-control-"), "an unknown size is ignored");
});

test("on a desktop the popup takes the macOS font size and height of each control size", () => {
    const start = css.indexOf("/* A menu Picker with a control size other than regular");
    const block = css.slice(css.indexOf(":where(.aui-size-regular) {", start), css.indexOf("\n}\n", start));
    assert.ok(block.includes("select.aui-picker.aui-control-mini { font-size: 9px; height: 16px; }"));
    assert.ok(block.includes("select.aui-picker.aui-control-small { font-size: 11px; height: 20px; }"));
    assert.ok(block.includes("select.aui-picker.aui-control-large { height: 28px; }"));
    assert.ok(block.includes("select.aui-picker.aui-control-extraLarge { height: 36px; }"));
    assert.ok(!/:where\(\.aui-size-compact\)[^{]*\{[^}]*aui-picker\.aui-control-/.test(css), "no phone rule");
});

// A Picker in a VStack with the given control size: the select of the Picker.
function pickerInStack(stackSize, properties) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject({
        type: "VStack", id: 1, properties: { controlSize: stackSize },
        children: [{ type: "Picker", id: 2, properties: { options: ["One", "Two"], ...properties } }],
    }, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const view = buildElementView(element, ctx);
    const find = (node) => node.tagName === "SELECT" ? node : (node.children ?? []).map(find).find(Boolean);
    return find(view);
}

test("a menu Picker takes the control size set on a view around it, and its own size wins", () => {
    assert.ok(pickerInStack("large", {}).classList.contains("aui-control-large"), "inherited");
    const own = pickerInStack("large", { controlSize: "small" });
    assert.ok(own.classList.contains("aui-control-small") && !own.classList.contains("aui-control-large"), "own size wins");
    assert.ok(!pickerInStack("large", { controlSize: "regular" }).className.includes("aui-control-"), "own regular wins");
    assert.ok(pickerInStack("large", { controlSize: "huge" }).classList.contains("aui-control-large"), "an unknown own size keeps the inherited one");
});
