// A popover, sheet or cover carried by an element in a template row: its actions (popoverActionID,
// the on-dismiss actions) name the row's container and the row index, as the row's actionID does,
// so the host can tell which row.
import { test, before } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view as a side effect
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
    // What the stub document does not have: a viewport, a layout box for every new node (a popover places
    // itself by its anchor), and a dialog's showModal / close (a close fires "close", as in a browser).
    globalThis.document.documentElement ??= { clientWidth: 1000, clientHeight: 800 };
    const create = globalThis.document.createElement;
    globalThis.document.createElement = (tag) => {
        const el = create(tag);
        el.getBoundingClientRect ??= () => ({ top: 0, left: 0, right: 100, bottom: 40, width: 100, height: 40 });
        if (tag === "dialog") { el.showModal = () => { el.open = true; }; el.close = () => { el.open = false; el.fire("close"); }; }
        return el;
    };
});

function findAll(node, pred, out = []) {
    if (pred(node)) out.push(node);
    for (const child of node?.children ?? []) findAll(child, pred, out);
    return out;
}

function build(template) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.rootNode = globalThis.document.createElement("div"); // where presented surfaces are added
    const dispatched = [];
    model.dispatchAction = (id, viewID, viewPartID) => dispatched.push({ id, viewID, viewPartID });
    const raw = { type: "LazyVStack", id: 600, template };
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const root = buildElementView(element, ctx);
    model.setElementState(600, "content", [["a"], ["b"], ["c"]]);
    return { root, dispatched, model };
}

test("a row's popoverActionID names the container and the row", () => {
    const { root, dispatched } = build({
        type: "Button",
        properties: { title: "$1", popoverActionID: "row.popover" },
        popover: { type: "Text", properties: { text: "About $1" } },
    });
    const buttons = findAll(root, (n) => n.tagName === "BUTTON");
    assert.equal(buttons.length, 3);
    buttons[1].fire("click");
    const fired = dispatched.filter((d) => d.id === "row.popover");
    assert.deepEqual(fired.map((d) => [d.viewID, d.viewPartID]), [[600, 1]]);
});

test("a row's sheetOnDismissActionID names the container and the row", () => {
    const { root, dispatched, model } = build({
        type: "Button",
        properties: { title: "$1", sheetOnDismissActionID: "row.dismissed" },
        sheet: { type: "Text", properties: { text: "Sheet $1" } },
    });
    const buttons = findAll(root, (n) => n.tagName === "BUTTON");
    buttons[2].fire("click");
    const dialog = findAll(model.rootNode, (n) => n.tagName === "DIALOG").at(-1);
    assert.ok(dialog, "the row's sheet opened");
    dialog.fire("close");
    const fired = dispatched.filter((d) => d.id === "row.dismissed");
    assert.deepEqual(fired.map((d) => [d.viewID, d.viewPartID]), [[600, 2]]);
});

test("a non-Button popover carrier in a row: its tap names the container and the row", () => {
    const { root, dispatched } = build({
        type: "Text",
        properties: { text: "$1", popoverActionID: "row.popover" },
        popover: { type: "Text", properties: { text: "About $1" } },
    });
    const third = findAll(root, (n) => n.textContent === "c").at(0); // the outermost node showing row 2
    assert.ok(third, "the rows were built");
    third.fire("click");
    const fired = dispatched.filter((d) => d.id === "row.popover");
    assert.deepEqual(fired.map((d) => [d.viewID, d.viewPartID]), [[600, 2]]);
});
