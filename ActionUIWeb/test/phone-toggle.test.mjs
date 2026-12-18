// Tests for a Toggle on a phone (Toggle.js, theme.css): a titled switch fills the width, its title at the leading edge
// and the switch at the trailing one, as iOS draws a Toggle (not measured); with its labels hidden, as a checkbox, or on
// a desktop it hugs.

import { test, before, beforeEach, afterEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, setSizeClass, dom;

before(async () => {
    installDom();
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

test("built on a phone a titled switch fills the width, a checkbox too (a switch there); hidden labels do not", () => {
    setSizeClass("compact");
    assert.ok(build({ type: "Toggle", id: 1, properties: { title: "Wi-Fi" } }).classList.contains("aui-expands-w"));
    assert.ok(build({ type: "Toggle", id: 2, properties: { title: "Wi-Fi", style: "switch" } }).classList.contains("aui-expands-w"));
    assert.ok(!build({ type: "Toggle", id: 3, properties: { title: "Wi-Fi", labelsHidden: true } }).classList.contains("aui-expands-w"));
    // iOS has no checkbox: ActionUI applies no style for it there, so it is a switch filling the width.
    assert.ok(build({ type: "Toggle", id: 4, properties: { title: "Wi-Fi", style: "checkbox" } }).classList.contains("aui-expands-w"));
});

test("on a desktop it hugs, and a change of the size class follows", () => {
    const toggle = build({ type: "Toggle", id: 1, properties: { title: "Wi-Fi" } });
    assert.ok(!toggle.classList.contains("aui-expands-w"));
    dom.document.querySelectorAll = (selector) => (selector === ".aui-toggle" ? [toggle] : []);
    setSizeClass("compact");
    assert.ok(toggle.classList.contains("aui-toggle-switch"));
    assert.ok(toggle.classList.contains("aui-expands-w"));
    setSizeClass("regular");
    assert.ok(toggle.classList.contains("aui-toggle-checkbox"));
    assert.ok(!toggle.classList.contains("aui-expands-w"));
});

test("the phone rules: title and switch at the two edges, an even share of an HStack", () => {
    const start = css.indexOf("/* Phone: a titled switch fills the width");
    assert.ok(start > 0);
    const phone = css.slice(start, css.indexOf("\n}\n", start));
    assert.match(phone, /:is\(\.aui-toggle-switch, \.aui-stepper\)\.aui-expands-w \{ display: flex; justify-content: space-between; \}/);
    assert.match(phone, /:is\(\.aui-hstack, \.aui-hstack > \.aui-group\) > :is\(\.aui-toggle-switch, \.aui-stepper\)\.aui-expands-w \{ flex-basis: 0; min-width: min-content; \}/);
    // Its frame box (padding) or decoration wrapper is the stack's child: it shares the same way.
    assert.match(phone, /> :is\(\.aui-frame-box, \.aui-decorated\)\.aui-expands-w:has\(> :is\(\.aui-toggle-switch, \.aui-stepper\)\.aui-expands-w, > \.aui-frame-box > :is\(\.aui-toggle-switch, \.aui-stepper\)\.aui-expands-w\) \{ flex-basis: 0; min-width: min-content; \}/);
    assert.match(phone, /> \.aui-frame-box\.aui-expands-w:has\(> :is\(\.aui-toggle-switch, \.aui-stepper\)\.aui-expands-w\) \{ grid-template-columns: minmax\(min-content, 1fr\); \}/);
});

// iOS 27's switch on a phone (iPhone 18 Pro, iOS 27.2: Form.toggleProbe): 63 x 28, a 37 x 24 knob inset 2 that travels
// 22, off in the tertiary label gray, standing 3 out of its row's content above and below and 2 past its trailing edge;
// disabled in a Form, only the switch dims, to half. A touch screen takes the same size, in its size class's colors.
test("on a phone a switch is iOS 27's, and a touch screen takes its size", () => {
    const phone = css.slice(css.indexOf("/* iOS 27's switch"), css.indexOf("/* A Toggle with no style drawn as a switch"));
    assert.match(phone, /\.aui-toggle-switch \.aui-toggle-visual \{\n\s+width: 63px;\n\s+height: 28px;\n\s+border-radius: 14px;\n\s+background: var\(--aui-tertiary\);\n\s+\}/);
    assert.match(phone, /\n\s+:is\(\.aui-form, \.aui-list-row\) \.aui-toggle-switch \.aui-toggle-visual \{ margin-block: -3px; margin-inline-end: -2px; \}/, "only in a row");
    assert.match(phone, /\.aui-toggle-switch \.aui-toggle-visual::after \{ width: 37px; height: 24px; border-radius: 12px; \}/);
    assert.match(phone, /\.aui-toggle-switch input:checked ~ \.aui-toggle-visual::after \{ inset-inline-start: 24px; \}/);
    assert.match(phone, /:is\(\.aui-form, \.aui-list-row\) \.aui-toggle-switch:is\(\.aui-disabled, \.aui-disabled-inherited, :has\(input:disabled\)\) \{ opacity: 1; \}/);
    assert.match(phone, /:is\(\.aui-form, \.aui-list-row\) \.aui-toggle-switch:is\(\.aui-disabled, \.aui-disabled-inherited, :has\(input:disabled\)\) > \.aui-toggle-visual \{ opacity: 0\.5; \}/);
    assert.match(css, /\n {8}\.aui-toggle-switch \.aui-toggle-visual \{ width: 63px; height: 28px; border-radius: 14px; \}\n {8}\.aui-toggle-switch \.aui-toggle-visual::after \{ top: 2px; inset-inline-start: 2px; width: 37px; height: 24px; border-radius: 12px; \}\n {8}\.aui-toggle-switch input:checked ~ \.aui-toggle-visual::after \{ inset-inline-start: 24px; \}/, "the touch size, no colors (at a regular size)");
});

// Right to left (iOS 27.2, List.rtlProbe) the switch is mirrored, off with its knob at the right and on at the left, and a
// NavigationLink's title is at the right: the knob is placed and moved from the leading edge, the title aligns to it.
test("right to left a switch is mirrored and a NavigationLink's title is at the leading edge", () => {
    assert.match(css, /\n\.aui-toggle-switch \.aui-toggle-visual::after \{[^}]*top: 2px; inset-inline-start: 2px;[^}]*transition: inset-inline-start 0\.15s ease;/);
    assert.match(css, /\n\.aui-toggle-switch input:checked ~ \.aui-toggle-visual::after \{ inset-inline-start: 20px; \}/, "the desktop knob travels 18");
    assert.doesNotMatch(css, /\.aui-toggle-switch[^{]*toggle-visual::after \{[^}]*(\bleft:|translateX)/, "no physical side or transform left on the switch knob");
    assert.match(css, /\n\.aui-nav-link:not\(\.aui-button\) \{[^}]*text-align: start;/);
});
