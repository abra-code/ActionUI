// A popover, sheet or cover carried by an element in a template row: its actions (popoverActionID,
// the on-dismiss actions) name the row's container and the row index, as the row's actionID does,
// so the host can tell which row.
import { test, before } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement;
const observers = new Set();
const observed = () => [...observers].forEach((o) => o.callback([]));

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view as a side effect
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
    // What the stub document does not have: a viewport, a layout box for every new node (a popover places
    // itself by its anchor), and a dialog's showModal / close (a close fires "close", as in a browser).
    // A MutationObserver the test triggers (observed()): the stub DOM reports no changes of its own.
    globalThis.MutationObserver = class {
        constructor(callback) { this.callback = callback; }
        observe() { observers.add(this); }
        disconnect() { observers.delete(this); }
    };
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
    model.rootNode.appendChild(root); // in the document, as in a window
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

// ---- A surface outlives no carrier ----

const surfaces = (model, tag) => model.rootNode.children.filter((n) => n.tagName === tag);

test("a removed row's open popover is closed and removed from the window", () => {
    const { root, model } = build({
        type: "Button",
        properties: { title: "$1" },
        popover: { type: "Text", properties: { text: "About $1" } },
    });
    findAll(root, (n) => n.tagName === "BUTTON")[2].fire("click");
    const panel = surfaces(model, "DIV").find((n) => String(n.className).split(/\s+/).includes("aui-popover-panel"));
    assert.ok(panel, "row 2's popover opened");
    model.setElementState(600, "content", [["a"], ["b"]]);
    observed();
    assert.equal(panel.parentNode, null, "the removed row's popover panel stayed in the window");
});

test("a removed row's open sheet is closed, removed, and its dismiss action names the row", () => {
    const { root, dispatched, model } = build({
        type: "Button",
        properties: { title: "$1", sheetOnDismissActionID: "row.dismissed" },
        sheet: { type: "Text", properties: { text: "Sheet $1" } },
    });
    findAll(root, (n) => n.tagName === "BUTTON")[2].fire("click");
    const dialog = surfaces(model, "DIALOG").at(-1);
    assert.ok(dialog?.open, "row 2's sheet opened");
    model.setElementState(600, "content", [["a"], ["b"]]);
    observed();
    assert.equal(dialog.open, false);
    assert.equal(dialog.parentNode, null, "the removed row's sheet stayed in the window");
    assert.deepEqual(dispatched.filter((d) => d.id === "row.dismissed").map((d) => [d.viewID, d.viewPartID]), [[600, 2]]);
});

test("a row's open sheet stays while its carrier stays in the window", () => {
    const { root, model } = build({
        type: "Button",
        properties: { title: "$1" },
        sheet: { type: "Text", properties: { text: "Sheet $1" } },
    });
    findAll(root, (n) => n.tagName === "BUTTON")[0].fire("click");
    const dialog = surfaces(model, "DIALOG").at(-1);
    model.setElementState(600, "content", [["a"], ["b"]]); // row 0 is unchanged and kept
    observed();
    assert.equal(dialog.open, true);
    assert.ok(dialog.parentNode, "row 0's sheet was removed though its row stayed");
});
