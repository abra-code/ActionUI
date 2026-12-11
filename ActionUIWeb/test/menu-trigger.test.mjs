// A Menu's trigger on desktop, as a macOS 27 pull-down button: 12 points before the title, 20 from the title to the
// caret and 10 after it ("Actions" is 94 wide), and a long title stays on one line and truncates, keeping the caret
// (a long title in a column 150 wide is 150 x 24; two long Menus in an HStack 300 wide fit it). Compact width keeps
// the iOS look.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

test("a Menu's trigger has the macOS metrics and a one-line title on desktop", () => {
    const start = css.indexOf("@media not (max-width: 480px) {\n    .aui-menu {");
    assert.ok(start >= 0, "the rules are inside the desktop media query");
    const desktop = css.slice(start, css.indexOf("\n}", start));
    assert.match(desktop, /\.aui-menu \{ min-width: 0; max-width: 100%; \}/);
    assert.match(desktop, /\.aui-menu-trigger \{ max-width: 100%; padding-inline: 12px 10px; gap: 20px; \}/);
    assert.match(desktop, /\.aui-menu-trigger > :is\(\.aui-menu-title, \.aui-text\) \{ white-space: nowrap; overflow: hidden; text-overflow: ellipsis; \}/);
    assert.match(desktop, /\.aui-menu-caret \{ flex-shrink: 0; \}/);
});

test("a stack holding a Menu is capped at its room, and a capped stack keeps a Menu's whole title", () => {
    assert.match(css, /:where\(\.aui-stack:has\(\.aui-menu, \.aui-button:is\([^)]*\)\):not\([^{]*\)\) \{ max-width: 100%; \}/);
    assert.match(css, /\.aui-cap-content-w > :is\(\.aui-decorated, \.aui-frame-box\) > :is\(\.aui-menu, \.aui-button:is\([^)]*\)\),/);
});
