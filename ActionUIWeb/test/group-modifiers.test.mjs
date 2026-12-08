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
    assert.ok(group.children.every((box) => box.getAttribute("role") !== "button"), "no one box takes the tap");
    assert.equal(group.getAttribute("role"), "button", "the Group node, which every child's events reach, takes it");
    applyElementProperty(group, "opacity", 0.5, makeLogger());
    assert.deepEqual(group.children.map((box) => box.style.opacity), ["0.5", "0.5"]);
});
