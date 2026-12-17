// Tests for a Gauge of the default style on a phone: as on iOS 27.2 (the Gauge demo in the test app), a capsule 16 tall
// with the value in the accent color over a light track. Its bar records the style, so the accessory bar is not changed.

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

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx);
}

test("only the default Gauge is a meter bar; an accessory linear style draws its own bar", () => {
    const plain = build({ type: "Gauge", id: 1, properties: { value: 0.25, title: "Level" } });
    const bar = plain.children.find((child) => child.classList.contains("aui-gauge-bar"));
    assert.equal(bar.tagName, "METER");
    assert.equal(bar.dataset.auiGaugeStyle, undefined);
    const accessory = build({ type: "Gauge", id: 2, properties: { value: 0.4, style: "accessoryLinear" } });
    assert.notEqual(accessory.tagName, "METER");
    assert.ok(accessory.classList.contains("aui-gauge-linear"));
});

test("on a phone the default Gauge bar is a 16-tall capsule over the tertiary fill, 27 below the title cap", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    const at = css.indexOf(":where(.aui-size-compact) .aui-gauge-bar:not([data-aui-gauge-style]) {");
    assert.ok(at > 0);
    const block = css.slice(at, css.indexOf("\n}\n", at));
    assert.match(block, /height: 16px;\n\s+border-radius: 8px;\n\s+background: var\(--aui-fill-tertiary\);/);
    assert.match(block, /&::-webkit-meter-bar \{ background: transparent; height: 16px; border-radius: 8px; \}/);
    assert.match(block, /\.aui-gauge-title \+ & \{ margin-top: 5\.33px; \}/);
});
