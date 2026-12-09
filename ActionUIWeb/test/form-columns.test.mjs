// Tests for the desktop Form's two columns (ModifierResolver.placeFormRows, theme.css), as macOS lays a Form out
// (measured: form-rows-hug, form-empty-control-title, form-title-on-content-bottom, form-spacer-row,
// form-hidden-labels-no-column): a row's title goes in a label column, its content in a content column, a Section's
// rows are the Form's, and a Spacer row takes the spare height. A phone width keeps the iOS column and fills.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, dom;

before(async () => {
    dom = installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => { dom = installDom(); });

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx);
}

const color = (id, frame = { width: 20, height: 20 }) => ({ type: "Color", id, properties: { color: "red", frame } });
const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

test("a Form without titles has one column, hugs its rows, and lists one track per row", () => {
    const form = build({ type: "Form", id: 1, children: [color(2), { type: "Spacer", id: 3 }, color(4)] });
    assert.ok(!form.classList.contains("aui-form-titled"));
    assert.ok(!form.classList.contains("aui-expands-w"), "a Form hugs its rows on a desktop width");
    assert.ok([...form.children].every((row) => row.classList.contains("aui-form-row")));
    assert.equal(form.style.getPropertyValue("--aui-form-rows"), "auto minmax(0, 1fr) auto", "the Spacer row is flexible");
});

test("a hidden row takes no track, so no empty track and gap is left at the Form's end", () => {
    const form = build({ type: "Form", id: 1, children: [color(2), { type: "EmptyView", id: 3 }, { type: "Spacer", id: 4 }, color(5)] });
    assert.equal(form.style.getPropertyValue("--aui-form-rows"), "auto minmax(0, 1fr) auto");
});

test("a titled row and an empty control title make the label column; a Section's rows are the Form's", () => {
    const form = build({ type: "Form", id: 1, children: [
        { type: "Section", id: 2, children: [color(3), { type: "Picker", id: 4, properties: { title: "", options: ["One"] } }] },
        { type: "LabeledContent", id: 5, properties: { title: "Name" }, children: [color(6)] },
    ] });
    assert.ok(form.classList.contains("aui-form-titled"));
    const section = form.children[0];
    assert.ok(section.classList.contains("aui-form-contents"), "the Section adds no box of its own");
    const picker = section.children[1];
    assert.ok(picker.classList.contains("aui-labeled-field") && picker.classList.contains("aui-form-row-titled"), "the empty title is kept in a Form row");
    assert.equal(picker.children[0].textContent, "");
    assert.ok(form.children[1].classList.contains("aui-form-row-titled"));
    assert.equal(form.style.getPropertyValue("--aui-form-rows"), "auto auto auto");
});

test("an empty control title outside a Form takes no wrapper", () => {
    const stack = build({ type: "VStack", id: 1, children: [{ type: "Picker", id: 2, properties: { title: "", options: ["One"] } }] });
    assert.equal(stack.children[0].tagName, "SELECT");
});

test("hidden labels make no column and leave the title as the accessible name", () => {
    const form = build({ type: "Form", id: 1, children: [
        color(2),
        { type: "Picker", id: 3, properties: { title: "Picker title", labelsHidden: true, options: ["One", "Two"] } },
        { type: "LabeledContent", id: 4, properties: { title: "Hidden" }, children: [color(5)] },
    ], properties: {} });
    assert.ok(form.classList.contains("aui-form-titled"), "the LabeledContent's title still makes the column");
    const picker = form.children[1];
    assert.equal(picker.tagName, "SELECT");
    assert.equal(picker.getAttribute("aria-label"), "Picker title");
    const hidden = build({ type: "Form", id: 1, properties: { labelsHidden: true }, children: [
        { type: "LabeledContent", id: 4, properties: { title: "Hidden" }, children: [color(5)] },
        { type: "TextField", id: 6, properties: { title: "Name" } },
    ] });
    assert.ok(!hidden.classList.contains("aui-form-titled"), "a Form's labelsHidden reaches every row");
    assert.equal(hidden.children[0].children.length, 1, "the LabeledContent keeps only its content");
});

test("a Form fills the width on a phone, the iOS inset-grouped list", () => {
    dom.setViewportWidth(390);
    const form = build({ type: "Form", id: 1, children: [color(2)] });
    assert.ok(form.classList.contains("aui-expands-w"));
});

test("the desktop grid rules are scoped to a desktop width", () => {
    const start = css.indexOf("@media (min-width: 481px) {\n    .aui-form.aui-form {");
    assert.ok(start > 0, "the Form grid is inside the desktop query");
    assert.match(css.slice(start, start + 2000), /grid-template-rows: var\(--aui-form-rows, none\)/);
    assert.match(css, /\.aui-form\.aui-form\.aui-form-titled \{ grid-template-columns: \[label\] auto \[content\] auto; \}/);
});

test("hidden labels reach the segmented and radio-group Pickers too", () => {
    const stack = build({ type: "VStack", id: 1, properties: { labelsHidden: true }, children: [
        { type: "Picker", id: 2, properties: { title: "Segments", pickerStyle: "segmented", options: ["One", "Two"] } },
        { type: "Picker", id: 3, properties: { title: "Radios", pickerStyle: "radioGroup", options: ["One", "Two"] } },
    ] });
    const [segmented, radios] = stack.children;
    assert.ok(segmented.classList.contains("aui-picker-segmented"), "no label wrapper");
    assert.equal(segmented.getAttribute("aria-label"), "Segments");
    assert.ok(![...radios.children].some((child) => child.tagName === "LEGEND"), "no legend");
    assert.equal(radios.getAttribute("aria-label"), "Radios");
});

test("a Divider row is a rule across the content column on a desktop width", () => {
    assert.match(css, /\.aui-form \.aui-form-row:is\(.*\.aui-divider\) \{ justify-self: stretch; \}/);
});

test("a LabeledContent's several views share one content cell in a Form row", () => {
    const form = build({ type: "Form", id: 1, children: [
        { type: "LabeledContent", id: 2, properties: { title: "Two" }, children: [color(3), color(4, { width: 30, height: 30 })] },
    ] });
    const row = form.children[0];
    assert.equal(row.children.length, 2, "the title and one content cell");
    const body = row.children[1];
    assert.ok(body.classList.contains("aui-labeled-content-body"));
    assert.deepEqual([...body.children].map((child) => child.children[0]?.dataset?.auiId ?? child.dataset.auiId), ["3", "4"]);
    const outside = build({ type: "VStack", id: 1, children: [
        { type: "LabeledContent", id: 2, properties: { title: "Two" }, children: [color(3), color(4)] },
    ] });
    assert.equal(outside.children[0].children.length, 3, "outside a Form the views stay the row's own");
});

test("a titled Form that fills keeps its content column's minimum, so a long title wraps beside it", () => {
    const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
    assert.match(css, /\.aui-form\.aui-form\.aui-form-titled\.aui-expands-w \{ grid-template-columns: \[label\] auto \[content\] minmax\(min-content, 1fr\); \}/);
    // A long word (a path) breaks instead of setting that minimum and pushing the filling rows out of the Form.
    assert.match(css, /\.aui-form \.aui-text \{ overflow-wrap: anywhere; \}/);
});

// Sheets, alerts, popovers, context menus and toasts are appended to the window's root view (model.rootNode).
test("an overlay appended to a root Form is not a row and takes no track", async () => {
    const { refreshExpansion, layoutChildren } = await import("../src/Common/ModifierResolver.js");
    const form = build({ type: "Form", id: 1, children: [color(2), color(3)] });
    const sheet = document.createElement("dialog");
    sheet.className = "aui-overlay aui-modal aui-modal-sheet";
    form.appendChild(sheet);
    refreshExpansion(form);
    assert.ok(!sheet.classList.contains("aui-form-row"));
    assert.equal(form.style.getPropertyValue("--aui-form-rows"), "auto auto");
    assert.equal(layoutChildren(form).length, 2);
});

// On macOS a text field in a titled row shrinks to what the title leaves (a 208-wide title in a 300 Form leaves it 84);
// an input's own minimum is its default size of about 20 characters, which widened the content column past the Form.
test("a text field in a titled desktop Form row takes no minimum from its default size", () => {
    assert.match(css, /\.aui-form-row-titled\.aui-expands-w > :is\(\.aui-textfield, \.aui-securefield\) \{ contain: inline-size; \}/);
});

// An on switch: the accent color on macOS (desktop), green on iOS (compact width).
test("an on switch takes the accent color on a desktop width and green on a compact one", () => {
    assert.match(css, /\/\* An on switch takes the accent color[^*]*\*\/\n\.aui-toggle-switch input:checked ~ \.aui-toggle-visual \{ background: var\(--aui-color-accent\); \}\n@media \(max-width: 480px\) \{\n    \.aui-toggle-switch input:checked ~ \.aui-toggle-visual \{ background: var\(--aui-color-green\); \}\n\}/);
});

// A row that fills its height takes the Form's free height (macOS 27: a VStack of a Spacer and a Text in a 400-tall
// frame puts the Text at 348 and the next row at 372).
test("a row that fills its height gets a flexible track, as a Spacer row does", () => {
    const form = build({ type: "Form", id: 1, children: [color(2),
        { type: "VStack", id: 3, children: [{ type: "Spacer", id: 4 }, { type: "Text", id: 5, properties: { text: "x" } }] }, color(6)] });
    assert.ok(form.children[1].classList.contains("aui-expands-h"));
    assert.equal(form.style.getPropertyValue("--aui-form-rows"), "auto minmax(0, 1fr) auto");
});

// Beside a filling row a Spacer row keeps its minimum, and no row is spaced from a Spacer (macOS 27: Color,
// VStack[Spacer, Text], Spacer, Color puts the Text at 348, the VStack right below the first Color and the Spacer right
// on the last Color).
test("beside a filling row a Spacer row is not flexible, and the rows at a Spacer's edge are not spaced", () => {
    const form = build({ type: "Form", id: 1, children: [color(2),
        { type: "VStack", id: 3, children: [{ type: "Spacer", id: 4 }, { type: "Text", id: 5, properties: { text: "x" } }] },
        { type: "Spacer", id: 6 }, color(7)] });
    assert.equal(form.style.getPropertyValue("--aui-form-rows"), "auto minmax(0, 1fr) auto auto");
    assert.deepEqual([...form.children].map((row) => row.classList.contains("aui-form-gap-0")), [false, true, true, true]);
});

// An unframed Color row fills the Form's free height (macOS 27: Color, Color, Color spans the middle one from 28 to 364
// in a 400-tall frame); a Color with a set or capped height does not.
test("an unframed Color row gets a flexible track; a framed or capped one does not", () => {
    const form = build({ type: "Form", id: 1, children: [color(2), { type: "Color", id: 3, properties: { color: "blue" } },
        { type: "Color", id: 4, properties: { color: "green", frame: { maxWidth: "infinity", minHeight: 10, maxHeight: 10 } } }, color(5)] });
    assert.equal(form.style.getPropertyValue("--aui-form-rows"), "auto minmax(0, 1fr) auto auto");
});

// A row of capped views beside a Text is no filling row in a desktop Form (macOS 27: a LabeledContent, or an HStack of
// a Text, with a Color capped at 50 is 50 tall): a titled one grows to its cap in its track, an untitled one has its
// own height; a view capped in a titled row takes its cap, not 100% of the row.
test("a capped row beside a Text takes its cap in a desktop Form, not the free height", () => {
    const capped = { type: "Color", id: 5, properties: { color: "green", frame: { maxWidth: 100, maxHeight: 50 } } };
    const form = build({ type: "Form", id: 1, children: [color(2),
        { type: "LabeledContent", id: 4, properties: { title: "Name" }, children: [capped] },
        { type: "HStack", id: 7, children: [{ type: "Text", id: 8, properties: { text: "x" } }, { ...capped, id: 9 }] },
        { type: "VStack", id: 10, children: [{ type: "Spacer", id: 11 }, { type: "Text", id: 12, properties: { text: "x" } }] }] });
    assert.equal(form.style.getPropertyValue("--aui-form-rows"), "auto minmax(max-content, calc(50px * var(--aui-form-row-caps, 1))) auto minmax(0, 1fr)");
    assert.equal(form.children[1].children[1].style.getPropertyValue("--aui-frame-max-h"), "50px");
    assert.match(css, /\.aui-form \.aui-form-row-titled > \.aui-cap-height\.aui-cap-height:not\(:where\(\.aui-scroll:not\(\.aui-scroll-horizontal\) \*\)\) \{ height: var\(--aui-frame-max-h, auto\); \}/);
    assert.match(css, /\.aui-form \.aui-form-row\.aui-cap-content-h\.aui-cap-content-h:not\(\.aui-form-row-titled, :where\(\.aui-scroll:not\(\.aui-scroll-horizontal\) \*\)\) \{ align-self: start; height: var\(--aui-cap-h\); min-height: fit-content; \}/);
});

// A stack capped by its views (setExtent) records its cap as a frame does, so in a titled row it takes it, not an auto
// height its views' zero flex basis would leave 0 tall (macOS 27: a VStack of Colors capped at 50 and 30 is 80).
test("a stack capped by its views carries its cap for a titled Form row", () => {
    const capped = (id, maxHeight) => ({ type: "Color", id, properties: { color: "green", frame: { maxWidth: 100, maxHeight } } });
    const form = build({ type: "Form", id: 1, children: [
        { type: "LabeledContent", id: 2, properties: { title: "Name" }, children: [{ type: "VStack", id: 3, properties: { spacing: 0 }, children: [capped(4, 50), capped(5, 30)] }] }] });
    const stack = form.children[0].children[1];
    assert.ok(stack.classList.contains("aui-cap-height"));
    assert.equal(stack.style.getPropertyValue("--aui-frame-max-h"), "80px");
});
