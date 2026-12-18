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

test("on a desktop the popup is drawn as a macOS popup at each control size", () => {
    const start = css.indexOf("/* On a desktop a menu Picker is a macOS 27 popup of our own drawing");
    assert.ok(start > 0);
    const block = css.slice(css.indexOf(":where(.aui-size-regular) {", start), css.indexOf("\n}\n", start));
    assert.match(block, /\n {4}select\.aui-picker \{\n {8}-webkit-appearance: none;\n {8}appearance: none;\n {8}box-sizing: border-box;\n {8}height: 24px;\n {8}padding-block: 0;\n {8}padding-inline: 11px 34\.5px;\n {8}border-radius: 6px;\n {8}background-image: var\(--aui-popup-chevrons\);/);
    assert.ok(block.includes("select.aui-picker.aui-control-mini { font-size: 9px; line-height: 11px; height: 16px; padding-inline: 7px 22px; border-radius: 4px;"));
    assert.ok(block.includes("select.aui-picker.aui-control-small { font-size: 11px; line-height: 14px; height: 20px; padding-inline: 9px 28.5px; border-radius: 5px;"));
    assert.ok(block.includes("select.aui-picker.aui-control-large { height: 28px; padding-inline: 13px 40.5px; border-radius: 9999px;"));
    assert.ok(block.includes("select.aui-picker.aui-control-extraLarge { height: 36px; padding-inline: 17px 50.5px; border-radius: 9999px;"));
    assert.ok(!/:where\(\.aui-size-compact\)[^{]*\{[^}]*aui-picker\.aui-control-/.test(css), "no phone rule");
    const chevrons = css.match(/--aui-popup-chevrons: url\(/g) ?? [];
    assert.equal(chevrons.length, 2, "a light and a dark chevron image");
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
