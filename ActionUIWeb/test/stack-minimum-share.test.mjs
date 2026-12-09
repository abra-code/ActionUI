// Tests for how an HStack shares among a child with its own minimum and a nested filling HStack (theme.css), as SwiftUI
// shares (measured on macOS: hstack-larger-minimum-first, nested-unbounded-spacer): they start from 0 (flex-basis 0),
// so a minimum is a floor, not an addition to an even share; the nested HStack keeps its content as its minimum. Not
// inside a ScrollView along the axis, where SwiftUI gives each child its ideal width, and not in a VStack, where a
// column sized by its content collapses a basis-0 child; there only an HStack that fills its height through its
// Dividers starts from 0, its content its minimum (divider-hstack-height), and a List or a Table, which scroll their
// rows, as a vertical ScrollView does (table-empty-in-vstack).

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

test("no basis 0 for a framed minimum or a nested filling stack in a VStack", () => {
    assert.doesNotMatch(css, /\.aui-vstack > \.aui-frame-box\.aui-expands-h\[style\*="min-height"\]/);
    assert.doesNotMatch(css, /\.aui-vstack > (\.aui-group > )?\.aui-vstack\.aui-expands-h[^{]*\{ flex-basis: 0/);
});

test("an HStack filling its height only through a Divider shares a VStack with its content as its minimum", async () => {
    const { installDom, makeLogger } = await import("./dom-stub.mjs");
    installDom();
    await import("../src/ActionUI.js");
    const { buildElementView } = await import("../src/Common/ActionUIRegistry.js");
    const { ActionUIModel } = await import("../src/Common/ActionUIModel.js");
    const { ActionUIElement } = await import("../src/Common/ActionUIElement.js");
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const build = (raw) => buildElementView(ActionUIElement.fromObject(raw, logger), ctx);
    const color = { type: "Color", id: 3, properties: { color: "red", frame: { width: 20, height: 20 } } };
    const divided = build({ type: "HStack", id: 2, children: [color, { type: "Divider", id: 4 }] });
    assert.ok(divided.classList.contains("aui-fills-height-by-dividers"));
    const filled = build({ type: "HStack", id: 5, children: [{ type: "Color", id: 6, properties: { color: "red" } }, { type: "Divider", id: 7 }] });
    assert.ok(!filled.classList.contains("aui-fills-height-by-dividers"), "a Color that fills too is not only a Divider");
    // Only where no other child fills the height with a basis of its content (mixed with basis auto it shares worse).
    assert.match(css, /:where\(\.aui-vstack:not\(:has\(> \.aui-expands-h:not\(\.aui-fills-height-by-dividers\)[^{]*\)\)\)\) > \.aui-fills-height-by-dividers\.aui-fills-height-by-dividers,/);
});

// Its minimum must be its content's (min-width auto), or rigid content overflows the row (a nested stack of a 260-wide
// Color beside another gets 268 of 400 on macOS).
test("a nested filling HStack starts from 0 with its content as its minimum, not in a horizontal ScrollView", () => {
    assert.match(css, new RegExp(String.raw`\.aui-hstack > \.aui-hstack\.aui-expands-w${notInScroll},`));
    assert.match(css, new RegExp(String.raw`\.aui-hstack > \.aui-group > \.aui-hstack\.aui-expands-w${notInScroll} \{ flex-basis: 0; min-width: auto; \}`));
});

// CSS counts a text field at its default width and a horizontal ScrollView or a Table at its content's, where SwiftUI
// shrinks them: with that as its minimum a nested stack of a TextField and a Button beside a Color in 200 overflowed
// the row (233 wide from -17; macOS 100 and 100).
test("a nested filling HStack holding a text field, Table or horizontal ScrollView keeps a minimum of 0", () => {
    const holds = String.raw`:has\(\.aui-textfield, \.aui-securefield, \.aui-table-scroll, \.aui-scroll:not\(\.aui-scroll-vertical\)\)`;
    assert.match(css, new RegExp(String.raw`\.aui-hstack > \.aui-hstack\.aui-expands-w${holds},`));
    assert.match(css, new RegExp(String.raw`\.aui-hstack > \.aui-group > \.aui-hstack\.aui-expands-w${holds} \{ min-width: 0; \}`));
});

// A text field shares from 0, not from its default width (measured on macOS: 196 and 196 of 400 beside a Color), and so
// does one with a title (its label wrapper) or padding (its frame box), at the specificity of a field alone (:where).
test("a text field in an HStack starts from 0, not in a horizontal ScrollView", () => {
    const field = String.raw`:is\(\.aui-textfield, \.aui-securefield, \.aui-labeled-field:where\(:has\(> :is\(\.aui-textfield, \.aui-securefield\)\)\), \.aui-frame-box:where\(:has\(> :is\(\.aui-textfield, \.aui-securefield\), > \.aui-labeled-field > :is\(\.aui-textfield, \.aui-securefield\)\)\)\)`;
    assert.match(css, new RegExp(String.raw`\.aui-hstack > ${field}\.aui-expands-w${notInScroll},`));
    assert.match(css, new RegExp(String.raw`\.aui-hstack > \.aui-group > ${field}\.aui-expands-w${notInScroll} \{ flex-basis: 0; \}`));
});

// A List or a Table shares a VStack from 0, as a vertical ScrollView does, not from its rows' height (measured on macOS:
// a List of 20 rows, or an empty Table, beside a Color in 280: 140 and 140).
test("a List or a Table in a VStack starts from 0, padded too, not inside a vertical ScrollView", () => {
    const notInVerticalScroll = String.raw`:not\(\.aui-scroll:not\(\.aui-scroll-horizontal\) \*\)`;
    const items = String.raw`:is\(\.aui-list, \.aui-table-scroll, \.aui-frame-box:where\(:has\(> :is\(\.aui-list, \.aui-table-scroll\)\)\)\)\.aui-expands-h`;
    assert.match(css, new RegExp(String.raw`\.aui-vstack > ${items}${notInVerticalScroll},`));
    assert.match(css, new RegExp(String.raw`\.aui-vstack > \.aui-group > ${items}${notInVerticalScroll} \{ flex-basis: 0%; \}`));
});
