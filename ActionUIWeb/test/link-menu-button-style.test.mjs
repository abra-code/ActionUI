// Tests for buttonStyle on a Link and a Menu (Link.js, Menu.js, theme.css): with a style, its own or one set on a view
// around it, each is drawn as a Button of that style, as macOS 27 and iOS 27.2 draw it (Button.linkStyleProbe); with
// none it keeps its own look, and a Menu in a toolbar keeps the bar look.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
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

const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");

function build(raw, extra = {}) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, ...extra };
    ctx.build = (child) => buildElementView(child, ctx);
    return { node: buildElementView(element, ctx), element, ctx };
}

function byId(node, id) {
    if (node.dataset?.auiId === String(id)) return node;
    for (const child of node.children ?? []) {
        const found = byId(child, id);
        if (found) return found;
    }
    return null;
}

const link = (id, properties = {}) => ({ type: "Link", id, properties: { title: "Link", url: "https://example.com", ...properties } });
const menu = (id, properties = {}) => ({ type: "Menu", id, properties: { title: "Menu", ...properties }, children: [{ type: "Button", id: id * 10, properties: { title: "A" } }] });
const trigger = (menuNode) => menuNode.children.find((child) => child.classList.contains("aui-menu-trigger"));

test("a Link with no style keeps the accent title, and with one is drawn as a Button with its title in a Button title", () => {
    const plain = byId(build({ type: "VStack", id: 9, children: [link(1)] }).node, 1);
    assert.ok(!plain.classList.contains("aui-button"));
    assert.equal(plain.textContent, "Link");
    const root = build({ type: "HStack", id: 9, properties: { buttonStyle: "borderedProminent", controlSize: "large" }, children: [link(1), link(2, { buttonStyle: "plain" }), link(3, { buttonStyle: "automatic" })] }).node;
    const inherits = byId(root, 1);
    assert.ok(["aui-link", "aui-button", "aui-button-borderedProminent", "aui-control-large"].every((name) => inherits.classList.contains(name)));
    const title = inherits.children.find((child) => child.classList.contains("aui-button-title"));
    assert.equal(title?.textContent, "Link");
    assert.ok(byId(root, 2).classList.contains("aui-button-plain"), "its own style wins");
    assert.ok(byId(root, 3).classList.contains("aui-button-borderedProminent"), "automatic keeps the style around it");
});

test("a Menu with no style keeps its trigger, and with one has its trigger drawn as a Button", () => {
    assert.ok(!trigger(byId(build({ type: "VStack", id: 9, children: [menu(1)] }).node, 1)).classList.contains("aui-button"));
    const root = build({ type: "HStack", id: 9, properties: { buttonStyle: "bordered" }, children: [menu(1), menu(2, { buttonStyle: "borderless" })] }).node;
    const inherits = trigger(byId(root, 1));
    assert.ok(inherits.classList.contains("aui-button") && inherits.classList.contains("aui-button-bordered"));
    assert.ok(inherits.children.find((child) => child.classList.contains("aui-menu-title")).classList.contains("aui-button-title"));
    assert.ok(trigger(byId(root, 2)).classList.contains("aui-button-borderless"), "its own style wins");
});

test("a Menu or Link in a toolbar keeps the bar look whatever style is set around it", () => {
    const root = build({ type: "VStack", id: 8, properties: { buttonStyle: "bordered" }, children: [{
        type: "VStack", id: 9,
        properties: { navigationTitle: "Inbox" },
        toolbar: [
            { type: "ToolbarItem", properties: { placement: "primaryAction" }, content: menu(1) },
            { type: "ToolbarItem", properties: { placement: "primaryAction" }, content: link(3) },
        ],
        children: [menu(2)],
    }] }).node;
    const inBar = byId(root, 1);
    assert.ok(inBar?.classList.contains("aui-chrome-item"), "the Menu is a bar item");
    assert.ok(!trigger(inBar).classList.contains("aui-button"));
    const linkInBar = byId(root, 3);
    assert.ok(linkInBar && !linkInBar.classList.contains("aui-button"), "the bar Link keeps its look");
    assert.ok(trigger(byId(root, 2)).classList.contains("aui-button-bordered"), "a Menu in the content takes the style");
});

test("the theme keeps the macOS pull-down spacing of a styled Menu, and a plain one has no caret outside a ControlGroup", () => {
    assert.ok(css.includes(":where(.aui-size-regular) .aui-menu-trigger.aui-button:is(.aui-button-bordered, .aui-button-borderedProminent) { padding-inline: 12px 10px; gap: 20px; }"));
    assert.ok(css.includes(".aui-menu-trigger.aui-button-plain:where(:not(.aui-controlgroup *)) > .aui-menu-caret { display: none; }"));
    assert.ok(css.includes(".aui-link:where(:not(.aui-button)) { color: var(--aui-color-accent); }"), "the accent and underline are for a link that is no Button");
});
