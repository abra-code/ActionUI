// Tests for a Section with a header in a stack on a phone: as on iOS 27.2 (the Section demo in the test app), its header
// is a plain Text and it and the children are the stack's own, with the stack spacing between them. The desktop and
// horizontal stacks keep the header above a column.

import { test, before, beforeEach, afterEach } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, setSizeClass;

before(async () => {
    installDom();
    ({ setSizeClass } = await import("../src/ActionUI.js")); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => { installDom(); setSizeClass(null); });
afterEach(() => setSizeClass(null));

function buildSectionIn(stackType) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject({ type: stackType, id: 1, children: [
        { type: "Text", id: 2, properties: { text: "Above" } },
        { type: "Section", id: 3, properties: { header: "Details" }, children: [{ type: "Text", id: 4, properties: { text: "Item 1" } }] }] }, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx).children[1];
}

test("on a phone a Section with a header in a VStack is the header Text and its children in the stack", () => {
    setSizeClass("compact");
    const section = buildSectionIn("VStack");
    assert.ok(section.classList.contains("aui-group"), "laid out as the stack's own, as a Group");
    assert.equal(section.children.length, 2);
    assert.ok(section.children[0].classList.contains("aui-text"), "the header is a plain Text");
    assert.equal(section.children[0].textContent, "Details");
    assert.equal(section.children[1].textContent, "Item 1");
});

test("on the desktop, and in an HStack on a phone, a Section keeps its header above a column", () => {
    const desktop = buildSectionIn("VStack");
    assert.ok(desktop.classList.contains("aui-section"));
    assert.ok(desktop.children[0].classList.contains("aui-section-header"));
    setSizeClass("compact");
    const row = buildSectionIn("HStack");
    assert.ok(row.classList.contains("aui-section"));
});
