// A GeometryReader's sizeChangeActionID (Views/GeometryReader.js): fired with the first size, then once a change has
// settled. The cases are those of ActionUITests/Core/GeometryReaderSizeActionTests.swift.

import { test, before, beforeEach, mock } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeElement, makeLogger } from "./dom-stub.mjs";

let Window, Application;
let dom, win, fired;

before(async () => {
    installDom();
    ({ Window, Application } = await import("../src/ActionUI.js"));
});
beforeEach(() => { dom = installDom(); fired = []; });

const allNodes = (node) => [node, ...(node?.children ?? []).flatMap(allNodes)];
const readers = () => allNodes(win.rootNode).filter((node) => node?.className?.includes?.("aui-geometry-reader") && !node.className.includes("aui-adaptive"));

function load(json) {
    const app = new Application({ name: "T" });
    win = Window.fromJSON(json, undefined, makeLogger());
    app.action("resized", ({ viewID, viewPartID, context }) => fired.push([viewID, viewPartID, context.width, context.height]));
    app.presentWindow(win, makeElement());
    win.model.findNode = (id) => allNodes(win.rootNode).find((node) => node?.dataset?.auiId === String(id)) ?? null;
}

async function resize(node, width, height = 100) {
    node.clientWidth = width;
    node.clientHeight = height;
    dom.fireResize(node, width);
    await Promise.resolve();
}

const reader = { type: "GeometryReader", id: 2, properties: { sizeChangeActionID: "resized" }, content: { type: "Text" } };

// `body` with setTimeout under the test's control: `settle` lets the time pass.
async function timed(body) {
    mock.timers.enable({ apis: ["setTimeout"] });
    try { await body(() => mock.timers.tick(150)); } finally { mock.timers.reset(); }
}

test("the first size fires at once, then each run of changes with its last size", () => timed(async (settle) => {
    load({ type: "VStack", id: 1, children: [reader] });
    const [node] = readers();
    await resize(node, 300);
    assert.deepEqual(fired, [[2, 0, 300, 100]]);
    for (let width = 301; width <= 330; width += 1) {
        await resize(node, width);
        mock.timers.tick(16);
    }
    assert.equal(fired.length, 1, "no action while the size changes");
    settle();
    assert.deepEqual(fired.map((one) => one[2]), [300, 330]);
    assert.deepEqual(win.getState(2, "size"), [330, 100]);
    settle();
    assert.equal(fired.length, 2);
}));

test("a size that comes back before it settles, and one with no area, fire nothing", () => timed(async (settle) => {
    load({ type: "VStack", id: 1, children: [reader] });
    const [node] = readers();
    await resize(node, 0);
    assert.deepEqual(fired, []);
    await resize(node, 300);
    await resize(node, 400);
    await resize(node, 300);
    settle();
    await resize(node, 0);
    settle();
    assert.equal(fired.length, 1);
}));

test("a removed element fires nothing more", () => timed(async (settle) => {
    load({ type: "VStack", id: 1, children: [reader] });
    const [node] = readers();
    await resize(node, 300);
    await resize(node, 400);
    node.isConnected = false;
    settle();
    assert.equal(fired.length, 1);
}));

test("built again in another layout at the same size, it fires nothing", () => timed(async (settle) => {
    load({ type: "AdaptiveView", id: 1, layouts: [
        { name: "wide", when: { minWidth: 600 }, content: { type: "HStack", children: [reader] } },
        { name: "narrow", content: { type: "VStack", children: [reader] } },
    ] });
    await resize(win.model.findNode(1), 700);
    await resize(readers()[0], 300);
    await resize(win.model.findNode(1), 500);
    await resize(readers()[0], 300);
    settle();
    assert.equal(fired.length, 1);
    await resize(readers()[0], 310);
    settle();
    assert.deepEqual(fired.map((one) => one[2]), [300, 310]);
}));

test("a row's reader fires as its container", () => timed(async () => {
    load({ type: "VStack", id: 1, template: { type: "GeometryReader", properties: { sizeChangeActionID: "resized" }, content: { type: "Text" } } });
    win.setElementRows(1, [["a"], ["b"]]);
    for (const node of readers()) await resize(node, 50, 40);
    assert.deepEqual(fired, [[1, 0, 50, 40], [1, 1, 50, 40]]);
}));

test("a window presented again fires for its first size again", () => timed(async (settle) => {
    load({ type: "VStack", id: 1, children: [reader] });
    const app = new Application({ name: "T2" });
    app.action("resized", ({ viewID, viewPartID, context }) => fired.push([viewID, viewPartID, context.width, context.height]));
    await resize(readers()[0], 300);
    win.dismiss();
    app.presentWindow(win, makeElement());
    await resize(readers()[0], 300);
    settle();
    assert.deepEqual(fired, [[2, 0, 300, 100], [2, 0, 300, 100]]);
}));
