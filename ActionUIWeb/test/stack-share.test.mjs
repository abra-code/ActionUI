// Tests for SwiftUI's stack sharing on the web renderer (ModifierResolver.placeStackShares, theme.css), as SwiftUI lays a
// stack out (measured on macOS: hstack-ideal-exact-width, hstack-ideal-slightly-wider, vstack-ideal-exact-height-top):
// least flexible first, each child takes an even share of what is left, held between its smallest and largest size.
// Only where a child has a minimum and a largest size of its own, and only in a frame of fixed length (theme.css).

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

const ranged = (id, min, max, a = "Width") => ({ type: "Color", id, properties: { color: "red", frame: { [`min${a}`]: min, [`max${a}`]: max } } });
const share = (node) => node.style.getPropertyValue("--aui-stack-share");
// The share's length in a stack `length` long: the expression with 100% as that length.
function lengthOf(expression, length) {
    const js = expression.replaceAll("100%", String(length)).replaceAll("px", "");
    return Function("clamp", "max", `return ${js};`)((low, value, high) => Math.min(Math.max(low, value), high), Math.max);
}

test("children with ranges of their own share as SwiftUI's stack does, least flexible first", () => {
    const box = build({ type: "HStack", id: 1, properties: { spacing: 12, frame: { width: 107 } }, children: [ranged(3, 38, 51), ranged(4, 31, 44)] });
    assert.ok(box.classList.contains("aui-box-fixed-w"));
    const stack = box.children[0];
    assert.ok(stack.classList.contains("aui-stack-shares"));
    const [first, second] = stack.children;
    assert.equal(lengthOf(share(first), 107), 47.5, "the first, tied, takes half of 95");
    assert.equal(lengthOf(share(second), 107), 44, "the second takes the rest, up to 44");
    assert.equal(lengthOf(share(first), 110), 49);
    assert.equal(lengthOf(share(first), 400), 51);
});

test("a less flexible child and an unbounded Color take their turns, a Spacer after them", () => {
    const stack = build({ type: "HStack", id: 1, properties: { spacing: 0 }, children: [
        { type: "Color", id: 2, properties: { color: "blue" } }, ranged(3, 40, 60), { type: "Spacer", id: 4 }, ranged(5, 10, 100)] });
    const [color, narrow, spacer, wide] = stack.children;
    // In 120, less the Spacer's 8: the 40-60 child first gets 112 / 3, raised to 40; then the 10-100 one 36; the Color
    // the 36 left. The Spacer has no share: it grows into what the views leave.
    assert.equal(lengthOf(share(narrow), 120), 40);
    assert.equal(lengthOf(share(wide), 120), 36);
    assert.equal(lengthOf(share(color), 120), 36);
    assert.equal(share(spacer), "");
});

test("a Spacer's minimum is kept out of the views' shares (measured on macOS: 46 and 44 of 100)", () => {
    const stack = build({ type: "HStack", id: 1, properties: { frame: { width: 100 } }, children: [ranged(3, 38, 51), { type: "Spacer", id: 4 }, ranged(5, 31, 44)] }).children[0];
    const [first, , second] = stack.children;
    assert.equal(lengthOf(share(first), 100), 46);
    assert.equal(lengthOf(share(second), 100), 44);
});

test("no shares without a child ranged on its own, beside a Text, or across the stack", () => {
    const capped = build({ type: "HStack", id: 1, children: [ranged(2, 0, 50), ranged(3, 0, 40)] });
    assert.equal(share(capped.children[0]), "", "capped from 0, flexbox already shares as SwiftUI does");
    const text = build({ type: "HStack", id: 1, children: [ranged(2, 38, 51), { type: "Text", id: 3, properties: { text: "x" } }] });
    assert.equal(share(text.children[0]), "", "a Text's range is its content's");
    const across = build({ type: "VStack", id: 1, children: [ranged(2, 38, 51), ranged(3, 31, 44)] });
    assert.equal(share(across.children[0]), "", "the ranges are across a VStack");
    const tall = build({ type: "VStack", id: 1, children: [ranged(2, 38, 51, "Height"), ranged(3, 31, 44, "Height")] });
    assert.notEqual(share(tall.children[0]), "");
    const padded = build({ type: "HStack", id: 1, properties: { frame: { width: 107 }, padding: 4 }, children: [ranged(2, 38, 51), ranged(3, 31, 44)] });
    assert.ok(!padded.classList.contains("aui-box-fixed-w"), "a padded frame offers less than its width");
});

test("the share applies only directly in a frame of fixed length along the stack", () => {
    const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
    assert.match(css, /\.aui-box-fixed-w > \.aui-stack-shares\.aui-hstack > \[style\*="--aui-stack-share"\],/);
    assert.match(css, /\.aui-box-fixed-h > \.aui-stack-shares\.aui-vstack > \.aui-group > \[style\*="--aui-stack-share"\] \{ flex: 0 0 var\(--aui-stack-share\); \}/);
    assert.match(css, /\.aui-frame-box\.aui-box-fixed-w > \.aui-stack-shares\.aui-hstack \{ justify-self: stretch; max-width: none !important; justify-content: var\(--aui-frame-inline, center\); \}/);
});
