// Tests for a filling stack whose children need more room than its frame (theme.css, ModifierResolver.js): its
// children spill over both edges, centered, as SwiftUI places them (measured on macOS: hstack-min-width-overflows),
// or over the trailing (bottom) edge only in a frame aligned leading (top), and the leading (top) one in a frame
// aligned trailing (bottom).

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeLogger } from "./dom-stub.mjs";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

let buildElementView, ActionUIModel, ActionUIElement;

before(async () => {
    installDom();
    globalThis.ResizeObserver ??= class { observe() {} disconnect() {} };
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => { installDom(); globalThis.ResizeObserver ??= class { observe() {} disconnect() {} }; });

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx);
}

test("an overflowing filling stack is placed by its frame's alignment, centered by default", () => {
    assert.match(css, /\.aui-frame-box \{ --aui-frame-block: center; --aui-frame-inline: center; \}/);
    assert.match(css, /\.aui-frame-box > \.aui-hstack\.aui-expands-w \{ justify-content: var\(--aui-frame-inline\); \}/);
    assert.match(css, /\.aui-frame-box > \.aui-vstack\.aui-expands-h \{ justify-content: var\(--aui-frame-block\); \}/);
});

test("a frame box exports its alignment for the stack it holds", () => {
    const stack = (alignment) => ({ type: "HStack", id: 1, properties: { frame: { width: 300, height: 100, alignment } },
        children: [{ type: "Color", id: 2, properties: { color: "red", frame: { minWidth: 300 } } }] });
    const leading = build(stack("leading"));
    assert.ok(leading.classList.contains("aui-frame-box"));
    assert.equal(leading.style.getPropertyValue("--aui-frame-inline"), "start");
    assert.equal(leading.style.getPropertyValue("--aui-frame-block"), "center");
    const bottomTrailing = build(stack("bottomTrailing"));
    assert.equal(bottomTrailing.style.getPropertyValue("--aui-frame-inline"), "end");
    assert.equal(bottomTrailing.style.getPropertyValue("--aui-frame-block"), "end");
    const none = build(stack(undefined));
    assert.equal(none.style.getPropertyValue("--aui-frame-inline"), "", "the class rule's center applies");
});

// A Slider's frame is the width it is offered and 16 tall, as on macOS 27 (measured in a VStack 200 wide): not the
// browser's 2 around a range control, which with its width of 100% overflowed its List row or stack by 4.
test("a Slider has no margin, so it fits the width it is offered", () => {
    const at = css.indexOf("\n.aui-slider {");
    assert.ok(at > 0);
    const rule = css.slice(at, css.indexOf("\n}", at));
    assert.match(rule, /\n {4}width: 100%;\n/);
    assert.match(rule, /\n {4}margin: 0;\n/);
});

// A Divider behind padding or an overlay or background view fills across its stack as a bare one does (macOS 27: a
// padded one spans its VStack inset by the padding, a background colors the line across a VStack and down an HStack):
// the stack expands, and the wrapper stretches with the line inside it. A frame width of its own keeps it from filling.
test("a Divider behind padding or an overlay or background view fills across its stack", () => {
    const red = { type: "Color", id: 90, properties: { color: "red" } };
    const vstack = (divider) => build({ type: "VStack", id: 1, children: [{ type: "Text", id: 2, properties: { text: "Above" } }, divider] });
    const has = (node, name) => node.classList.contains(name);
    assert.ok(has(vstack({ type: "Divider", id: 3, properties: { padding: 8 } }), "aui-expands-w"), "a padded Divider");
    assert.ok(has(vstack({ type: "Divider", id: 3, background: red }), "aui-expands-w"), "a Divider with a background view");
    assert.ok(has(vstack({ type: "Divider", id: 3, properties: { padding: 8 }, overlay: red }), "aui-expands-w"), "both");
    assert.ok(!has(vstack({ type: "Divider", id: 3, properties: { frame: { width: 100 } }, background: red }), "aui-expands-w"),
        "a frame width of its own");
    // A frame height of its own in a VStack still fills across (macOS 27: a 9-tall band across the VStack).
    assert.ok(has(vstack({ type: "Divider", id: 3, properties: { frame: { height: 9 } }, background: red }), "aui-expands-w"),
        "a frame height of its own in a VStack");
    const hstack = build({ type: "HStack", id: 1, children: [{ type: "Text", id: 2, properties: { text: "L" } },
        { type: "Divider", id: 3, background: red }] });
    assert.ok(has(hstack, "aui-expands-h") && !has(hstack, "aui-expands-w"), "down an HStack");
    // It shares a VStack's height as a bare Divider's HStack does (macOS 27: 30 and 30 of 60 beside a Color).
    assert.ok(has(hstack, "aui-fills-height-by-dividers"), "an HStack that fills its height through such a Divider");
    // The wrapper stretches across unless the frame sets its size across the stack (a width in a VStack, a height in an
    // HStack), also in a Group.
    assert.match(css, /\n\.aui-vstack > \.aui-decorated:has\(> \.aui-divider, > \.aui-frame-box:not\(\[style\^="width"\], \[style\*=" width"\]\) > \.aui-divider\),\n\.aui-vstack > \.aui-group > \.aui-decorated:has\(> \.aui-divider, > \.aui-frame-box:not\(\[style\^="width"\], \[style\*=" width"\]\) > \.aui-divider\) \{ align-self: stretch; \}\n/);
    assert.match(css, /\n\.aui-hstack > \.aui-decorated:has\(> \.aui-divider, > \.aui-frame-box:not\(\[style\^="height"\], \[style\*=" height"\]\) > \.aui-divider\),\n\.aui-hstack > \.aui-group > \.aui-decorated:has\(> \.aui-divider, > \.aui-frame-box:not\(\[style\^="height"\], \[style\*=" height"\]\) > \.aui-divider\) \{ align-self: stretch; \}\n/);
    assert.match(css, /\n\.aui-vstack > \.aui-decorated > \.aui-divider, \.aui-vstack > \.aui-decorated > \.aui-frame-box > \.aui-divider,\n\.aui-vstack > \.aui-group > \.aui-decorated > \.aui-divider, \.aui-vstack > \.aui-group > \.aui-decorated > \.aui-frame-box > \.aui-divider \{ height: var\(--aui-divider-thickness, 1px\); justify-self: stretch; \}\n/);
    assert.match(css, /\n\.aui-hstack > \.aui-decorated > \.aui-divider, \.aui-hstack > \.aui-decorated > \.aui-frame-box > \.aui-divider,\n\.aui-hstack > \.aui-group > \.aui-decorated > \.aui-divider, \.aui-hstack > \.aui-group > \.aui-decorated > \.aui-frame-box > \.aui-divider \{ width: var\(--aui-divider-thickness, 1px\); align-self: stretch; \}\n/);
    assert.match(css, /\n\.aui-vstack > \.aui-group > \.aui-frame-box:has\(> \.aui-divider\), \.aui-hstack > \.aui-group > \.aui-frame-box:has\(> \.aui-divider\) \{ align-self: stretch; \}\n/);
});

// On the desktop a Divider row of a Form behind padding or an overlay or background view spans the content column as a
// bare one does (macOS 27: a padded one inset by its padding, a background colored across the row), unless its frame
// sets a width of its own; before, its box or wrapper hugged a line of no width.
test("a desktop Form's padded or decorated Divider row spans the content column", () => {
    const at = css.indexOf("\n:where(.aui-size-regular) {");
    assert.ok(at > 0);
    const block = css.slice(at);
    assert.match(block, /\n {4}\.aui-form \.aui-form-row:is\(\.aui-frame-box:not\(\[style\^="width"\], \[style\*=" width"\]\):has\(> \.aui-divider\), \.aui-decorated:has\(> \.aui-divider, > \.aui-frame-box:not\(\[style\^="width"\], \[style\*=" width"\]\) > \.aui-divider\)\) \{ justify-self: stretch; \}\n/);
    assert.match(block, /\n {4}\.aui-form \.aui-form-row:is\(\.aui-frame-box, \.aui-decorated\) > \.aui-divider, \.aui-form \.aui-form-row\.aui-decorated > \.aui-frame-box > \.aui-divider \{ justify-self: stretch; \}\n/);
});
