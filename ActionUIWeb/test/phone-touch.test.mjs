// Tests for the touch rules (theme.css, pointer: coarse) on a phone. A touch screen grows the controls, rows and table
// cells to a 44-point target and rounds their corners more, but only at the regular size: on a phone (the compact size)
// the controls already have the iOS sizes, which iOS keeps on its touch screen, and growing them would move every view
// below them. The field font that keeps Safari from zooming and the tap highlight stay on every size.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

// The body of each @media (pointer: coarse) block, by a line it holds.
function coarseBlock(marker) {
    const at = css.indexOf(marker);
    assert.ok(at > 0, marker);
    const start = css.lastIndexOf("@media (pointer: coarse) {", at);
    return css.slice(start, css.indexOf("\n}\n", start));
}

test("the controls grow to the touch target only at the regular size", () => {
    const block = coarseBlock("    .aui-stepper-button,\n");
    assert.match(block, /^@media \(pointer: coarse\) \{\n {4}:where\(\.aui-size-regular\) \{\n {8}\.aui-button,/);
    assert.ok(block.includes("        .aui-picker-segmented .aui-segment {\n            min-height: var(--aui-touch-target);"));
    assert.ok(block.includes("        .aui-list-row,\n        .aui-nav-link:not(.aui-button),\n        .aui-nav-split-row {"), "rows too");
});

test("the back buttons keep the touch target on every size", () => {
    const block = coarseBlock("    .aui-stepper-button,\n");
    assert.ok(block.includes("    }\n\n    /* Compact Back affordances, on every size:"), "after the regular scope closes");
    assert.ok(block.includes("\n    .aui-nav-split-back,\n    .aui-nav-stack-back {\n        min-height: var(--aui-touch-target);\n        padding: 10px 8px;\n    }"));
});

test("the corner radius and the table cells grow only at the regular size", () => {
    assert.ok(css.includes("@media (pointer: coarse) {\n    :where(.aui-size-regular) { --aui-control-radius: 10px; }\n}"));
    const table = coarseBlock(".aui-table tbody td { padding-block: 11px; }");
    assert.match(table, /:where\(\.aui-size-regular\) \{\n {8}\.aui-table-scroll \{ --aui-table-cell-padding: 12px; \}\n {8}\.aui-table thead th,\n {8}\.aui-table tbody td \{ padding-block: 11px; \}\n {4}\}\n {4}\.aui-table-scroll \{ -webkit-overflow-scrolling: touch; \}/);
});

test("the field font and the tap highlight stay on every size", () => {
    const block = coarseBlock("font-size: max(16px, 1em);");
    assert.ok(!block.includes("aui-size-regular"));
    assert.ok(block.includes(".aui-window, .aui-window-overlays { -webkit-tap-highlight-color: transparent; }"));
});
