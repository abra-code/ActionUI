// Tests for a row of Buttons and Menus that keep their titles on one line on a desktop (ModifierResolver
// rowOfOneLineControls, theme.css aui-control-row): SwiftUI offers each the same width, so a row too narrow for their
// titles is shared evenly (measured on macOS 27: two Menus in 300 are 146 and 146), where flexbox shrinks them by the
// length of their titles.

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, refreshExpansion;
before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
    ({ refreshExpansion } = await import("../src/Common/ModifierResolver.js"));
});

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx);
}
const row = (...children) => build({ type: "HStack", id: 1, children });
const button = (id, properties = {}) => ({ type: "Button", id, properties: { title: "Open the document", ...properties } });
const menu = (id) => ({ type: "Menu", id, properties: { title: "Actions" }, children: [{ type: "Button", id: id + 100, properties: { title: "One" } }] });

test("a row of bordered Buttons and Menus is shared evenly, with their decorations and Spacers", () => {
    assert.ok(row(button(2), button(3)).classList.contains("aui-control-row"));
    assert.ok(row(menu(2), menu(3)).classList.contains("aui-control-row"));
    assert.ok(row(button(2, { buttonStyle: "borderedProminent", padding: 4 }), { type: "Spacer", id: 9 }, menu(3)).classList.contains("aui-control-row"));
    const decorated = row({ ...button(2), background: { type: "Color", id: 102, properties: { color: "red" } } }, button(3));
    assert.ok(decorated.classList.contains("aui-control-row"));
});

test("not beside a Text or a wrapping Button, and not for one control", () => {
    assert.ok(!row(button(2), { type: "Text", id: 3, properties: { text: "Hi" } }).classList.contains("aui-control-row"));
    assert.ok(!row(button(2), button(3, { buttonStyle: "borderless" })).classList.contains("aui-control-row"));
    assert.ok(!row(button(2), { type: "Spacer", id: 3 }).classList.contains("aui-control-row"));
    assert.ok(!build({ type: "VStack", id: 1, children: [button(2), button(3)] }).classList.contains("aui-control-row"));
});

test("not for controls in a frame that sets a width, which decides their share", () => {
    for (const frame of [{ maxWidth: "infinity" }, { width: 150 }, { minWidth: 120 }]) {
        assert.ok(!row(button(2, { frame }), button(3, { frame })).classList.contains("aui-control-row"), JSON.stringify(frame));
    }
    assert.ok(row(button(2, { frame: { height: 40 } }), button(3)).classList.contains("aui-control-row"));
});

test("controls in a Group count, and the mark goes when a Text joins the row", () => {
    const grouped = row(button(2), { type: "Group", id: 5, children: [button(3), menu(4)] });
    assert.ok(grouped.classList.contains("aui-control-row"));
    grouped.appendChild(build({ type: "Text", id: 6, properties: { text: "Hi" } }));
    refreshExpansion(grouped);
    assert.ok(!grouped.classList.contains("aui-control-row"));
});

test("the even share is a desktop rule that leaves a horizontal ScrollView alone", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    const desktop = css.indexOf("/* On desktop a bordered button keeps its title on one line");
    const rule = css.indexOf(".aui-hstack.aui-control-row:not(.aui-scroll:not(.aui-scroll-vertical) *) > .aui-group > :not(.aui-spacer, .aui-group, .aui-overlay) {\n        flex: var(--aui-view-grow, 1000000) 1 0;");
    assert.ok(desktop > 0 && rule > desktop, "inside the :where(.aui-size-regular) block");
});
