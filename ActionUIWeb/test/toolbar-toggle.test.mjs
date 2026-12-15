// A Toggle in a toolbar with its labels hidden keeps its title, because iOS 27.2 draws a bar Toggle as a button with
// its title even then (Nav.toggleRvProbe). The title is marked so theme.css shows it only in a phone bar.

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view as a side effect
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx);
}

function findAll(node, cls, out = []) {
    for (const child of node.children ?? []) {
        if (typeof child.className === "string" && child.className.split(/\s+/).includes(cls)) out.push(child);
        findAll(child, cls, out);
    }
    return out;
}

const hasClass = (node, cls) => node.classList?.contains(cls) || (typeof node.className === "string" && node.className.split(/\s+/).includes(cls));

test("a bar Toggle with hidden labels keeps its title, marked; a Toggle in the content does not", () => {
    const root = build({
        type: "VStack", id: 1,
        properties: { navigationTitle: "Inbox" },
        toolbar: [{ type: "ToolbarItem", properties: { placement: "topBarTrailing" }, content: { type: "Toggle", id: 3, properties: { title: "Mute", labelsHidden: true } } }],
        children: [{ type: "Toggle", id: 2, properties: { title: "Sound", labelsHidden: true } }],
    });
    const toggles = findAll(root, "aui-toggle");
    const inBar = toggles.find((t) => hasClass(t, "aui-chrome-item"));
    const inContent = toggles.find((t) => !hasClass(t, "aui-chrome-item"));
    assert.ok(inBar && inContent, "one Toggle in the bar and one in the content");

    const barTitle = findAll(inBar, "aui-toggle-title");
    assert.equal(barTitle.length, 1, "the bar Toggle keeps its title");
    assert.equal(barTitle[0].textContent, "Mute");
    assert.equal(barTitle[0].getAttribute("aria-hidden"), "true", "the input carries the name, so the title is not read twice");
    assert.ok(hasClass(inBar, "aui-toggle-labels-hidden"));
    assert.equal(hasClass(inBar, "aui-expands-w"), false, "it does not count as titled, so it never fills its side");

    assert.equal(findAll(inContent, "aui-toggle-title").length, 0, "a Toggle in the content keeps no title");
    assert.equal(hasClass(inContent, "aui-toggle-labels-hidden"), false);
});

test("a Toggle with hidden labels in an overlay of a bar Toggle keeps no title: the bar flag is not inherited", () => {
    const root = build({
        type: "VStack", id: 1,
        properties: { navigationTitle: "Inbox" },
        toolbar: [{ type: "ToolbarItem", properties: { placement: "topBarTrailing" }, content: {
            type: "Toggle", id: 3, properties: { title: "Mute" },
            overlay: { type: "Toggle", id: 4, properties: { title: "Inner", labelsHidden: true } },
        } }],
        children: [],
    });
    const inner = findAll(root, "aui-toggle").find((t) => t.dataset?.auiId === "4");
    assert.ok(inner, "the overlay Toggle is built");
    assert.equal(findAll(inner, "aui-toggle-title").length, 0);
    assert.equal(hasClass(inner, "aui-toggle-labels-hidden"), false);
});
