// Tests for a LabeledContent on a phone (LabeledContent.js, ModifierResolver.greedyAxes, theme.css), as iOS 26 lays it
// out (measured: labeledcontent-hugs-in-vstack, labeledcontent-long-title-shares-row, form-title-on-content-bottom,
// form-long-title-column): the title beside its content, the row filling the width with the content at its trailing
// edge, the title and the content sharing the row evenly; in a Form an empty title dropped and a long title above.

import { test, before, beforeEach, afterEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, setSizeClass, refreshExpansion, dom;

before(async () => {
    dom = installDom();
    ({ setSizeClass } = await import("../src/ActionUI.js")); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
    ({ refreshExpansion } = await import("../src/Common/ModifierResolver.js"));
});
beforeEach(() => { dom = installDom(); setSizeClass(null); });
afterEach(() => setSizeClass(null));

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx);
}

const color = (id) => ({ type: "Color", id, properties: { color: "red", frame: { width: 20, height: 20 } } });
const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

test("a LabeledContent fills the width on a phone only, and follows a change of the size class", () => {
    setSizeClass("compact");
    const row = build({ type: "LabeledContent", id: 1, properties: { title: "Name" }, children: [color(2)] });
    assert.ok(row.classList.contains("aui-expands-w"));
    dom.document.querySelectorAll = (selector) => (selector === ".aui-labeled-content" ? [row] : []);
    setSizeClass("regular");
    assert.ok(!row.classList.contains("aui-expands-w"), "on a desktop width it hugs its title and content");
    setSizeClass("compact");
    assert.ok(row.classList.contains("aui-expands-w"));
});

test("several content views go in one HStack with the default spacing outside a Form", () => {
    const row = build({ type: "LabeledContent", id: 1, properties: { title: "Name" }, children: [color(2), color(3)] });
    const body = row.children[1];
    assert.ok(body.classList.contains("aui-labeled-content-body") && body.classList.contains("aui-default-spacing"));
    assert.equal(body.children.length, 2);
});

test("the phone rules: the title beside its content, an even share, the content trailing, a Form's long title above", () => {
    const start = css.indexOf("/* Phone: a LabeledContent fills the width");
    assert.ok(start > 0);
    const phone = css.slice(start, css.indexOf("/* The iOS inset-grouped Form", start));
    assert.ok(phone.includes(":where(.aui-size-compact) {"), "in the phone rules");
    assert.doesNotMatch(phone, /flex-direction: column/, "no longer stacked");
    assert.match(phone, /> :is\(\.aui-labeled-content-title, \.aui-text, \.aui-labeled-content-body:not\(\.aui-expands-w\)\),\n\s*\.aui-labeled-content\.aui-labeled-content > \.aui-group > \.aui-text \{ flex: 1 1 0; max-width: max-content; \}/);
    assert.match(phone, /\.aui-labeled-content-title \+ \*, [^{]*\{ margin-inline-start: auto; \}/);
    assert.match(phone, /\.aui-form \.aui-labeled-content\.aui-labeled-content \{ flex-wrap: wrap; row-gap: 4px; \}/);
    assert.match(phone, /\.aui-form \.aui-labeled-content-title:empty \{ display: none; \}/);
    assert.match(phone, /color: var\(--aui-foreground-secondary\);/);
});

// The extent pass that marked the fill for a filling child takes it off first, so a later pass must mark it again.
test("a phone LabeledContent or Form keeps filling the width after its filling child goes", () => {
    setSizeClass("compact");
    for (const type of ["LabeledContent", "Form"]) {
        const node = build({ type, id: 1, properties: { title: "Name" }, children: [{ type: "VStack", id: 2, children: [
            { type: "Color", id: 3, properties: { color: "red" } }] }] });
        const stack = node.children.find((child) => child.dataset?.auiId === "2");
        stack.children[0].remove();
        refreshExpansion(stack);
        assert.ok(!stack.classList.contains("aui-expands-w"));
        assert.ok(node.classList.contains("aui-expands-w"), type);
    }
});

test("the content's own children keep the views' grow factor, and a Group's views are the content's", () => {
    const start = css.indexOf("/* Phone: a LabeledContent fills the width");
    const phone = css.slice(start, css.indexOf("/* The iOS inset-grouped Form", start));
    assert.match(phone, /:where\(\.aui-labeled-content > :not\(\.aui-group\) > \*, \.aui-labeled-content > \.aui-group > \* > \*\) \{ --aui-view-grow: 1000000; \}/);
    assert.ok(phone.indexOf("--aui-view-grow: 1000000") < phone.indexOf("--aui-view-grow: 1;"));
    assert.match(phone, /\.aui-labeled-content-title \+ \.aui-group > :first-child \{ margin-inline-start: auto; \}/);
    assert.match(phone, /\.aui-labeled-content > \.aui-group > \.aui-text, /);
});
