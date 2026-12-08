// Tests for text-baseline alignment in an HStack on the web renderer (theme.css), as SwiftUI does it (measured on
// macOS: the hstack-baseline-* fixtures): a child with no text lines up by its bottom edge. Layout containment takes
// away the baseline CSS would take from its first child, and a child that fills the height stays on the baseline at
// the stack's height.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

test("a text-less child of a baseline HStack is aligned by its bottom edge", () => {
    assert.match(css, /\.aui-hstack\[style\*="baseline"\] > :is\(\.aui-shape,[^{]*\{ contain: layout; \}/);
    assert.match(css, /\.aui-hstack\[style\*="baseline"\] > :is\(\.aui-expands-h, \.aui-fill-height\)[^{]*\{ align-self: baseline; height: 100%; \}/);
    assert.doesNotMatch(css, /\.aui-hstack\[style\*="baseline"\][^{]*:not\(:has\(\.aui-text\)\)/, "the rule names text-less boxes, not .aui-text");
    assert.doesNotMatch(css, /\.aui-hstack\[style\*="baseline"\][^{]*\.aui-symbol/, "a symbol image keeps its own baseline, as SwiftUI's SF Symbols do");
});
