// A pressed control on a phone (iOS 27.2, measured: Nav.pressProbe): a Button drawn as its title fades it to 20% (40% in
// dark mode), a plain one and a bordered or borderedProminent capsule to 75%, a dark capsule lightens instead, and the
// pressed half of a Stepper turns darker. Mobile Safari applies :active on a touch only when the page listens for
// touches, so a presented window adds one passive listener to its document. A long press on a control selects no text
// and opens no callout. A pressed List or Form row that is a NavigationLink or a Button with no style is gray, as a
// selected one (Nav.rowPressProbe, Form.rowPressProbe), and keeps its title.

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { installDom, makeElement, makeLogger } from "./dom-stub.mjs";

let dom, Window;
const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");

before(async () => {
    dom = installDom();
    ({ Window } = await import("../src/ActionUI.js"));
});

const block = (start) => {
    const from = css.indexOf(start);
    assert.ok(from >= 0, `missing: ${start}`);
    return css.slice(from);
};

test("a presented window adds one passive touch listener to its document, however many windows there are", () => {
    dom = installDom();
    assert.equal(dom.documentListenerCount("touchstart"), 0);
    const first = Window.fromJSON({ type: "Button", id: 1, properties: { title: "OK" } }, undefined, makeLogger());
    first.present(makeElement("div"));
    assert.equal(dom.documentListenerCount("touchstart"), 1);
    const second = Window.fromJSON({ type: "Button", id: 1, properties: { title: "OK" } }, undefined, makeLogger());
    second.present(makeElement("div"));
    first.present(makeElement("div"));
    assert.equal(dom.documentListenerCount("touchstart"), 1, "added once per document");
    first.dismiss();
    second.dismiss();
});

test("the phone press tokens: the title fade and the pressed Stepper half, light and dark", () => {
    assert.match(css, /\n:where\(\.aui-size-compact\) \{ --aui-pressed-title-opacity: 0\.2; --aui-stepper-pressed: #dadadb; \}\n/);
    assert.match(css, /\n {4}:where\(\.aui-size-compact\) \{ --aui-pressed-title-opacity: 0\.4; --aui-stepper-pressed: #000000; \}\n/);
});

test("a pressed phone Button fades: its title alone to the token (a row with no style does not), a plain one or a capsule to 75%", () => {
    const phone = block("/* Pressed (iOS 27.2, measured: Nav.pressProbe, each Button held down)");
    assert.match(phone, /\n {4}\.aui-button \{ transition: opacity 0\.2s ease-out; \}\n/);
    assert.match(phone, /\n {4}\.aui-button:where\(:not\(\.aui-sharelink-default\)\):active:not\(:disabled\) \{ transition-duration: 0s; filter: none; \}\n/);
    assert.match(phone, /\.aui-button:is\(\.aui-button-default, \.aui-button-automatic\):where\(:not\(\.aui-sharelink-default, \.aui-form-row, \.aui-list-row > \*, \.aui-list-row > \.aui-swipe-row > \.aui-swipe-content > \*\)\):active:not\(:disabled\),\n {4}\.aui-button\.aui-button-borderless:where\(:not\(\.aui-sharelink-default\)\):active:not\(:disabled\) \{ opacity: var\(--aui-pressed-title-opacity\); \}/);
    assert.match(phone, /\.aui-button\.aui-button-plain:active:not\(:disabled\),\n {4}\.aui-button:is\(\.aui-button-bordered, \.aui-button-borderedProminent\):not\(\.aui-button-default, \.aui-sharelink-default\):active:not\(:disabled\) \{ opacity: 0\.75; \}/);
});

test("in dark mode a pressed phone capsule lightens instead of fading", () => {
    const dark = block("/* Pressed in dark mode, a capsule lightens");
    assert.match(dark, /:not\(\.aui-button-default, \.aui-sharelink-default\):active:not\(:disabled\) \{ opacity: 1; \}/);
    assert.match(dark, /\.aui-button\.aui-button-bordered:[^{]*:active:not\(:disabled\) \{\n\s+background-image: linear-gradient\(rgb\(255 255 255 \/ 0\.05\), rgb\(255 255 255 \/ 0\.05\)\);\n\s+\}/);
    assert.match(dark, /\.aui-button\.aui-button-borderedProminent:[^{]*:active:not\(:disabled\) \{\n\s+background-image: linear-gradient\(rgb\(255 255 255 \/ 0\.2\), rgb\(255 255 255 \/ 0\.2\)\);\n\s+color: rgb\(255 255 255 \/ 0\.8\);\n\s+\}/);
});

test("the pressed half of a phone Stepper takes the pressed fill", () => {
    assert.match(css, /\n {4}\.aui-stepper-button:active:not\(:disabled\) \{ background-color: var\(--aui-stepper-pressed\); filter: none; \}\n/);
});

test("on a touch screen a long press on a control selects no text and opens no callout", () => {
    const touch = block("/* A long press on a control selects no text");
    assert.match(touch, /^[^}]*\*\/\n {4}:is\(\.aui-window, \.aui-window-overlays\) :is\(button, \[role="button"\], \[role="tab"\], \[role="menuitem"\], \[role="option"\]\) \{\n\s+-webkit-user-select: none;\n\s+user-select: none;\n\s+-webkit-touch-callout: none;\n\s+\}/);
    // A field inside such a control (a TextField in a selectable List row) still selects and shows its callout.
    assert.match(touch, /\[role="option"\]\) :is\(input, textarea\) \{\n\s+-webkit-user-select: auto;\n\s+user-select: auto;\n\s+-webkit-touch-callout: default;\n\s+\}/);
    // Inside the coarse-pointer block, not for a mouse.
    const before = css.slice(0, css.indexOf("/* A long press on a control selects no text"));
    assert.ok(before.lastIndexOf("@media (pointer: coarse) {") > before.lastIndexOf("\n}\n"));
});

const pressedRow = String.raw`:is(.aui-button:is(.aui-button-default, .aui-button-automatic), .aui-nav-link):active:not(:disabled)`;
const escape = (text) => text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");

test("a pressed phone List row is gray as a selected one, without the separators beside it", () => {
    const row = block("/* A pressed row is as a selected one (iOS 27.2: Nav.rowPressProbe");
    const p = escape(pressedRow);
    assert.match(row, new RegExp(String.raw`> \.aui-list-row:has\(> ${p}, > \.aui-swipe-row:not\(\.aui-swipe-dragging\) > \.aui-swipe-content > ${p}\) \{\n\s+background: var\(--aui-phone-row-selected\);\n\s+--aui-swipe-fill: var\(--aui-phone-row-selected\);\n\s+\}`));
    assert.match(row, new RegExp(String.raw`> \.aui-list-row:is\(:has\(> ${p}, > \.aui-swipe-row:not\(\.aui-swipe-dragging\) > \.aui-swipe-content > ${p}\), :has\(\+ \.aui-list-row > ${p}, \+ \.aui-list-row > \.aui-swipe-row:not\(\.aui-swipe-dragging\) > \.aui-swipe-content > ${p}\)\)::after \{ display: none; \}`));
});

test("a pressed phone Form row is gray across its card, rounded to the card corners", () => {
    const row = block("/* A pressed row is as a selected List row (iOS 27.2: Form.rowPressProbe");
    const p = escape(pressedRow);
    assert.match(row, /\.aui-form \.aui-form-row\.aui-form-row-card-first \{ --aui-form-row-top-radius: 26px; \}/);
    assert.match(row, /\.aui-form \.aui-form-row\.aui-form-row-card-last \{ --aui-form-row-bottom-radius: 26px; \}/);
    assert.match(row, new RegExp(String.raw`\.aui-form \.aui-form-row${p} \{\n\s+background-color: var\(--aui-phone-row-selected\);\n\s+box-shadow: 0 0 0 100vmax var\(--aui-phone-row-selected\);\n\s+clip-path: inset\(calc\(-1 \* var\(--aui-form-row-pad, 15px\)\) calc\(100% - 100cqw \+ 20px\) calc\(-1 \* var\(--aui-form-row-pad, 15px\)\) -20px round`));
    assert.match(row, new RegExp(String.raw`\.aui-form \.aui-form-row${p}:dir\(rtl\) \{\n\s+clip-path: inset\(calc\(-1 \* var\(--aui-form-row-pad, 15px\)\) -20px calc\(-1 \* var\(--aui-form-row-pad, 15px\)\) calc\(100% - 100cqw \+ 20px\) round`));
    assert.match(row, new RegExp(String.raw`\.aui-form \.aui-form-row:is\(${p}, :has\(\+ \.aui-form-row${p}\)\)::after \{ display: none; \}`));
});
