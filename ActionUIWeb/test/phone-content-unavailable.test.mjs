// Tests for a ContentUnavailableView on a phone (ModifierResolver.capContentUnavailable, theme.css): at most 400 wide
// on macOS, the cap of frame(maxWidth: 400); on iOS it fills the width with no cap and shares a row evenly (measured:
// contentunavailable-width-1000, -in-vstack, -zstack, 500 of 1000 beside a Color).

import { test, before, beforeEach, afterEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, setSizeClass, dom;

before(async () => {
    dom = installDom();
    ({ setSizeClass } = await import("../src/ActionUI.js")); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => { dom = installDom(); setSizeClass(null); });
afterEach(() => setSizeClass(null));

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx);
}

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

test("the 400 cap is the desktop's only, and follows a change of the size class", () => {
    const view = build({ type: "ContentUnavailableView", id: 1, properties: { title: "Empty" } });
    assert.equal(view.style.maxWidth, "min(400px, 100%)");
    assert.deepEqual(view.auiExtent.w, { kind: "cap", value: 400 });
    dom.document.querySelectorAll = (selector) => (selector === ".aui-content-unavailable.aui-cap-width" ? [view] : []);
    setSizeClass("compact");
    assert.equal(view.style.maxWidth, "");
    assert.equal(view.auiExtent.w, undefined, "it fills with no cap (aui-cap-width with no extent is unbounded)");
    assert.ok(view.classList.contains("aui-cap-width"));
    setSizeClass("regular");
    assert.equal(view.style.maxWidth, "min(400px, 100%)");
    assert.deepEqual(view.auiExtent.w, { kind: "cap", value: 400 });
});

test("built on a phone it has no cap", () => {
    setSizeClass("compact");
    const view = build({ type: "ContentUnavailableView", id: 1, properties: { title: "Empty" } });
    assert.equal(view.style.maxWidth, "");
    assert.equal(view.auiExtent.w, undefined);
});

test("a stack, ZStack or frame box it fills, or its decoration wrapper fills, shares an HStack from 0 on a phone", () => {
    const start = css.indexOf("/* Phone: no cap, so it shares an HStack evenly");
    assert.ok(start > 0);
    const phone = css.slice(start, css.indexOf("\n}\n", start));
    assert.match(phone, /:where\(\.aui-size-compact\) \{/);
    assert.match(phone, /> :is\(\.aui-vstack, \.aui-zstack, \.aui-frame-box\)\.aui-expands-w:has\(> \.aui-content-unavailable\.aui-cap-width, > \.aui-decorated > \.aui-content-unavailable\.aui-cap-width\) \{ flex-basis: 0; \}/);
});
