// A ShareLink is a Button on desktop, as macOS draws it (measured on macOS 27: the push button "Share..." with the
// square.and.arrow.up glyph, 92 wide where a Button "Share" with the same glyph is 81), honoring buttonStyle. At
// compact width it keeps the iOS look: "Share..." (iOS 27.2), accent-colored and borderless with no style.

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { installDom, makeLogger } from "./dom-stub.mjs";

let getConstruction;

before(async () => {
    installDom();
    await import("../src/ActionUI.js");
    ({ getConstruction } = await import("../src/Common/ActionUIRegistry.js"));
});

const model = { bindings: new Map(), bind() {}, bindState() {}, dispatchAction() {} };
const build = (properties) =>
    getConstruction("ShareLink").buildView({ type: "ShareLink", id: 1, properties }, properties, { logger: makeLogger(), model });
const classes = (node) => node.className.split(/\s+/);

test("a ShareLink is a bordered Button titled \"Share...\" with the share glyph", () => {
    const node = build({ item: "https://example.com" });
    for (const c of ["aui-button", "aui-button-bordered", "aui-button-has-icon", "aui-sharelink", "aui-sharelink-default"]) {
        assert.ok(classes(node).includes(c), c);
    }
    const title = node.children.find((child) => child.className === "aui-button-title");
    assert.ok(title, "a Button title, so it truncates on one line as a Button's does");
    assert.ok(title.textContent.startsWith("Share"));
    const ellipsis = title.children.find((child) => child.className === "aui-sharelink-ellipsis");
    assert.equal(ellipsis?.textContent, "\u2026", "macOS's ellipsis, hidden at compact width");
});

test("a ShareLink takes its buttonStyle; an unknown one leaves the default", () => {
    const borderless = build({ item: "https://example.com", buttonStyle: "borderless" });
    assert.ok(classes(borderless).includes("aui-button-borderless"));
    assert.ok(!classes(borderless).includes("aui-sharelink-default"));
    const unknown = build({ item: "https://example.com", buttonStyle: "fancy" });
    assert.ok(classes(unknown).includes("aui-button-bordered"));
    assert.ok(classes(unknown).includes("aui-sharelink-default"));
    // "automatic" is no modifier on Apple: the default look, accent and borderless at compact width too.
    const automatic = build({ item: "https://example.com", buttonStyle: "automatic" });
    assert.ok(classes(automatic).includes("aui-button-automatic"));
    assert.ok(classes(automatic).includes("aui-sharelink-default"));
});

test("at compact width the ellipsis stays, as on iOS 27.2, and a ShareLink with no style is borderless in the accent color", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    assert.doesNotMatch(css, /\.aui-size-compact\) \{\n    \.aui-sharelink-ellipsis \{ display: none; \}/);
    const compact = css.match(/:where\(\.aui-size-compact\) \{\n    \.aui-sharelink-default \{([^}]*)\}/);
    assert.ok(compact, "the compact ShareLink rules");
    assert.match(compact[1], /color: var\(--aui-color-accent\);/);
    assert.match(compact[1], /border-width: 0;/);
    assert.match(compact[1], /background: transparent;/);
    assert.doesNotMatch(css, /^\.aui-sharelink \{/m, "no desktop rule of its own: the Button's apply");
});

test("in a toolbar a ShareLink with no style keeps the toolbar item's look, without the ellipsis", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    const toolbar = css.match(/\.aui-sharelink-default\[data-aui-chrome\] \{([^}]*)\}/);
    assert.ok(toolbar, "the toolbar ShareLink rule");
    assert.match(toolbar[1], /color: var\(--aui-color-accent\);/);
    assert.match(toolbar[1], /border-width: 0;/);
    assert.match(css, /\.aui-sharelink-default\[data-aui-chrome\] \.aui-sharelink-ellipsis \{ display: none; \}/);
});
