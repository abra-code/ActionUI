// Tests for a stack whose children fill across it only up to their caps beside a Text (ModifierResolver.capByContent,
// theme.css), as SwiftUI caps it (measured on macOS: groupbox-titled-capped-in-hstack; a VStack of a Text and a Color
// capped at 100 is 100 wide, a longer Text wrapping in it). Across the height, in a VStack, the cap is the stack's flex basis
// with its content as the floor (an HStack of a large title and a Color capped at 20 is 31 tall, of a body Text 20).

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

const text = (id) => ({ type: "Text", id, properties: { text: "Head" } });
const capped = (id, frame) => ({ type: "Color", id, properties: { color: "red", frame } });

test("a VStack of a Text and a Color capped in width is capped at that width", () => {
    const stack = build({ type: "VStack", id: 1, children: [text(2), capped(3, { maxWidth: 100 })] });
    assert.ok(stack.classList.contains("aui-cap-width"));
    assert.ok(!stack.classList.contains("aui-expands-w"));
    assert.equal(stack.style.maxWidth, "min(100px, 100%)");
});

// A negative padding offers the stack more than its box has (applyNegativePadding): its cap is not held to the box.
test("a capped VStack with a negative padding may reach past its box up to its cap", () => {
    const box = build({ type: "VStack", id: 1, properties: { padding: { leading: -10, trailing: -30 } }, children: [text(2), capped(3, { maxWidth: 100 })] });
    const stack = box.auiBoxPass.content;
    assert.ok(stack.classList.contains("aui-cap-width"));
    assert.equal(stack.style.maxWidth, "min(100px, 100% + var(--aui-more-w))");
    assert.equal(stack.style.getPropertyValue("--aui-more-w"), "40px");
});

// A Text or a Button taller than the cap keeps its height in SwiftUI, and WebKit lets max-height win over a floor, so
// the cap is no max-height: in a VStack it is the stack's flex basis, and its content its floor.
test("an HStack of a Text and a Color capped in height takes the cap as its basis in a VStack, its content as the floor", () => {
    const stack = build({ type: "HStack", id: 1, children: [text(2), capped(3, { maxHeight: 50 })] });
    assert.ok(stack.classList.contains("aui-expands-h"), "its parent's pass still sees a filling view");
    assert.ok(stack.classList.contains("aui-cap-content-h"));
    assert.ok(!stack.classList.contains("aui-cap-height"), "no max-height");
    assert.equal(stack.style.getPropertyValue("--aui-cap-h"), "50px");
    const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
    // Not inside a vertical ScrollView, where SwiftUI gives the stack its content's height.
    const notInScroll = String.raw`:not\(:where\(\.aui-scroll:not\(\.aui-scroll-horizontal\) \*\)\)`;
    assert.match(css, new RegExp(String.raw`\.aui-vstack > \.aui-cap-content-h\.aui-cap-content-h${notInScroll},\n`
        + String.raw`\.aui-vstack > \.aui-group > \.aui-cap-content-h\.aui-cap-content-h${notInScroll} \{ flex: 0 1 var\(--aui-cap-h\); min-height: max-content; \}`));
    const vstack = build({ type: "VStack", id: 1, children: [text(2), capped(3, { maxHeight: 50 })] });
    assert.ok(!vstack.classList.contains("aui-cap-content-h"), "along a VStack's height the Text and the cap add up");
});

test("no cap beside a view that fills without one, or with no capped child", () => {
    const filling = build({ type: "VStack", id: 1, children: [text(2), capped(3, { maxWidth: 100 }), { type: "Color", id: 4, properties: { color: "blue" } }] });
    assert.ok(filling.classList.contains("aui-expands-w"));
    assert.ok(!filling.classList.contains("aui-cap-width"));
    const plain = build({ type: "VStack", id: 1, children: [text(2), text(3)] });
    assert.ok(!plain.classList.contains("aui-cap-width"));
});

// Measured on macOS: beside a Color capped at 20, a VStack holding a Button "OK" is the Button's 43 wide (theme.css).
test("across its width the stack is at least its content's narrowest width", () => {
    const button = { type: "Button", id: 2, properties: { title: "OK" } };
    const stack = build({ type: "VStack", id: 1, children: [button, capped(3, { maxWidth: 20 })] });
    assert.ok(stack.classList.contains("aui-cap-content-w"));
    const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
    assert.match(css, /\.aui-cap-content-w\.aui-cap-content-w \{ min-width: min-content; \}/);
});

test("the width floor reaches a stack capped by such a stack, and its decoration", () => {
    const inner = { type: "VStack", id: 2, children: [text(4), capped(5, { maxWidth: 100 })] };
    const outer = build({ type: "VStack", id: 1, children: [inner, capped(3, { maxWidth: 50 })] });
    assert.ok(outer.classList.contains("aui-cap-width"));
    assert.ok(outer.classList.contains("aui-cap-content-w"));
    const decorated = build({
        type: "VStack", id: 1, children: [text(2), capped(3, { maxWidth: 20 })],
        background: { type: "Color", id: 6, properties: { color: "green" } },
    });
    assert.ok(decorated.classList.contains("aui-cap-width"), "the wrapper takes the cap");
    assert.ok(decorated.classList.contains("aui-cap-content-w"), "and the floor");
});

// Measured on macOS: a Form of a titled row and a Color capped at 100 keeps the Color 100 wide; the title column
// makes the Form wider than the cap.
test("a Form with a title column is not capped by its rows' caps beside a titled row", () => {
    const form = build({ type: "Form", id: 1, children: [
        { type: "LabeledContent", id: 2, properties: { title: "Name" }, children: [capped(4, { width: 40, height: 20 })] },
        capped(3, { maxWidth: 100, minHeight: 10, maxHeight: 10 }),
    ] });
    assert.ok(!form.classList.contains("aui-cap-width"));
});

// Along its width, an HStack of a Text beside views capped in width hugs its content in a VStack, as SwiftUI sizes it
// (macOS 27: a large title beside a Color capped at 40 is 112 wide and centered); past the offered width each view
// grows by an even share up to its cap or its own width (a long Text beside Colors capped at 60 and 200 in 300 gives
// the Colors 60 and 112).
test("an HStack of a Text and Colors capped in width shares the width as SwiftUI does", () => {
    const stack = build({ type: "HStack", id: 1, children: [text(2), capped(3, { maxWidth: 200 }), capped(4, { width: 20 })] });
    assert.ok(stack.classList.contains("aui-text-share-w"));
    assert.ok(stack.classList.contains("aui-expands-w"), "the parent's pass still sees a filling view");
    const [label, cap, fixed] = stack.children;
    assert.equal(cap.style.getPropertyValue("--aui-cap-basis"), "200px");
    assert.equal(label.style.getPropertyValue("--aui-text-share"), "1");
    assert.equal(fixed.style.getPropertyValue("--aui-cap-basis"), "");
    assert.equal(fixed.style.getPropertyValue("--aui-text-share"), "");
    const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
    assert.match(css, /\.aui-hstack:is\(\.aui-text-share-w, \.aui-fill-share-w\):not\(:where\(\.aui-scroll:not\(\.aui-scroll-vertical\) \*\)\) > \.aui-group > \[style\*="--aui-cap-basis"\] \{ flex: 1 1 0; width: var\(--aui-cap-basis\); min-width: 0; \}/);
    assert.match(css, /\.aui-hstack:is\(\.aui-text-share-w, \.aui-fill-share-w\):not\(:where\(\.aui-scroll:not\(\.aui-scroll-vertical\) \*\)\) > \.aui-group > \[style\*="--aui-text-share"\] \{ flex: 1 1 0; max-width: max-content; \}/);
    assert.match(css, /\.aui-vstack > \.aui-text-share-w\.aui-text-share-w, \.aui-vstack > \.aui-group > \.aui-text-share-w\.aui-text-share-w \{ align-self: auto; max-width: 100%; \}/);
});

test("a padded HStack of a Text and a capped view hugs its content too", () => {
    const box = build({ type: "HStack", id: 1, properties: { padding: 10 }, children: [text(2), capped(3, { maxWidth: 40 })] });
    assert.ok(box.classList.contains("aui-text-share-w"));
});

test("a LabeledContent is no such HStack", () => {
    const row = build({ type: "LabeledContent", id: 1, properties: { title: "Name" }, children: [capped(2, { maxWidth: 40 })] });
    assert.ok(!row.classList.contains("aui-text-share-w"));
});

// A Divider keeps its 1-point width: grown from 0 up to its content's width, it would be 0 wide (SwiftUI places a
// Color after it 1 point further, measured on macOS 27).
test("a Divider beside a Text and a capped view is not shared", () => {
    const stack = build({ type: "HStack", id: 1, children: [text(2), capped(3, { maxWidth: 40 }), { type: "Divider", id: 4 }] });
    assert.ok(stack.classList.contains("aui-text-share-w"));
    assert.equal(stack.children[2].style.getPropertyValue("--aui-text-share"), "");
});

// Beside a view that fills the width, a Text is offered an even share too, and the filling view takes what the Text
// leaves (macOS 27: a long Text beside a filling Color in 300 is 144 wide, the Color 156; beside a Spacer the Text takes
// the row less the Spacer's minimum, so a Spacer is no such view).
test("an HStack of a Text and a filling view shares the width evenly; a Spacer does not", () => {
    const filling = (id) => ({ type: "Color", id, properties: { color: "blue", frame: { minHeight: 10, maxHeight: 10 } } });
    const stack = build({ type: "HStack", id: 1, children: [text(2), filling(3), capped(4, { width: 20 })] });
    assert.ok(stack.classList.contains("aui-fill-share-w"));
    assert.ok(!stack.classList.contains("aui-text-share-w"), "it fills its width, it does not hug its content");
    assert.ok(stack.classList.contains("aui-expands-w"));
    const [label, fill, fixed] = stack.children;
    assert.equal(label.style.getPropertyValue("--aui-text-share"), "1");
    assert.equal(fill.style.getPropertyValue("--aui-fill-share"), "1");
    assert.equal(fixed.style.getPropertyValue("--aui-fill-share"), "");
    const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
    assert.match(css, /\.aui-hstack:is\(\.aui-text-share-w, \.aui-fill-share-w\):not\(:where\(\.aui-scroll:not\(\.aui-scroll-vertical\) \*\)\) > \.aui-group > \[style\*="--aui-fill-share"\] \{ flex: 1 1 0; min-width: 0; \}/);
    const spaced = build({ type: "HStack", id: 1, children: [text(2), { type: "Spacer", id: 3 }, filling(4)] });
    assert.ok(!spaced.classList.contains("aui-fill-share-w"));
    assert.equal(spaced.children[0].style.getPropertyValue("--aui-text-share"), "");
});

// A view that fills the width only up to its content (an HStack sharing beside caps) is no filling view: a desktop Form
// of such rows still hugs them (macOS 27: a row of "Row" and an HStack of "Hi" and a Color capped at 40 puts the Color
// at 158 of 300). A safeAreaInset sizes its inset view first (macOS 27: a long Text inset at the leading edge of a
// filling Color in 300 is 263 wide).
test("a stack beside a Text that hugs its content, and a safeAreaInset's wrapper, are not shared as filling", () => {
    const inner = { type: "HStack", id: 3, children: [text(4), capped(5, { maxWidth: 40 })] };
    const row = build({ type: "HStack", id: 1, children: [text(2), inner] });
    assert.ok(!row.classList.contains("aui-fill-share-w"));
    assert.ok(row.classList.contains("aui-hugs-content-w"));
    assert.equal(row.children[1].style.getPropertyValue("--aui-fill-share"), "");
    const inset = build({ type: "Color", id: 1, properties: { color: "blue" },
        safeAreaInset: { type: "Text", id: 2, properties: { text: "Head", safeAreaEdge: "leading" } } });
    assert.ok(inset.classList.contains("aui-safe-area-inset"));
    assert.ok(!inset.classList.contains("aui-fill-share-w"));
    assert.equal(inset.children[0].style.getPropertyValue("--aui-text-share"), "");
});
