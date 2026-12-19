// Tests for the control size of a Menu (Menu.js, theme.css): on a desktop macOS 27 sizes a Menu, styled or not, as a
// pull-down of that size; on a phone iOS 27.2 draws a Menu with no style the same at every size, and a styled one as a
// Button of that size (Button.disabledLinkProbe). A Menu in a toolbar keeps the bar look.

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

function triggerOf(raw, extra = {}) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, ...extra };
    if (extra.toolbarItem === true) ctx.toolbarItem = element;
    ctx.build = (child) => buildElementView(child, ctx);
    const find = (node) => node.classList?.contains("aui-menu-trigger") ? node : (node.children ?? []).map(find).find(Boolean);
    return find(buildElementView(element, ctx));
}

const menu = (properties) => ({ type: "Menu", id: 1, properties: { title: "Menu", ...properties }, children: [{ type: "Button", id: 2, properties: { title: "A" } }] });

test("a Menu carries its own control size, or one set around it, as a class, styled or not", () => {
    for (const size of ["mini", "small", "large", "extraLarge"]) {
        assert.ok(triggerOf(menu({ controlSize: size })).classList.contains(`aui-control-${size}`), size);
    }
    assert.ok(!triggerOf(menu({ controlSize: "regular" })).className.includes("aui-control-"), "regular keeps the pull-down");
    const inherited = triggerOf({ type: "HStack", id: 9, properties: { controlSize: "large", buttonStyle: "bordered" }, children: [menu({})] });
    assert.ok(inherited.classList.contains("aui-control-large") && inherited.classList.contains("aui-button-bordered"));
    assert.ok(!triggerOf(menu({ controlSize: "large" }), { toolbarItem: true }).className.includes("aui-control-"), "not in a toolbar");
});

test("on a desktop the theme sizes a Menu as macOS does, and a phone has no Menu size rule of its own", () => {
    const start = css.indexOf("/* A Menu with a controlSize other than regular (Menu.js).");
    const block = css.slice(start, css.indexOf("\n}\n", start));
    assert.ok(block.includes(".aui-menu-trigger.aui-control-mini.aui-control-mini { font-size: 9px; line-height: 11px; height: 16px; padding-block: 0; padding-inline: 8px 7px; gap: 11.5px; border-radius: 4px; }"));
    assert.ok(block.includes(".aui-menu-trigger.aui-control-small.aui-control-small { font-size: 11px; line-height: 14px; height: 20px;"));
    assert.ok(block.includes(".aui-menu-trigger.aui-control-large.aui-control-large { line-height: 16px; height: 28px;"));
    assert.ok(block.includes(".aui-menu-trigger.aui-control-extraLarge.aui-control-extraLarge { line-height: 16px; height: 36px;"));
    assert.ok(!/:where\(\.aui-size-compact\)[^{]*\{[^}]*aui-menu-trigger\.aui-control-/.test(css), "no phone rule");
});

test("an empty title draws no text, and no title draws none either: no stand-in such as \"Menu\"", () => {
    for (const properties of [{ title: "" }, { title: undefined }]) {
        const trigger = triggerOf({ type: "Menu", id: 1, properties, children: [{ type: "Button", id: 2, properties: { title: "A" } }] });
        const title = (trigger.children ?? []).find((n) => n.classList?.contains("aui-menu-title"));
        assert.equal(title.textContent, "", JSON.stringify(properties));
        const caret = (trigger.children ?? []).find((n) => n.classList?.contains("aui-menu-caret"));
        assert.equal(caret.getAttribute("aria-hidden"), "true", "the caret is not read out");
    }
});
