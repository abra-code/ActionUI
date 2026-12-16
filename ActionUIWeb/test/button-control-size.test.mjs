// Tests for controlSize on a Button: a size other than regular gives the Button a class, and the theme sizes it as
// macOS 27 does on a desktop (13, 20, 24, 28 and 36 tall) and as iOS 27.2 does on a phone (mini and small 28 tall with a
// 15-point title, large 50 tall).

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

function build(properties) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject({ type: "Button", id: 1, properties: { title: "OK", ...properties } }, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx);
}

test("a Button records a controlSize other than regular as a class", () => {
    for (const size of ["mini", "small", "large", "extraLarge"]) {
        assert.ok(build({ controlSize: size }).classList.contains(`aui-control-${size}`), size);
    }
    for (const size of [undefined, "regular", "huge", 3]) {
        const node = build(size === undefined ? {} : { controlSize: size });
        assert.doesNotMatch(node.className, /\baui-control-/, String(size));
    }
});

const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
const at = css.indexOf("/* A Button with a controlSize other than regular.");
const block = css.slice(at, css.indexOf("\n.aui-button-destructive {", at));

test("on a desktop the controlSize metrics are the macOS ones", () => {
    assert.ok(at > 0);
    // The size and line skip a Button with a font class, so a font property keeps its own size and line height.
    assert.match(block, /\.aui-button\.aui-control-mini:not\(\[class\*=" aui-font-"\]\) \{ font-size: 9px; line-height: 11px; \}/);
    assert.match(block, /\.aui-button\.aui-control-small:not\(\[class\*=" aui-font-"\]\) \{ font-size: 11px; line-height: 14px; \}/);
    assert.match(block, /\.aui-button:is\(\.aui-control-large, \.aui-control-extraLarge\):not\(\[class\*=" aui-font-"\]\) \{ line-height: 16px; \}/);
    assert.match(block, /\.aui-button\.aui-control-mini \{ padding: 0 7px; border-radius: 4px; \}/);
    assert.match(block, /\.aui-button\.aui-control-small \{ padding: 2px 9\.25px; border-radius: 5px; \}/);
    assert.match(block, /\.aui-button\.aui-control-large \{ padding: 5px 13px; border-radius: 9999px; \}/);
    assert.match(block, /\.aui-button\.aui-control-extraLarge \{ padding: 9px 17px; border-radius: 9999px; \}/);
    // A borderless or plain Button keeps no padding at any size (three classes, over the two-class size rules).
    assert.match(block, /\.aui-button:is\(\.aui-button-borderless, \.aui-button-plain\):is\(\.aui-control-mini, \.aui-control-small, \.aui-control-large, \.aui-control-extraLarge\) \{ padding: 0; \}/);
});

test("on a phone mini and small are 28 tall with a 15-point title and large and extraLarge 50 tall", () => {
    const phone = block.slice(block.indexOf(":where(.aui-size-compact) {"));
    assert.match(phone, /\.aui-button:is\(\.aui-control-mini, \.aui-control-small\):not\(\[class\*=" aui-font-"\]\) \{ font-size: 15px; \}/);
    assert.match(phone, /\.aui-button:is\(\.aui-control-mini, \.aui-control-small\):not\(\[class\*=" aui-font-"\]\) > \.aui-button-title \{ line-height: 20px; \}/);
    assert.match(phone, /&:is\(\.aui-control-mini, \.aui-control-small\) \{ padding: 4\.85px 10px; \}/);
    assert.match(phone, /&:is\(\.aui-control-large, \.aui-control-extraLarge\) \{ padding: 15px 20px; \}/);
});
