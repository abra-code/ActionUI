// Tests for a TextField's and a SecureField's title in a Form on a phone: as on iOS 27.2 (the Form demo in the test
// app), the field shows no leading title; it fills the row, shows its prompt, or its title when there is no prompt,
// and the title names it. The desktop keeps the macOS leading label (field-title-outside-form.test.mjs).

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
beforeEach(() => { installDom(); setSizeClass("compact"); });
afterEach(() => setSizeClass(null));

function buildInForm(field) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject({ type: "Form", id: 1, children: [field] }, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    // A field that is a row of the Form keeps a box with an empty label, so the row can draw its separator.
    const row = buildElementView(element, ctx).children[0];
    assert.ok(row.classList.contains("aui-labeled-field"), "a box around the field");
    assert.equal(row.children.length, 2);
    assert.equal(row.children[0].textContent, "", "no title shown");
    return row.children[1];
}

for (const type of ["TextField", "SecureField"]) {
    test(`on a phone a titled ${type} in a Form shows its prompt and no label`, () => {
        const field = buildInForm({ type, id: 2, properties: { title: "Name", prompt: "Your name" } });
        assert.equal(field.tagName, "INPUT");
        assert.equal(field.getAttribute("aria-label"), "Name");
        assert.equal(field.placeholder, "Your name");
    });

    test(`on a phone a titled ${type} in a Form with no prompt shows its title as the placeholder`, () => {
        const field = buildInForm({ type, id: 2, properties: { title: "Name" } });
        assert.equal(field.tagName, "INPUT");
        assert.equal(field.placeholder, "Name");
    });

    test(`on a phone a ${type} in a Form with hidden labels still shows its title as the placeholder`, () => {
        const field = buildInForm({ type, id: 2, properties: { title: "Name", labelsHidden: true } });
        assert.equal(field.tagName, "INPUT");
        assert.equal(field.placeholder, "Name");
    });
}

test("on a phone a field in a stack in a Form row is bare: its title names it and is the placeholder", () => {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject({ type: "Form", id: 1, children: [
        { type: "HStack", id: 3, children: [{ type: "TextField", id: 2, properties: { title: "Name" } }] }] }, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const field = buildElementView(element, ctx).children[0].children[0];
    assert.equal(field.tagName, "INPUT");
    assert.equal(field.getAttribute("aria-label"), "Name");
    assert.equal(field.placeholder, "Name");
});
