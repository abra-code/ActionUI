// Tests for a GroupBox on a phone (GroupBox.js, ModifierResolver.groupBoxCardInset and greedyAxes, theme.css), as
// iOS 26 draws it (measured: groupbox-*): the box around the title and the content, the content inset 16, a titled
// box filling the width so it shares an HStack evenly, an untitled one hugging its content.

import { test, before, beforeEach, afterEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, setSizeClass, groupBoxCardInset, dom;

before(async () => {
    dom = installDom();
    ({ setSizeClass } = await import("../src/ActionUI.js")); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
    ({ groupBoxCardInset } = await import("../src/Common/ModifierResolver.js"));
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

const color = (id) => ({ type: "Color", id, properties: { color: "red", frame: { width: 20, height: 20 } } });
const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
const card = (box) => [...box.children].find((child) => child.classList.contains("aui-groupbox-card"));

test("the card's padding is 5 a side on a desktop width, 16 on a phone (none at the top under a title)", () => {
    assert.deepEqual(groupBoxCardInset(false), { w: 10, h: 10 });
    setSizeClass("compact");
    assert.deepEqual(groupBoxCardInset(false), { w: 32, h: 32 });
    assert.deepEqual(groupBoxCardInset(true), { w: 32, h: 16 });
});

test("a titled GroupBox fills the width on a phone only; an untitled one hugs; both follow the size class", () => {
    setSizeClass("compact");
    const titled = build({ type: "GroupBox", id: 1, properties: { title: "Storage" }, children: [color(2)] });
    const untitled = build({ type: "GroupBox", id: 3, children: [color(4)] });
    assert.ok(titled.classList.contains("aui-expands-w"));
    assert.ok(!untitled.classList.contains("aui-expands-w"));
    assert.deepEqual(card(titled).auiPass.inset, { w: 32, h: 16 });
    dom.document.querySelectorAll = (selector) => (selector === ".aui-groupbox-card" ? [card(titled), card(untitled)] : []);
    setSizeClass("regular");
    assert.ok(!titled.classList.contains("aui-expands-w"));
    assert.deepEqual(card(titled).auiPass.inset, { w: 10, h: 10 });
    assert.deepEqual(card(untitled).auiPass.inset, { w: 10, h: 10 });
    setSizeClass("compact");
    assert.ok(titled.classList.contains("aui-expands-w"));
    assert.deepEqual(card(untitled).auiPass.inset, { w: 32, h: 32 });
});

test("the phone rules: the box drawn around the title, the content inset 16, an even share of an HStack", () => {
    const start = css.indexOf("/* Phone: iOS draws the box around the title and the content");
    assert.ok(start > 0);
    const phone = css.slice(start, css.indexOf("\n}\n", start));
    assert.match(phone, /\.aui-groupbox\.aui-groupbox \{ align-items: stretch; gap: 10px; border-radius: 8px; background: var\(--aui-groupbox-fill\); \}/);
    assert.match(phone, /\.aui-groupbox-card\.aui-groupbox-card \{ justify-content: center; min-height: 0; padding: 16px; border-radius: 0; background: none; \}/);
    assert.match(phone, /\.aui-groupbox-title \+ \.aui-groupbox-card\.aui-groupbox-card \{ padding-top: 0; \}/);
    assert.match(phone, /> \.aui-groupbox\.aui-groupbox\.aui-expands-w \{ flex-basis: 0; min-width: min-content; \}/);
    // Its frame box (padding) or decoration wrapper shares the HStack in its place, the box's minimum its own.
    assert.match(phone, /> :is\(\.aui-frame-box, \.aui-decorated\)\.aui-expands-w:has\(> \.aui-groupbox\.aui-expands-w\) \{ flex-basis: 0; min-width: min-content; \}/);
    assert.match(phone, /> \.aui-frame-box\.aui-expands-w:has\(> \.aui-groupbox\.aui-expands-w\) \{ grid-template-columns: minmax\(min-content, 1fr\); \}/);
});

test("on a phone a Text that starts a GroupBox's content is 2 below the title, as on iOS 27", () => {
    assert.match(css, /\.aui-groupbox\.aui-groupbox:has\(> \.aui-groupbox-title \+ \.aui-groupbox-card > \.aui-text:first-child\) \{ gap: 2px; \}/);
});
