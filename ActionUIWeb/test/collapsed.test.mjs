// Tests for `collapsed` on the web renderer: the element is taken out of the layout as if it were an EmptyView, with
// every wrapper around it, in each container that lays its children out by script, and stays built, so a host can show
// it again at run time. A toolbar and a menu leave the item out, as they do for `hidden`.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, applyElementProperty, isEmptyView, expansionOf, layoutChildren;
const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
    ({ applyElementProperty, isEmptyView, expansionOf, layoutChildren } = await import("../src/Common/ModifierResolver.js"));
});
beforeEach(() => { installDom(); });

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const actions = [];
    model.dispatchAction = (actionID, viewID) => { actions.push([actionID, viewID]); };
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const root = buildElementView(element, ctx);
    model.rootNode = root;
    return { root, model, actions, logger };
}

function find(node, id) {
    if (node?.dataset?.auiId === String(id)) return node;
    for (const child of node?.children ?? []) {
        const found = find(child, id);
        if (found) return found;
    }
    return null;
}
// What ActionUIModel.setElementProperty does with the node it finds (the stub DOM's querySelector finds none).
const set = (root, id, value) => assert.ok(applyElementProperty(find(root, id), "collapsed", value, makeLogger()));

const color = (id, properties = {}) => ({ type: "Color", id, properties: { color: "red", ...properties } });
const fixed = (id, properties = {}) => color(id, { frame: { width: 20, height: 20 }, ...properties });
const text = (id, properties = {}) => ({ type: "Text", id, properties: { text: `Text ${id}`, ...properties } });

test("a collapsed view takes no place, with every wrapper around it", () => {
    const { root } = build({
        type: "VStack", id: 1, children: [text(2), {
            type: "Text", id: 3, properties: { text: "x", padding: 10, collapsed: true, background: "blue" },
            overlay: fixed(4),
        }],
    });
    const outer = root.children[1];
    assert.notEqual(outer, find(root, 3), "the overlay wraps it");
    assert.ok(isEmptyView(outer));
    assert.deepEqual(layoutChildren(root).length, 1);
    assert.match(css, /\.aui-collapsed \{ display: none !important; \}/);
});

test("only the value true collapses, and a hidden view keeps its place", () => {
    const { root } = build({ type: "VStack", id: 1, children: [text(2, { collapsed: false }), text(3, { hidden: true }), text(4, { collapsed: "true" })] });
    assert.equal(layoutChildren(root).length, 3);
});

test("a collapsed filling view does not make its stack fill, and does once shown", () => {
    const { root } = build({ type: "HStack", id: 1, children: [{ type: "VStack", id: 2, children: [fixed(3), color(4, { collapsed: true })] }] });
    const stack = find(root, 2);
    assert.deepEqual(expansionOf(stack, null), [false, false]);
    assert.equal(stack.auiExtent.h.value, 20);
    set(root, 4, false);
    assert.deepEqual(expansionOf(stack, null), [true, true]);
    assert.deepEqual(expansionOf(root, null), [true, true], "and the stacks around it");
    set(root, 4, true);
    assert.deepEqual(expansionOf(root, null), [false, false]);
});

test("a collapsed Group gives its parent none of its views, framed or not", () => {
    for (const properties of [{}, { padding: 4 }]) {
        const { root } = build({ type: "VStack", id: 1, children: [fixed(2), { type: "Group", id: 3, properties: { collapsed: true, ...properties }, children: [fixed(4), fixed(5)] }] });
        assert.equal(layoutChildren(root).length, 1);
        set(root, 3, false);
        assert.equal(layoutChildren(root).length, 3);
    }
});

test("the box a framed Group puts around a collapsed child is empty until the child is shown", () => {
    const { root } = build({ type: "VStack", id: 1, children: [{ type: "Group", id: 2, properties: { padding: 4, actionID: "tap" }, children: [fixed(3), fixed(4, { collapsed: true })] }] });
    const box = find(root, 2).children[1];
    assert.ok(isEmptyView(box));
    set(root, 4, false);
    assert.ok(!isEmptyView(box));
    assert.ok(box.listenerCount("click") > 0, "the Group's tap reaches it");
});

test("a collapsed cell takes no cell of a Grid, and a row of them no row", () => {
    const { root } = build({
        type: "Grid", id: 1,
        rows: [[fixed(2), fixed(3, { collapsed: true }), fixed(4)], [fixed(5, { collapsed: true })], [fixed(6)]],
    });
    const outer = (id) => root.children.find((child) => find(child, id));
    assert.equal(outer(4).style.gridColumn, "3");
    assert.equal(outer(6).style.gridRow, "3");
    set(root, 3, false);
    assert.equal(outer(4).style.gridColumn, "5");
    set(root, 5, false);
    assert.equal(outer(6).style.gridRow, "5");
});

test("a collapsed view or Section takes no row of a Form", () => {
    const { root } = build({
        type: "Form", id: 1, children: [text(2), text(3, { collapsed: true }),
            { type: "Section", id: 4, properties: { header: "More", collapsed: true }, children: [text(5), text(6)] }, text(7)],
    });
    assert.equal(root.style.getPropertyValue("--aui-form-rows"), "auto auto");
    set(root, 3, false);
    assert.equal(root.style.getPropertyValue("--aui-form-rows"), "auto auto auto");
    set(root, 4, false);
    assert.equal(root.style.getPropertyValue("--aui-form-rows").split(" ").length, 6, "the header and two rows");
});

test("a collapsed view is no row of a List, and the rows beside it end the card", () => {
    const { root } = build({ type: "List", id: 1, properties: { actionID: "pick" }, children: [text(2, { collapsed: true }), text(3), text(4, { collapsed: true })] });
    const [first, middle, last] = root.children;
    assert.ok(isEmptyView(first) && isEmptyView(last) && !isEmptyView(middle));
    assert.ok(middle.classList.contains("aui-list-row-card-first") && middle.classList.contains("aui-list-row-end"));
    set(root, 4, false);
    assert.ok(!isEmptyView(last));
    assert.ok(last.classList.contains("aui-list-row-end") && !middle.classList.contains("aui-list-row-end"));
});

test("an EmptyView is no row of a List either", () => {
    const { root } = build({ type: "List", id: 1, children: [text(2), { type: "EmptyView", id: 3 }] });
    assert.ok(isEmptyView(root.children[1]));
    assert.ok(root.children[0].classList.contains("aui-list-row-end"));
});

test("a collapsed Section of a List takes its header and rows with it, padded or not", () => {
    for (const properties of [{}, { padding: 4 }]) {
        const { root } = build({ type: "List", id: 1, children: [text(2), { type: "Section", id: 3, properties: { header: "More", collapsed: true, ...properties }, children: [text(4)] }] });
        const section = find(root, 3);
        assert.ok(isEmptyView(section));
        assert.ok(root.children[0].classList.contains("aui-list-row-end"));
        set(root, 3, false);
        assert.ok(!isEmptyView(section));
        assert.ok(!root.children[0].classList.contains("aui-list-row-end"));
    }
});

test("the arrow keys pass over the rows of collapsed views", () => {
    const { root, model } = build({ type: "List", id: 1, properties: { actionID: "pick" }, children: [text(2), text(3, { collapsed: true }), text(4)] });
    root.children[0].fire("keydown", { key: "ArrowDown", preventDefault() {} });
    assert.equal(model.getElementValue(1), "4");
});

test("a template reads collapsed from the row, and a List draws no row for it", () => {
    for (const type of ["VStack", "List"]) {
        const { root, model } = build({ type, id: 1, template: { type: "Text", properties: { text: "$1", collapsed: "$2" } } });
        model.setElementState(1, "content", [["a", "false"], ["b", "true"]]);
        assert.equal(root.children.length, 2);
        assert.ok(!isEmptyView(root.children[0]), type);
        assert.ok(isEmptyView(root.children[1]), type);
        model.setElementState(1, "content", [["a", "false"], ["b", "false"]]);
        assert.ok(!isEmptyView(root.children[1]), type);
    }
});

test("a collapsed control keeps its value", () => {
    const { root, model } = build({ type: "VStack", id: 1, children: [{ type: "TextField", id: 2, properties: { collapsed: true } }] });
    model.setElementValue(2, 0, "kept");
    set(root, 2, false);
    assert.equal(model.getElementValue(2), "kept");
});

test("a view in a collapsed one appears when that is shown, once", async () => {
    const { root, actions } = build({
        type: "VStack", id: 1, properties: { onAppearActionID: "root" }, children: [
            { type: "VStack", id: 2, properties: { collapsed: true, onAppearActionID: "outer" }, children: [
                text(3, { onAppearActionID: "inner" }), text(4, { onAppearActionID: "nested", collapsed: true })] },
        ],
    });
    await Promise.resolve();
    assert.deepEqual(actions, [["root", 1]]);
    set(root, 2, false);
    assert.deepEqual(actions.slice(1), [["outer", 2], ["inner", 3]]);
    set(root, 2, true);
    set(root, 2, false);
    assert.equal(actions.length, 3);
    set(root, 4, false);
    assert.deepEqual(actions[3], ["nested", 4]);
});

test("a collapsed toolbar item is out of the bar, and hidden and collapsed each keep it out", () => {
    const { root } = build({
        type: "VStack", id: 1, properties: { navigationTitle: "Screen" }, children: [text(2)],
        toolbar: [{ type: "ToolbarItem", id: 3, properties: { placement: "primaryAction" }, content: { type: "Button", id: 4, properties: { title: "Add", collapsed: true, hidden: true } } }],
    });
    const button = find(root, 4);
    assert.ok(button.classList.contains("aui-chrome-hidden"));
    set(root, 4, false);
    assert.ok(button.classList.contains("aui-chrome-hidden"), "still hidden");
    applyElementProperty(button, "hidden", false, makeLogger());
    assert.ok(!button.classList.contains("aui-chrome-hidden"));
    set(root, 4, true);
    assert.ok(button.classList.contains("aui-chrome-hidden"));
});

test("a menu leaves a collapsed or a hidden item out", () => {
    const { root } = build({
        type: "Menu", id: 1, properties: { title: "More" }, children: [
            { type: "Button", id: 2, properties: { title: "Shown" } },
            { type: "Button", id: 3, properties: { title: "Collapsed", collapsed: true } },
            { type: "Button", id: 4, properties: { title: "Hidden", hidden: true } },
            { type: "Toggle", id: 5, properties: { title: "Check", collapsed: true } },
        ],
    });
    const items = root.querySelectorAll(".aui-menu-item");
    assert.deepEqual(items.map(isEmptyView), [false, true, true, true]);
    set(root, 5, false);
    assert.ok(!isEmptyView(items[3]));
});

test("a collapsed swipe action is left out, and a row with no other has none", () => {
    const row = (...collapsed) => ({
        type: "Text", id: 2, properties: { text: "Row" },
        swipeActions: collapsed.map((value, index) => ({ type: "Button", id: 10 + index, properties: { title: `A${index}`, collapsed: value } })),
    });
    const { root } = build({ type: "VStack", id: 1, children: [row(true, false), { ...row(true), id: 3 }] });
    const [first, second] = root.children;
    const titles = [...first.querySelectorAll(".aui-swipe-action-title")].map((node) => node.textContent);
    assert.deepEqual(titles, ["A1"]);
    assert.ok(!second.classList.contains("aui-swipe-row"));
});

test("the row of a List or of a split view's sidebar is out for a collapsed view, over the phone's row rules", () => {
    assert.match(css, /\.aui-list-row\.aui-wraps-empty, \.aui-nav-split-row\.aui-wraps-empty \{ display: none !important; \}/);
});

test("a collapsed view is no row of a split view's sidebar, and the arrow keys pass over it", () => {
    const item = (id, destination, properties = {}) => text(id, { destinationViewId: destination, ...properties });
    const { root, model } = build({
        type: "NavigationSplitView", id: 1,
        sidebar: { type: "List", id: 2, children: [item(3, 10), item(4, 11, { collapsed: true }), item(5, 12)] },
        destinations: [text(10), text(11), text(12)],
    });
    const rows = root.querySelectorAll(".aui-nav-split-row");
    assert.deepEqual(rows.map(isEmptyView), [false, true, false]);
    rows[0].fire("keydown", { key: "ArrowDown", preventDefault() {} });
    assert.equal(model.getElementState(1, "selectedDestination"), 12);
    set(root, 4, false);
    assert.deepEqual(rows.map(isEmptyView), [false, false, false]);
});

test("a collapsed toolbar item appears when it is shown", async () => {
    const { root, actions } = build({
        type: "VStack", id: 1, properties: { navigationTitle: "Screen" }, children: [text(2)],
        toolbar: [{ type: "ToolbarItem", id: 3, properties: { placement: "primaryAction" }, content: text(4, { collapsed: true, onAppearActionID: "shown" }) }],
    });
    await Promise.resolve();
    assert.deepEqual(actions, []);
    set(root, 4, false);
    assert.deepEqual(actions, [["shown", 4]]);
});
