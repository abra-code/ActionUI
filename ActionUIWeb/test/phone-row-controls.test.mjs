// Tests for the controls of a phone row (Stepper.js, theme.css): a Stepper fills the width with its buttons at the
// trailing edge unless its labels are hidden, and a menu Picker in a Form row fills the row with its value at the
// trailing edge, as iOS draws them (not measured).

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

test("built on a phone a Stepper fills the width, also with an empty label; with hidden labels it does not", () => {
    setSizeClass("compact");
    assert.ok(build({ type: "Stepper", id: 1, properties: { label: "Count" } }).classList.contains("aui-expands-w"));
    assert.ok(build({ type: "Stepper", id: 2 }).classList.contains("aui-expands-w"));
    assert.ok(!build({ type: "Stepper", id: 3, properties: { label: "Count", labelsHidden: true } }).classList.contains("aui-expands-w"));
});

test("on a desktop a Stepper hugs, and a change of the size class follows", () => {
    const stepper = build({ type: "Stepper", id: 1, properties: { label: "Count" } });
    assert.ok(!stepper.classList.contains("aui-expands-w"));
    dom.document.querySelectorAll = (selector) => (selector === ".aui-stepper" ? [stepper] : []);
    setSizeClass("compact");
    assert.ok(stepper.classList.contains("aui-expands-w"));
    setSizeClass("regular");
    assert.ok(!stepper.classList.contains("aui-expands-w"));
});

test("the phone Picker rules: a menu Picker's row fills, its value at the trailing edge with no box", () => {
    const start = css.indexOf("/* Phone: a menu Picker in a Form row fills the row");
    assert.ok(start > 0);
    const phone = css.slice(start, css.indexOf("\n}\n", start));
    assert.match(phone, /:where\(\.aui-size-compact\) \{/);
    assert.match(phone, /\.aui-form \.aui-labeled-field\.aui-form-row\.aui-form-row:has\(> select\.aui-picker\) \{ justify-self: stretch; \}/);
    assert.match(phone, /margin-inline-start: auto;/);
    assert.match(phone, /border: none;/);
    assert.match(phone, /color: var\(--aui-foreground-secondary\);/);
});

test("the phone rules keep a Stepper's buttons and a Picker's value in the row: a long title wraps, an empty label leaves the buttons trailing", () => {
    const stepper = css.slice(css.indexOf("/* Phone: a titled switch fills the width"));
    assert.match(stepper.slice(0, stepper.indexOf("\n}\n")), /\.aui-stepper\.aui-expands-w > \.aui-stepper-label \{ white-space: normal; \}/);
    assert.match(stepper.slice(0, stepper.indexOf("\n}\n")), /\.aui-stepper\.aui-expands-w > \.aui-stepper-controls \{ flex-shrink: 0; margin-inline-start: auto; \}/);
    const picker = css.slice(css.indexOf("/* Phone: a menu Picker in a Form row fills the row"));
    assert.match(picker.slice(0, picker.indexOf("\n}\n")), /:has\(> select\.aui-picker\) > \.aui-field-label \{ white-space: normal; \}/);
});
