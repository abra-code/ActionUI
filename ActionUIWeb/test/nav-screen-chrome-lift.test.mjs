// A view inside a screen of a NavigationStack gives its navigationTitle and toolbar to the bar of the screen, as
// SwiftUI applies them to the nearest navigation bar (iOS 27.2: Searchable, a List titled "Receivers" below two Texts,
// shows "Receivers" as the title of the screen). The screen root takes them: its own title first, every toolbar item.
import { test, before } from "node:test";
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

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(ActionUIElement.fromObject(raw, logger), ctx);
}
const has = (node, cls) => node?.classList?.contains?.(cls) === true;
function findAll(node, cls, out = []) {
    if (has(node, cls)) out.push(node);
    for (const child of node?.children ?? []) findAll(child, cls, out);
    return out;
}
function texts(node, out = []) {
    if (typeof node?.textContent === "string" && node.textContent.length && !(node.children?.length)) out.push(node.textContent);
    for (const child of node?.children ?? []) texts(child, out);
    return out;
}
const item = (id, title) => ({ type: "ToolbarItem", id, properties: { placement: "topBarTrailing" }, content: { type: "Button", id: id + 1, properties: { title } } });

test("a List titled inside a screen titles the screen, and gets no bar of its own", () => {
    const root = build({ type: "NavigationStack", id: 1, content: { type: "VStack", id: 2, children: [
        { type: "Text", id: 3, properties: { text: "Intro" } },
        { type: "List", id: 4, properties: { navigationTitle: "Receivers" }, toolbar: [item(10, "Edit")], children: [{ type: "Text", id: 5, properties: { text: "Ada" } }] },
    ] } });
    const hosts = findAll(root, "aui-toolbar-host");
    assert.equal(hosts.length, 1, "one bar, for the screen");
    const body = hosts[0].children.find((child) => has(child, "aui-toolbar-body"));
    assert.equal(body.children[0].dataset.auiId, "2", "the bar is around the screen root");
    assert.equal(findAll(hosts[0], "aui-toolbar-title")[0]?.textContent, "Receivers");
    assert.ok(texts(hosts[0]).includes("Edit"), "the toolbar of the List is in the bar of the screen");
});

test("the title of the screen root wins over one inside it, and the toolbar items of both are in the bar", () => {
    const root = build({ type: "NavigationStack", id: 1, content: { type: "VStack", id: 2, properties: { navigationTitle: "Outer" }, toolbar: [item(20, "Add")], children: [
        { type: "List", id: 4, properties: { navigationTitle: "Inner" }, toolbar: [item(10, "Edit")], children: [{ type: "Text", id: 5, properties: { text: "Ada" } }] },
    ] } });
    const hosts = findAll(root, "aui-toolbar-host");
    assert.equal(hosts.length, 1);
    assert.equal(findAll(hosts[0], "aui-toolbar-title")[0]?.textContent, "Outer");
    const all = texts(hosts[0]);
    assert.ok(all.includes("Add") && all.includes("Edit"));
});

test("a destination screen takes the title of a view inside it, apart from the root screen", () => {
    const root = build({ type: "NavigationStack", id: 1, content: { type: "VStack", id: 2, properties: { navigationTitle: "Home" }, children: [
        { type: "NavigationLink", id: 3, properties: { title: "Go", destinationViewId: 50 } } ] },
        destinations: [{ type: "VStack", id: 50, children: [{ type: "List", id: 51, properties: { navigationTitle: "Detail" }, children: [{ type: "Text", id: 52, properties: { text: "x" } }] }] }] });
    const titles = findAll(root, "aui-toolbar-title").map((node) => node.textContent);
    assert.deepEqual(titles.sort(), ["Detail", "Home"]);
    assert.equal(findAll(root, "aui-toolbar-host").length, 2, "one bar per screen");
});

test("a view outside any navigation stack keeps its own bar", () => {
    const root = build({ type: "VStack", id: 2, children: [
        { type: "List", id: 4, properties: { navigationTitle: "Alone" }, children: [{ type: "Text", id: 5, properties: { text: "Ada" } }] } ] });
    const hosts = findAll(root, "aui-toolbar-host");
    assert.equal(hosts.length, 1);
    assert.equal(hosts[0].children.find((child) => has(child, "aui-toolbar-body")).children[0].dataset.auiId, "4");
});

test("a search field wrapper expands as the List it holds does", () => {
    const root = build({ type: "VStack", id: 2, children: [
        { type: "List", id: 4, properties: { searchable: { prompt: "Find", actionID: "s" } }, children: [{ type: "Text", id: 5, properties: { text: "Ada" } }] } ] });
    const wrapper = findAll(root, "aui-searchable")[0];
    assert.ok(has(wrapper, "aui-expands-h") && has(wrapper, "aui-expands-w"));
});

test("each tab of a TabView in a screen keeps its own title and toolbar", () => {
    const root = build({ type: "NavigationStack", id: 1, content: { type: "TabView", id: 2, children: [
        { type: "Tab", id: 3, properties: { title: "A" }, content: { type: "List", id: 4, properties: { navigationTitle: "TA" }, toolbar: [item(10, "OnlyA")], children: [] } },
        { type: "Tab", id: 5, properties: { title: "B" }, content: { type: "List", id: 6, properties: { navigationTitle: "TB" }, toolbar: [item(20, "OnlyB")], children: [] } },
    ] } });
    const bars = findAll(root, "aui-toolbar-host").map((host) => texts(host).filter((text) => /^(TA|TB|OnlyA|OnlyB)$/.test(text)));
    assert.deepEqual(bars, [["TA", "OnlyA"], ["TB", "OnlyB"]]);
});

test("content a LoadableView loads into a screen, after the screen is built, keeps its own title and toolbar", async () => {
    const { Window, Application } = await import("../src/ActionUI.js");
    const { makeElement } = await import("./dom-stub.mjs");
    const savedFetch = globalThis.fetch;
    globalThis.fetch = async () => ({ ok: true, status: 200, text: async () => JSON.stringify({ type: "List", id: 20, properties: { navigationTitle: "Loaded" },
        toolbar: [item(30, "Edit")], children: [{ type: "Text", id: 21, properties: { text: "x" } }] }) });
    try {
        const win = Window.fromJSON({ type: "NavigationStack", id: 1, content: { type: "VStack", id: 2, children: [
            { type: "LoadableView", id: 3, properties: { name: "Own" } }] } }, undefined, makeLogger());
        const container = makeElement();
        new Application({ name: "T" }).presentWindow(win, container);
        for (let i = 0; i < 50; i++) await new Promise((resolve) => setImmediate(resolve));
        const host = findAll(container, "aui-toolbar-host").find((node) => texts(node).includes("Loaded"));
        assert.ok(host, "the loaded List has a bar with its title");
        assert.ok(texts(host).includes("Edit"), "and its toolbar");
    } finally {
        globalThis.fetch = savedFetch;
    }
});

test("the outermost title inside a screen wins over one nested in it", () => {
    const root = build({ type: "NavigationStack", id: 1, content: { type: "VStack", id: 2, children: [
        { type: "VStack", id: 3, properties: { navigationTitle: "Mid" }, children: [
            { type: "List", id: 4, properties: { navigationTitle: "Deep" }, children: [{ type: "Text", id: 5, properties: { text: "Ada" } }] } ] } ] } });
    assert.equal(findAll(root, "aui-toolbar-title")[0]?.textContent, "Mid");
});
