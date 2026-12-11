// Tests for a Grid column sized by its content (a wrapping Text) beside a flexible column (ModifierResolver
// markGridTracks): it is offered an even share of what the fixed columns leave, as SwiftUI offers it (measured on
// macOS: grid-long-text-beside-flexible). A capped column (a frame's maxWidth) takes its cap, at most an even share,
// before the others share the rest (measured on macOS 27).

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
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

const text = (id) => ({ type: "Text", id, properties: { text: "A long line of text" } });
const filling = (id) => ({ type: "Color", id, properties: { color: "red" } });
const fixed = (id) => ({ type: "Color", id, properties: { color: "blue", frame: { width: 20, height: 20 } } });

test("a Text column beside a flexible one takes at most an even share of what the fixed columns leave", () => {
    const grid = build({ type: "Grid", id: 1, rows: [[text(2), filling(3), fixed(4)]] });
    assert.equal(grid.style.gridTemplateColumns, "fit-content(calc((100% - 36px) / 2)) 8px minmax(0, 1fr) 8px auto");
    const spaced = build({ type: "Grid", id: 1, properties: { horizontalSpacing: 20 }, rows: [[text(2), filling(3), fixed(4)]] });
    assert.equal(spaced.style.gridTemplateColumns, "fit-content(calc((100% - 60px) / 2)) 20px minmax(0, 1fr) 20px auto");
});

test("without a flexible column a Text column keeps its content's width", () => {
    const grid = build({ type: "Grid", id: 1, rows: [[text(2), fixed(3)]] });
    assert.equal(grid.style.gridTemplateColumns, "auto 8px auto");
});

const capped = (id, maxWidth) => ({ type: "Color", id, properties: { color: "green", frame: { maxWidth, minHeight: 20, maxHeight: 20 } } });
const cappedRow = (id, maxHeight) => ({ type: "Color", id, properties: { color: "green", frame: { maxHeight, minWidth: 20, maxWidth: 20 } } });

test("a capped column takes its cap, at most an even share, and the flexible columns share the rest", () => {
    const grid = build({ type: "Grid", id: 1, rows: [[capped(2, 50), filling(3)]] });
    assert.equal(grid.style.gridTemplateColumns,
        "minmax(0, var(--aui-grid-capped-w, min(50px, max((100% - 8px) / 2, (100% - 58px) / 1)))) 8px minmax(0, 1fr)");
    const rows = build({ type: "Grid", id: 1, rows: [[cappedRow(2, 50)], [filling(3)]] });
    assert.equal(rows.style.gridTemplateRows,
        "minmax(0, var(--aui-grid-capped-h, min(50px, max((100% - 8px) / 2, (100% - 58px) / 1)))) 8px minmax(0, 1fr)", "rows likewise");
});

test("what a smaller cap leaves goes to the other columns", () => {
    // macOS 27: caps 20 and 200 beside a flexible column in 300 are 20, 132 and 132; alone they are 20 and 200.
    const grid = build({ type: "Grid", id: 1, rows: [[capped(2, 20), capped(3, 200), filling(4)]] });
    const level = "max((100% - 16px) / 3, (100% - 36px) / 2, (100% - 236px) / 1)";
    assert.equal(grid.style.gridTemplateColumns,
        `minmax(0, var(--aui-grid-capped-w, min(20px, ${level}))) 8px minmax(0, var(--aui-grid-capped-w, min(200px, ${level}))) 8px minmax(0, 1fr)`);
    const alone = build({ type: "Grid", id: 1, rows: [[capped(2, 200), capped(3, 20)]] });
    assert.equal(alone.style.gridTemplateColumns,
        "minmax(0, var(--aui-grid-capped-w, min(200px, max((100% - 8px) / 2, (100% - 28px) / 1)))) 8px minmax(0, var(--aui-grid-capped-w, min(20px, max((100% - 8px) / 2, (100% - 28px) / 1))))");
});

test("a Text column beside a capped one is offered an even share of what the cap leaves", () => {
    const grid = build({ type: "Grid", id: 1, rows: [[capped(2, 50), text(3), filling(4)]] });
    const level = "max((100% - 16px) / 3, (100% - 66px) / 2)";
    assert.equal(grid.style.gridTemplateColumns,
        `minmax(0, var(--aui-grid-capped-w, min(50px, ${level}))) 8px fit-content(${level}) 8px minmax(0, 1fr)`);
});

test("a column holding a capped cell and a filling one stays flexible", () => {
    const grid = build({ type: "Grid", id: 1, rows: [[capped(2, 50), filling(3)], [filling(4), fixed(5)]] });
    assert.equal(grid.style.gridTemplateColumns, "minmax(0, 1fr) 8px minmax(0, 1fr)");
});

test("capped rows beside a row sized by its content stay flexible", () => {
    // macOS 27: a row capped at 80, a Text row and a filling row in 100 are 36, the Text, 36.
    const grid = build({ type: "Grid", id: 1, rows: [[cappedRow(2, 80)], [text(3)], [filling(4)]] });
    assert.equal(grid.style.gridTemplateRows, "minmax(0, 1fr) 8px auto 8px minmax(0, 1fr)");
});
