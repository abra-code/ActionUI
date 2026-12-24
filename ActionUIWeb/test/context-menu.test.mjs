// Tests for the `contextMenu` View modifier (src/Helpers/ContextMenuModifier.js),
// the web side of Apple's `.contextMenu` / Android's long-press DropdownMenu.
//
// contextMenu / contextMenuPreview are TOP-LEVEL subview keys (real element subtrees),
// mirroring SwiftUI's two-builder `.contextMenu(menuItems:preview:)` - NOT a property
// descriptor array. So these exercise: the subview parsing, and applyContextMenu's DOM
// wiring (a panel built from the real menu-item elements + the optional preview subtree,
// an item click dispatching the item Button's own actionID, a right-click opening it).

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeElement, makeLogger } from "./dom-stub.mjs";
import { applyContextMenu } from "../src/Helpers/ContextMenuModifier.js";
import { ActionUIElement } from "../src/Common/ActionUIElement.js";

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers views (Menu — buildMenuChildNodes — etc.)
});

let dom; // of the last wired()

// Parses an element (so its contextMenu / contextMenuPreview subviews are real
// ActionUIElement subtrees) and wires it with a fake rootNode + dispatch/build spies.
function wired(raw) {
    dom = installDom();
    const logger = makeLogger();
    const element = ActionUIElement.fromObject({ type: "Text", id: 7, ...raw }, logger);
    const node = makeElement("div");
    const rootNode = makeElement("div");
    const dispatched = [];
    const built = [];
    const ctx = {
        logger,
        model: { rootNode, dispatchAction: (...args) => dispatched.push(args) },
        // The preview is built through the registry; stub it to a marker so the test
        // does not need the full model. The interpreted menu items do not use build.
        build: (el) => { built.push(el); const m = makeElement("div"); m.className = "built-preview"; m.dataset.auiId = String(el.id); return m; },
    };
    applyContextMenu(node, element, element.properties, ctx);
    // The panel joins rootNode only when the menu opens; the tests read it from the node.
    const panel = node.auiContextMenu?.panel;
    return { node, panel, rootNode, dispatched, built };
}

test("no contextMenu subview is a no-op", () => {
    const { panel, node } = wired({});
    assert.equal(panel, undefined, "no panel built");
    assert.equal(node.listenerCount("contextmenu"), 0, "no trigger wired");
});

test("a preview-only element (no items) does not make a context menu", () => {
    // An Apple context menu IS its action list; a preview alone is not one.
    const { panel } = wired({ contextMenuPreview: { type: "Image", id: 9, properties: { systemName: "photo" } } });
    assert.equal(panel, undefined);
});

test("menu items build as real menu rows; a destructive Button row is flagged", () => {
    const { panel } = wired({
        contextMenu: [
            { type: "Button", id: 10, properties: { title: "Rename", actionID: "ctx.rename" } },
            { type: "Divider", id: 11 },
            { type: "Button", id: 12, properties: { title: "Delete", role: "destructive", actionID: "ctx.delete" } },
        ],
    });
    assert.ok(panel, "panel built");
    const rows = panel.children;
    assert.equal(rows.length, 3, "two Buttons + a Divider");
    assert.equal(rows[0].children.at(-1).textContent, "Rename"); // title lives in the trailing span
    assert.equal(rows[0].classList.contains("aui-menu-item-destructive"), false);
    assert.ok(rows[2].classList.contains("aui-menu-item-destructive"), "destructive Delete row flagged");
});

test("choosing an item dispatches that Button's own actionID (viewID = the Button id)", () => {
    const { panel, dispatched } = wired({
        contextMenu: [
            { type: "Button", id: 10, properties: { title: "Rename", actionID: "ctx.rename" } },
            { type: "Button", id: 12, properties: { title: "Delete", role: "destructive", actionID: "ctx.delete" } },
        ],
    });
    panel.children[1].fire("click"); // choose "Delete"
    assert.deepEqual(dispatched.map((args) => args.slice(0, 2)), [["ctx.delete", 12]]);
});

test("a contextMenuPreview subtree renders as a block above the items", () => {
    const { panel, built } = wired({
        contextMenu: [{ type: "Button", id: 10, properties: { title: "Open", actionID: "ctx.open" } }],
        contextMenuPreview: { type: "Image", id: 9, properties: { systemName: "photo" } },
    });
    // The preview element was built through the registry (ctx.build), once.
    assert.deepEqual(built.map((e) => e.id), [9]);
    const first = panel.children[0];
    assert.ok(first.className.includes("aui-context-menu-preview"), "preview is the first block");
    assert.equal(first.children[0].className, "built-preview");
    // The item row follows the preview.
    assert.equal(panel.children[1].children.at(-1).textContent, "Open");
});

test("a context-menu host is marked so the iOS long-press callout / selection is suppressed", () => {
    const { node } = wired({
        contextMenu: [{ type: "Button", id: 10, properties: { title: "Open", actionID: "ctx.open" } }],
    });
    assert.ok(node.classList.contains("aui-context-menu-host"),
        "host gets the class that sets -webkit-touch-callout / user-select to none");
});

test("a right-click opens the menu and suppresses the browser's own", () => {
    const { node, panel } = wired({
        contextMenu: [{ type: "Button", id: 10, properties: { title: "Open", actionID: "ctx.open" } }],
    });
    node.getBoundingClientRect = () => ({ top: 10, left: 10, right: 60, bottom: 30, width: 50, height: 20 });
    global.document.documentElement = { clientWidth: 800, clientHeight: 600 };
    let prevented = false;
    node.fire("contextmenu", { preventDefault: () => { prevented = true; } });
    assert.ok(prevented, "default browser menu suppressed");
    assert.ok(panel.classList.contains("is-open"), "panel opened on right-click (Popover fallback class)");
});

test("the panel joins the window only when the menu opens, once", () => {
    const { node, panel, rootNode } = wired({
        contextMenu: [{ type: "Button", id: 10, properties: { title: "Open", actionID: "ctx.open" } }],
    });
    // Added at build time, each rebuilt template row would leave one more panel in the window.
    assert.equal(panel.parentNode, null, "not in the window before it opens");
    node.getBoundingClientRect = () => ({ top: 10, left: 10, right: 60, bottom: 30, width: 50, height: 20 });
    global.document.documentElement = { clientWidth: 800, clientHeight: 600 };
    node.fire("contextmenu", { preventDefault() {} });
    assert.equal(panel.parentNode, rootNode, "added at the window's root when it opens");
    panel.children[0].fire("click"); // an item closes it
    node.fire("contextmenu", { preventDefault() {} });
    assert.equal(rootNode.children.filter((c) => c === panel).length, 1, "opened again, not added twice");
});

test("a long press that outlives its target does not open the menu", (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { node, panel } = wired({
        contextMenu: [{ type: "Button", id: 10, properties: { title: "Open", actionID: "ctx.open" } }],
    });
    node.getBoundingClientRect = () => ({ top: 10, left: 10, right: 60, bottom: 30, width: 50, height: 20 });
    global.document.documentElement = { clientWidth: 800, clientHeight: 600 };
    node.fire("touchstart");
    node.isConnected = false; // the row was rebuilt during the hold
    t.mock.timers.tick(500);
    assert.equal(panel.parentNode, null, "the panel joined the window for a removed target");
    assert.ok(!panel.classList.contains("is-open"), "the menu opened for a removed target");
});

test("a long press may move a little, and ends when the finger goes away or the view scrolls", (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { node, panel } = wired({
        contextMenu: [{ type: "Button", id: 10, properties: { title: "Open", actionID: "ctx.open" } }],
    });
    node.getBoundingClientRect = () => ({ top: 10, left: 10, right: 60, bottom: 30, width: 50, height: 20 });
    global.document.documentElement = { clientWidth: 800, clientHeight: 600 };
    const at = (clientX, clientY) => ({ touches: [{ clientX, clientY }] });
    for (const [name, event, isOpen] of [
        ["touchmove", at(58, 57), false], ["touchmove", at(50, 39), false], ["touchcancel", {}, false], ["touchend", {}, false],
        ["touchmove", {}, false], ["touchmove", at(44, 42), true],
    ]) {
        node.fire("touchstart", at(50, 50));
        t.mock.timers.tick(499);
        node.fire(name, event);
        t.mock.timers.tick(1);
        assert.equal(panel.classList.contains("is-open"), isOpen, `${name} ${JSON.stringify(event)}`);
    }
    node.fire("touchmove", at(99, 99));
    assert.ok(panel.classList.contains("is-open"), "it stays open when the finger goes away afterwards");
});

/** A Button with a menu, and what a finger does to it. `end()` is whether the click after the release is held back. */
function pressed(t) {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { node, panel } = wired({
        contextMenu: [{ type: "Button", id: 10, properties: { title: "Open", actionID: "ctx.open" } }],
    });
    node.getBoundingClientRect = () => ({ top: 10, left: 10, right: 60, bottom: 30, width: 50, height: 20 });
    global.document.documentElement = { clientWidth: 800, clientHeight: 600 };
    const finger = { clientX: 50, clientY: 50 };
    const touches = (count) => ({ touches: Array.from({ length: count }, () => finger) });
    return {
        node, wait: (time) => t.mock.timers.tick(time),
        isOpen: () => panel.classList.contains("is-open"),
        start: (count = 1) => node.fire("touchstart", touches(count)),
        elsewhere: (count) => dom.fireDocument("touchstart", touches(count)),
        end(cancelable = true) {
            let isHeldBack = false;
            node.fire("touchend", { cancelable, preventDefault() { isHeldBack = true; } });
            return isHeldBack;
        },
    };
}

test("two fingers open no menu, also when both keep still, wherever the second one is", (t) => {
    const press = pressed(t);
    press.start(2);
    press.wait(600);
    assert.equal(press.isOpen(), false, "both at once");
    press.start();
    press.wait(100);
    press.start(2);
    press.wait(600);
    assert.equal(press.isOpen(), false, "one after the other, on the view");
    press.start();
    press.wait(100);
    press.elsewhere(2);
    press.wait(600);
    assert.equal(press.isOpen(), false, "the second on another view");
    press.start();
    press.elsewhere(1);
    press.wait(500);
    assert.equal(press.isOpen(), true);
    press.elsewhere(2);
    press.node.fire("touchmove", { touches: [{ clientX: 99, clientY: 99 }] });
    assert.equal(press.end(), true, "neither matters once the menu is open");
});

test("the click after a long press that opened the menu is held back, and no other", (t) => {
    const press = pressed(t);
    press.start();
    press.wait(499);
    assert.equal(press.end(), false, "a tap");
    press.start();
    press.wait(500);
    assert.equal(press.end(false), false, "the browser does not let it");
    press.start();
    press.wait(500);
    assert.deepEqual([press.end(), press.end()], [true, false]);
    // A browser that tells of the long press itself, before the time is over.
    press.start();
    press.wait(400);
    press.node.fire("contextmenu", { preventDefault() {} });
    press.wait(600);
    assert.equal(press.end(), true);
    press.start();
    press.node.isConnected = false; // no menu opens for it
    press.wait(500);
    assert.equal(press.end(), false);
});

test("a second finger ends a long press, also when the first one keeps still", (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { node, panel } = wired({
        contextMenu: [{ type: "Button", id: 10, properties: { title: "Open", actionID: "ctx.open" } }],
    });
    node.getBoundingClientRect = () => ({ top: 10, left: 10, right: 60, bottom: 30, width: 50, height: 20 });
    global.document.documentElement = { clientWidth: 800, clientHeight: 600 };
    const first = { clientX: 50, clientY: 50 };
    for (const isOnNode of [true, false]) {
        node.fire("touchstart", { touches: [first] });
        // A finger beside the view has its own touchstart there; this one hears of it with the move of the first.
        if (isOnNode) node.fire("touchstart", { touches: [first, { clientX: 20, clientY: 20 }] });
        node.fire("touchmove", { touches: [first, { clientX: 90, clientY: 90 }] });
        t.mock.timers.tick(500);
        assert.equal(panel.classList.contains("is-open"), false, `a pinch opens no menu (${isOnNode})`);
    }
});
