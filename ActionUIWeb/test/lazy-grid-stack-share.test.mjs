// Tests for a lazy grid's share of its stack on the web renderer (ModifierResolver.placeLazyGridShares, theme.css), as
// SwiftUI lays it out (measured on macOS: lazyvgrid-in-hstack-beside-flexible, lazyvgrid-in-hstack-between-capped,
// lazyvgrid-in-hstack-beside-fixed): a lazy grid that fills along its stack keeps an even share of it, the stack's
// length less the spacing and the fixed-size views before it, over the views not yet sized, a Spacer not counted.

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

const grid = (id, type = "LazyVGrid") => ({ type, id, properties: { [type === "LazyVGrid" ? "columns" : "rows"]: [{ flexible: true }, { flexible: true }] }, children: [] });
const capped = (id) => ({ type: "Color", id, properties: { color: "red", frame: { minWidth: 0, maxWidth: 50, minHeight: 20, maxHeight: 20 } } });
const cappedTall = (id) => ({ type: "Color", id, properties: { color: "red", frame: { minWidth: 20, maxWidth: 20, minHeight: 0, maxHeight: 50 } } });
const fixed = (id) => ({ type: "Color", id, properties: { color: "red", frame: { width: 50, height: 20 } } });
const share = (node) => node.style.getPropertyValue("--aui-lazygrid-share");
const gridIn = (stack) => [...stack.children].find((child) => child.classList.contains("aui-lazyvgrid") || child.classList.contains("aui-lazyhgrid"));

test("a lazy grid between capped views keeps an even share of the stack", () => {
    const stack = build({ type: "HStack", id: 1, children: [capped(2), grid(3), capped(4)] });
    assert.equal(share(gridIn(stack)), "calc((100% - 16px) / 3)");
});

test("a fixed-size view before the grid is sized first; one after it, and a Spacer, are not counted", () => {
    const before = build({ type: "HStack", id: 1, children: [fixed(2), grid(3)] });
    assert.equal(share(gridIn(before)), "calc((100% - 58px) / 1)");
    const after = build({ type: "HStack", id: 1, children: [grid(3), { type: "Spacer", id: 4 }, fixed(5)] });
    assert.equal(share(gridIn(after)), "calc((100% - 8px) / 2)");
});

test("every gap of the stack and each Spacer's minimum length are taken out, wherever they are", () => {
    // Measured on macOS: grid, Spacer, 50-wide Color with spacing 10 makes the grid 186 of 400; a Spacer of minLength 0
    // with the default spacing 200, of minLength 20 190.
    const spaced = build({ type: "HStack", id: 1, properties: { spacing: 10 }, children: [grid(3), { type: "Spacer", id: 4 }, fixed(5)] });
    assert.equal(share(gridIn(spaced)), "calc((100% - 28px) / 2)");
    const none = build({ type: "HStack", id: 1, children: [grid(3), { type: "Spacer", id: 4, properties: { minLength: 0 } }, fixed(5)] });
    assert.equal(share(gridIn(none)), "calc((100% - 0px) / 2)");
    const long = build({ type: "HStack", id: 1, children: [grid(3), { type: "Spacer", id: 4, properties: { minLength: 20 } }, fixed(5)] });
    assert.equal(share(gridIn(long)), "calc((100% - 20px) / 2)");
});

test("a lazy grid with a safeAreaInset beside it takes what the inset view leaves, not a share", () => {
    // Measured on macOS: a LazyVGrid with a 50-wide trailing inset is 342 of 400.
    const raw = grid(3);
    raw.safeAreaInset = { type: "Color", id: 6, properties: { color: "red", frame: { width: 50, height: 20 }, safeAreaEdge: "trailing" } };
    const column = build({ type: "VStack", id: 1, children: [raw] });
    const wrapper = [...column.children].find((child) => child.classList.contains("aui-safe-area-inset"));
    assert.ok(wrapper, "the inset wraps the grid");
    assert.equal(share(gridIn(wrapper)), "");
});

test("a LazyHGrid shares a VStack the same way; a lazy grid across its stack, or beside a Text, gets no share", () => {
    const column = build({ type: "VStack", id: 1, properties: { spacing: 8 }, children: [cappedTall(2), grid(3, "LazyHGrid"), cappedTall(4)] });
    assert.equal(share(gridIn(column)), "calc((100% - 16px) / 3)");
    const across = build({ type: "VStack", id: 1, children: [capped(2), grid(3)] });
    assert.equal(share(gridIn(across)), "");
    const text = build({ type: "HStack", id: 1, children: [{ type: "Text", id: 2, properties: { text: "Hi" } }, grid(3)] });
    assert.equal(share(gridIn(text)), "");
});

test("the share is the grid's flex basis, not in a ScrollView along the stack", () => {
    const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
    assert.match(css, /\.aui-hstack > \.aui-lazyvgrid\[style\*="--aui-lazygrid-share"\]:not\(:where\(\.aui-scroll:not\(\.aui-scroll-vertical\) \*\)\),/);
    assert.match(css, /\{ flex: 0 1 var\(--aui-lazygrid-share\); \}/);
});

// An HStack holding a grid, nested in an HStack in a frame of fixed width, takes only what its views take
// (ModifierResolver.placeNestedLazyGridStacks; measured on macOS and iOS: hstack-nested-leaves-room-to-sibling,
// hstack-nested-takes-less-than-share).
const filling = (id) => ({ type: "Color", id, properties: { color: "red", frame: { height: 20 } } });
const nestedIn = (box) => {
    const outer = [...box.children].find((child) => child.classList.contains("aui-hstack"));
    const inner = [...outer.children].find((child) => child.classList.contains("aui-hstack"));
    return { outer, inner, grid: gridIn(inner) };
};

test("a nested stack holding a grid takes its views' length, computed from the frame, beside a filling view", () => {
    const box = build({ type: "HStack", id: 1, properties: { frame: { width: 400, height: 100 } }, children: [
        { type: "HStack", id: 2, children: [capped(3), grid(4)] }, filling(5)] });
    assert.ok(box.classList.contains("aui-box-fixed-w"));
    const { inner, grid: g } = nestedIn(box);
    // Offered (400 - 8) / 2; the grid's share of that (196 - 8) / 2 = 94; the capped Color min(50, 94); 152 in all.
    const offered = "((100cqw - 8px) / 2)";
    const gridShare = `((${offered} - 8px) / 2)`;
    assert.equal(g.style.getPropertyValue("--aui-nested-grid-share"), `calc${gridShare}`);
    assert.equal(inner.style.getPropertyValue("--aui-nested-grid-stack"), `calc(8px + min(50px, ${gridShare}) + ${gridShare})`);
});

test("a nested stack holding a grid beside a fixed view is offered what the fixed view leaves", () => {
    const box = build({ type: "HStack", id: 1, properties: { frame: { width: 400, height: 100 } }, children: [
        { type: "HStack", id: 2, children: [capped(3), grid(4), capped(5)] }, fixed(6)] });
    const { grid: g } = nestedIn(box);
    // Offered 400 - 8 - 50 = 342; the grid's share (342 - 16) / 3.
    assert.equal(g.style.getPropertyValue("--aui-nested-grid-share"), "calc((((100cqw - 58px) / 1) - 16px) / 3)");
});

test("a nested stack holding a grid is not sized beside a Spacer or a Text", () => {
    for (const sibling of [{ type: "Spacer", id: 5 }, { type: "Text", id: 5, properties: { text: "Hello" } }]) {
        const box = build({ type: "HStack", id: 1, properties: { frame: { width: 400, height: 100 } }, children: [
            { type: "HStack", id: 2, children: [capped(3), grid(4)] }, sibling] });
        const { inner, grid: g } = nestedIn(box);
        assert.equal(inner.style.getPropertyValue("--aui-nested-grid-stack"), "", sibling.type);
        assert.equal(g.style.getPropertyValue("--aui-nested-grid-share"), "", sibling.type);
    }
});

test("the theme sizes a nested grid stack only in a frame of fixed width, the outer stack its container", () => {
    const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
    assert.match(css, /\.aui-frame-box\.aui-box-fixed-w > \.aui-hstack:has\(> \[style\*="--aui-nested-grid-stack"\]\) \{ container-type: inline-size; \}/);
    assert.match(css, /\.aui-box-fixed-w > \.aui-hstack > \.aui-hstack\[style\*="--aui-nested-grid-stack"\] \{ flex: 0 0 var\(--aui-nested-grid-stack\); \}/);
    assert.match(css, /> \.aui-lazyvgrid\[style\*="--aui-nested-grid-share"\] \{ flex: 0 1 var\(--aui-nested-grid-share\); \}/);
});
