// Tests for how an HStack shares among a child with its own minimum and a nested filling HStack (theme.css), as SwiftUI
// shares (measured on macOS: hstack-larger-minimum-first, nested-unbounded-spacer): they start from 0 (flex-basis 0),
// so a minimum is a floor, not an addition to an even share. Not inside a ScrollView along the axis, where SwiftUI
// gives each child its ideal width, and not in a VStack, where a column sized by its content collapses a basis-0 child.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
const notInScroll = String.raw`:not\(:where\(\.aui-scroll:not\(\.aui-scroll-vertical\) \*\)\)`;

test("a framed minimum starts from 0 in an HStack, outside a horizontal ScrollView", () => {
    assert.match(css, new RegExp(String.raw`\.aui-hstack > \.aui-frame-box\.aui-expands-w\[style\*="min-width"\]${notInScroll},`));
    assert.match(css, new RegExp(String.raw`\.aui-hstack > \.aui-group > \.aui-frame-box\.aui-expands-w\[style\*="min-width"\]${notInScroll} \{ flex-basis: 0; \}`));
});

test("no basis 0 for a nested filling HStack: rigid content would overflow the row", () => {
    assert.doesNotMatch(css, /\.aui-hstack > (\.aui-group > )?\.aui-hstack\.aui-expands-w[^{,]*[,{][^}]*flex-basis: 0/);
});

test("no basis 0 for a framed minimum or a nested filling stack in a VStack", () => {
    assert.doesNotMatch(css, /\.aui-vstack > \.aui-frame-box\.aui-expands-h\[style\*="min-height"\]/);
    assert.doesNotMatch(css, /\.aui-vstack > (\.aui-group > )?\.aui-vstack\.aui-expands-h[^{]*\{ flex-basis: 0/);
});
