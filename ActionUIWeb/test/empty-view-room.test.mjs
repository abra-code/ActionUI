// Tests for an EmptyView with a frame, padding or a background on the web renderer: SwiftUI gives it no room and no
// spacing (measured on macOS 27: in a VStack and an HStack its neighbors sit as if it were not there, and in a Form it
// takes no row), so its box (aui-wraps-empty) is treated as an EmptyView everywhere.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, isEmptyView;
const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
    ({ isEmptyView } = await import("../src/Common/ModifierResolver.js"));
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

const color = (id) => ({ type: "Color", id, properties: { color: "red", frame: { width: 20, height: 20 } } });

test("a framed, padded or decorated EmptyView is an EmptyView for layout, and takes no room", () => {
    for (const properties of [{ frame: { width: 40, height: 40 } }, { padding: 10 }, { background: "blue" }]) {
        const stack = build({ type: "VStack", id: 1, children: [color(2), { type: "EmptyView", id: 3, properties }, color(4)] });
        const box = stack.children[1];
        assert.ok(isEmptyView(box), JSON.stringify(properties));
    }
    assert.ok(isEmptyView(build({ type: "EmptyView", id: 1 })));
    assert.ok(!isEmptyView(build(color(1))));
    assert.match(css, /\.aui-empty, \.aui-wraps-empty \{ display: none; \}/);
});

test("a framed EmptyView takes no row and no track in a desktop Form", () => {
    const form = build({ type: "Form", id: 1, children: [color(2), { type: "EmptyView", id: 3, properties: { frame: { width: 40, height: 40 } } }, color(4)] });
    assert.equal(form.style.getPropertyValue("--aui-form-rows"), "auto auto");
});
