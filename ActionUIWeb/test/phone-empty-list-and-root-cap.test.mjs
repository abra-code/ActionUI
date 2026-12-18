// On a phone an empty List draws the plain background until it has rows, and a root view with a maxHeight frame grows
// to the cap in the middle of the screen, as iOS 27.2 draws them (List.toggleRows, List.template, List).
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
const phone = css.slice(css.indexOf("\n:where(.aui-size-compact) {\n    .aui-list.aui-list:not(.aui-list-style-plain, .aui-list-style-sidebar) {"));

test("on a phone an empty List draws the window background, not the grouped gray", () => {
    assert.match(phone, /\n    \.aui-list\.aui-list\.aui-list-empty:not\(\.aui-list-style-plain, \.aui-list-style-sidebar\) \{ background: var\(--aui-window-background\); \}/);
});

test("on a phone a root view with a maxHeight frame grows to the cap, centered, or fills the screen for an infinite one", () => {
    assert.match(css, /\n:where\(\.aui-size-compact\) > :where\(\.aui-window\.aui-cap-height\) \{\n    flex: 1 1 auto;\n    margin-block: auto;\n\}/);
    assert.match(css, /\n:where\(\.aui-size-compact\) > :where\(\.aui-window\.aui-fill-height\) \{\n    flex: 1 0 auto;\n    margin-block: 0;\n\}/, "an infinite one fills the screen");
    assert.match(css, /\n:where\(\.aui-size-compact\) > :where\(\.aui-window\) \{ margin-block: auto; \}/, "the margins center it");
});
