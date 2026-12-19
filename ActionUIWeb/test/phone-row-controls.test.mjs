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
    assert.match(phone, /color: var\(--aui-picker-value, var\(--aui-foreground-secondary\)\);/);
});

test("the phone rules keep a Stepper's buttons and a Picker's value in the row: a long title wraps, an empty label leaves the buttons trailing", () => {
    const stepper = css.slice(css.indexOf("/* Phone: a titled switch fills the width"));
    assert.match(stepper.slice(0, stepper.indexOf("\n}\n")), /\.aui-stepper\.aui-expands-w > \.aui-stepper-label \{ white-space: normal; \}/);
    assert.match(stepper.slice(0, stepper.indexOf("\n}\n")), /\.aui-stepper\.aui-expands-w > \.aui-stepper-controls \{ flex-shrink: 0; margin-inline-start: auto; \}/);
    const picker = css.slice(css.indexOf("/* Phone: a menu Picker in a Form row fills the row"));
    assert.match(picker.slice(0, picker.indexOf("\n}\n")), /:has\(> select\.aui-picker\) > \.aui-field-label \{ white-space: normal; \}/);
});

// iOS 27.2 (VStack.pickerStyleProbe, VStack.pickerListProbe): a phone menu Picker is its value with up and down
// chevrons in the value's color and no box; gray in a Form or List row unless the style is set to menu; elsewhere in
// the accent color, its title hidden and as wide as its value. Safari draws its own chevrons black, so they are drawn
// with the text color.
test("a phone menu Picker is its value and chevrons in the value's color, as on iOS", () => {
    const at = css.indexOf("/* Any menu Picker on a phone is drawn as on iOS 27.2");
    assert.ok(at > 0);
    const block = css.slice(at, css.indexOf("\n}\n", at));
    assert.match(block, /select\.aui-picker\.aui-picker \{[^}]*appearance: none;[^}]*padding: 6\.15px 16px 6\.15px 0;[^}]*line-height: 22px;[^}]*field-sizing: content;[^}]*border: none;[^}]*background-color: transparent;[^}]*color: var\(--aui-picker-value, var\(--aui-picker-default, var\(--aui-color-accent\)\)\);/);
    assert.match(block, /:is\(\.aui-form, \.aui-list-row\) select\.aui-picker \{ --aui-picker-default: var\(--aui-foreground-secondary\); \}/);
    assert.match(block, /--aui-chevron-a: linear-gradient\(to bottom right, transparent calc\(50% - 0\.75px\), currentColor 0 calc\(50% \+ 0\.75px\), transparent 0\);/);
    assert.match(block, /background-size: 4\.2px 4\.6px;/);
    assert.match(block, /select\.aui-picker\[data-aui-picker-style="menu"\] \{ --aui-picker-value: var\(--aui-color-accent\); \}/);
    assert.match(block, /\.aui-labeled-field:not\(\.aui-form \*, \.aui-list-row \*\):has\(> select\.aui-picker\) > \.aui-field-label \{\n\s+position: absolute;[^}]*clip-path: inset\(50%\);/);
    // Hidden from view, not with display: none, so the title still names the select for a screen reader.
    assert.doesNotMatch(block, /\.aui-field-label \{ display: none; \}/);
    // Right to left the chevrons sit on the value's left, after it.
    assert.match(block, /&:dir\(rtl\) \{\n\s+padding: 6\.15px 0 6\.15px 16px;\n\s+background-position: left 2\.3px/);
    // In a Form row the select takes no padding above or below, so the row is 52 tall as on iOS.
    assert.match(css, /\.aui-form \.aui-labeled-field\.aui-form-row > select\.aui-picker\.aui-picker \{[^}]*padding-block: 0;/);
});

// radioGroup is macOS only: on iOS 27.2 it is a menu Picker (VStack.pickerStyleProbe), so a phone builds the select.
test("a radioGroup Picker is radio buttons on a desktop and a menu Picker on a phone", () => {
    const raw = { type: "Picker", id: 1, properties: { title: "Size", pickerStyle: "radioGroup", options: ["Small", "Large"] } };
    const desktop = build(raw);
    const fieldset = desktop.children.find((child) => child.tagName === "FIELDSET");
    assert.ok(fieldset, "a fieldset of radio buttons");
    setSizeClass("compact");
    const phone = build(raw);
    const select = phone.tagName === "SELECT" ? phone : phone.children.find((child) => child.tagName === "SELECT");
    assert.ok(select, "a select");
    assert.equal(select.dataset.auiPickerStyle, "radioGroup");
    assert.deepEqual(select.children.map((option) => option.textContent), ["Small", "Large"]);
});

// A compact DatePicker as iOS 27.2 draws it (the DatePicker demo): a titled one fills the width on a phone, its date
// in a gray capsule at the trailing edge; on the desktop it hugs.
test("a titled DatePicker fills the width on a phone and hugs on the desktop, following the size class", () => {
    const picker = build({ type: "DatePicker", id: 1, properties: { title: "Select Date" } });
    assert.ok(picker.classList.contains("aui-datepicker-field"));
    assert.ok(!picker.classList.contains("aui-expands-w"));
    dom.document.querySelectorAll = (selector) => (selector === ".aui-datepicker-field" ? [picker] : []);
    setSizeClass("compact");
    assert.ok(picker.classList.contains("aui-expands-w"));
    setSizeClass("regular");
    assert.ok(!picker.classList.contains("aui-expands-w"));
    setSizeClass("compact");
    const phone = build({ type: "DatePicker", id: 2, properties: { title: "Birthday" } });
    assert.ok(phone.classList.contains("aui-expands-w"));
    const hidden = build({ type: "DatePicker", id: 3, properties: { title: "Birthday", labelsHidden: true } });
    assert.ok(!hidden.classList.contains("aui-expands-w"), "hidden labels: the bare input hugs");
});

test("a phone DatePicker is a 34-tall gray capsule at the trailing edge", () => {
    const at = css.indexOf("/* Phone: the iOS compact DatePicker");
    assert.ok(at > 0);
    const block = css.slice(at, css.indexOf("\n}\n", at));
    assert.match(block, /\.aui-datepicker\.aui-datepicker \{[^}]*appearance: none;[^}]*field-sizing: content;[^}]*height: 34px;[^}]*padding: 6px 12px;[^}]*border-radius: 17px;[^}]*background: var\(--aui-fill-tertiary\);/);
    assert.match(block, /\.aui-datepicker-field > \.aui-datepicker \{ flex: none; margin-inline-start: auto; \}/);
    // A long title wraps, where on one line it pushed the date out of the row.
    assert.match(block, /\.aui-datepicker-field > \.aui-field-label \{ white-space: normal; \}/);
});

// The iOS color well (iOS 27.2, the ColorPicker demo): a titled ColorPicker fills the width on a phone, the well at the
// trailing edge; on the desktop it hugs.
test("a titled ColorPicker fills the width on a phone and hugs on the desktop, following the size class", () => {
    const picker = build({ type: "ColorPicker", id: 1, properties: { title: "Pick a Color", selectedColor: "#FF0000" } });
    assert.ok(picker.classList.contains("aui-colorpicker-field"));
    assert.ok(!picker.classList.contains("aui-expands-w"));
    dom.document.querySelectorAll = (selector) => (selector === ".aui-colorpicker-field" ? [picker] : []);
    setSizeClass("compact");
    assert.ok(picker.classList.contains("aui-expands-w"));
    setSizeClass("regular");
    assert.ok(!picker.classList.contains("aui-expands-w"));
    setSizeClass("compact");
    assert.ok(build({ type: "ColorPicker", id: 2, properties: { title: "Tint" } }).classList.contains("aui-expands-w"));
    const untitled = build({ type: "ColorPicker", id: 3 });
    assert.ok(!untitled.classList.contains("aui-expands-w"), "an untitled one hugs");
});

test("a phone ColorPicker is a 28-point well: a disc of radius 9, a gap of 2 and a hue ring 3 wide", () => {
    const at = css.indexOf("/* Phone: the iOS color well");
    assert.ok(at > 0);
    const block = css.slice(at, css.indexOf("\n}\n", at));
    assert.match(block, /width: 28px;\n\s+height: 28px;\n\s+padding: 5px;/);
    assert.match(block, /background: conic-gradient\(/);
    assert.match(block, /\bmask: radial-gradient\(circle closest-side, #000 9px, transparent 9px 11px, #000 11px\);/);
    assert.match(block, /\.aui-colorpicker-field > \.aui-colorpicker \{ margin-inline-start: auto; \}/);
    assert.match(block, /\.aui-colorpicker-field > \.aui-field-label \{ white-space: normal; \}/);
});

test("a ColorPicker with no color draws clear until a color is picked or set", () => {
    const well = (view) => view.tagName === "INPUT" ? view : (view.children ?? []).map(well).find(Boolean);
    const model = new ActionUIModel("", makeLogger());
    model.dispatchAction = () => {};
    const logger = makeLogger();
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const make = (properties) => well(buildElementView(ActionUIElement.fromObject({ type: "ColorPicker", id: 1, properties }, logger), ctx));
    assert.ok(!make({ title: "Red", selectedColor: "#FF0000" }).classList.contains("aui-colorpicker-clear"));
    const empty = make({ title: "No color" });
    assert.ok(empty.classList.contains("aui-colorpicker-clear"));
    model.setElementValue(1, 0, "not a color");
    assert.ok(empty.classList.contains("aui-colorpicker-clear"), "an unreadable color keeps it clear");
    model.setElementValue(1, 0, "#00ff00");
    assert.ok(!empty.classList.contains("aui-colorpicker-clear"), "a set color shows");
    const picked = make({ title: "No color" });
    picked.fire("input");
    assert.ok(!picked.classList.contains("aui-colorpicker-clear"), "a picked color shows");
    // The desktop well draws clear as macOS does; the phone mask clears the disc as well as the gap.
    assert.match(css, /\.aui-colorpicker\.aui-colorpicker-clear \{\n\s+&::-webkit-color-swatch \{ background: linear-gradient\(to bottom right, #000 50%, #fff 50%\) !important; \}/);
    assert.match(css, /\.aui-colorpicker\.aui-colorpicker\.aui-colorpicker-clear \{\n\s+-webkit-mask: radial-gradient\(circle closest-side, transparent 11px, #000 11px\);/);
});

// Outside a Form, a List row or a bar, iOS 27.2 gives a menu Picker 12 of room on each side of its label (Picker: two
// Pickers in an HStack with spacing 16 start 102.67 apart, where the web had 78.5). The chevrons move in by the same 12.
test("on a phone a menu Picker outside a Form, a List row or a bar has 12 of room on each side", () => {
    const at = css.indexOf("select.aui-picker.aui-picker:not(.aui-form *, .aui-list-row *, .aui-toolbar-bar *) {");
    assert.ok(at > css.indexOf(":where(.aui-size-compact)"), "in the phone rules");
    const rule = css.slice(at, css.indexOf("\n    }\n", at));
    assert.match(rule, /\n        padding-inline: 12px 28px;/);
    assert.match(rule, /background-position: right 18\.5px top calc\(50% - 3\.85px\), right 14\.3px top/);
    assert.match(rule, /&:dir\(rtl\) \{\n            padding-inline: 12px 28px;\n            background-position: left 14\.3px top/);
});
