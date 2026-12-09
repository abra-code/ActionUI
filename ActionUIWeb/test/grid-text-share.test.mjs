// Tests for a Grid column sized by its content (a wrapping Text) beside a flexible column (ModifierResolver
// markGridTracks): it is offered an even share of what the fixed columns leave, as SwiftUI offers it (measured on
// macOS: grid-long-text-beside-flexible).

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
