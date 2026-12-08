// Tests for the placement of a Grid's cells on the web renderer (placeGridCells in InsertionHelper.js, Grid.js): each
// shown cell gets an explicit row and column so cells line up into columns across rows of different lengths, and, as
// in SwiftUI, an EmptyView takes no cell and a row of nothing but EmptyViews takes no row (measured on macOS:
// grid-emptyview-takes-no-cell, grid-emptyview-row-takes-no-row).

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeElement, makeLogger } from "./dom-stub.mjs";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

let buildElementView, ActionUIModel, ActionUIElement, placeGridCells;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
    ({ placeGridCells } = await import("../src/Helpers/InsertionHelper.js"));
});
beforeEach(() => { installDom(); });

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx);
}

const color = (id) => ({ type: "Color", id, properties: { color: "red" } });
const empty = (id) => ({ type: "EmptyView", id });
const cellOf = (grid, id) => grid.children.find((child) => child.dataset.auiId === String(id));
const place = (cell) => [cell.style.gridRow, cell.style.gridColumn];

test("an EmptyView takes no cell: the next view moves into its column", () => {
    const grid = build({ type: "Grid", id: 1, rows: [[empty(2), color(3)], [color(4), color(5)]] });
    assert.deepEqual(place(cellOf(grid, 3)), ["1", "1"]);
    assert.deepEqual(place(cellOf(grid, 4)), ["2", "1"]);
    assert.deepEqual(place(cellOf(grid, 5)), ["2", "2"]);
    assert.equal(grid.style.gridTemplateColumns, "repeat(2, auto)");
});

test("an EmptyView with a frame or padding takes no cell either", () => {
    for (const properties of [{ frame: { width: 40, height: 40 } }, { padding: 20 }]) {
        const grid = build({ type: "Grid", id: 1, rows: [[{ type: "EmptyView", id: 2, properties }, color(3)], [color(4), color(5)]] });
        const wrapper = grid.children.find((child) => child.classList.contains("aui-wraps-empty"));
        assert.ok(wrapper, "the wrapper says it holds an EmptyView");
        assert.deepEqual(place(cellOf(grid, 3)), ["1", "1"]);
        assert.equal(grid.style.gridTemplateColumns, "repeat(2, auto)");
    }
    assert.match(css, /\.aui-grid > \.aui-wraps-empty \{ display: none; \}/);
});

test("a row of nothing but EmptyViews takes no row", () => {
    const grid = build({ type: "Grid", id: 1, rows: [[color(2)], [empty(3), empty(4)], [color(5)]] });
    assert.deepEqual(place(cellOf(grid, 2)), ["1", "1"]);
    assert.deepEqual(place(cellOf(grid, 5)), ["2", "1"]);
    assert.equal(grid.style.gridTemplateColumns, "repeat(1, auto)");
});

test("placeGridCells: rows of different lengths, and the column count", () => {
    const cell = (className = "") => { const node = makeElement("div"); node.className = className; return node; };
    const rows = [[cell(), cell(), cell()], [cell("aui-empty"), cell()], [cell("aui-empty")]];
    assert.equal(placeGridCells(rows), 3);
    assert.deepEqual(rows[0].map(place), [["1", "1"], ["1", "2"], ["1", "3"]]);
    assert.deepEqual(place(rows[1][1]), ["2", "1"]);
    assert.equal(placeGridCells([]), 0);
});

test("a row inserted or a cell removed at runtime reflows past EmptyViews", () => {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const grid = buildElementView(ActionUIElement.fromObject({ type: "Grid", id: 1, rows: [[color(2), color(3)]] }, logger), ctx);
    const binding = model.containerBindings.get(1).rows;
    const inserted = [empty(4), empty(5), color(6)].map((cell) => buildElementView(ActionUIElement.fromObject(cell, logger), ctx));
    binding.insertRow(inserted.slice(0, 2), 0); // a row of only EmptyViews: no row
    binding.insertRow([inserted[2]], 0);
    assert.deepEqual(place(cellOf(grid, 6)), ["1", "1"]);
    assert.deepEqual(place(cellOf(grid, 2)), ["2", "1"]);
    binding.removeCell(2, cellOf(grid, 2));
    assert.deepEqual(place(cellOf(grid, 3)), ["2", "1"]);
});
