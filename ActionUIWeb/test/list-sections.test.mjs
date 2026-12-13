// Tests for a Section among a List's children (List.js, Section.js): its children are the List's own rows, each
// selectable by its id, under its header, which is no row, as SwiftUI makes them (measured on iOS 27.2 and macOS 27)
// and as Android, Linux and Windows do. A Section inside one of those rows, or in a row's view, is laid out there.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, setSizeClass;

before(async () => {
    installDom();
    await import("../src/ActionUI.js");
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
    ({ setSizeClass } = await import("../src/Helpers/Modality.js"));
});
beforeEach(() => { installDom(); setSizeClass(null); });

const classes = (node) => String(node?.className ?? "").split(/\s+/);
function all(node, cls, out = []) {
    if (classes(node).includes(cls)) out.push(node);
    for (const child of node?.children ?? []) all(child, cls, out);
    return out;
}
// The text of a node and of every node inside it (the test DOM's textContent is the node's own).
const text = (node) => (node.textContent ?? "") + [...(node.children ?? [])].map(text).join("");
function byId(node, id) {
    if (node?.dataset?.auiId === String(id)) return node;
    for (const child of node?.children ?? []) {
        const found = byId(child, id);
        if (found) return found;
    }
    return null;
}

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const fired = [];
    model.dispatchAction = (actionID, viewID, viewPartID, context) => fired.push([actionID, viewID, viewPartID, context]);
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    model.buildFn = (el, parentType, environment) =>
        buildElementView(el, parentType === undefined && environment === undefined ? ctx : { ...ctx, ...environment, parentType });
    const root = buildElementView(element, ctx);
    model.rootNode = root;
    model.findNode = (id) => byId(root, id); // the test DOM's querySelector finds nothing
    return { model, fired, root };
}

const txt = (id, t) => ({ type: "Text", id, properties: { text: t } });
const list = (properties = { actionID: "pick" }) => ({ type: "List", id: 1, properties, children: [
    { type: "Section", id: 3, properties: { header: "First" }, children: [txt(10, "Alpha"), txt(11, "Beta")] },
    { type: "Section", id: 4, children: [txt(12, "NoHeader")] },
    txt(14, "Loose"),
] });

test("a Section's children are the List's rows, and its header is no row", () => {
    const { root } = build(list());
    const rows = all(root, "aui-list-row");
    assert.deepEqual(rows.map(text), ["Alpha", "Beta", "NoHeader", "Loose"]);
    assert.deepEqual(rows.map((row) => row.dataset.auiRowId), ["10", "11", "12", "14"]);
    const sections = all(root, "aui-list-section");
    assert.equal(sections.length, 2);
    assert.equal(sections[0].dataset.auiId, "3", "the Section keeps its node and id");
    assert.equal(text(all(sections[0], "aui-section-header")[0]), "First");
    assert.equal(all(sections[1], "aui-section-header").length, 0, "no header, no header node");
    assert.equal(sections[0].getAttribute("role"), "group");
    assert.equal(sections[0].getAttribute("aria-label"), "First");
});

test("a row in a Section selects by its own id and fires the actionID with it", () => {
    const { model, fired, root } = build(list());
    const rows = all(root, "aui-list-row");
    rows[1].fire("click");
    assert.equal(model.getElementValue(1), "11");
    assert.deepEqual(fired, [["pick", 1, 0, 11]]);
    assert.ok(rows[1].classList.contains("aui-list-row-selected"));
    assert.ok(!rows[0].classList.contains("aui-list-row-selected"));
    model.setElementValue(1, 0, "14");
    assert.ok(rows[3].classList.contains("aui-list-row-selected") && !rows[1].classList.contains("aui-list-row-selected"));
});

test("the arrow keys move across the Sections' rows and the List's own", () => {
    const { model, root } = build(list());
    const rows = all(root, "aui-list-row");
    rows[1].fire("keydown", { key: "ArrowDown" });
    assert.equal(model.getElementValue(1), "12");
    rows[2].fire("keydown", { key: "ArrowDown" });
    assert.equal(model.getElementValue(1), "14");
    rows[3].fire("keydown", { key: "Home" });
    assert.equal(model.getElementValue(1), "10");
});

test("without an actionID a Section's rows are rows that do not select", () => {
    const { model, root } = build(list({}));
    const rows = all(root, "aui-list-row");
    assert.equal(rows.length, 4);
    rows[0].fire("click");
    assert.equal(model.getElementValue(1), "");
    assert.equal(rows[0].getAttribute("role"), null);
});

test("a child inserted in a Section, or a Section inserted in the List, makes rows that select", () => {
    const { model, fired, root } = build(list());
    model.insertElement(3, txt(20, "Inserted"));
    model.insertElement(1, { type: "Section", id: 5, properties: { header: "Later" }, children: [txt(21, "Late")] });
    const rows = all(root, "aui-list-row");
    assert.deepEqual(rows.map(text), ["Alpha", "Beta", "Inserted", "NoHeader", "Loose", "Late"]);
    rows[2].fire("click");
    rows[5].fire("click");
    assert.deepEqual(fired, [["pick", 1, 0, 20], ["pick", 1, 0, 21]]);
    rows[4].fire("keydown", { key: "ArrowDown" });
    assert.equal(model.getElementValue(1), "21");
});

test("a Section inside a row's view, or inside a Section, is laid out there, not as the List's rows", () => {
    const { root } = build({ type: "List", id: 1, properties: { actionID: "pick" }, children: [
        { type: "VStack", id: 2, children: [{ type: "Section", id: 3, properties: { header: "In" }, children: [txt(10, "A")] }] },
        { type: "Section", id: 4, children: [
            { type: "Section", id: 5, properties: { header: "Nested" }, children: [txt(11, "B"), txt(12, "C")] }] },
    ] });
    const rows = all(root, "aui-list-row");
    assert.deepEqual(rows.map((row) => row.dataset.auiRowId), ["2", "5"]);
    assert.equal(all(root, "aui-list-section").length, 1, "only the List's own Section");
});

test("a Section with padding, a frame or a background view still makes the List's rows, not a row holding them", () => {
    const section = (id, extra, rowId) => ({ type: "Section", id, properties: { header: "H" }, ...extra, children: [txt(rowId, `R${rowId}`)] });
    const { model, root } = build({ type: "List", id: 1, properties: { actionID: "pick" }, children: [
        section(3, { properties: { header: "H", padding: 8 } }, 10),
        section(4, { properties: { header: "H", frame: { width: 100 } } }, 11),
        section(5, { background: { type: "Color", properties: { color: "red" } } }, 12),
    ] });
    model.insertElement(1, section(6, { properties: { header: "H", padding: 4 } }, 13));
    const rows = all(root, "aui-list-row");
    assert.deepEqual(rows.map((row) => row.dataset.auiRowId), ["10", "11", "12", "13"]);
    assert.deepEqual([...root.children].map((child) => child.dataset.auiId), ["3", "4", "5", "6"], "the Sections are the List's children");
    model.setElementValue(1, 0, "13");
    assert.deepEqual(all(root, "aui-list-row-selected").map(text), ["R13"]);
    model.removeElement(6);
    assert.deepEqual(all(root, "aui-list-row").map(text), ["R10", "R11", "R12"]);
});

test("a Section in a Group among a List's children is laid out in the Group's row", () => {
    const { root } = build({ type: "List", id: 1, properties: { actionID: "pick" }, children: [
        { type: "Group", id: 5, children: [{ type: "Section", id: 3, properties: { header: "First" }, children: [txt(10, "Alpha")] }] },
        txt(14, "Loose"),
    ] });
    assert.deepEqual(all(root, "aui-list-row").map((row) => row.dataset.auiRowId), ["5", "14"]);
    assert.equal(all(root, "aui-list-section").length, 0);
});

test("an inserted Section takes no aria-selected, and the arrow keys pass over a hidden Section's rows", () => {
    const { model, root } = build(list());
    model.insertElement(1, { type: "Section", id: 5, properties: { header: "Later" }, children: [txt(21, "Late")] });
    assert.equal(all(root, "aui-list-section")[2].getAttribute("aria-selected"), null);
    const rows = all(root, "aui-list-row");
    rows[2].checkVisibility = () => false; // NoHeader, as WebKit reports a row of a hidden Section
    rows[1].fire("keydown", { key: "ArrowDown" });
    assert.equal(model.getElementValue(1), "14", "from Beta past NoHeader to Loose");
});

test("a Section in a template row is laid out in the row", () => {
    const { model, root } = build({ type: "List", id: 1, template: { type: "Section", properties: { header: "$1" }, children: [
        { type: "Text", properties: { text: "$2" } }] } });
    model.setElementState(1, "content", [["H", "a"]]);
    assert.equal(all(root, "aui-list-section").length, 0);
    assert.equal(all(root, "aui-list-row").length, 1);
});

// The look, as theme.css draws it (measured in a hidden WKWebView against iOS 27.2 and macOS 27): a Section's node
// draws nothing; its header is macOS's on a desktop, a Form's in a phone's inset List, and a line of its own in a
// phone's plain List.
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

test("a List's Section draws nothing itself, and its header is macOS's on a desktop", () => {
    assert.match(css, /\n\.aui-list-section \{ display: contents; \}/);
    assert.match(css, /\n\.aui-list > \.aui-list-section > \.aui-section-header \{\n\s+padding: 27\.5px 10px 6\.5px;[^}]*border-bottom: 1px solid var\(--aui-control-border\);\n\s+font-weight: 700;\n\s+line-height: 13px;/);
    assert.match(css, /\n\.aui-list > \.aui-list-section:first-child > \.aui-section-header \{ padding-top: 8px; margin-bottom: 8\.5px; \}/);
    assert.match(css, /\n\.aui-list > \.aui-list-section:not\(:first-child\) > \.aui-list-row:first-child \{ margin-top: 20px; \}/);
    assert.match(css, /\n\.aui-list > \.aui-list-row:is\(:last-child, :has\(\+ \.aui-list-section:empty:last-child\)\), \.aui-list > \.aui-list-section:is\(:last-child, :has\(\+ \.aui-list-section:empty:last-child\)\) > \.aui-list-row:last-child \{ border-bottom: none; \}/);
});

test("on a phone an inset List's Sections are cards under a Form's headers, and a plain List's headers are lines", () => {
    const inset = String.raw`\.aui-list:not\(\.aui-list-style-plain, \.aui-list-style-sidebar\)`;
    assert.match(css, new RegExp(String.raw`${inset} > \.aui-list-section > \.aui-section-header\.aui-section-header \{[^}]*margin: 27px 16px 0;\n\s+padding: 0 20px 9px;[^}]*font-size: 17px;\n\s+line-height: 22px;\n\s+font-weight: 600;`));
    assert.match(css, new RegExp(String.raw`${inset} > \.aui-list-section:first-child > \.aui-section-header\.aui-section-header \{ margin-top: 9\.33px; \}`));
    assert.match(css, new RegExp(String.raw`${inset} > \.aui-list-section > \.aui-list-row:first-child \{ margin-top: 35px; \}`));
    assert.match(css, /\.aui-list-style-plain > \.aui-list-section > \.aui-section-header\.aui-section-header \{[^}]*margin: 21px 0 0;\n\s+padding: 10\.33px 16px 8px;/);
    assert.match(css, /\.aui-list-style-plain > \.aui-list-section > \.aui-list-row\.aui-list-row:first-child \{ margin-top: 0; \}/);
});

test("a sidebar's Section header is a row-tall block with no line, 2 left of the rows' text", () => {
    assert.match(css, /\n\.aui-list-style-sidebar > \.aui-list-section > \.aui-section-header\.aui-section-header \{\n\s+padding: 12\.5px 8px 6\.5px;\n\s+margin-bottom: 0;\n\s+border-bottom: none;\n\}/);
});
