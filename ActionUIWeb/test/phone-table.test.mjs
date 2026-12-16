// Tests for the phone Table (theme.css): as SwiftUI draws a Table on an iPhone (measured on iOS 27.2), only the first
// column, as a plain list with no header and no box; rows at least 52 tall, text 16 in with 14 above and below, a
// separator under each row 16 in from both edges, and a gray selected row whose neighboring separators are gone.
// The stackedCards opt-in keeps its cards.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

// The phone block that holds the Table rules: from its stackedCards rules to the block's end.
function phoneTableBlock() {
    const start = css.indexOf(":where(.aui-size-compact) {\n    .aui-table-stackable");
    assert.ok(start > 0, "no phone Table block");
    return css.slice(start, css.indexOf("\n}\n", start));
}

test("on a phone a Table other than stackedCards shows its first column with no header or box", () => {
    const block = phoneTableBlock();
    assert.match(block, /\.aui-table-scroll:not\(\.aui-table-stackable\) \{\n\s+border-width: 0;\n\s+border-radius: 0;\n\s+background: transparent;/);
    assert.match(block, /\.aui-table :is\(colgroup, thead\) \{ display: none; \}/);
    assert.match(block, /\.aui-table td \{ display: none; \}/);
    assert.match(block, /\.aui-table td:first-child \{[^}]*min-height: 52px;[^}]*padding: 14px 16px;[^}]*line-height: 22px;/);
    // A word longer than the row breaks in it (a long path), so the list never scrolls sideways.
    assert.match(block, /\.aui-table td:first-child \{[^}]*overflow-wrap: anywhere;/);
});

test("a phone Table row has a separator 16 in from both edges, gone beside the selected row", () => {
    const block = phoneTableBlock();
    assert.match(block, /\.aui-table tr::after \{[^}]*left: 16px;[^}]*right: 16px;[^}]*bottom: 0;[^}]*height: 1px;[^}]*background: var\(--aui-phone-row-separator\);/);
    assert.match(block, /\.aui-table tr:is\(\.aui-table-row-selected, :has\(\+ \.aui-table-row-selected\)\)::after \{ display: none; \}/);
    assert.match(block, /\.aui-table-row-selected \{ background: var\(--aui-phone-row-selected\); \}/);
});

test("the phone Table and List colors are iOS's in light and dark", () => {
    assert.match(css, /--aui-phone-row-separator: rgba\(60, 60, 67, 0\.122\);/);
    assert.match(css, /--aui-phone-row-selected: #d1d1d6;/);
    assert.match(css, /--aui-phone-row-separator: #2a2a2c;/);
    assert.match(css, /--aui-phone-row-selected: #3a3a3c;/);
});
