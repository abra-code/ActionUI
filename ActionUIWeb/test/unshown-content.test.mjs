// A host addresses the elements of a sheet, cover or popover that has not been shown yet, as on Apple: the content is
// built with its view, but enters the document only when it is first shown. Also the properties a host sets at run time
// on a Button (title) and an AsyncImage (placeholder).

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
beforeEach(() => { installDom(); });

function allNodes(node) {
    return [node, ...(node?.children ?? []).flatMap(allNodes)];
}

// The stub's querySelector finds nothing; these nodes answer the model's id selector.
function answerIdQueries(root) {
    for (const node of allNodes(root)) {
        node.querySelector = (selector) => {
            const id = /^\[data-aui-id="(-?\d+)"\]$/.exec(selector)?.[1];
            return allNodes(node).slice(1).find((n) => n.dataset?.auiId === id) ?? null;
        };
    }
}

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const root = buildElementView(element, ctx);
    model.setRenderContext(root, ctx.build, element.id, null);
    answerIdQueries(root);
    for (const { content } of model.unshownContent) answerIdQueries(content);
    return { root, model, logger };
}

const save = { type: "Button", id: 11, properties: { title: "Save", disabled: true } };
const withSheet = (key) => ({
    type: "VStack", id: 1, children: [
        { type: "Text", id: 2, properties: { text: "carrier" }, [key]: { type: "VStack", id: 10, children: [save] } },
    ],
});

for (const key of ["sheet", "fullScreenCover", "popover"]) {
    test(`a property set on an element of a ${key} not shown yet applies`, () => {
        const { model } = build(withSheet(key));
        const button = model.findNode(11);
        assert.ok(button, "the element is found");
        assert.equal(button.disabled, true);
        model.setElementProperty(11, "disabled", false);
        assert.equal(button.disabled, false);
        assert.equal(model.findNode(10)?.dataset.auiId, "10", "the content's own root too");
    });
}

test("the content leaves with the view that presents it, and with a sheet around that view", () => {
    const { model } = build({
        type: "VStack", id: 1, children: [
            { type: "Text", id: 2, properties: { text: "outer" }, sheet: {
                type: "VStack", id: 10, children: [
                    { type: "Text", id: 12, properties: { text: "inner" }, sheet: save },
                ],
            } },
        ],
    });
    assert.ok(model.findNode(11));
    const dropped = model.dropUnshownContent(model.findNode(2));
    assert.ok([10, 11, 12].every((id) => dropped.includes(id)), `dropped ${dropped}`);
    assert.equal(model.findNode(11), null);
    assert.equal(model.unshownContent.size, 0);
});

test("a Button's title and an AsyncImage's placeholder change at run time", () => {
    const { model, logger } = build({ type: "VStack", id: 1, children: [
        { type: "Button", id: 2, properties: { title: "Mark done" } },
        { type: "Button", id: 3, properties: { systemImage: "star" } },
        { type: "AsyncImage", id: 4, properties: { placeholder: "person" } },
        { type: "Text", id: 5, properties: { text: "plain" } },
    ] });
    const titles = (id) => allNodes(model.findNode(id)).filter((n) => n.className === "aui-button-title").map((n) => n.textContent);
    model.setElementProperty(2, "title", "Undo done");
    assert.deepEqual(titles(2), ["Undo done"]);
    model.setElementProperty(2, "title", "");
    assert.deepEqual(titles(2), [], "no empty label");
    model.setElementProperty(3, "title", "Favorite");
    assert.deepEqual(titles(3), ["Favorite"]);
    model.setElementProperty(4, "placeholder", "house");
    assert.ok(logger.warned("using placeholder 'house'"), "drawn again with the new glyph");
    model.setElementProperty(5, "title", "x");
    assert.ok(logger.warned("supported only for a Button"));
});

test("the sheet of loaded content is forgotten when a LoadableView loads other content", async () => {
    const page = (title) => ({ type: "Text", id: 20, properties: { text: title }, sheet: { type: "Button", id: 21, properties: { title } } });
    const savedFetch = globalThis.fetch;
    globalThis.fetch = async (url) => ({ ok: true, status: 200, url: "", headers: { get: () => null }, text: async () => JSON.stringify(page(String(url).includes("two") ? "Two" : "One")) });
    try {
        const settled = () => new Promise((resolve) => setTimeout(resolve, 20));
        const { model } = build({ type: "VStack", id: 1, children: [{ type: "LoadableView", id: 2, properties: { url: "one.json" } }] });
        await settled();
        assert.equal(model.unshownContent.size, 1, "the sheet of the first content");
        model.setElementValue(2, 0, "two.json");
        assert.equal(model.unshownContent.size, 0, "forgotten with the content it was in");
        await settled();
        assert.equal(model.unshownContent.size, 1, "only the sheet of the second");
        assert.ok(allNodes(model.findNode(21)).some((node) => node.textContent === "Two"));
    } finally {
        globalThis.fetch = savedFetch;
    }
});
