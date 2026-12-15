// An ideal size on a window's root view (Window.present): the window's size on a desktop, where the window sizes itself
// as a macOS window opens at it; on a phone the screen is the window, so the root view fills it, as on iOS.

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { installDom, makeElement, makeLogger } from "./dom-stub.mjs";

let Window;

before(async () => {
    installDom();
    ({ Window } = await import("../src/ActionUI.js"));
});

const has = (node, name) => node.className.split(/\s+/).includes(name);

function present(frame) {
    const win = Window.fromJSON({ type: "VStack", id: 1, properties: { frame }, children: [{ type: "Text", id: 2, properties: { text: "hi" } }] }, undefined, makeLogger());
    win.present(makeElement("div"));
    return win;
}

test("a root view's ideal size moves from its inline size to a variable the size class reads", () => {
    const win = present({ minWidth: 300, idealWidth: 360, minHeight: 280, idealHeight: 320 });
    const root = win.rootNode;
    assert.equal(root.style.getPropertyValue("width"), "", "no inline width");
    assert.equal(root.style.getPropertyValue("height"), "", "no inline height");
    assert.equal(root.style.getPropertyValue("--aui-window-ideal-w"), "360px");
    assert.equal(root.style.getPropertyValue("--aui-window-ideal-h"), "320px");
    assert.ok(has(root, "aui-window-ideal-w") && has(root, "aui-window-ideal-h"));
    assert.equal(root.style.getPropertyValue("min-width") || root.style.minWidth, "300px", "the minimum stays");
    win.dismiss();
});

test("a size pinned by an equal minimum and maximum stays inline, whatever its ideal", () => {
    const win = present({ minWidth: 360, idealWidth: 360, maxWidth: 360, idealHeight: 320 });
    const root = win.rootNode;
    assert.equal(root.style.getPropertyValue("width") || root.style.width, "360px");
    assert.ok(!has(root, "aui-window-ideal-w"));
    assert.ok(has(root, "aui-window-ideal-h"), "the other axis still moves");
    win.dismiss();
});

test("a size pinned only once negative bounds are laid out as 0 stays inline", () => {
    // FrameValidity makes the minimum and maximum 0, so the frame is a fixed width of 0, which equals the ideal.
    const win = present({ minWidth: -5, idealWidth: 0, maxWidth: -1 });
    assert.equal(win.rootNode.style.getPropertyValue("width") || win.rootNode.style.width, "0px");
    assert.ok(!has(win.rootNode, "aui-window-ideal-w"));
    win.dismiss();
});

test("a root view without an ideal size is left alone", () => {
    const win = present({ maxWidth: "infinity" });
    assert.ok(!has(win.rootNode, "aui-window-ideal-w") && !has(win.rootNode, "aui-window-ideal-h"));
    win.dismiss();
});

test("the theme gives the ideal size on a desktop and the full screen on a phone", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    assert.match(css, /\n\.aui-window-ideal-w \{ width: var\(--aui-window-ideal-w\); \}\n/);
    assert.match(css, /\n\.aui-window-ideal-h \{ height: var\(--aui-window-ideal-h\); \}\n/);
    assert.match(css, /\n:where\(\.aui-size-compact\) > \.aui-window-ideal-w \{ width: 100%; \}\n/);
    assert.match(css, /\n:where\(\.aui-size-compact\) > \.aui-window-ideal-h \{ height: 100%; \}\n/);
});
