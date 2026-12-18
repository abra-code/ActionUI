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
});

test("the gap for the divider and the ideal size apply on a desktop only", () => {
    assert.match(css, /\n\.aui-split \{ gap: 1px; \}/);
    assert.match(css, /\n:where\(\.aui-size-compact\) \.aui-split \{ gap: 0; \}/);
    assert.match(css, /\n\.aui-split:not\(\.aui-size-compact \*\) > \.aui-split-ideal \{ flex: 0 1 var\(--aui-split-ideal\); \}/);
    assert.match(css, /--aui-split-divider: rgba\(0, 0, 0, 0\.1\);/);
});
