// Tests for a press outside an open floating panel (Helpers/PopoverPlacement.js): it closes the panel and goes no
// further, as on iOS and macOS. The press is stopped and its mouse events canceled, and the release, click and context
// menu that follow it are stopped too. A press inside another open panel (the menu under a submenu) goes on as usual.

import { test, before, afterEach } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeElement } from "./dom-stub.mjs";

let dom, makeFloatingPanel, pressIsSwallowed, page;
const opened = [];

before(async () => {
    dom = installDom();
    page = makeElement();
    global.document.documentElement = { clientWidth: 800, clientHeight: 600 };
    ({ makeFloatingPanel, pressIsSwallowed } = await import("../src/Helpers/PopoverPlacement.js"));
});

afterEach(() => {
    for (const c of opened.splice(0)) c.close();
    dom.fireDocument("pointerdown", {}); // ends a press a test left open
});

function openPanel({ panelClass = null, anchorIn = null } = {}) {
    const panel = makeElement();
    if (panelClass) panel.classList.add(panelClass);
    const anchor = makeElement();
    const rect = () => ({ top: 10, left: 10, right: 60, bottom: 30, width: 50, height: 20 });
    anchor.getBoundingClientRect = rect;
    panel.getBoundingClientRect = rect;
    (anchorIn ?? page).appendChild(anchor);
    page.appendChild(panel);
    const controller = makeFloatingPanel(panel, anchor);
    controller.show();
    opened.push(controller);
    return { panel, anchor, controller };
}

function press(target) {
    const calls = { prevented: 0, stopped: 0 };
    const event = { type: "pointerdown", target, preventDefault() { calls.prevented += 1; }, stopPropagation() { calls.stopped += 1; } };
    dom.fireDocument("pointerdown", event);
    return calls;
}

function follow(type, target) {
    const calls = { prevented: 0, stopped: 0 };
    dom.fireDocument(type, { type, target, preventDefault() { calls.prevented += 1; }, stopPropagation() { calls.stopped += 1; } });
    return calls;
}

test("a press outside an open panel closes it and goes no further", () => {
    const { controller } = openPanel();
    const under = makeElement("button");
    page.appendChild(under);
    const down = press(under);
    assert.equal(controller.open, false, "the panel closes");
    assert.deepEqual(down, { prevented: 1, stopped: 1 }, "the press is stopped and its mouse events canceled");
    for (const type of ["contextmenu", "pointerup", "click"]) { // the order of a press
        assert.deepEqual(follow(type, under), { prevented: 1, stopped: 1 }, `the ${type} is stopped`);
    }
});

test("after the press ends, the next click reaches the page", async () => {
    openPanel();
    const under = makeElement("button");
    page.appendChild(under);
    press(under);
    follow("pointerup", under);
    follow("click", under);
    await new Promise((resolve) => setTimeout(resolve, 5));
    assert.deepEqual(follow("click", under), { prevented: 0, stopped: 0 });
});

test("the click of a touch tap that comes a task after the release is stopped", async () => {
    // Chromium dispatches the click of a tap after a zero timeout queued at pointerup (trusted touch input, measured).
    openPanel();
    const under = makeElement("button");
    page.appendChild(under);
    press(under);
    follow("pointerup", under);
    await new Promise((resolve) => setTimeout(resolve, 5));
    assert.deepEqual(follow("click", under), { prevented: 1, stopped: 1 });
    assert.deepEqual(follow("click", under), { prevented: 0, stopped: 0 }, "the click ends the press");
});

test("a keyboard click after a press with no click of its own goes on", () => {
    openPanel();
    const under = makeElement("button");
    page.appendChild(under);
    press(under); // a right press: pointerup and contextmenu, no click
    follow("pointerup", under);
    const calls = { prevented: 0, stopped: 0 };
    const event = { type: "click", detail: 0, target: under, preventDefault() { calls.prevented += 1; }, stopPropagation() { calls.stopped += 1; } };
    dom.fireDocument("click", event);
    assert.deepEqual(calls, { prevented: 0, stopped: 0 });
});

test("a press released outside the page is ended by the next press", () => {
    openPanel();
    const under = makeElement("button");
    page.appendChild(under);
    press(under);
    assert.deepEqual(press(under), { prevented: 0, stopped: 0 }, "no panel is open: the second press goes on");
    assert.deepEqual(follow("click", under), { prevented: 0, stopped: 0 }, "and so does its click");
});

test("a press inside the panel or on its anchor goes on and keeps it open", () => {
    const { panel, anchor, controller } = openPanel();
    assert.deepEqual(press(panel), { prevented: 0, stopped: 0 });
    assert.deepEqual(press(anchor), { prevented: 0, stopped: 0 });
    assert.equal(controller.open, true);
});

test("a press in the menu a panel opened from closes the inner one only and goes on", () => {
    const outer = openPanel({ panelClass: "aui-menu-items" });
    const inner = openPanel({ anchorIn: outer.panel });
    const row = makeElement("button");
    outer.panel.appendChild(row);
    assert.deepEqual(press(row), { prevented: 0, stopped: 0 }, "the press is the outer panel's own");
    assert.equal(inner.controller.open, false);
    assert.equal(outer.controller.open, true);
});

test("a press outside two open panels closes both and is stopped once", () => {
    const outer = openPanel();
    const inner = openPanel();
    const under = makeElement("button");
    page.appendChild(under);
    assert.deepEqual(press(under), { prevented: 1, stopped: 1 });
    assert.equal(outer.controller.open, false);
    assert.equal(inner.controller.open, false);
});

test("a press in an open panel that is not a menu the panel opened from is stopped", () => {
    const popover = openPanel();
    const menu = openPanel({ anchorIn: popover.panel }); // a context menu on a view in the popover
    const button = makeElement("button");
    popover.panel.appendChild(button);
    assert.deepEqual(press(button), { prevented: 1, stopped: 1 });
    assert.equal(menu.controller.open, false);
});

test("a press in an unrelated open menu is stopped too", () => {
    const other = openPanel({ panelClass: "aui-menu-items" });
    const panel = openPanel();
    const row = makeElement("button");
    other.panel.appendChild(row);
    assert.deepEqual(press(row), { prevented: 1, stopped: 1 });
    assert.equal(panel.controller.open, false);
});

test("while a press is stopped, a touch hold knows it, until the press ends", () => {
    openPanel();
    const under = makeElement("button");
    page.appendChild(under);
    assert.equal(pressIsSwallowed(), false);
    press(under);
    assert.equal(pressIsSwallowed(), true, "a touch hold that starts now opens no context menu");
    follow("pointerup", under);
    follow("click", under);
    assert.equal(pressIsSwallowed(), false);
});
