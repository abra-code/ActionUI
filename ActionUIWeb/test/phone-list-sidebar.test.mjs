// Tests for a sidebar List on a phone (List.js applySidebarStyle): iOS 27.2 draws it in the default style (the
// List.styling demo: a card on the grouped background, rows 52 tall, the icons in the accent color), so on a phone it has
// no style class and the phone List rules apply as to a List with no style; on a desktop it keeps the macOS sidebar look.

import { test, before, beforeEach, afterEach } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, setSizeClass, dom;

before(async () => {
    dom = installDom();
    ({ setSizeClass } = await import("../src/ActionUI.js")); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => { dom = installDom(); setSizeClass(null); });
afterEach(() => setSizeClass(null));

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx);
}

const list = (listStyle, id = 1) => ({
    type: "List", id, properties: { listStyle },
    children: [{ type: "Label", id: id * 10, properties: { title: "Favorites", systemImage: "star.fill" } }],
});

test("a sidebar List has the sidebar class on a desktop and none on a phone", () => {
    const desktop = build(list("sidebar"));
    assert.ok(desktop.classList.contains("aui-list-style-sidebar"));
    assert.equal(desktop.dataset.auiListStyle, "sidebar");
    setSizeClass("compact");
    const phone = build(list("sidebar", 2));
    assert.ok(!phone.classList.contains("aui-list-style-sidebar"));
    assert.equal(phone.dataset.auiListStyle, "sidebar");
});

test("a sidebar List follows a change of the size class", () => {
    const sidebar = build(list("sidebar"));
    dom.document.querySelectorAll = (selector) => (selector === '.aui-list[data-aui-list-style="sidebar"]' ? [sidebar] : []);
    setSizeClass("compact");
    assert.ok(!sidebar.classList.contains("aui-list-style-sidebar"));
    setSizeClass("regular");
    assert.ok(sidebar.classList.contains("aui-list-style-sidebar"));
});

test("the other styles keep their class on a phone", () => {
    setSizeClass("compact");
    for (const style of ["plain", "inset", "automatic"]) {
        assert.ok(build(list(style)).classList.contains(`aui-list-style-${style}`), style);
    }
});
