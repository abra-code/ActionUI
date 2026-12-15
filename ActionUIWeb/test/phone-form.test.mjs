// Tests for the phone Form (ModifierResolver.placePhoneFormRows, theme.css): iOS's inset-grouped list, measured on
// iOS 26 (form-rows-hug, form-text-row-spacing, form-section-spacer, form-spacer-row): groups 35 apart and 35 from the
// top, a Section and each run of rows outside one a group drawn as a card, a row at least 52 tall with its content 15
// from its top and bottom.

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

const color = (id, frame = { width: 20, height: 20 }) => ({ type: "Color", id, properties: { color: "red", frame } });
const text = (id) => ({ type: "Text", id, properties: { text: "Row" } });
const line = (node) => node.style.getPropertyValue("--aui-form-line");
const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

test("rows outside a Section are one group: a 35 gap, a track per row, 35 at the end", () => {
    const form = build({ type: "Form", id: 1, children: [color(2), text(3), { type: "Spacer", id: 4 }] });
    assert.equal(form.style.getPropertyValue("--aui-form-phone-rows"), "35px min-content min-content min-content minmax(0, 35px)");
    assert.deepEqual([...form.children].map(line), ["2", "3", "4"]);
    assert.equal(form.style.getPropertyValue("--aui-form-card-first"), "2 / 5", "the group's card spans its rows");
    assert.equal(form.style.getPropertyValue("--aui-form-card-last"), "", "one run of rows: one card");
});

test("a Section is a group with its header above its card, between runs of rows outside a Section", () => {
    const form = build({ type: "Form", id: 1, children: [
        color(2),
        { type: "Section", id: 3, properties: { header: "Network" }, children: [color(4), color(5)] },
        text(6), text(7),
    ] });
    const section = form.children[1];
    const header = section.children[0];
    assert.ok(header.classList.contains("aui-section-header"));
    assert.equal(form.style.getPropertyValue("--aui-form-phone-rows"),
        "35px min-content 27px min-content min-content min-content 35px min-content min-content minmax(0, 35px)",
        "27 before a header, so the cards around it are 58 apart");
    assert.equal(line(form.children[0]), "2");
    assert.equal(line(header), "4", "the header has a track of its own");
    assert.deepEqual([section.children[1], section.children[2]].map(line), ["5", "6"]);
    assert.equal(section.style.getPropertyValue("--aui-form-card"), "5 / 7", "the card spans the rows, not the header");
    assert.deepEqual([form.children[2], form.children[3]].map(line), ["8", "9"]);
    assert.equal(form.style.getPropertyValue("--aui-form-card-first"), "2 / 3");
    assert.equal(form.style.getPropertyValue("--aui-form-card-last"), "8 / 10");
});

test("a header in the first group is 9.33 from the top, and is drawn as iOS 27 draws it", () => {
    const form = build({ type: "Form", id: 1, children: [
        { type: "Section", id: 3, properties: { header: "Network" }, children: [color(4)] },
        { type: "Section", id: 5, children: [color(6)] },
    ] });
    assert.equal(form.style.getPropertyValue("--aui-form-phone-rows"), "9.33px min-content min-content 35px min-content minmax(0, 35px)");
    // An empty Section takes no place, and the group after it is the first (iOS 27.2: Form.emptySectionProbe).
    const after = build({ type: "Form", id: 1, children: [
        { type: "Section", id: 3, children: [] },
        { type: "Section", id: 5, properties: { header: "Two" }, children: [color(6)] },
    ] });
    assert.equal(after.style.getPropertyValue("--aui-form-phone-rows"), "9.33px min-content min-content minmax(0, 35px)");
    assert.equal(after.children[0].style.getPropertyValue("--aui-form-card"), "", "an empty Section draws no card");
    assert.match(css, /\.aui-section-header\.aui-section-header\.aui-section-header \{[^}]*min-height: 24\.67px;\n\s+padding: 0 0 9px;\n\s+color: var\(--aui-foreground-style, var\(--aui-secondary\)\);\n\s+font-size: 17px;\n\s+line-height: 22px;\n\s+font-weight: 600;\n\s+overflow-wrap: anywhere;/);
});

test("a row of a set height under 22 gets the margins that make it 52; others keep 15 and a minimum height", () => {
    const form = build({ type: "Form", id: 1, children: [
        color(2, { width: 20, height: 10 }), color(3, { width: 20, height: 40 }), text(4)] });
    const pad = (row) => row.style.getPropertyValue("--aui-form-row-pad");
    assert.equal(pad(form.children[0]), "21px", "(52 - 10) / 2");
    assert.equal(pad(form.children[1]), "", "40 + 15 + 15 is over 52");
    assert.equal(pad(form.children[2]), "", "a Text row has a minimum height instead (theme.css)");
});

test("a padded view of a set height, a stack of one and a Divider are rows of a set height too", () => {
    const form = build({ type: "Form", id: 1, children: [
        { type: "Color", id: 2, properties: { color: "blue", frame: { width: 50, height: 10 }, padding: 2 } },
        { type: "VStack", id: 3, children: [color(4, { width: 20, height: 10 })] },
        { type: "Divider", id: 5 },
        { type: "Spacer", id: 6 }] });
    const pad = (row) => row.style.getPropertyValue("--aui-form-row-pad");
    assert.equal(pad(form.children[0]), "21px", "the frame's 10, its padding inside it");
    assert.equal(pad(form.children[1]), "21px", "the stack is as tall as its Color");
    assert.equal(pad(form.children[2]), "25.5px", "a 1-point line");
    assert.equal(pad(form.children[3]), "", "a Spacer has a minimum height instead");
});

test("a Form fills its proposal both ways on a phone and follows a change of the size class", () => {
    setSizeClass("compact");
    const form = build({ type: "Form", id: 1, children: [color(2)] });
    assert.ok(form.classList.contains("aui-expands-w") && form.classList.contains("aui-expands-h"));
    dom.document.querySelectorAll = (selector) => (selector === ".aui-form" ? [form] : []);
    setSizeClass("regular");
    assert.ok(!form.classList.contains("aui-expands-w") && !form.classList.contains("aui-expands-h"));
});

test("the phone Form's rules: a grid of the listed tracks over the grouped background, rows in the content column, cards behind them", () => {
    const start = css.indexOf("/* The iOS inset-grouped Form");
    assert.ok(start > css.indexOf(":where(.aui-size-compact) {"), "in the phone rules");
    const phone = css.slice(start, css.indexOf("\n}\n", start));
    assert.match(phone, /grid-template-columns: \[card-start\] 20px \[content-start\] minmax\(0, 1fr\) \[content-end\] 20px \[card-end\];/);
    assert.match(phone, /grid-template-rows: var\(--aui-form-phone-rows, none\);/);
    assert.match(phone, /padding: 0 16px;\n        background: var\(--aui-grouped-background\);\n        overflow-y: auto;/);
    assert.match(phone, /margin: var\(--aui-form-row-pad, 15px\) 0;/);
    assert.match(phone, /\.aui-form \.aui-form-row\.aui-form-row:not\(\.aui-box-fixed-h, \.aui-shape, \[style\*="--aui-form-row-pad"\]\) \{ min-height: 22px; \}/);
    assert.match(phone, /\.aui-form \.aui-form-contents > \.aui-section-header\.aui-section-header\.aui-section-header \{\n\s+grid-column: content;/,
        "only the header of a Section of the Form's own, not one in a row's stack");
    assert.match(phone, /\.aui-form\[style\*="--aui-form-card-last"\]::after \{ grid-row: var\(--aui-form-card-last\); order: -1; \}/);
    assert.match(phone, /\.aui-vstack > \.aui-form, \.aui-vstack > \.aui-group > \.aui-form \{ flex-basis: 0; \}/);
});

// iOS 27.2 (Form.disclosureProbe): a Form's rows are separated as an inset List's, 1 point across the content column
// from the row's leading edge, none under the last row of a card (placePhoneFormRows marks it).
test("on a phone a Form's rows are separated as iOS 27 separates them, not under a card's last row", () => {
    assert.match(css, /\.aui-form\.aui-form \{[^}]*container-type: inline-size;/);
    assert.match(css, /\.aui-form \.aui-form-row:not\(\.aui-form, \.aui-section-header, \.aui-form-row-card-last, \.aui-disclosure-content > \*\)::after \{\n\s+content: "";\n\s+position: absolute;\n\s+inset-inline-start: 0;\n\s+bottom: calc\(-1 \* var\(--aui-form-row-pad, 15px\)\);\n\s+width: calc\(100cqw - 40px\);\n\s+height: 1px;\n\s+background: var\(--aui-phone-row-separator\);/);
    // A DisclosureGroup row has no margins, so its line is on its bottom edge; a Circle's own 100cqw would be its width.
    assert.match(css, /\.aui-form \.aui-disclosure\.aui-form-row\.aui-form-row::after \{ bottom: 0; \}/);
    assert.match(css, /\.aui-form \.aui-circle\.aui-form-row\.aui-form-row::after \{ width: 100%; \}/);
});

test("the last row of each card is marked, so no separator is drawn under it", () => {
    const form = build({ type: "Form", id: 1, children: [
        color(2),
        { type: "Section", id: 3, properties: { header: "Network" }, children: [color(4), color(5)] },
        text(6), text(7),
    ] });
    const section = form.children[1];
    const last = (node) => node.classList.contains("aui-form-row-card-last");
    assert.deepEqual([form.children[0], section.children[1], section.children[2], form.children[2], form.children[3]].map(last),
        [true, false, true, false, true]);
});

test("the first row of each card is marked, so a pressed one takes the card corners", () => {
    const form = build({ type: "Form", id: 1, children: [
        color(2),
        { type: "Section", id: 3, properties: { header: "Network" }, children: [color(4), color(5)] },
        text(6), text(7),
    ] });
    const section = form.children[1];
    const first = (node) => node.classList.contains("aui-form-row-card-first");
    assert.deepEqual([form.children[0], section.children[1], section.children[2], form.children[2], form.children[3]].map(first),
        [true, true, false, true, false]);
});

test("on a phone a Form's cards have iOS 27's 26-point corners", () => {
    assert.match(css, /\.aui-form \.aui-section\[style\*="--aui-form-card"\]::before \{\n\s+content: "";\n\s+grid-column: card;\n\s+align-self: stretch;\n\s+justify-self: stretch;\n\s+border-radius: 26px;/);
});
