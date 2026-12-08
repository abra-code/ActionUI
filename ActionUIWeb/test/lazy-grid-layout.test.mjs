// Tests for the LazyVGrid and LazyHGrid layout on the web renderer (LazyVGrid.js, LazyHGrid.js, theme.css), as
// SwiftUI lays them out (measured on macOS, the lazyvgrid-* and lazyhgrid-* fixtures): flexible tracks share the
// room, the grid's own tracks are GridItem's default 8 apart and `spacing` is between the lines that grow, the
// alignment places the block of tracks and each cell, a cell is centered across its line, and a cell with no size
// fills its track (a Color alone in its line takes its ideal 10).

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeLogger } from "./dom-stub.mjs";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

let buildElementView, ActionUIModel, ActionUIElement;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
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

test("a LazyVGrid: flexible columns share the width 8 apart, spacing between rows, centered by default", () => {
    const grid = build({ type: "LazyVGrid", id: 1, properties: { columns: [{ minimum: 100 }, { flexible: true }], spacing: 10 } });
    assert.equal(grid.style.gridTemplateColumns, "100px minmax(0, 1fr)");
    assert.equal(grid.style.columnGap, "8px");
    assert.equal(grid.style.rowGap, "10px");
    assert.equal(grid.style.justifyContent, "center");
    assert.equal(grid.style.justifyItems, "center");
    assert.equal(grid.style.alignItems, "center");
    const leading = build({ type: "LazyVGrid", id: 1, properties: { alignment: "leading" } });
    assert.equal(leading.style.gridTemplateColumns, "minmax(0, 1fr)", "no columns: one flexible column");
    assert.equal(leading.style.rowGap, "0px");
    assert.equal(leading.style.justifyContent, "start");
    assert.equal(leading.style.justifyItems, "start");
});

test("a LazyHGrid: the same turned on its side", () => {
    const grid = build({ type: "LazyHGrid", id: 1, properties: { rows: [{ minimum: 60 }, { flexible: true }], spacing: 4, alignment: "top" } });
    assert.equal(grid.style.gridTemplateRows, "60px minmax(0, 1fr)");
    assert.equal(grid.style.rowGap, "8px");
    assert.equal(grid.style.columnGap, "4px");
    assert.equal(grid.style.alignContent, "start");
    assert.equal(grid.style.alignItems, "start");
    assert.equal(grid.style.justifyItems, "center");
});

test("a cell with no size fills its track, a Color alone in its line takes 10, and a capped cell grows to its cap", () => {
    assert.match(css, /\.aui-lazyvgrid > :is\(\.aui-shape:not\(\[style\*="width"\]\), \.aui-expands-w, \.aui-fill-width\),[^{]*\{ justify-self: stretch; \}/);
    assert.match(css, /\.aui-lazyvgrid > :is\(\.aui-shape:not\(\[style\*="height"\]\), \.aui-expands-h, \.aui-fill-height\),[^{]*\{ align-self: stretch; \}/);
    assert.match(css, /\.aui-lazyvgrid > \.aui-shape:not\(\[style\*="height"\]\),[^{]*\{ min-height: 10px; \}/);
    assert.match(css, /\.aui-lazyhgrid > \.aui-shape:not\(\[style\*="width"\]\),[^{]*\{ min-width: 10px; \}/);
    // So does a Color in a decoration wrapper or a frame box that leaves that direction free (it would be 0 there).
    assert.match(css, /\.aui-lazyvgrid > :is\(\.aui-decorated, \.aui-frame-box:not\(\[style\*="height"\]\)\) > \.aui-shape:not\(\[style\*="height"\]\),[^{]*\{ min-height: 10px; \}/);
    assert.match(css, /\.aui-lazyhgrid > :is\(\.aui-decorated, \.aui-frame-box:not\(\[style\*="width"\]\)\) > \.aui-shape:not\(\[style\*="width"\]\),[^{]*\{ min-width: 10px; \}/);
    assert.match(css, /:is\(\.aui-lazyvgrid, \.aui-lazyhgrid\) > \.aui-cap-width,[^{]*\{ width: 100%; \}/);
});
