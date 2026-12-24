// A LoadableView adds no layout of its own on Apple: what it loads is laid out as if it were there itself. The views
// around it are laid out before the content arrives, so they are marked again then (setLoadedContent).

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement;

before(async () => {
    installDom();
    await import("../src/ActionUI.js");
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => { installDom(); });

const allNodes = (node) => [node, ...(node?.children ?? []).flatMap(allNodes)];
const withID = (root, id) => allNodes(root).find((node) => node.dataset?.auiId === String(id));
const settled = () => new Promise((resolve) => setTimeout(resolve, 20));

// Builds `around` with its LoadableView showing pages["one.json"], and passes the model and the root node to `check`.
async function withPages(pages, around, check) {
    const savedFetch = globalThis.fetch;
    globalThis.fetch = async (url) => {
        const page = pages[Object.keys(pages).find((name) => String(url).includes(name))];
        return { ok: page !== undefined, status: page ? 200 : 404, url: "", headers: { get: () => null }, text: async () => JSON.stringify(page) };
    };
    try {
        const logger = makeLogger();
        const model = new ActionUIModel("", logger);
        const ctx = { model, logger, windowUUID: "w" };
        ctx.build = (element) => buildElementView(element, ctx);
        const root = ctx.build(ActionUIElement.fromObject(around, logger));
        model.setRenderContext(root, ctx.build, 1, null);
        await settled();
        await check(model, root);
    } finally {
        globalThis.fetch = savedFetch;
    }
}

const fills = { type: "VStack", properties: { frame: { maxWidth: "infinity", maxHeight: "infinity" } }, children: [] };
const loadable = { type: "LoadableView", id: 2, properties: { url: "one.json" } };

test("content that fills makes the LoadableView and the stack around it fill, whatever is beside it", async () => {
    // The Text caps nothing; the framed VStack beside it has a maximum the ZStack took as its own before.
    const around = { type: "ZStack", id: 1, children: [loadable, { type: "VStack", properties: { frame: { maxWidth: 400, maxHeight: 320 } }, children: [] }] };
    await withPages({ "one.json": fills }, around, (model, root) => {
        const node = withID(root, 2);
        for (const name of ["aui-fill-width", "aui-fill-height"]) assert.ok(node.classList.contains(name), name);
        for (const name of ["aui-expands-w", "aui-expands-h"]) assert.ok(root.classList.contains(name), name);
        for (const name of ["aui-cap-width", "aui-cap-content-h"]) assert.ok(!root.classList.contains(name), name);
    });
});

test("a List and an AdaptiveView fill; a Text keeps its own size", async () => {
    for (const type of ["List", "AdaptiveView"]) {
        await withPages({ "one.json": { type, layouts: [{ content: { type: "Text" } }], children: [] } }, { type: "VStack", id: 1, children: [loadable] }, (model, root) => {
            assert.ok(withID(root, 2).classList.contains("aui-expands-h"), type);
            assert.ok(root.classList.contains("aui-expands-h"), `${type}, the stack`);
        });
    }
    await withPages({ "one.json": { type: "Text", properties: { text: "x" } } }, { type: "VStack", id: 1, children: [loadable] }, (model, root) => {
        assert.ok(!withID(root, 2).classList.contains("aui-expands-h"));
        assert.ok(!root.classList.contains("aui-expands-h"));
    });
});

test("other content, or a source that fails, takes the marks of the content before off again", async () => {
    const pages = { "one.json": fills, "two.json": { type: "Text", properties: { text: "x" } } };
    for (const next of ["two.json", "missing.json"]) {
        await withPages(pages, { type: "VStack", id: 1, children: [loadable] }, async (model, root) => {
            assert.ok(root.classList.contains("aui-expands-h"));
            model.setElementValue(2, 0, next);
            await settled();
            assert.ok(!withID(root, 2).classList.contains("aui-fill-height"), next);
            assert.ok(!root.classList.contains("aui-expands-h"), next);
        });
    }
});
