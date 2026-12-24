// AdaptiveView on the web: which layout a size gets, and what an element in several layouts keeps when another one is
// shown (Common/AdaptiveLayout.js, Common/LayoutTree.js, Views/AdaptiveView.js, ActionUIModel.switchLayout). The model tests
// are those of ActionUITests/Core/AdaptiveViewModelTests.swift, through the Window's API.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeElement, makeLogger } from "./dom-stub.mjs";

let Window, Application, InsertPosition, AdaptiveLayout, layoutIndex;
let dom, logger, win, fired;

before(async () => {
    installDom();
    ({ Window, Application, InsertPosition } = await import("../src/ActionUI.js"));
    ({ AdaptiveLayout, layoutIndex } = await import("../src/Common/AdaptiveLayout.js"));
});
beforeEach(() => { dom = installDom(); logger = makeLogger(); fired = []; });

const messages = (level) => logger.messages.filter((one) => one.level === level).map((one) => one.message);
const allNodes = (node) => [node, ...(node?.children ?? []).flatMap(allNodes)];

function load(json) {
    const app = new Application({ name: "T" });
    win = Window.fromJSON(json, undefined, logger);
    for (const id of ["layout", "gone"]) app.action(id, (context) => fired.push([id, win.getValue(2), context.viewID]));
    app.presentWindow(win, makeElement());
    // The stub's querySelector finds nothing.
    win.model.findNode = (id) => [win.rootNode, win.overlayNode, ...[...win.model.unshownContent].map((entry) => entry.content)]
        .flatMap(allNodes).find((node) => node?.dataset?.auiId === String(id)) ?? null;
}

// A stack (1) with an AdaptiveView (2): "wide" from 600 pixels, else "narrow".
const adaptive = (wide, narrow, properties = {}) => ({
    type: "VStack", id: 1, children: [{
        type: "AdaptiveView", id: 2, properties,
        layouts: [{ name: "wide", when: { minWidth: 600 }, content: wide }, { name: "narrow", content: narrow }],
    }],
});

function resize(width, height = 500, id = 2) {
    const node = win.model.findNode(id);
    node.clientWidth = width;
    node.clientHeight = height;
    dom.fireResize(node, width);
}

const text = (id, properties = {}) => ({ type: "Text", id, properties });
const node = (id) => win.model.findNode(id);
const children = (id) => node(id).children.map((child) => Number(child.dataset.auiId));

// ---- which layout ----

test("every parity case shows its layout", () => {
    const { cases } = JSON.parse(readFileSync(fileURLToPath(new URL("../../FormatParity/adaptive-layout-cases.json", import.meta.url)), "utf8"));
    assert.ok(cases.length > 3);
    for (const { note, layouts, sizes } of cases) {
        const parsed = layouts.map((one) => AdaptiveLayout.fromObject(one, () => null, logger));
        for (const { width, height, expected } of sizes) assert.equal(parsed[layoutIndex(parsed, width, height)].name, expected, `${note}: ${width} x ${height}`);
    }
});

test("a condition that cannot be read never holds, with a warning", () => {
    for (const when of [{ minWidth: 10, minArea: 5 }, { minWidth: "10" }, { orientation: "square" }, { orientation: "toString" }, [3], 3]) {
        logger = makeLogger();
        const layout = AdaptiveLayout.fromObject({ name: "a", when }, () => null, logger);
        assert.equal(layout.matches(1000, 1000), false, JSON.stringify(when));
        assert.equal(messages("warning").length, 1, JSON.stringify(when));
    }
    assert.equal(AdaptiveLayout.fromObject({ name: "a", when: {} }, () => null, logger).matches(1, 1), true);
    assert.equal(AdaptiveLayout.fromObject({ name: "a", when: [] }, () => null, logger).matches(1, 1), false);
    assert.equal(layoutIndex([], 1, 1), -1);
});

// ---- the layout in use ----

test("the value is the name of the layout shown, and only that one is built", () => {
    load(adaptive(text(10), text(11)));
    assert.equal(win.getValue(2), null, "nothing is shown before the first size");
    assert.equal(node(10) ?? node(11), null);
    resize(700);
    assert.equal(win.getString(2), "wide");
    assert.ok(node(10) && !node(11));
    resize(300);
    assert.equal(win.getString(2), "narrow");
    assert.ok(node(11) && !node(10));
    assert.deepEqual(messages("error"), []);
});

test("the action fires once for each switch, with the new value", async () => {
    load(adaptive(text(10), text(10), { valueChangeActionID: "layout" }));
    for (const width of [700, 800, 0]) resize(width);
    await null;
    assert.deepEqual(fired, [["layout", "wide", 2]], "another size with the same layout, or no size, is no change");
    resize(300);
    await null;
    assert.deepEqual(fired[1], ["layout", "narrow", 2]);
});

test("the host cannot set the value", () => {
    load(adaptive(text(10), text(10)));
    resize(700);
    win.setString(2, 0, "narrow");
    assert.equal(win.appendElementText(2, "r"), false);
    assert.equal(win.getString(2), "wide");
    assert.equal(messages("warning").length, 2);
});

test("in a template it shows nothing, with a warning", () => {
    load({ type: "VStack", id: 1, template: { type: "AdaptiveView", layouts: [{ name: "a", content: text(5, { text: "$1" }) }] } });
    win.setElementRows(1, [["row"], ["row"]]);
    assert.equal(messages("warning").length, 1);
    assert.equal(allNodes(win.rootNode).some((one) => one.textContent === "row"), false);
});

// ---- one id in two layouts ----

test("only an id twice in one layout, or outside as well, is an error", () => {
    load(adaptive({ type: "HStack", children: [text(10)] }, { type: "VStack", children: [text(10)] }));
    assert.deepEqual(messages("error"), []);
    load(adaptive({ type: "HStack", children: [text(10), text(10)] }, text(11)));
    assert.equal(messages("error").length, 1);
    logger = makeLogger();
    load(adaptive(text(1), text(11)));
    assert.equal(messages("error").length, 1);
    logger = makeLogger();
    const after = adaptive(text(10), text(10));
    after.children.push(text(10));
    load(after);
    assert.equal(messages("error").length, 1);
});

test("types with the same kind of value, or none, share an id and its rows", () => {
    for (const [wide, narrow] of [["LazyHStack", "LazyVStack"], ["Table", "List"], ["List", "LazyVStack"]]) {
        load(adaptive({ type: wide, id: 10, template: { type: "Text" } }, { type: narrow, id: 10, template: { type: "Text" } }));
        win.setElementRows(10, [["a"]]);
        resize(300);
        assert.equal(node(10).dataset.auiType, narrow);
        assert.deepEqual(win.getElementRows(10), [["a"]]);
        resize(700);
        assert.deepEqual(win.getElementRows(10), [["a"]]);
        assert.deepEqual(messages("error"), [], `${wide}, ${narrow}`);
    }
});

test("another kind of value is an error, and it works as what the layout shown says", () => {
    load(adaptive(text(10), { type: "Toggle", id: 10, properties: { isOn: true } }));
    assert.equal(messages("error").length, 1);
    resize(700);
    win.setString(10, 0, "set");
    resize(300);
    assert.equal(win.getValue(10), true);
});

test("a value the host set stays, and one from the JSON follows the layout", () => {
    const both = () => adaptive(text(10, { text: "W" }), text(10, { text: "N" }));
    load(both());
    win.setString(10, 0, "before the first size");
    assert.equal(win.getString(10), "before the first size");
    resize(300);
    assert.equal(win.getString(10), "before the first size");
    resize(700);
    win.setString(10, 0, "set");
    resize(300);
    assert.equal(win.getString(10), "set");
    load(both());
    for (const [width, expected] of [[300, "N"], [700, "W"], [300, "N"]]) {
        resize(width);
        assert.equal(win.getString(10), expected);
    }
    // Set to what the JSON of the layout shown says all the same, it is the host's.
    win.setString(10, 0, "N");
    resize(700);
    assert.equal(win.getString(10), "N");
});

test("what the user typed stays", () => {
    load(adaptive({ type: "HStack", children: [{ type: "TextField", id: 10 }] }, { type: "TextField", id: 10 }));
    resize(700);
    const input = allNodes(node(10)).find((one) => one.tagName === "INPUT");
    input.value = "typed";
    input.fire("input");
    resize(300);
    assert.equal(win.getString(10), "typed");
});

test("properties the host set stay, also ones set while the element is not shown", () => {
    load(adaptive(text(10, { opacity: 0.5 }), text(10, { opacity: 0.2 })));
    resize(700);
    assert.equal(node(10).style.opacity, "0.5");
    resize(300);
    assert.equal(node(10).style.opacity, "0.2");
    win.setElementProperty(10, "opacity", 0.9);
    resize(700);
    assert.equal(node(10).style.opacity, "0.9");
    load(adaptive(text(10), text(11)));
    resize(300);
    win.setElementProperty(10, "opacity", 0.3);
    resize(700);
    assert.equal(node(10).style.opacity, "0.3");
    assert.deepEqual(messages("warning"), []);
});

test("an element of the layout not shown can be filled and read", () => {
    load(adaptive({ type: "HStack", id: 12, template: { type: "Text" } }, { type: "DisclosureGroup", id: 13, properties: { isExpanded: true } }));
    resize(300);
    win.setElementRows(12, [["a"]]);
    assert.deepEqual(win.getElementRows(12), [["a"]]);
    win.setState(13, "isExpanded", false);
    resize(700);
    assert.deepEqual(win.getElementRows(12), [["a"]]);
    assert.equal(win.getState(13, "isExpanded"), false);
    resize(300);
    assert.equal(win.getState(13, "isExpanded"), false);
    assert.deepEqual([...messages("error"), ...messages("warning")], []);
});

// ---- inserting and removing ----

const stacks = () => adaptive(
    { type: "VStack", id: 10, children: [text(11), text(12)] },
    { type: "ZStack", children: [{ type: "VStack", id: 10, children: [text(12), text(13)] }, text(11)] },
);
const insert = (id, position, at) => win.insertElement(10, text(id), null, position, at);

test("an inserted element is in both layouts", () => {
    const json = stacks();
    load(json);
    resize(700);
    insert(20, InsertPosition.APPEND);
    insert(21, InsertPosition.PREPEND);
    insert(22, InsertPosition.AFTER, 11);
    assert.deepEqual(children(10), [21, 11, 22, 12, 20]);
    win.setString(20, 0, "set");
    resize(300);
    assert.deepEqual(children(10), [21, 12, 13, 20, 22], "after a sibling that is not there: at the end");
    assert.equal(win.getString(20), "set");
    insert(23, InsertPosition.BEFORE, 13);
    assert.deepEqual(children(10), [21, 12, 23, 13, 20, 22]);
    resize(700);
    assert.deepEqual(children(10), [21, 11, 22, 12, 20, 23]);
    assert.deepEqual(json, stacks(), "the window's JSON is as it was");
});

test("a sibling of the layout not shown will do, and one of none throws", () => {
    load(stacks());
    resize(300);
    insert(20, InsertPosition.BEFORE, 11);
    assert.deepEqual(children(10), [12, 13, 20]);
    resize(700);
    assert.deepEqual(children(10), [20, 11, 12]);
    assert.throws(() => insert(21, InsertPosition.BEFORE, 99));
    assert.throws(() => insert(13, InsertPosition.APPEND), "an id only the other layout has is taken");
    assert.deepEqual(children(10), [20, 11, 12]);
});

test("a removed element is gone from both layouts, and its id is free", () => {
    load(stacks());
    resize(700);
    win.setString(12, 0, "old");
    win.removeElement(12);
    assert.deepEqual(children(10), [11]);
    resize(300);
    assert.deepEqual(children(10), [13]);
    insert(12, InsertPosition.APPEND);
    assert.equal(win.getString(12), "");
    win.removeElement(12);
    // One that is not shown.
    win.insertElement(10, text(30));
    resize(700);
    win.removeElement(13);
    resize(300);
    assert.deepEqual(children(10), [30]);
});

test("removing a container keeps what another layout has elsewhere", () => {
    load(adaptive(
        { type: "HStack", id: 9, children: [{ type: "VStack", id: 10, children: [text(11), text(12)] }] },
        { type: "ZStack", id: 8, children: [{ type: "VStack", id: 10 }, text(11)] },
    ));
    resize(700);
    win.setString(11, 0, "set");
    win.removeElement(10);
    assert.equal(win.getString(11), "set");
    assert.throws(() => win.removeElement(12));
    resize(300);
    assert.equal(node(10), null);
    assert.equal(win.getString(11), "set");
});

test("an element that is a whole layout is not removed", () => {
    load(adaptive({ type: "VStack", id: 10, children: [text(11)] }, text(11)));
    resize(700);
    assert.throws(() => win.removeElement(11));
    assert.deepEqual(children(10), [11]);
});

test("rows of a grid are inserted in both layouts", () => {
    load(adaptive({ type: "Grid", id: 10, rows: [[text(11)]] }, { type: "Grid", id: 10, rows: [] }));
    resize(700);
    win.insertRow(10, [text(20), text(21)], null, InsertPosition.AT, 1);
    assert.ok(node(20));
    resize(300);
    assert.deepEqual(children(10), [20, 21]);
});

test("an element beside the AdaptiveView is inserted and removed as ever", () => {
    load(adaptive(text(10), text(10)));
    resize(700);
    win.insertElement(1, text(40));
    win.removeElement(40);
    assert.throws(() => win.insertElement(1, text(10)));
    win.removeElement(2);
    win.insertElement(1, text(10)); // the ids of its layouts are free
    assert.deepEqual(children(1), [10]);
});

// ---- nesting ----

const inner = (word) => ({
    type: "AdaptiveView", id: 30, layouts: [
        { name: "tall", when: { minHeight: 400 }, content: text(31, { text: `${word} tall` }) },
        { name: "flat", content: text(31, { text: `${word} flat` }) },
    ],
});

test("an AdaptiveView in both layouts of another", () => {
    load(adaptive(inner("wide"), { type: "VStack", children: [inner("narrow")] }));
    assert.deepEqual(messages("error"), []);
    resize(700);
    resize(700, 500, 30);
    assert.equal(win.getString(31), "wide tall");
    resize(700, 100, 30);
    assert.equal(win.getString(31), "wide flat");
    resize(300);
    resize(300, 500, 30);
    assert.equal(win.getString(31), "narrow tall");
    win.setString(31, 0, "set");
    resize(700);
    resize(700, 100, 30);
    assert.equal(win.getString(31), "set");
});

test("an inserted AdaptiveView shares the layouts around it", () => {
    load(stacks());
    resize(700);
    win.insertElement(10, inner("in"));
    resize(100, 100, 30);
    assert.equal(win.getString(31), "in flat");
    win.setString(31, 0, "set");
    resize(300);
    resize(100, 500, 30);
    assert.equal(win.getString(31), "set");
    win.removeElement(30);
    assert.throws(() => win.removeElement(31));
});

// ---- presentations and hooks ----

test("an open sheet of an element that both layouts have stays open, with no dismiss action", () => {
    const carrier = (title) => ({
        type: "Button", id: 10, properties: { title, sheetOnDismissActionID: "gone" },
        sheet: { type: "TextField", id: 50 },
    });
    const createElement = document.createElement;
    document.createElement = (tag) => {
        const made = createElement(tag);
        if (tag === "dialog") Object.assign(made, { showModal() { this.open = true; }, close() { this.open = false; } });
        return made;
    };
    load(adaptive(carrier("W"), { type: "VStack", children: [carrier("N")] }));
    resize(700);
    win.setState(10, "sheetVisible", true);
    win.setString(50, 0, "typed");
    resize(300);
    assert.equal(win.getState(10, "sheetVisible"), true);
    assert.equal(win.getString(50), "typed");
    assert.equal(win.overlayNode.children.filter((one) => one.open).length, 1);
    win.setState(10, "sheetVisible", false);
    assert.deepEqual(fired.map((one) => one[0]), ["gone"]);
});

test("an open sheet of an element only the layout left has closes as its view goes, with its dismiss action", () => {
    const watchers = [];
    globalThis.MutationObserver = class { constructor(callback) { watchers.push(callback); } observe() {} disconnect() {} };
    const createElement = document.createElement;
    document.createElement = (tag) => {
        const made = createElement(tag);
        if (tag === "dialog") Object.assign(made, { showModal() { this.open = true; }, close() { this.open = false; } });
        return made;
    };
    try {
        load(adaptive({ type: "Button", id: 10, properties: { title: "W", sheetOnDismissActionID: "gone" }, sheet: text(50) }, text(11)));
        resize(700);
        win.setState(10, "sheetVisible", true);
        resize(300);
        for (const watcher of watchers) watcher([]);
        assert.deepEqual(fired.map((one) => one[0]), ["gone"]);
        assert.equal(win.getState(10, "sheetVisible"), false);
        resize(700);
        assert.equal(win.getState(10, "sheetVisible"), false, "it does not open again by itself");
        assert.equal(win.overlayNode.children.filter((one) => one.open).length, 0);
    } finally {
        delete globalThis.MutationObserver;
    }
});

test("the views of a layout that is left stop what they watch", () => {
    load(adaptive({ type: "VStack", children: [{ type: "GeometryReader", id: 15, content: text(16) }] }, text(11)));
    resize(700);
    let stopped = 0;
    const stop = node(15)._auiDestroy;
    node(15)._auiDestroy = () => { stopped++; stop(); };
    resize(300);
    assert.equal(stopped, 1);
});

test("the ids of an AdaptiveView in a sheet are free once its carrier is removed", () => {
    load({ type: "VStack", id: 1, children: [{ type: "Button", id: 10, properties: { title: "B" }, sheet: {
        type: "AdaptiveView", id: 2, layouts: [{ name: "a", when: { minWidth: 600 }, content: text(60) }, { name: "b", content: text(61) }],
    } }] });
    win.setElementProperty(61, "opacity", 0.5);
    assert.ok(win.model.getElementOrigin(61));
    win.removeElement(10);
    assert.equal(win.model.getElementOrigin(60), null);
    assert.equal(win.model.getElementOrigin(61), null);
    assert.equal(win.model.propertyOverrides.has(61), false);
});

test("the value of an AdaptiveView that is not shown cannot be set either", () => {
    load(adaptive(text(10), { type: "AdaptiveView", id: 30, layouts: [{ name: "x", content: text(31) }] }));
    resize(700);
    win.setString(30, 0, "set");
    assert.equal(win.getValue(30), null);
    assert.equal(win.appendElementText(30, "r"), false);
});

test("a larger layout is centered, overflowing on both sides", () => {
    const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
    assert.match(css, /\.aui-adaptive \{ grid-template: 100% \/ 100%; contain: size; contain-intrinsic-size: 10px; \}/);
    load(adaptive(text(10), text(10)));
    resize(700);
    assert.equal(node(10).style.placeSelf, "center center");
});
