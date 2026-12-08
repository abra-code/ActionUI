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
// The child of `parent` that holds the view with `id`: the view itself, or the frame box around it.
const holds = (node, id) => node.dataset?.auiId === String(id) || [...node.children].some((child) => holds(child, id));
const cellOf = (parent, id) => parent.children.find((child) => holds(child, id));
// A cell's row and column, counted from 1: the cells are on the odd grid lines, the spacing tracks between them.
const place = (cell) => [cell.style.gridRow, cell.style.gridColumn].map((line) => String((parseInt(line, 10) + 1) / 2));

test("an EmptyView takes no cell: the next view moves into its column", () => {
    const grid = build({ type: "Grid", id: 1, rows: [[empty(2), color(3)], [color(4), color(5)]] });
    assert.deepEqual(place(cellOf(grid, 3)), ["1", "1"]);
    assert.deepEqual(place(cellOf(grid, 4)), ["2", "1"]);
    assert.deepEqual(place(cellOf(grid, 5)), ["2", "2"]);
    assert.equal(grid.style.gridTemplateColumns, "minmax(0, 1fr) 8px minmax(0, 1fr)", "two columns, not three");
});

test("an EmptyView with a frame or padding takes no cell either", () => {
    for (const properties of [{ frame: { width: 40, height: 40 } }, { padding: 20 }]) {
        const grid = build({ type: "Grid", id: 1, rows: [[{ type: "EmptyView", id: 2, properties }, color(3)], [color(4), color(5)]] });
        const wrapper = grid.children.find((child) => child.classList.contains("aui-wraps-empty"));
        assert.ok(wrapper, "the wrapper says it holds an EmptyView");
        assert.deepEqual(place(cellOf(grid, 3)), ["1", "1"]);
        assert.equal(grid.style.gridTemplateColumns, "minmax(0, 1fr) 8px minmax(0, 1fr)");
    }
    assert.match(css, /\.aui-grid > \.aui-wraps-empty,[^{]*\{ display: none; \}/);
});

test("a row of nothing but EmptyViews takes no row", () => {
    const grid = build({ type: "Grid", id: 1, rows: [[color(2)], [empty(3), empty(4)], [color(5)]] });
    assert.deepEqual(place(cellOf(grid, 2)), ["1", "1"]);
    assert.deepEqual(place(cellOf(grid, 5)), ["2", "1"]);
    assert.equal(grid.style.gridTemplateColumns, "minmax(0, 1fr)");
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

// The tracks (ModifierResolver.markGridTracks): a column (row) holding a cell that fills its width (height) is
// flexible, and flexible tracks share what the others leave, as SwiftUI shares a Grid's size (measured on macOS:
// grid-flexible-cell, grid-flexible-lines, grid-in-hstack-shares).
const sized = (id, width, height) => ({ type: "Color", id, properties: { color: "red", frame: { width, height } } });

test("a column or row holding a filling cell is flexible, and the Grid fills that way", () => {
    const grid = build({ type: "Grid", id: 1, rows: [[sized(2, 50, 20), color(3)], [sized(4, 80, 30), sized(5, 30, 10)]] });
    assert.equal(grid.style.gridTemplateColumns, "auto 8px minmax(0, 1fr)");
    assert.equal(grid.style.gridTemplateRows, "minmax(0, 1fr) 8px auto");
    assert.ok(grid.classList.contains("aui-expands-w") && grid.classList.contains("aui-expands-h"));
    assert.match(css, /\.aui-grid-explicit > \.aui-expands-w,[^{]*\{ justify-self: stretch; \}/);
    assert.match(css, /\.aui-grid-explicit > \.aui-cap-width,[^{]*\{ width: 100%; \}/, "a capped cell is placed by the alignment, not stretched");
    assert.match(css, /\.aui-hstack > :is\(\.aui-grid-explicit\.aui-expands-w, \.aui-expands-w:has\(> \.aui-grid-explicit\.aui-expands-w, > \.aui-frame-box > \.aui-grid-explicit\.aui-expands-w\)\),[^{]*\{ flex-basis: 0; min-width: auto; \}/);
});

test("a Grid of fixed-size cells keeps content-sized tracks and knows its size", () => {
    const grid = build({ type: "Grid", id: 1, properties: { horizontalSpacing: 4 }, rows: [[sized(2, 50, 20), sized(3, 100, 40)], [sized(4, 80, 30)]] });
    assert.equal(grid.style.gridTemplateColumns, "auto 4px auto");
    assert.equal(grid.style.gridTemplateRows, "auto 8px auto");
    assert.ok(!grid.classList.contains("aui-expands-w") && !grid.classList.contains("aui-expands-h"));
    assert.deepEqual(grid.auiExtent, { w: { kind: "fixed", value: 80 + 4 + 100 }, h: { kind: "fixed", value: 40 + 8 + 30 } });
});

test("a row inserted at runtime updates the tracks", () => {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const grid = buildElementView(ActionUIElement.fromObject({ type: "Grid", id: 1, rows: [[sized(2, 50, 20), sized(3, 30, 20)]] }, logger), ctx);
    assert.equal(grid.style.gridTemplateColumns, "auto 8px auto");
    const binding = model.containerBindings.get(1).rows;
    binding.insertRow([buildElementView(ActionUIElement.fromObject(sized(4, 20, 20), logger), ctx),
        buildElementView(ActionUIElement.fromObject(color(5), logger), ctx)], 1);
    assert.equal(grid.style.gridTemplateColumns, "auto 8px minmax(0, 1fr)");
    assert.equal(grid.style.gridTemplateRows, "auto 8px minmax(0, 1fr)");
    assert.ok(grid.classList.contains("aui-expands-w"));
});

// A Spacer makes no track flexible: a track of only Spacers takes no room and, with the default spacing, no spacing
// either side; a given spacing stays (measured on macOS: grid-spacer-column-last, grid-spacer-explicit-spacing,
// grid-spacer-mixed-lines). A Group's views take a cell each (grid-group-children-take-cells).
const spacer = (id) => ({ type: "Spacer", id, properties: { minLength: 0 } });

test("a column of only Spacers takes no room and, with the default spacing, no spacing beside it", () => {
    const grid = build({ type: "Grid", id: 1, rows: [[sized(2, undefined, 20), spacer(3), sized(4, 30, 10)]] });
    assert.equal(grid.style.gridTemplateColumns, "minmax(0, 1fr) 0px auto 0px auto");
    const spaced = build({ type: "Grid", id: 1, properties: { verticalSpacing: 8 }, rows: [[sized(2, 50)], [spacer(3)]] });
    assert.equal(spaced.style.gridTemplateRows, "minmax(0, 1fr) 8px auto", "a given spacing stays");
    const mixed = build({ type: "Grid", id: 1, rows: [[color(2), spacer(3)], [sized(4, 20, 20), color(5)]] });
    assert.equal(mixed.style.gridTemplateColumns, "minmax(0, 1fr) 8px minmax(0, 1fr)", "a Spacer beside another view keeps the spacing");
    const fixed = build({ type: "Grid", id: 1, rows: [[sized(2, 50, 20), spacer(3), sized(4, 30, 10)]] });
    assert.deepEqual(fixed.auiExtent.w, { kind: "fixed", value: 80 }, "the Spacer column is 0 and has no spacing");
});

test("each of a Group's views takes a cell", () => {
    const grid = build({ type: "Grid", id: 1, rows: [[{ type: "Group", id: 2, children: [sized(3, 20, 20), sized(4, 30, 20)] }, sized(5, 40, 20)], [sized(6, 50, 20)]] });
    const group = cellOf(grid, 2);
    assert.deepEqual(place(cellOf(group, 3)), ["1", "1"]);
    assert.deepEqual(place(cellOf(group, 4)), ["1", "2"]);
    assert.deepEqual(place(cellOf(grid, 5)), ["1", "3"]);
    assert.deepEqual(place(cellOf(grid, 6)), ["2", "1"]);
    assert.equal(grid.style.gridTemplateColumns, "auto 8px auto 8px auto");
});

test("a view inserted into or removed from a Group in a row moves the cells after it", () => {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const grid = buildElementView(ActionUIElement.fromObject({ type: "Grid", id: 1, rows: [[{ type: "Group", id: 2, children: [sized(3, 20, 20), sized(4, 30, 20)] }, sized(5, 40, 20)]] }, logger), ctx);
    const binding = model.containerBindings.get(2).children;
    binding.insert(buildElementView(ActionUIElement.fromObject(sized(6, 10, 20), logger), ctx), 6, 1);
    const group = cellOf(grid, 2);
    assert.deepEqual(place(cellOf(group, 6)), ["1", "2"]);
    assert.deepEqual(place(cellOf(group, 4)), ["1", "3"]);
    assert.deepEqual(place(cellOf(grid, 5)), ["1", "4"]);
    binding.remove(3);
    assert.deepEqual(place(cellOf(group, 6)), ["1", "1"]);
    assert.deepEqual(place(cellOf(grid, 5)), ["1", "3"]);
    assert.equal(grid.style.gridTemplateColumns, "auto 8px auto 8px auto", "no empty column is left behind");
    assert.match(css, /\.aui-grid-explicit > \.aui-group > \.aui-shape:not\(\[style\*="width"\]\) \{ justify-self: stretch; \}/,
        "a filling view in a Group stretches across its column");
    assert.match(css, /\.aui-grid > \.aui-group > \.aui-wraps-empty \{ display: none; \}/);
});

test("a negative spacing is 0, so the track list stays valid", () => {
    const grid = build({ type: "Grid", id: 1, properties: { horizontalSpacing: -4 }, rows: [[sized(2, 50, 20), sized(3, 30, 20)]] });
    assert.equal(grid.style.gridTemplateColumns, "auto 0px auto");
    assert.deepEqual(grid.auiExtent.w, { kind: "fixed", value: 80 });
});

test("a Divider in a row fills its column's width, as a horizontal rule", () => {
    const grid = build({ type: "Grid", id: 1, rows: [[sized(2, 50, 20), { type: "Divider", id: 3 }, sized(4, 30, 10)]] });
    assert.equal(grid.style.gridTemplateColumns, "auto 8px minmax(0, 1fr) 8px auto");
    assert.equal(grid.style.gridTemplateRows, "auto");
    assert.ok(grid.classList.contains("aui-expands-w") && !grid.classList.contains("aui-expands-h"));
    assert.deepEqual(grid.auiExtent.h, { kind: "fixed", value: 20 }, "the Divider is 1 point tall");
    assert.match(css, /\.aui-grid-explicit > \.aui-divider,[^{]*\{ height: 1px; justify-self: stretch; align-self: center; \}/);
});
