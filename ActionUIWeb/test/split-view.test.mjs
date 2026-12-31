// HSplitView and VSplitView (SplitView.js): the stack of panes with a 1 pixel gap for the divider and the first pane at
// its frame ideal size on a desktop, as macOS 27 draws the HSplitView demo (the List 200 wide, then the divider); the
// stack alone with no spacing on a phone, as iOS draws it.
import { test, before } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement;
before(async () => {
    installDom();
    await import("../src/ActionUI.js");
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return { node: buildElementView(ActionUIElement.fromObject(raw, logger), ctx), logger };
}
const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");

test("an HSplitView is a row of its panes, the first one marked with its ideal width", () => {
    const { node } = build({ type: "HSplitView", id: 1, children: [
        { type: "Text", id: 2, properties: { text: "A", frame: { idealWidth: 200, maxWidth: "infinity" } } },
        { type: "Text", id: 3, properties: { text: "B" } } ] });
    assert.ok(node.classList.contains("aui-hstack") && node.classList.contains("aui-split"));
    assert.equal(node.children.length, 2, "no divider elements among the panes");
    const first = node.children[0];
    assert.ok(node.classList.contains("aui-split-start"), "until a drag");
    assert.ok(first.classList.contains("aui-split-ideal"));
    assert.equal(first.style.getPropertyValue("--aui-split-ideal"), "200px");
    assert.ok(!node.children[1].classList.contains("aui-split-ideal"));
});

test("a VSplitView is a column, the first pane marked with its ideal height", () => {
    const { node } = build({ type: "VSplitView", id: 1, children: [
        { type: "Text", id: 2, properties: { text: "A", frame: { idealHeight: 120 } } },
        { type: "Text", id: 3, properties: { text: "B" } } ] });
    assert.ok(node.classList.contains("aui-vstack") && node.classList.contains("aui-split"));
    assert.equal(node.children[0].style.getPropertyValue("--aui-split-ideal"), "120px");
});

test("a first pane with no ideal size is not marked", () => {
    const { node } = build({ type: "HSplitView", id: 1, children: [{ type: "Text", id: 2, properties: { text: "A" } }] });
    assert.ok(!node.children[0].classList.contains("aui-split-ideal"));
    assert.ok(!node.classList.contains("aui-split-start"));
});

test("a split view knows its panes' minimums, for the split view it is a pane of", () => {
    const color = (frame) => ({ type: "Color", properties: { color: "red", frame } });
    const inner = { type: "HSplitView", children: [color({ minWidth: 300, minHeight: 20 }), color({ minWidth: 250, maxWidth: 300 })] };
    const { node } = build({ type: "HSplitView", children: [color({ width: 40, height: 30 }), inner] });
    assert.equal(node.children[1].style.getPropertyValue("--aui-split-min-w"), "551px", "added up, with the divider");
    assert.equal(node.children[1].style.getPropertyValue("--aui-split-min-h"), "20px", "the largest");
    assert.equal(node.style.getPropertyValue("--aui-split-min-w"), "592px");
    assert.equal(node.style.getPropertyValue("--aui-split-min-h"), "30px");
    const { node: column } = build({ type: "VSplitView", children: [inner, { ...inner, properties: { frame: { minWidth: 100 } } }] });
    assert.equal(column.style.getPropertyValue("--aui-split-min-w"), "551px", "a frame's minimum comes before the panes'");
});

test("the gap for the divider and the ideal size apply on a desktop only", () => {
    assert.match(css, /\n\.aui-split \{ gap: 1px; \}/);
    assert.match(css, /\n:where\(\.aui-size-compact\) \.aui-split \{ gap: 0; \}/);
    assert.match(css, /\n\.aui-split\.aui-split-start:not\(\.aui-size-compact \*\) > \.aui-split-ideal \{ flex: 0 1 var\(--aui-split-ideal\) !important; \}/);
    for (const line of css.split("\n")) {
        if (line.includes("aui-split-start") && line.includes(" > ")) assert.match(line, /:not\(\.aui-size-compact \*\)/, line);
    }
    assert.match(css, /--aui-split-divider: rgba\(0, 0, 0, 0\.1\);/);
});
