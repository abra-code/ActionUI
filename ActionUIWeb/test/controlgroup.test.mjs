// Tests for a ControlGroup (ControlGroup.js, theme.css): its controls side by side in one bezel, as macOS 27 draws it
// on a desktop (a bordered bezel that hugs, a line between controls, a Menu chevron right after its title) and as
// iOS 27.2 draws it on a phone (a gray capsule 32 tall that fills the width, the controls sharing it evenly).

import { test, before, beforeEach, afterEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, setSizeClass, dom;

before(async () => {
    dom = installDom();
    ({ setSizeClass } = await import("../src/ActionUI.js")); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => { dom = installDom(); setSizeClass(null); });
afterEach(() => setSizeClass(null));

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return { view: buildElementView(element, ctx), logger };
}

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
const section = () => {
    const start = css.indexOf("/* ---- ControlGroup ---- */");
    assert.ok(start > 0);
    return css.slice(start, css.indexOf("/* ---- TextField ---- */", start));
};

const group = (properties) => ({
    type: "ControlGroup", id: 1, properties,
    children: [
        { type: "Button", id: 2, properties: { title: "Set", actionID: "set" } },
        { type: "Menu", id: 3, properties: { title: "Options" }, children: [{ type: "Button", id: 4, properties: { title: "Apples" } }] },
    ],
});

test("a ControlGroup is a group of its controls, in order, named by its title", () => {
    const { view } = build(group({ title: "Settings" }));
    assert.ok(view.classList.contains("aui-controlgroup"));
    assert.equal(view.getAttribute("role"), "group");
    assert.equal(view.getAttribute("aria-label"), "Settings");
    assert.equal(view.children.length, 2);
    assert.ok(view.children[0].classList.contains("aui-button"));
    assert.ok(view.children[1].classList.contains("aui-menu"));
});

test("a ControlGroup without a String title has no accessible name, and no warning", () => {
    for (const title of [undefined, "", 5]) {
        const { view, logger } = build(group(title === undefined ? {} : { title }));
        assert.equal(view.getAttribute("aria-label"), null);
        assert.deepEqual(logger.messages ?? [], []);
    }
});

test("a ControlGroup fills the width on a phone only, and follows the size class", () => {
    setSizeClass("compact");
    const { view } = build(group({}));
    assert.ok(view.classList.contains("aui-expands-w"));
    dom.document.querySelectorAll = (selector) => (selector === ".aui-controlgroup" ? [view] : []);
    setSizeClass("regular");
    assert.ok(!view.classList.contains("aui-expands-w"));
    setSizeClass("compact");
    assert.ok(view.classList.contains("aui-expands-w"));
});

test("the desktop rules: a bezel 24 tall that hugs, plain controls 12 a side, a line 14 tall between them", () => {
    const rules = section();
    assert.match(rules, /\.aui-controlgroup \{\n    display: inline-flex;[^}]*min-height: 24px;/);
    assert.match(rules, /:is\(\.aui-button, \.aui-menu-trigger\) \{[^}]*background-color: transparent;[^}]*padding: 0 12px;/);
    // A Button right in the group keeps the line before it (the plain look clears the color alone), stretches to the
    // height of the group, fades its title and not that line when disabled, and a focused control shows its ring.
    assert.match(rules, /\.aui-controlgroup\.aui-controlgroup > \.aui-button \{ height: auto; \}/);
    assert.match(rules, /\.aui-controlgroup\.aui-controlgroup > \.aui-button:is\(:disabled, \.aui-link-disabled\) \{ opacity: 1; \}\n\.aui-controlgroup\.aui-controlgroup > \.aui-button:is\(:disabled, \.aui-link-disabled\) > \* \{ opacity: 0\.4; \}/);
    assert.match(rules, /:is\(\.aui-button, \.aui-menu-trigger\):focus-visible \{ box-shadow: var\(--aui-focus-ring\); \}/);
    assert.match(rules, /\.aui-controlgroup > :not\(:first-child\) \{\n    background: linear-gradient\([^)]*\)[^;]* 0 50% \/ 1px 14px no-repeat;/);
    // A padding on a control is not drawn inside the group, as on macOS.
    assert.match(rules, /\.aui-controlgroup > \.aui-frame-box \{ padding: 0 !important; \}/);
});

test("a Menu in a group ends in a chevron 9 x 5, 4.5 after its title, as on macOS", () => {
    const rules = section();
    assert.match(rules, /\.aui-controlgroup\.aui-controlgroup \.aui-menu-trigger \{ gap: 4\.5px; padding-inline-end: 13\.5px; \}/);
    assert.match(rules, /\.aui-controlgroup \.aui-menu-caret \{[^}]*width: 9px;[^}]*height: 5px;[^}]*background: currentColor;[^}]*-webkit-mask: url\([^}]*\n    mask: url\(/);
    // A Menu behind padding (a frame box) fills its place as a bare one does.
    assert.match(rules, /\.aui-controlgroup > :is\(\.aui-menu, \.aui-frame-box\), \.aui-controlgroup > \.aui-frame-box > \.aui-menu \{ display: flex; \}/);
});

test("the phone rules: a capsule 32 tall in the tertiary fill, even shares, no lines and no chevron", () => {
    const rules = section();
    const phone = rules.slice(rules.indexOf(":where(.aui-size-compact) {"));
    assert.match(phone, /height: 32px;[^}]*border-radius: 16px;[^}]*background: var\(--aui-fill-tertiary\);/);
    assert.match(phone, /> \* \{ flex: 1 1 0; min-width: 0; background: none; \}/);
    assert.match(phone, /> \.aui-frame-box > \.aui-menu \{ flex: 1 1 auto; \}/);
    // Every share carries the same 8 on either side, so a bare Button and a bare Menu take even shares.
    assert.match(phone, /:is\(\.aui-button, \.aui-menu-trigger\) \{ width: 100%; justify-content: center; padding: 0; \}\n\s*> \.aui-button \{ padding: 0 8px; \}\n\s*> :is\(\.aui-menu, \.aui-frame-box\) \{ padding-inline: 8px !important; \}/);
    assert.match(phone, /\.aui-menu-caret \{ display: none; \}/);
});

test("on a phone the titles are 13 points, as on iOS 27.2, unless a control sets its own font", () => {
    const rules = section();
    const phone = rules.slice(rules.indexOf(":where(.aui-size-compact) {"));
    assert.match(phone, /:is\(\.aui-button, \.aui-menu-trigger\):not\(\[class\^="aui-font-"\], \[class\*=" aui-font-"\]\) \{ font-size: 13px; \}/);
});
