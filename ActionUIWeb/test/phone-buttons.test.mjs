// Tests for phone Buttons and Menus (Button.js, theme.css): as iOS draws them (measured on iOS 27.2), a Button with no
// style, automatic, borderless or plain is its title alone, a bordered or borderedProminent one a capsule, a Menu its
// title alone with no caret; titles wrap with the body text's 22-point lines and share an HStack as Texts do.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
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

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx);
}

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

function block(marker) {
    const start = css.indexOf(marker);
    assert.ok(start > 0, `no block starting ${marker}`);
    return css.slice(start, css.indexOf("\n}\n", start));
}

test("a Button with no style or an unknown one is marked as such; an explicit style is not", () => {
    const plain = (raw) => build(raw).className.split(" ");
    assert.deepEqual(plain({ type: "Button", id: 1, properties: { title: "OK" } }).filter((c) => c.startsWith("aui-button-")),
        ["aui-button-bordered", "aui-button-default"]);
    assert.ok(plain({ type: "Button", id: 2, properties: { title: "OK", buttonStyle: "link" } }).includes("aui-button-default"));
    assert.ok(!plain({ type: "Button", id: 3, properties: { title: "OK", buttonStyle: "bordered" } }).includes("aui-button-default"));
    assert.ok(!plain({ type: "Button", id: 4, properties: { title: "OK", buttonStyle: "automatic" } }).includes("aui-button-default"));
});

test("the phone Button rules: the title alone for no style, automatic, borderless and plain; a capsule for the bordered ones", () => {
    const phone = block("/* Phone: Buttons as iOS draws them");
    assert.match(phone, /:where\(\.aui-size-compact\) \{/);
    assert.match(phone, /\.aui-button:is\(\.aui-button-default, \.aui-button-automatic, \.aui-button-borderless, \.aui-button-plain\):where\(:not\(\.aui-sharelink-default\)\) \{[^}]*padding: 0;/,
        "a ShareLink with no style keeps its own padding");
    assert.match(phone, /:not\(\.aui-button-destructive\) \{ color: var\(--aui-color-accent\); \}/, "a destructive one stays red");
    assert.match(phone, /\.aui-button:is\(\.aui-button-bordered, \.aui-button-borderedProminent\):not\(\.aui-button-default, \.aui-sharelink-default\) \{[^}]*border-radius: 9999px;[^}]*padding: 7px 12px;/);
    assert.match(phone, /\.aui-button\.aui-button-bordered:not\(\.aui-button-default, \.aui-button-destructive, \.aui-sharelink-default\) \{/);
    // The rules above take the box shadow off with more specificity than .aui-button:focus-visible.
    assert.match(phone, /\.aui-button\.aui-button\.aui-button:focus-visible \{ box-shadow: var\(--aui-focus-ring\); \}/);
    assert.match(phone, /\.aui-button > \.aui-button-title \{ line-height: 22px; margin-block: -0\.85px; text-align: center; \}/);
    assert.match(phone, /\.aui-form \.aui-button:is\(\.aui-button-default, \.aui-button-automatic\) > \.aui-button-title \{ text-align: start; \}/);
});

test("on a phone Buttons and Menus share an HStack from 0, also through a background or frame, and keep a title whole in a stack held to its content", () => {
    const phone = block("/* Phone: Buttons as iOS draws them");
    assert.match(phone, /\.aui-hstack > :is\(\.aui-button, \.aui-menu, :is\(\.aui-decorated, \.aui-frame-box\):where\(:has\(> :is\(\.aui-button, \.aui-menu\), > \.aui-frame-box > :is\(\.aui-button, \.aui-menu\)\):not\(\.aui-fill-width, \.aui-cap-width, \[style\*="width"\]\)\)\),/,
        "a padded Button with a background shares too; a frame that sets its own width keeps it");
    assert.match(phone, /\{ flex: 1 1 0; max-width: max-content; \}/);
    assert.match(phone, /\.aui-cap-content-w\.aui-cap-content-w:has\(\.aui-button, \.aui-menu\):where\(:not\(\.aui-hstack > \*, \.aui-hstack > \.aui-group > \*\)\) \{ min-width: fit-content; \}/, "not in an HStack, where iOS shares the row");
});

test("the phone Menu rules: the title alone in the accent color, no caret", () => {
    const phone = block("/* Phone: a Menu is its title alone");
    assert.match(phone, /:where\(\.aui-size-compact\) \{/);
    assert.match(phone, /\.aui-menu-trigger \{[^}]*padding: 0;[^}]*color: var\(--aui-color-accent\);/);
    assert.match(phone, /\.aui-menu-caret \{ display: none; \}/);
    assert.match(phone, /\.aui-menu-trigger > \.aui-menu-title \{ line-height: 22px; margin-block: -0\.85px; text-align: center; \}/);
});
