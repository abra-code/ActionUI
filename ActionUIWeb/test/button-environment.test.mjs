// Tests for buttonStyle and controlSize set on a container (ActionUIRegistry.js, Button.js, ShareLink.js): both are
// environment values in SwiftUI, so they reach every Button and ShareLink inside the view, and the nearest one set wins
// (macOS 27, the ActionUI preview).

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

function byId(node, id) {
    if (node.dataset?.auiId === String(id)) return node;
    for (const child of node.children ?? []) {
        const found = byId(child, id);
        if (found) return found;
    }
    return null;
}

test("a Button takes the buttonStyle and controlSize of a view around it, and its own wins", () => {
    const root = build({ type: "VStack", id: 10, properties: { buttonStyle: "borderedProminent", controlSize: "large" }, children: [
        { type: "HStack", id: 11, children: [{ type: "Button", id: 1, properties: { title: "Inherits" } }] },
        { type: "Button", id: 2, properties: { title: "Own", buttonStyle: "plain", controlSize: "small" } },
    ] });
    const inherits = byId(root, 1);
    assert.ok(inherits.classList.contains("aui-button-borderedProminent"));
    assert.ok(inherits.classList.contains("aui-control-large"));
    assert.ok(!inherits.classList.contains("aui-button-default"), "an inherited style is not the default look");
    const own = byId(root, 2);
    assert.ok(own.classList.contains("aui-button-plain"));
    assert.ok(own.classList.contains("aui-control-small"));
    assert.ok(!own.classList.contains("aui-control-large"));
});

test("with no style around it a Button keeps the default look", () => {
    const root = build({ type: "VStack", id: 10, children: [{ type: "Button", id: 1, properties: { title: "Default" } }] });
    const button = byId(root, 1);
    assert.ok(button.classList.contains("aui-button-default"));
    assert.ok(!button.className.includes("aui-control-"));
});

test("a ShareLink takes its own control size or one around it, and the style around it", () => {
    const own = build({ type: "ShareLink", id: 1, properties: { item: "https://example.com", controlSize: "large" } });
    assert.ok(own.classList.contains("aui-control-large"));
    const root = build({ type: "HStack", id: 10, properties: { buttonStyle: "borderless", controlSize: "mini" }, children: [
        { type: "ShareLink", id: 2, properties: { item: "https://example.com" } },
    ] });
    const inner = byId(root, 2);
    assert.ok(inner.classList.contains("aui-control-mini"));
    assert.ok(inner.classList.contains("aui-button-borderless"));
    assert.ok(!inner.classList.contains("aui-sharelink-default"));
});

// Built as the window builds an inserted element: in the container type, with what its siblings learned (ActionUI.js).
function buildForInsertion(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    model.buildFn = (el, parentType, environment) =>
        buildElementView(el, parentType === undefined && environment === undefined ? ctx : { ...ctx, ...environment, parentType });
    const root = buildElementView(ActionUIElement.fromObject(raw, logger), ctx);
    model.rootNode = root;
    model.findNode = (id) => byId(root, id); // the test DOM querySelector finds nothing
    return { model, root };
}

test("a Button the host inserts in a stack, a List or a Grid takes the buttonStyle and controlSize around it", () => {
    const environment = { buttonStyle: "borderedProminent", controlSize: "large" };
    for (const type of ["HStack", "List", "Grid"]) {
        const raw = type === "Grid" ? { type, id: 1, properties: environment, rows: [] } : { type, id: 1, properties: environment, children: [{ type: "Text", id: 3, properties: { text: "Row" } }] };
        const { model, root } = buildForInsertion(raw);
        const button = { type: "Button", id: 2, properties: { title: "Inserted" } };
        if (type === "Grid") model.insertRow(1, [button]);
        else model.insertElement(1, button);
        const node = byId(root, 2);
        assert.ok(node.classList.contains("aui-button-borderedProminent"), `${type}: the style around it`);
        assert.ok(node.classList.contains("aui-control-large"), `${type}: the size around it`);
        assert.ok(!node.classList.contains("aui-button-default"), `${type}: not the default look`);
    }
});

// "automatic", or a value it does not know, sets nothing on Apple, so the style or size from further out stays (measured
// on macOS 27: a Button with "automatic" in a borderless HStack is borderless, and so is one in an "automatic" HStack in
// it; a Button with controlSize "huge" in a large HStack is large).
test("an automatic or unknown buttonStyle or controlSize keeps the one around it", () => {
    const root = build({ type: "HStack", id: 10, properties: { buttonStyle: "borderless", controlSize: "large" }, children: [
        { type: "Button", id: 1, properties: { title: "Automatic", buttonStyle: "automatic", controlSize: "huge" } },
        { type: "HStack", id: 11, properties: { buttonStyle: "automatic", controlSize: "huge" }, children: [
            { type: "Button", id: 2, properties: { title: "In an automatic stack" } },
            { type: "ShareLink", id: 3, properties: { item: "https://example.com", buttonStyle: "automatic" } },
        ] },
        { type: "Button", id: 4, properties: { title: "Regular", controlSize: "regular" } },
    ] });
    for (const id of [1, 2, 3]) {
        const node = byId(root, id);
        assert.ok(node.classList.contains("aui-button-borderless"), `${id}: borderless`);
        assert.ok(node.classList.contains("aui-control-large"), `${id}: large`);
    }
    assert.ok(!byId(root, 3).classList.contains("aui-sharelink-default"));
    assert.ok(!byId(root, 4).className.includes("aui-control-"), "regular is its own size");
});

test("with nothing around it an automatic Button and ShareLink keep their own look", () => {
    const button = build({ type: "Button", id: 1, properties: { title: "A", buttonStyle: "automatic" } });
    assert.ok(button.classList.contains("aui-button-automatic"));
    assert.ok(!button.classList.contains("aui-button-default"));
    const share = build({ type: "ShareLink", id: 2, properties: { item: "https://example.com", buttonStyle: "automatic" } });
    assert.ok(share.classList.contains("aui-sharelink-default"));
    const unknown = build({ type: "Button", id: 3, properties: { title: "U", buttonStyle: "fancy" } });
    assert.ok(unknown.classList.contains("aui-button-bordered") && unknown.classList.contains("aui-button-default"));
});

test("a titled control the host inserts in a stack, a List or a Grid with labelsHidden has its label hidden too", () => {
    for (const type of ["VStack", "List", "Grid"]) {
        const properties = { labelsHidden: true };
        const raw = type === "Grid" ? { type, id: 1, properties, rows: [] } : { type, id: 1, properties, children: [{ type: "Text", id: 3, properties: { text: "Row" } }] };
        const { model, root } = buildForInsertion(raw);
        const picker = { type: "ColorPicker", id: 2, properties: { title: "Inserted" } };
        if (type === "Grid") model.insertRow(1, [picker]);
        else model.insertElement(1, picker);
        const node = byId(root, 2);
        assert.equal(node.tagName, "INPUT", `${type}: no label around the well`);
        assert.equal(node.getAttribute("aria-label"), "Inserted", `${type}: the title is the accessible name`);
    }
});

test("the overlay, background and safe-area inset of a view take the buttonStyle, controlSize and labelsHidden it sets", () => {
    const root = build({ type: "VStack", id: 10, properties: { spacing: 0 }, children: [
        { type: "VStack", id: 11, properties: { buttonStyle: "borderedProminent", controlSize: "large", labelsHidden: true },
          children: [{ type: "Text", id: 12, properties: { text: "Content" } }],
          overlay: { type: "Button", id: 1, properties: { title: "Over" } },
          background: { type: "Button", id: 2, properties: { title: "Under" } },
          safeAreaInset: { type: "ColorPicker", id: 3, properties: { title: "Bar", safeAreaEdge: "bottom" } } },
    ] });
    for (const id of [1, 2]) {
        const button = byId(root, id);
        assert.ok(button.classList.contains("aui-button-borderedProminent"), `${id}: the style`);
        assert.ok(button.classList.contains("aui-control-large"), `${id}: the size`);
    }
    assert.equal(byId(root, 3).tagName, "INPUT", "the inset ColorPicker has no label");
});

test("a view with no environment of its own passes the one around it to its overlay", () => {
    const root = build({ type: "VStack", id: 10, properties: { buttonStyle: "bordered" }, children: [
        { type: "Text", id: 11, properties: { text: "Content" }, overlay: { type: "Button", id: 1, properties: { title: "Over" } } },
    ] });
    assert.ok(byId(root, 1).classList.contains("aui-button-bordered"));
});
