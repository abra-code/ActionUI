// A popover, sheet or cover carried by an element in a template row: its actions (popoverActionID,
// the on-dismiss actions) name the row's container and the row index, as the row's actionID does,
// so the host can tell which row.
import { test, before } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, Window, Application, dom;
const observers = new Set();
const observed = () => [...observers].forEach((o) => o.callback([]));

before(async () => {
    dom = installDom();
    ({ Window, Application } = await import("../src/ActionUI.js")); // registers every view as a side effect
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
    dialog.close(); // as Escape or the backdrop: closed, then "close" fires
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

test("rebuilt rows with a context menu leave no panels behind; a removed row's open menu is removed", () => {
    const { root, model } = build({
        type: "Text",
        properties: { text: "$1" },
        contextMenu: [{ type: "Button", properties: { title: "Open $1", actionID: "row.open" } }],
    });
    const menus = () => model.rootNode.children.filter((n) => String(n.className).split(/\s+/).includes("aui-context-menu"));
    model.setElementState(600, "content", [["d"], ["e"], ["f"]]); // every row rebuilt with other data
    model.setElementState(600, "content", [["g"], ["h"], ["i"]]);
    assert.equal(menus().length, 0, "no row's panel joins the window before its menu opens");
    const hosts = findAll(root, (n) => n.classList?.contains("aui-context-menu-host"));
    assert.equal(hosts.length, 3);
    hosts[2].fire("contextmenu", { preventDefault() {} });
    const [panel] = menus();
    assert.ok(panel?.classList.contains("is-open"), "row 2's menu opened");
    model.setElementState(600, "content", [["g"], ["h"]]);
    observed();
    assert.equal(panel.parentNode, null, "the removed row's menu panel stayed in the window");
    assert.ok(!panel.classList.contains("is-open"), "the removed row's menu stayed open");
});

test("a click, Enter or right-click in a context menu at the window's root is not the root view's", () => {
    const app = new Application({ name: "T" });
    const win = Window.fromJSON({ type: "VStack", id: 1, properties: { actionID: "root.tap" },
        contextMenu: [{ type: "Button", id: 8, properties: { title: "Root", actionID: "root.menu" } }],
        children: [{ type: "Text", id: 4, properties: { text: "Menu" }, contextMenu: [{ type: "Button", id: 7, properties: { title: "Open", actionID: "item.open" } }] }],
    }, undefined, makeLogger());
    const fired = [];
    app.setDefaultHandler((c) => fired.push(c.actionID));
    app.presentWindow(win, globalThis.document.createElement("div"));
    const root = win.rootNode;
    findAll(root, (n) => n.dataset?.auiId === "4")[0].fire("contextmenu", { preventDefault() {} });
    const menu = root.children.find((n) => String(n.className).split(/\s+/).includes("aui-context-menu"));
    assert.ok(menu?.classList.contains("is-open"), "the Text's menu opened at the window's root");
    const item = menu.children[0];
    // The stub does not bubble: each event is delivered to the root view as it would bubble there.
    root.fire("click", { target: item, stopPropagation() {} });
    root.fire("keydown", { target: item, key: "Enter", preventDefault() {}, stopPropagation() {} });
    let prevented = false;
    root.fire("contextmenu", { target: item, preventDefault() { prevented = true; } });
    assert.deepEqual(fired, [], "the root view took an event from its child's menu");
    assert.equal(prevented, false, "a right-click in the open menu opened the root view's menu");
    item.fire("click");
    assert.deepEqual(fired, ["item.open"]);
});

test("nested context menus: the inner view's opens alone; a click or hold in it is not the root view's popover or menu", (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const app = new Application({ name: "T" });
    const win = Window.fromJSON({ type: "VStack", id: 1, properties: { popoverActionID: "root.popover" },
        popover: { type: "Text", id: 2, properties: { text: "Pop" } },
        contextMenu: [{ type: "Button", id: 8, properties: { title: "Root", actionID: "root.menu" } }],
        children: [{ type: "Text", id: 4, properties: { text: "Menu" }, contextMenu: [{ type: "Button", id: 7, properties: { title: "Open", actionID: "item.open" } }] }],
    }, undefined, makeLogger());
    const fired = [];
    app.setDefaultHandler((c) => fired.push(c.actionID));
    app.presentWindow(win, globalThis.document.createElement("div"));
    const root = win.rootNode;
    const menus = () => root.children.filter((n) => String(n.className).split(/\s+/).includes("aui-context-menu"));
    const text = findAll(root, (n) => n.dataset?.auiId === "4")[0];
    text.fire("contextmenu", { preventDefault() {} }); // bubbles to the root view, which has a menu too
    assert.equal(menus().length, 1, "the root view's menu opened with the Text's");
    text.fire("touchstart");
    t.mock.timers.tick(500);
    assert.equal(menus().length, 1, "a hold on the Text opened the root view's menu too");
    const item = menus()[0].children[0];
    item.fire("touchstart");
    t.mock.timers.tick(500);
    assert.equal(menus().length, 1, "a hold in the Text's open menu opened the root view's menu");
    item.fire("click");
    assert.deepEqual(fired, ["item.open"], "a click in the Text's menu toggled the root view's popover");
});

// ---- A window closed with surfaces open ----

test("closing a window closes its open sheet, popover and context menu; the sheet's dismiss still reaches the host", () => {
    const app = new Application({ name: "T" });
    const win = Window.fromJSON({ type: "VStack", id: 1, children: [
        { type: "Button", id: 2, properties: { title: "Sheet", sheetOnDismissActionID: "sheet.dismissed" }, sheet: { type: "Text", id: 5, properties: { text: "Sheet" } } },
        { type: "Button", id: 3, properties: { title: "Popover" }, popover: { type: "Text", id: 6, properties: { text: "Popover" } } },
        { type: "Text", id: 4, properties: { text: "Menu" }, contextMenu: [{ type: "Button", id: 7, properties: { title: "Open", actionID: "open" } }] },
    ] }, undefined, makeLogger());
    const fired = [];
    app.action("sheet.dismissed", (c) => fired.push([c.viewID, c.viewPartID]));
    app.presentWindow(win, globalThis.document.createElement("div"));
    const pointerListeners = dom.documentListenerCount("pointerdown");
    const keyListeners = dom.documentListenerCount("keydown");

    const root = win.rootNode;
    const [sheetButton, popoverButton] = findAll(root, (n) => n.tagName === "BUTTON");
    sheetButton.fire("click");
    popoverButton.fire("click");
    findAll(root, (n) => n.classList?.contains("aui-context-menu-host"))[0].fire("contextmenu", { preventDefault() {} });
    const dialog = findAll(root, (n) => n.tagName === "DIALOG")[0];
    const classes = (n) => String(n.className).split(/\s+/);
    const panels = findAll(root, (n) => classes(n).includes("aui-popover-panel") || classes(n).includes("aui-context-menu"));
    assert.ok(dialog?.open, "the sheet opened");
    assert.equal(panels.length, 2, "the popover and the context menu opened");
    assert.equal(dom.documentListenerCount("pointerdown"), pointerListeners + 2, "each open panel listens for an outside click");

    app.closeWindow(win);
    assert.deepEqual(fired, [[2, 0]], "the sheet's dismiss action reached the host once");
    assert.equal(dialog.open, false);
    assert.equal(dialog.parentNode, null, "the sheet was removed");
    for (const panel of panels) {
        assert.ok(!panel.classList.contains("is-open"), `${panel.className} stayed open`);
        assert.equal(panel.parentNode, null, `${panel.className} was not removed`);
    }
    assert.equal(dom.documentListenerCount("pointerdown"), pointerListeners, "a closed window's panels still listen for clicks");
    assert.equal(dom.documentListenerCount("keydown"), keyListeners, "a closed window's panels still listen for Escape");
});

test("a surface a dismiss handler shows while its window closes is closed too", () => {
    const app = new Application({ name: "T" });
    const win = Window.fromJSON({ type: "VStack", id: 1, children: [
        { type: "Button", id: 2, properties: { title: "Sheet", sheetOnDismissActionID: "sheet.dismissed" }, sheet: { type: "Text", id: 5, properties: { text: "Sheet" } } },
        { type: "Button", id: 3, properties: { title: "Popover" }, popover: { type: "Text", id: 6, properties: { text: "Popover" } } },
    ] }, undefined, makeLogger());
    app.action("sheet.dismissed", () => win.setState(3, "popoverVisible", true)); // the next step of a flow
    app.presentWindow(win, globalThis.document.createElement("div"));
    const pointerListeners = dom.documentListenerCount("pointerdown");
    findAll(win.rootNode, (n) => n.tagName === "BUTTON")[0].fire("click");
    app.closeWindow(win);
    assert.equal(dom.documentListenerCount("pointerdown"), pointerListeners, "the popover shown on dismiss still listens for clicks");
});
