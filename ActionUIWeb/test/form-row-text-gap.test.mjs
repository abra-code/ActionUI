// Tests for the spacing between a Form's rows where a row's edge holds text (ModifierResolver.placeFormGaps,
// theme.css), as macOS spaces them (measured on macOS 27: form-text-row-spacing and recordings of Text, LabeledContent,
// HStack and VStack rows): 5 above a row with text at its top below one without, 0 between two rows of text only.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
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

const color = (id) => ({ type: "Color", id, properties: { color: "red", frame: { width: 20, height: 20 } } });
const text = (id) => ({ type: "Text", id, properties: { text: "x" } });
const gapOf = (row) => (row.classList.contains("aui-form-gap-0") ? 0 : row.classList.contains("aui-form-gap-5") ? 5
    : row.classList.contains("aui-form-gap-6") ? 6 : 8);

test("rows are 5 below a row without text, 0 between rows of text only, and 8 otherwise", () => {
    const form = build({ type: "Form", id: 1, children: [
        color(2), text(3), text(4), color(5),
        { type: "HStack", id: 6, children: [color(7), text(8)] },
        { type: "HStack", id: 9, children: [color(10), text(11)] },
        text(12),
        { type: "LabeledContent", id: 13, properties: { title: "T" }, children: [text(14)] },
        { type: "VStack", id: 15, children: [color(16), text(17)] },
    ] });
    assert.deepEqual([...form.children].map(gapOf), [8, 5, 0, 8, 5, 8, 5, 0, 8]);
});

test("a TextField's title is not text, and the gap classes pull a row up", () => {
    const form = build({ type: "Form", id: 1, children: [color(2), { type: "TextField", id: 3, properties: { title: "T" } }] });
    assert.deepEqual([...form.children].map(gapOf), [8, 8]);
    const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
    assert.match(css, /\.aui-form-gap-5 \{ margin-top: -3px; \}/);
    assert.match(css, /\.aui-form-gap-0 \{ margin-top: -8px; \}/);
});

test("a Section header, a Label, a Group, a Spacer beside text and a frame that sets only a width keep the text gaps", () => {
    const spacer = (id) => ({ type: "Spacer", id });
    const form = build({ type: "Form", id: 1, children: [
        color(2),
        { type: "Section", id: 3, properties: { header: "H" }, children: [text(4)] },
        { type: "Label", id: 5, properties: { title: "L", systemImage: "star" } },
        { type: "HStack", id: 6, children: [text(7), spacer(8)] },
        { type: "HStack", id: 9, children: [{ type: "Group", id: 10, children: [text(11)] }] },
        { type: "Text", id: 12, properties: { text: "x", frame: { width: 50 } } },
        color(13),
    ] });
    // The Section's header and its Text are rows of the Form (aui-form-contents flattens the Section).
    const rows = [form.children[0], ...form.children[1].children, ...[...form.children].slice(2)];
    assert.equal(rows[1].className, "aui-section-header aui-form-row aui-form-gap-5");
    assert.deepEqual(rows.map(gapOf), [8, 5, 0, 0, 0, 0, 0, 8]);
});

test("padding or a frame that sets a height hides a Text's edges", () => {
    const form = build({ type: "Form", id: 1, children: [
        color(2),
        { type: "Text", id: 3, properties: { text: "x", padding: 2 } },
        { type: "Text", id: 4, properties: { text: "x", frame: { height: 40 } } },
        text(5),
    ] });
    assert.deepEqual([...form.children].map(gapOf), [8, 8, 8, 5]);
});

test("a Text in a font other than body is not text here: its gaps depend on the font", () => {
    const title = (id) => ({ type: "Text", id, properties: { text: "x", font: "title" } });
    const form = build({ type: "Form", id: 1, children: [color(2), title(3), title(4), color(5), text(6)] });
    assert.deepEqual([...form.children].map(gapOf), [8, 8, 8, 8, 5]);
});

// Measured on macOS 27: a checkbox Toggle row is 6 from a Color row or another checkbox, 8 below a Text, 5 above one;
// a titled switch is mixed, and its title goes in the label column.
test("a checkbox row is 6 apart from rows without text, and a switch is a titled, mixed row", () => {
    const toggle = (id, style) => ({ type: "Toggle", id, properties: { title: "On", ...(style ? { style } : {}) } });
    const form = build({ type: "Form", id: 1, children: [color(2), toggle(3), toggle(4), color(5), text(6), toggle(7), text(8),
        toggle(9, "switch"), color(10)] });
    assert.deepEqual([...form.children].map(gapOf), [8, 6, 6, 6, 5, 8, 5, 8, 8]);
    assert.ok(form.children[7].classList.contains("aui-form-row-titled"), "a switch's title is in the label column");
    assert.ok(!form.children[1].classList.contains("aui-form-row-titled"), "a checkbox keeps its title beside the box");
});

// Measured on macOS 27: an HStack of a checkbox and a Color, or of two checkboxes, is a checkbox row (6 from a Color
// row); an HStack of a checkbox and a Text is mixed (5 below a Color, 8 above one).
test("an HStack row holding a checkbox is a checkbox row, and mixed beside a Text", () => {
    const toggle = (id) => ({ type: "Toggle", id, properties: { title: "On" } });
    const hstack = (id, children) => ({ type: "HStack", id, children });
    const form = build({ type: "Form", id: 1, children: [color(2), hstack(3, [toggle(4), color(5)]), color(6),
        hstack(7, [toggle(8), text(9)]), color(10), hstack(11, [toggle(12), toggle(13)]), color(14)] });
    assert.deepEqual([...form.children].map(gapOf), [8, 6, 6, 5, 8, 6, 6]);
});

// Measured on macOS 27: a Section's header in a Form is a 16-tall row of plain body text with no space of its own.
test("a Section's header in a desktop Form is plain body text with no padding", () => {
    const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
    const desktop = css.slice(css.indexOf(":where(.aui-size-regular) {"));
    assert.match(desktop, /\.aui-form \.aui-section-header\.aui-section-header \{ color: inherit; font-size: inherit; font-weight: inherit; padding: 0; \}/);
});
