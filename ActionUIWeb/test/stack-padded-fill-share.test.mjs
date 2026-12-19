// Tests for filling views with padding in an HStack (ModifierResolver.sharePaddedFill and shareTextBesideFill,
// theme.css): SwiftUI offers each the same share with its padding inside it (measured on iOS 27.2 in 402: a Color padded
// by 20 beside a Color is 201 wide with its padding; a padded Text, a Color padded by 30 and a Color give the Colors 171
// and 170), where flexbox would add the padding on top of an even share.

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
beforeEach(() => installDom());

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx);
}

const color = (id, properties = {}) => ({ type: "Color", id, properties: { color: "blue", ...properties } });
const css = () => readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

test("filling views beside a padded one all start from the largest padding", () => {
    const stack = build({ type: "HStack", id: 1, children: [color(2, { padding: 20 }), color(3), color(4, { padding: { leading: 10 } })] });
    for (const child of stack.children) assert.equal(child.style.getPropertyValue("--aui-pad-basis"), "40px");
    // After the maxWidth-infinity fill rule (same specificity), so a framed filling view takes the basis too.
    assert.ok(css().indexOf('.aui-hstack > [style*="--aui-pad-basis"]') > css().indexOf(".aui-hstack > .aui-fill-width,"));
    assert.match(css(), /\.aui-hstack > \.aui-group > \[style\*="--aui-pad-basis"\]:not\(:where\(\.aui-scroll:not\(\.aui-scroll-vertical\) \*\)\) \{ flex-basis: var\(--aui-pad-basis\); \}/);
});

test("the padding of a frame around a padded view counts too", () => {
    const stack = build({ type: "HStack", id: 1, children: [color(2, { padding: 8, frame: { maxWidth: "infinity" } }), color(3)] });
    assert.equal(stack.children[1].style.getPropertyValue("--aui-pad-basis"), "16px");
});

test("without padding, beside a Spacer, or across a VStack nothing changes", () => {
    const plain = build({ type: "HStack", id: 1, children: [color(2), color(3)] });
    for (const child of plain.children) assert.equal(child.style.getPropertyValue("--aui-pad-basis"), "");
    const spaced = build({ type: "HStack", id: 1, children: [color(2, { padding: 20 }), { type: "Spacer", id: 3 }, color(4)] });
    for (const child of spaced.children) assert.equal(child.style.getPropertyValue("--aui-pad-basis"), "");
    const column = build({ type: "VStack", id: 1, children: [color(2, { padding: 20 }), color(3)] });
    for (const child of column.children) assert.equal(child.style.getPropertyValue("--aui-pad-basis"), "");
});

test("beside a Text, the Text and the filling views all start from the largest padding of a filling view", () => {
    const stack = build({ type: "HStack", id: 1, children: [{ type: "Text", id: 2, properties: { text: "Label", padding: 10 } }, color(3, { padding: 30 }), color(4)] });
    assert.ok(stack.classList.contains("aui-fill-share-w"));
    for (const child of stack.children) assert.equal(child.style.getPropertyValue("--aui-pad-basis"), "60px");
    assert.match(css(), /\.aui-hstack\.aui-fill-share-w:not\(:where\(\.aui-scroll:not\(\.aui-scroll-vertical\) \*\)\) > \.aui-group > \[style\*="--aui-pad-basis"\] \{ flex-basis: var\(--aui-pad-basis\); \}/);
});

// Down a VStack (ModifierResolver.sharePaddedFillDown): measured on macOS 27 and iOS 27.2, an empty Table with the
// default padding beside a Color in 280 gets 140 with its padding, the Color 140 (table-empty-padded-in-vstack); on
// macOS 27 a Text, a Color padded by 20, a Color and a Color padded by 4 in 400 give each Color 128 after the Text's 16.
test("filling views down a VStack beside a padded one all start from the largest padding", () => {
    const column = build({ type: "VStack", id: 1, children: [{ type: "Text", id: 5, properties: { text: "Title" } },
        color(2, { padding: 20 }), color(3), color(4, { padding: { top: 4 } })] });
    assert.equal(column.children[0].style.getPropertyValue("--aui-pad-basis-h"), "", "a Text keeps its own height");
    for (const child of [...column.children].slice(1)) assert.equal(child.style.getPropertyValue("--aui-pad-basis-h"), "40px");
    // After the List rule and above it, with a percentage so a VStack with no set height keeps its content basis.
    const sheet = css();
    assert.ok(sheet.indexOf('.aui-vstack.aui-vstack > [style*="--aui-pad-basis-h"]') > sheet.indexOf(".aui-vstack > .aui-group > :is(.aui-list, .aui-table-scroll,"));
    assert.match(sheet, /\.aui-vstack\.aui-vstack > \.aui-group > \[style\*="--aui-pad-basis-h"\]:not\(\.aui-scroll:not\(\.aui-scroll-horizontal\) \*\) \{ flex-basis: calc\(0% \+ var\(--aui-pad-basis-h\)\); \}/);
    // A vertical ScrollView starts from the padding alone, with no content fallback that would grow the window.
    assert.match(sheet, /\.aui-vstack\.aui-vstack > \.aui-group > :is\(\.aui-scroll-vertical, [^{]*\)\[style\*="--aui-pad-basis-h"\]:not\([^{]*\) \{ flex-basis: var\(--aui-pad-basis-h\); \}/);
});

test("down a VStack: without padding, beside a Spacer or a capped view, or across an HStack nothing changes", () => {
    const none = (stack) => { for (const child of stack.children) assert.equal(child.style.getPropertyValue("--aui-pad-basis-h"), ""); };
    none(build({ type: "VStack", id: 1, children: [color(2), color(3)] }));
    none(build({ type: "VStack", id: 1, children: [color(2, { padding: 20 }), { type: "Spacer", id: 3 }, color(4)] }));
    none(build({ type: "VStack", id: 1, children: [color(2, { padding: 20 }), color(3, { frame: { maxHeight: 50 } }), color(4)] }));
    none(build({ type: "HStack", id: 1, children: [color(2, { padding: 20 }), color(3)] }));
});
