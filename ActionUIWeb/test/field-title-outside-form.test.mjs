// Tests for a TextField's and a SecureField's title on the web renderer, as on macOS: inside a Form, at any depth, the
// title is a leading label; outside a Form it shows nowhere, names the field, and is the placeholder when there is no
// prompt.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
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

for (const type of ["TextField", "SecureField"]) {
    test(`a titled ${type} outside a Form shows no label: the title names it and is the placeholder`, () => {
        const field = build({ type, id: 2, properties: { title: "Name" } });
        assert.equal(field.tagName, "INPUT", "no label wrapper");
        assert.equal(field.getAttribute("aria-label"), "Name");
        assert.equal(field.placeholder, "Name");
    });

    test(`a titled ${type} with a prompt outside a Form shows the prompt`, () => {
        const field = build({ type, id: 2, properties: { title: "Name", prompt: "Your name" } });
        assert.equal(field.tagName, "INPUT");
        assert.equal(field.getAttribute("aria-label"), "Name");
        assert.equal(field.placeholder, "Your name");
    });

    test(`a titled ${type} nested in a stack in a Form keeps its label`, () => {
        const form = build({ type: "Form", id: 1, children: [
            { type: "HStack", id: 3, children: [{ type, id: 2, properties: { title: "Name" } }] }] });
        const field = form.children[0].children[0];
        assert.ok(field.classList.contains("aui-labeled-field"));
        assert.equal(field.children[0].textContent, "Name");
        assert.ok(!field.children[1].placeholder, "a labeled field takes no placeholder from its title");
    });
}

test("a sheet opened from a control in a Form is in no Form: its TextField shows no label", () => {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject({ type: "Form", id: 1, children: [{ type: "Button", id: 2,
        properties: { title: "Edit" }, sheet: { type: "TextField", id: 3, properties: { title: "Name" } } }] }, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const form = buildElementView(element, ctx);
    model.rootNode = form;
    // The DOM stub has no showModal: give the dialogs one.
    const create = document.createElement.bind(document);
    document.createElement = (tag) => { const node = create(tag); if (tag === "dialog") node.showModal = () => {}; return node; };
    form.children[0].fire("click");
    const sheet = form.children.find((child) => child.tagName === "DIALOG");
    assert.ok(sheet, "the sheet is appended to the root view");
    const field = sheet.children[0];
    assert.equal(field.tagName, "INPUT", "no label wrapper");
    assert.equal(field.placeholder, "Name");
});

test("a titled TextField the host inserts in a Form keeps its label, in a stack shows none", async () => {
    const { Window, Application } = await import("../src/ActionUI.js");
    const { makeElement } = await import("./dom-stub.mjs");
    const findByDataId = (node, id) => {
        if (node?.dataset?.auiId === String(id)) return node;
        for (const child of node?.children ?? []) {
            const found = findByDataId(child, id);
            if (found) return found;
        }
        return null;
    };
    // Each container is its window's root: the test DOM's querySelector finds no deeper element to insert in.
    for (const root of [{ type: "Form", id: 1, children: [] }, { type: "HStack", id: 1, children: [] }]) {
        const win = Window.fromJSON(root, undefined, makeLogger());
        const mount = makeElement();
        new Application({ name: "T" }).presentWindow(win, mount);
        win.insertElement(1, { type: "TextField", id: 2, properties: { title: "Name" } });
        const field = findByDataId(mount, 2);
        if (root.type === "Form") {
            assert.ok(field.classList.contains("aui-labeled-field"), "in a Form: a label");
        } else {
            assert.equal(field.tagName, "INPUT", "outside a Form: no label");
            assert.equal(field.placeholder, "Name");
        }
    }
});
