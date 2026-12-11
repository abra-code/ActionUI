// Tests for a Group's padding and frame on the web renderer (Group.js, ActionUIRegistry.buildElementView), as SwiftUI
// applies them (measured on macOS: group-padding-per-child, group-frame-per-child): each child gets them, in the
// parent's layout, instead of one box around the Group.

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

const color = (id) => ({ type: "Color", id, properties: { color: "red", frame: { width: 20, height: 20 } } });

test("a padded Group pads each child and stays layout-transparent", () => {
    const group = build({ type: "Group", id: 2, properties: { padding: 10 }, children: [color(3), color(4)] });
    assert.ok(group.classList.contains("aui-group"), "no frame box around the Group");
    assert.equal(group.children.length, 2);
    for (const child of group.children) {
        assert.ok(child.classList.contains("aui-frame-box"), "each child in its own box");
        assert.equal(child.style.padding, "10px");
    }
});

test("a Group without padding or frame leaves its children as they are", () => {
    const group = build({ type: "Group", id: 2, children: [color(3)] });
    assert.ok(group.classList.contains("aui-group"));
    assert.equal(group.children[0].children[0]?.dataset?.auiId ?? group.children[0].dataset.auiId, "3");
    assert.ok(!group.children[0].style.padding);
});

test("a child inserted into a framed Group gets its own box, and a removed one takes its box along", () => {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const element = ActionUIElement.fromObject({ type: "Group", id: 2, properties: { padding: 10 }, children: [color(3), color(4)] }, logger);
    const group = buildElementView(element, ctx);
    const binding = model.containerBindings.get(2).children;
    binding.insert(buildElementView(ActionUIElement.fromObject(color(5), logger), ctx), 5, 1);
    assert.equal(group.children.length, 3);
    assert.ok(group.children.every((box) => box.classList.contains("aui-frame-box") && box.style.padding === "10px"));
    // Each Color has a frame of its own, so its own box is inside the Group's.
    assert.equal(group.children[1].children[0].children[0].dataset.auiId, "5");
    binding.remove(3);
    assert.equal(group.children.length, 2, "no empty box is left behind");
    assert.deepEqual(group.children.map((box) => box.children[0].children[0].dataset.auiId), ["5", "4"]);
});

test("a framed Group's paint and interactions reach every child", async () => {
    const { applyElementProperty } = await import("../src/Common/ModifierResolver.js");
    const group = build({ type: "Group", id: 2, properties: { padding: 10, background: "blue", actionID: "tap" }, children: [color(3), color(4)] });
    assert.ok(group.children.every((box) => box.style.backgroundColor), "the background on each box");
    assert.ok(group.children.every((box) => box.getAttribute("role") === "button" && box.tabIndex === 0), "each box takes the tap and keyboard focus");
    assert.notEqual(group.getAttribute("role"), "button", "not the Group node, which generates no box");
    applyElementProperty(group, "opacity", 0.5, makeLogger());
    assert.deepEqual(group.children.map((box) => box.style.opacity), ["0.5", "0.5"]);
});

test("each child box of a framed Group dispatches the Group's action, a child inserted later too", () => {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const dispatched = [];
    model.dispatchAction = (actionID, viewID, viewPartID) => dispatched.push([actionID, viewID, viewPartID]);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const element = ActionUIElement.fromObject({ type: "Group", id: 2, properties: { padding: 10, actionID: "tap", help: "Tip" }, children: [color(3), color(4)] }, logger);
    const group = buildElementView(element, ctx);
    model.containerBindings.get(2).children.insert(buildElementView(ActionUIElement.fromObject(color(5), logger), ctx), 5, 2);
    assert.equal(group.children.length, 3);
    for (const box of group.children) {
        assert.equal(box.getAttribute("role"), "button");
        assert.equal(box.title, "Tip");
        box.fire("click");
    }
    assert.deepEqual(dispatched, [["tap", 2, 0], ["tap", 2, 0], ["tap", 2, 0]], "one dispatch per tap, with the Group's id");
    group.children[2].fire("keydown", { key: "Enter" });
    assert.equal(dispatched.length, 4, "Enter on a focused box taps it");
});

test("a framed Group's help and context menu: a runtime help reaches each box, one menu panel opens at the box asked", async () => {
    const { applyElementProperty } = await import("../src/Common/ModifierResolver.js");
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.rootNode = document.createElement("div");
    model.dispatchAction = () => {};
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const element = ActionUIElement.fromObject({
        type: "Group", id: 2, properties: { padding: 10, help: "Tip" },
        contextMenu: [{ type: "Button", id: 10, properties: { title: "Open", actionID: "open" } }],
        contextMenuPreview: { type: "Text", id: 9, properties: { text: "Preview" } },
        children: [color(3), color(4)],
    }, logger);
    const group = buildElementView(element, ctx);
    model.rootNode.appendChild(group);
    model.containerBindings.get(2).children.insert(buildElementView(ActionUIElement.fromObject(color(5), logger), ctx), 5, 2);
    applyElementProperty(group, "help", "New", logger);
    assert.deepEqual(group.children.map((box) => box.title), ["New", "New", "New"], "the box's title, not a stale one, shows");

    const panelsIn = () => model.rootNode.children.filter((n) => n.classList.contains("aui-context-menu"));
    assert.equal(panelsIn().length, 0, "no panel in the window until the menu opens");
    global.document.documentElement = { clientWidth: 800, clientHeight: 600 };
    for (const box of group.children) box.getBoundingClientRect = () => ({ top: 10, left: 10, right: 60, bottom: 30, width: 50, height: 20 });
    const [first, , last] = group.children;
    first.fire("contextmenu", { preventDefault() {} });
    const panels = panelsIn();
    assert.equal(panels.length, 1, "one panel and one preview (id 9) for every box, a later one too");
    assert.ok(panels[0].classList.contains("is-open"));
    last.fire("contextmenu", { preventDefault() {} });
    assert.equal(panelsIn().length, 1, "the other box opens the same panel");
    assert.ok(panels[0].classList.contains("is-open"), "opened again at the other box");
    panels[0].children.find((n) => n.classList.contains("aui-menu-item")).fire("click");
    assert.ok(!panels[0].classList.contains("is-open"), "an item closes it, whichever box opened it");
});

test("an EmptyView's box in a framed Group takes no tap", () => {
    const group = build({ type: "Group", id: 2, properties: { padding: 10, actionID: "tap" }, children: [color(3), { type: "EmptyView", id: 4 }] });
    assert.equal(group.children[0].getAttribute("role"), "button");
    assert.ok(group.children[1].classList.contains("aui-wraps-empty"));
    assert.notEqual(group.children[1].getAttribute("role"), "button", "no focusable empty button");
});
