// Tests for when a List's rows are selectable (List.js): data rows (template and itemType) whether or not the List
// has an actionID, children only with one, as on Apple, Linux and Windows. A selection by the user fires the
// actionID, when there is one, with viewPartID 0: a data row with no context, a child row with its id.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement;

before(async () => {
    installDom();
    await import("../src/ActionUI.js");
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => { installDom(); });

function rowsOf(node, out = []) {
    if (String(node?.className ?? "").split(/\s+/).includes("aui-list-row")) out.push(node);
    for (const child of node?.children ?? []) rowsOf(child, out);
    return out;
}

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const fired = [];
    model.dispatchAction = (actionID, viewID, viewPartID, context) => fired.push([actionID, viewID, viewPartID, context]);
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return { model, fired, root: buildElementView(element, ctx) };
}

const selected = (row) => row.classList.contains("aui-list-row-selected");

test("itemType rows without an actionID select on a click and fire nothing", () => {
    const { model, fired, root } = build({ type: "List", id: 1, properties: {} });
    model.setElementState(1, "content", [["Milk"], ["Bread"]]);
    const rows = rowsOf(root);
    rows[1].fire("click");
    assert.ok(selected(rows[1]) && !selected(rows[0]));
    assert.equal(model.getElementValue(1), "Bread");
    assert.deepEqual(fired, []);
});

test("template rows without an actionID select on a click", () => {
    const { model, root } = build({ type: "List", id: 2, template: { type: "Text", properties: { text: "$1" } } });
    model.setElementState(2, "content", [["a"], ["b"]]);
    const rows = rowsOf(root);
    rows[0].fire("click");
    assert.ok(selected(rows[0]));
});

test("with an actionID a selection fires it with viewPartID 0 and no context", () => {
    const { model, fired, root } = build({ type: "List", id: 3, properties: { actionID: "pick" } });
    model.setElementState(3, "content", [["Milk"], ["Bread"]]);
    rowsOf(root)[0].fire("click");
    assert.deepEqual(fired, [["pick", 3, 0, null]]);
});

test("children rows without an actionID are not selectable", () => {
    const { root } = build({ type: "List", id: 4, children: [
        { type: "Text", id: 90, properties: { text: "A" } },
        { type: "Text", id: 91, properties: { text: "B" } },
    ] });
    const rows = rowsOf(root);
    rows[0].fire("click");
    assert.ok(!selected(rows[0]));
});

test("a key on a DisclosureGroup title in a data row is the title's own, not the row's", () => {
    const { model, root } = build({ type: "List", id: 5, template: { type: "DisclosureGroup", properties: { title: "$1" },
        children: [{ type: "Text", properties: { text: "x" } }] } });
    model.setElementState(5, "content", [["A"], ["B"]]);
    const summaries = [];
    (function walk(node) { if (node?.tagName === "SUMMARY") summaries.push(node); for (const c of node?.children ?? []) walk(c); })(root);
    for (const key of [" ", "Enter"]) {
        const event = summaries[0].fire("keydown", { key });
        assert.equal(event.defaultPrevented, false, `${JSON.stringify(key)} still toggles the disclosure`);
    }
    assert.equal(model.getElementValue(5), "");
});

test("with an actionID a child row selection fires it with viewPartID 0 and the child's id", () => {
    const { model, fired, root } = build({ type: "List", id: 5, properties: { actionID: "pick" }, children: [
        { type: "Text", id: 90, properties: { text: "A" } },
        { type: "Text", id: 91, properties: { text: "B" } },
    ] });
    const rows = rowsOf(root);
    rows[1].fire("click");
    assert.ok(selected(rows[1]));
    assert.equal(model.getElementValue(5), "91");
    assert.deepEqual(fired, [["pick", 5, 0, 91]]);
});
