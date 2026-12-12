// Tests for an empty Table on a phone (Table.js, theme.css): with no rows it takes no place in its stack, nor does the
// padding or decoration around it, as on iOS (measured: table-empty-in-vstack, hstack-table-takes-no-slot,
// table-empty-padded-in-vstack).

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
beforeEach(() => { installDom(); });

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return { node: buildElementView(element, ctx), model };
}

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

test("a Table is marked empty while it has no rows", () => {
    const { node, model } = build({ type: "Table", id: 1, properties: { columns: ["Name"] } });
    assert.ok(node.classList.contains("aui-table-scroll"));
    assert.ok(node.classList.contains("aui-table-empty"));
    model.setElementState(1, "content", [["Ada"]]);
    assert.ok(!node.classList.contains("aui-table-empty"));
    model.setElementState(1, "content", []);
    assert.ok(node.classList.contains("aui-table-empty"));
});

test("the phone rule hides an empty Table and the padding or decoration around it", () => {
    const start = css.indexOf("/* Phone: a Table with no rows takes no place");
    assert.ok(start > 0);
    const phone = css.slice(start, css.indexOf("\n}\n", start));
    assert.match(phone, /:where\(\.aui-size-compact\) \{/);
    assert.match(phone, /\.aui-table-scroll\.aui-table-empty,\n    :is\(\.aui-frame-box, \.aui-decorated\):has\(> \.aui-table-scroll\.aui-table-empty, > :is\(\.aui-frame-box, \.aui-decorated\) > \.aui-table-scroll\.aui-table-empty\) \{ display: none; \}/);
});

// Measured on iOS 26 (a reviewer's recordings): a VStack holding only an empty Table gives the Color below it the whole
// height, a VStack of a Color and an empty Table hugs the Color and is centered, a ZStack takes the Color's size, and in
// a Grid row the Table takes no cell.
test("on a phone an empty Table makes no container fill, and does again once it has rows or the class turns regular", async () => {
    const { setSizeClass } = await import("../src/ActionUI.js");
    setSizeClass("compact");
    try {
        const { node, model } = build({ type: "VStack", id: 1, children: [
            { type: "VStack", id: 2, children: [{ type: "Table", id: 3, properties: { columns: ["Name"] } }] },
            { type: "Color", id: 4, properties: { color: "#FF0000" } },
        ] });
        const inner = node.children[0];
        const fills = () => inner.classList.contains("aui-expands-h");
        assert.ok(!fills(), "an empty Table");
        model.setElementState(3, "content", [["Ada"]]);
        assert.ok(fills(), "with a row");
        model.setElementState(3, "content", []);
        assert.ok(!fills(), "cleared");
        const table = inner.children[0];
        document.querySelectorAll = (selector) => (selector === ".aui-table-empty" ? [table] : []);
        setSizeClass("regular");
        assert.ok(fills(), "on a desktop an empty Table still fills");
    } finally {
        setSizeClass(null);
    }
});

test("on a phone an empty Table in a Grid row takes no cell", async () => {
    const { setSizeClass } = await import("../src/ActionUI.js");
    setSizeClass("compact");
    try {
        const { node, model } = build({ type: "Grid", id: 1, rows: [[
            { type: "Color", id: 2, properties: { color: "#FF0000", frame: { width: 50, height: 20 } } },
            { type: "Table", id: 3, properties: { columns: ["Name"], padding: 10 } },
            { type: "Color", id: 4, properties: { color: "#0000FF", frame: { width: 50, height: 20 } } },
        ]] });
        const last = [...node.children].at(-1);
        assert.equal(last.style.gridColumn, "3");
        model.setElementState(3, "content", [["Ada"]]);
        assert.equal(last.style.gridColumn, "5");
    } finally {
        setSizeClass(null);
    }
});
