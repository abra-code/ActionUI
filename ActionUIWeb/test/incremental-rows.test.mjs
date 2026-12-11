// Tests for Tier 2 incremental rows: the common-prefix diff (src/Helpers/RowDiff.js)
// and its two consumers - the template repeater (Helpers/TemplateHelper.renderTemplateRows,
// used by the Lazy stacks/grids) and List's selectable data rows (Views/List.js
// buildDataRows). The rows API re-sends the whole array on append, so the diff must
// keep the unchanged prefix nodes in place (and, for List, the selection) and build
// only the new tail. These assert DOM/node identity and the row count the diff
// produces; pixel layout is a browser concern the headless stub does not model.

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";
import { rowsEqual, commonRowPrefix } from "../src/Helpers/RowDiff.js";

let buildElementView, ActionUIModel, ActionUIElement;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view as a side effect
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});

function hasClass(node, cls) {
    const cn = node?.className;
    if (typeof cn === "string" && cn.split(/\s+/).includes(cls)) return true;
    return !!node?.classList?.contains?.(cls);
}
function findByClass(node, cls) {
    if (hasClass(node, cls)) return node;
    for (const child of node?.children ?? []) {
        const hit = findByClass(child, cls);
        if (hit) return hit;
    }
    return null;
}

// Builds an element to its DOM through the full registry path; returns the model
// (with dispatchAction stubbed to a recorder) and the located inner node.
function build(raw, innerClass) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const dispatched = [];
    model.dispatchAction = (id, viewID, idx, context) => dispatched.push({ id, viewID, idx, context });
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const root = buildElementView(element, ctx);
    return { model, dispatched, inner: findByClass(root, innerClass) };
}

const TEXT_TEMPLATE = { type: "Text", properties: { text: "$1" } };

// The `index`-th node with `tag` under `node`, depth first.
function findByTag(node, tag, index) {
    const hits = [];
    const walk = (n) => { if (n?.tagName === tag) hits.push(n); for (const child of n?.children ?? []) walk(child); };
    walk(node);
    return hits[index];
}

// ---- RowDiff (pure) ----

test("commonRowPrefix: an append keeps the whole old prefix", () => {
    assert.equal(commonRowPrefix([["a"], ["b"]], [["a"], ["b"], ["c"]]), 2);
});
test("commonRowPrefix: a mid-list edit stops at the first change", () => {
    assert.equal(commonRowPrefix([["a"], ["b"], ["c"]], [["a"], ["x"], ["c"]]), 1);
});
test("commonRowPrefix: a truncation keeps the surviving prefix", () => {
    assert.equal(commonRowPrefix([["a"], ["b"], ["c"]], [["a"]]), 1);
});
test("rowsEqual: shallow per-column compare", () => {
    assert.ok(rowsEqual(["a", "b"], ["a", "b"]));
    assert.ok(!rowsEqual(["a"], ["a", "b"]));
    assert.ok(!rowsEqual(["a", "b"], ["a", "c"]));
});

// ---- VStack template repeater (VStack.swift has one too) ----

test("VStack template: one instance per row, substituted; static children are ignored; rows can be cleared", () => {
    const { model, inner } = build(
        { type: "VStack", id: 210, properties: { spacing: 6 }, template: TEXT_TEMPLATE,
          children: [{ type: "Text", properties: { text: "static" } }] }, "aui-vstack");
    assert.equal(inner.children.length, 0, "no rows until the host sets them");
    assert.deepEqual(model.getElementState(210, "content"), [], "the row store starts empty");
    model.setElementState(210, "content", [["a"], ["b"]]);
    assert.deepEqual(inner.children.map((c) => c.textContent), ["a", "b"]);
    const firstBefore = inner.children[0];
    model.setElementState(210, "content", [["a"], ["b"], ["c"]]);
    assert.equal(inner.children[0], firstBefore, "the unchanged prefix instance was not rebuilt");
    model.setElementState(210, "content", []);
    assert.equal(inner.children.length, 0);
});

test("VStack template: a Button in a row fires with the VStack's id and the row index", () => {
    const { model, inner, dispatched } = build(
        { type: "VStack", id: 211, template: { type: "Button", properties: { title: "$1", actionID: "row.tap" } } }, "aui-vstack");
    model.setElementState(211, "content", [["a"], ["b"]]);
    findByTag(inner, "BUTTON", 1).fire("click");
    assert.deepEqual(dispatched.filter((d) => d.id === "row.tap").map((d) => [d.viewID, d.idx]), [[211, 1]]);
});

test("VStack template: rows that fill the width make the VStack and its HStack fill it, as static children do", () => {
    const fillingRow = { type: "HStack", children: [{ type: "Text", properties: { text: "$1" } }, { type: "Spacer" }] };
    const { model, inner } = build(
        { type: "HStack", children: [{ type: "VStack", id: 212, template: fillingRow }, { type: "Text", properties: { text: "x" } }] },
        "aui-vstack");
    const outer = inner.parentNode;
    assert.ok(!hasClass(inner, "aui-expands-w"), "no rows yet: nothing fills");
    model.setElementState(212, "content", [["a"], ["b"]]);
    assert.ok(hasClass(inner, "aui-expands-w"), "the VStack's extent pass runs again for the new rows");
    assert.ok(hasClass(outer, "aui-expands-w"), "and its parent's");
    model.setElementState(212, "content", []);
    assert.ok(!hasClass(inner, "aui-expands-w"), "cleared rows: nothing fills again");
});

// ---- LazyVStack template repeater ----

test("LazyVStack template: append builds only the new tail (prefix reused)", () => {
    const { model, inner } = build(
        { type: "LazyVStack", id: 200, properties: {}, template: TEXT_TEMPLATE }, "aui-lazyvstack");
    model.setElementState(200, "content", [["a"], ["b"]]);
    assert.equal(inner.children.length, 2);
    const firstBefore = inner.children[0];
    model.setElementState(200, "content", [["a"], ["b"], ["c"]]);
    assert.equal(inner.children.length, 3);
    assert.equal(inner.children[0], firstBefore, "the unchanged prefix instance was not rebuilt");
});

test("LazyVStack template: truncation drops the tail", () => {
    const { model, inner } = build(
        { type: "LazyVStack", id: 201, properties: {}, template: TEXT_TEMPLATE }, "aui-lazyvstack");
    model.setElementState(201, "content", [["a"], ["b"], ["c"]]);
    model.setElementState(201, "content", [["a"]]);
    assert.equal(inner.children.length, 1);
});

test("LazyVStack template: a rows change leaves an overlay appended to it (a root view) in place", () => {
    const { model, inner } = build(
        { type: "LazyVStack", id: 203, properties: {}, template: TEXT_TEMPLATE }, "aui-lazyvstack");
    model.setElementState(203, "content", [["a"], ["b"]]);
    const toast = document.createElement("div");
    toast.className = "aui-overlay aui-toast";
    inner.appendChild(toast);
    model.setElementState(203, "content", [["a"], ["b"], ["c"]]);
    assert.ok(inner.children.includes(toast), "an append keeps the overlay");
    model.setElementState(203, "content", [["x"]]);
    assert.ok(inner.children.includes(toast), "a rebuild keeps the overlay");
    assert.equal(inner.children.length, 2);
});

test("LazyVStack template: a mid-list edit rebuilds from the change, keeps the prefix", () => {
    const { model, inner } = build(
        { type: "LazyVStack", id: 202, properties: {}, template: TEXT_TEMPLATE }, "aui-lazyvstack");
    model.setElementState(202, "content", [["a"], ["b"], ["c"]]);
    const firstBefore = inner.children[0];
    const secondBefore = inner.children[1];
    model.setElementState(202, "content", [["a"], ["x"], ["c"]]);
    assert.equal(inner.children.length, 3);
    assert.equal(inner.children[0], firstBefore, "row 0 unchanged -> reused");
    assert.notEqual(inner.children[1], secondBefore, "row 1 changed -> rebuilt");
});

// ---- List selectable data rows ----

function buildList(id) {
    return build({ type: "List", id, properties: { actionID: "pick" }, template: TEXT_TEMPLATE }, "aui-list");
}

test("List data rows: append preserves the prefix node identity and the selection", () => {
    const { model, inner } = buildList(210);
    model.setElementState(210, "content", [["a"], ["b"]]);
    const row0 = inner.children[0];
    row0.fire("click"); // selects "a" (stub node has no closest(), so the guard passes)
    assert.ok(row0.classList.contains("aui-list-row-selected"), "row 0 is selected after the click");
    model.setElementState(210, "content", [["a"], ["b"], ["c"]]);
    assert.equal(inner.children.length, 3);
    assert.equal(inner.children[0], row0, "the prefix row node was reused");
    assert.ok(row0.classList.contains("aui-list-row-selected"), "the selection survived the append");
});

test("List data rows: a truncation that drops the selected row clears the selection", () => {
    const { model, inner } = buildList(211);
    model.setElementState(211, "content", [["a"], ["b"], ["c"]]);
    inner.children[2].fire("click"); // selects "c"
    assert.ok(inner.children[2].classList.contains("aui-list-row-selected"));
    model.setElementState(211, "content", [["a"]]); // "c" is gone
    assert.equal(inner.children.length, 1);
    assert.ok(!inner.children[0].classList.contains("aui-list-row-selected"), "selection cleared (its row is gone)");
});

test("List data rows: a change to another column of the selected row keeps it selected", () => {
    const { model, inner } = buildList(212);
    model.setElementState(212, "content", [["a", "1"], ["b", "2"]]);
    inner.children[1].fire("click"); // selects "b"
    assert.equal(model.getElementValue(212), "b\t2");
    model.setElementState(212, "content", [["b", "3"], ["a", "1"]]); // "b" changed and moved up
    assert.equal(model.getElementValue(212), "b\t3", "the value takes the row's new columns");
    assert.ok(inner.children[0].classList.contains("aui-list-row-selected"), "the row stays highlighted");
    assert.ok(!inner.children[1].classList.contains("aui-list-row-selected"));
});

test("List data rows: an identical row keeps the selection over an earlier row with the same first column", () => {
    const { model, inner } = buildList(213);
    model.setElementState(213, "content", [["a", "1"], ["a", "2"]]);
    inner.children[1].fire("click"); // selects the second "a"
    model.setElementState(213, "content", [["a", "1"], ["a", "2"], ["c", "3"]]);
    assert.equal(model.getElementValue(213), "a\t2");
    assert.ok(inner.children[1].classList.contains("aui-list-row-selected"));
});

test("List data rows: of several rows sharing a first column, the same one stays selected", () => {
    const { model, inner } = buildList(214);
    model.setElementState(214, "content", [["a", "1"], ["a", "2"]]);
    inner.children[1].fire("click"); // selects the second "a"
    model.setElementState(214, "content", [["b", "0"], ["a", "1"], ["a", "3"]]);
    assert.equal(model.getElementValue(214), "a\t3", "the second a, with its new columns");
    assert.ok(inner.children[2].classList.contains("aui-list-row-selected"));
    model.setElementState(214, "content", [["a", "9"]]);
    assert.equal(model.getElementValue(214), "", "with one a left, which one went is unknown, so the selection clears");
});

test("RowSelection: an empty row is not a row with an empty first column, and cells compare as strings", async () => {
    const { reconciledSelection } = await import("../src/Helpers/RowSelection.js");
    assert.deepEqual(reconciledSelection(["", "x"], [["", "x"]], [[], ["", "y"]]), ["", "y"]);
    assert.deepEqual(reconciledSelection(["", "x"], [["", "x"]], [[]]), []);
    assert.deepEqual(reconciledSelection(["7", "x"], [["7", "x"]], [[7, "y"]]), [7, "y"]);
    assert.deepEqual(reconciledSelection(["7", "x"], [["7", "x"]], [[7, "x"]]), ["7", "x"]);
});

// ---- Table data rows (<tbody>) ----

// Table builds a <table> inside the .aui-table-scroll wrapper; the data rows are
// <tr> in <tbody>. Selection is held as an index (selectedIndex) and the click handler
// takes no event arg, so a bare fire("click") selects the row.
function buildTable(id) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const raw = { type: "Table", id, properties: { columns: ["A", "B"], widths: [80, 80], actionID: "pick" } };
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const root = buildElementView(element, ctx);
    const table = findByClass(root, "aui-table-scroll").children.find((c) => c.tagName === "TABLE");
    const tbody = table.children.find((c) => c.tagName === "TBODY");
    return { model, tbody };
}

test("Table data rows: append preserves the prefix <tr> identity and the selection", () => {
    const { model, tbody } = buildTable(220);
    model.setElementState(220, "content", [["a", "1"], ["b", "2"]]);
    const row0 = tbody.children[0];
    row0.fire("click"); // selects index 0
    assert.ok(row0.classList.contains("aui-table-row-selected"), "row 0 selected after the click");
    model.setElementState(220, "content", [["a", "1"], ["b", "2"], ["c", "3"]]);
    assert.equal(tbody.children.length, 3);
    assert.equal(tbody.children[0], row0, "the prefix <tr> was reused");
    assert.ok(row0.classList.contains("aui-table-row-selected"), "the selection survived the append");
});

test("Table data rows: a truncation that drops the selected row clears the selection", () => {
    const { model, tbody } = buildTable(221);
    model.setElementState(221, "content", [["a", "1"], ["b", "2"], ["c", "3"]]);
    tbody.children[2].fire("click"); // selects index 2
    assert.ok(tbody.children[2].classList.contains("aui-table-row-selected"));
    model.setElementState(221, "content", [["a", "1"]]); // index 2 is gone
    assert.equal(tbody.children.length, 1);
    assert.ok(!tbody.children[0].classList.contains("aui-table-row-selected"), "selection cleared (its row is gone)");
});

test("Table data rows: a row inserted above the selected row does not move the selection", () => {
    const { model, tbody } = buildTable(222);
    model.setElementState(222, "content", [["a", "1"], ["b", "2"]]);
    tbody.children[1].fire("click"); // selects "b"
    model.setElementState(222, "content", [["new", "0"], ["a", "1"], ["b", "2"]]);
    assert.equal(model.getElementValue(222), "b\t2", "still b, not the row now at index 1");
    assert.ok(tbody.children[2].classList.contains("aui-table-row-selected"));
    assert.ok(!tbody.children[1].classList.contains("aui-table-row-selected"));
});

test("Table data rows: a change to another column of the selected row keeps it selected", () => {
    const { model, tbody } = buildTable(223);
    model.setElementState(223, "content", [["a", "1"], ["b", "2"]]);
    tbody.children[1].fire("click"); // selects "b"
    model.setElementState(223, "content", [["b", "3"], ["a", "1"]]); // "b" changed and moved up
    assert.equal(model.getElementValue(223), "b\t3");
    assert.ok(tbody.children[0].classList.contains("aui-table-row-selected"));
});

test("Table data rows: of identical rows, the selected one stays selected across an append", () => {
    const { model, tbody } = buildTable(224);
    model.setElementState(224, "content", [["a", "1"], ["a", "1"]]);
    tbody.children[1].fire("click"); // selects the second, identical row
    model.setElementState(224, "content", [["a", "1"], ["a", "1"], ["c", "3"]]);
    assert.ok(tbody.children[1].classList.contains("aui-table-row-selected"));
    assert.ok(!tbody.children[0].classList.contains("aui-table-row-selected"));
});
