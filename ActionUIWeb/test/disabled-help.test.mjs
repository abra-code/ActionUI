// Tests for the help of a disabled view: spoken after the hint (Helpers/AccessibilityModifier.js), and shown as a tooltip
// although the view takes no pointer (Helpers/DisabledHelp.js).

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeElement, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, applyElementProperty, lendHelp, logger;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
    ({ applyElementProperty } = await import("../src/Common/ModifierResolver.js"));
    ({ lendHelp } = await import("../src/Helpers/DisabledHelp.js"));
});
beforeEach(() => { installDom(); logger = makeLogger(); });

function build(raw) {
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(ActionUIElement.fromObject(raw, logger), ctx);
}
function all(node, test, found = []) {
    if (test(node)) found.push(node);
    for (const child of node?.children ?? []) all(child, test, found);
    return found;
}
const byTag = (root, tag) => all(root, (node) => node?.tagName === tag);
const description = (node) => node.getAttribute("aria-description") ?? null;
const set = (node, name, value) => applyElementProperty(node, name, value, logger);

test("a disabled Button says its hint, then why it is disabled", () => {
    const node = build({ type: "Button", id: 1, properties: { title: "Send", accessibilityHint: "Sends the form", help: "Fill in a name first", disabled: true } });
    const button = byTag(node, "BUTTON")[0];
    assert.equal(description(button), "Sends the form. Fill in a name first");
    set(node, "disabled", false);
    assert.equal(description(button), "Sends the form", "an enabled one says the hint alone");
    set(node, "help", "Sends it now");
    assert.equal(description(button), "Sends the form");
    set(node, "disabled", true);
    assert.equal(description(button), "Sends the form. Sends it now");
    set(node, "help", null);
    assert.equal(description(button), "Sends the form");
});

test("a sentence that ends keeps its own mark, and the same text is said once", () => {
    const say = (hint, help) => description(byTag(build({ type: "Button", properties: { title: "A", accessibilityHint: hint, help, disabled: true } }), "BUTTON")[0]);
    assert.equal(say("Sends it.", "Not now"), "Sends it. Not now");
    assert.equal(say("Not now", "Not now"), "Not now");
});

test("a disabled field says its help on the field", () => {
    const form = build({ type: "Form", children: [{ type: "TextField", id: 1, properties: { title: "Name", help: "Your role cannot change this", disabled: true } }] });
    const node = all(form, (each) => each?.dataset?.auiId === "1")[0];
    const field = byTag(node, "INPUT")[0];
    assert.equal(description(field), "Your role cannot change this");
    set(node, "disabled", false);
    assert.equal(description(field), null);
});

test("a disabled plain view with a help gets no role from it", () => {
    const node = build({ type: "Text", id: 1, properties: { text: "Hello", help: "Not now", disabled: true } });
    assert.ok(!node.getAttribute("role"));
});

function box(title, left, top, right, bottom) {
    const node = makeElement();
    if (title !== undefined) node.setAttribute("title", title);
    node.getBoundingClientRect = () => ({ left, top, right, bottom });
    return node;
}
// What is under the pointer, in a page with these disabled views on top of it; a view with covered = true is under it.
function around(title, ...views) {
    const node = box(title, 0, 0, 100, 100);
    node.ownerDocument = {
        querySelectorAll: () => views,
        elementFromPoint: () => views.findLast((view) => view.style.pointerEvents === "auto" && !view.covered) ?? node,
    };
    for (const view of views) view.ownerDocument = node.ownerDocument;
    node.removeAttribute = (name) => { if (name === "title") node.setAttribute("title", null); };
    if (title === undefined) node.setAttribute("title", null);
    return node;
}

test("the view under the pointer is lent the help of the disabled view that is there", () => {
    const form = around(undefined, box("Why", 10, 10, 50, 30));
    lendHelp(form, 20, 20);
    assert.equal(form.getAttribute("title"), "Why");
    lendHelp(form, 21, 20);
    assert.equal(form.getAttribute("title"), "Why");
    lendHelp(form, 60, 20);
    assert.equal(form.getAttribute("title"), null, "taken back beside it");
    lendHelp(form, 20, 20);
    const other = around(undefined);
    lendHelp(other, 5, 5);
    assert.equal(form.getAttribute("title"), null, "taken back when the pointer leaves");
    assert.equal(other.getAttribute("title"), null);
});

test("a help of its own comes back, and one set meanwhile stays", () => {
    const form = around("The form", box("Why", 10, 10, 50, 30), box("Other", 60, 10, 90, 30));
    lendHelp(form, 20, 20);
    assert.equal(form.getAttribute("title"), "Why");
    lendHelp(form, 70, 20);
    assert.equal(form.getAttribute("title"), "Other");
    lendHelp(form, 5, 90);
    assert.equal(form.getAttribute("title"), "The form");
    lendHelp(form, 20, 20);
    form.setAttribute("title", "New");
    lendHelp(form, 5, 90);
    assert.equal(form.getAttribute("title"), "New");
});

test("the innermost view is taken, and a covered one is not", () => {
    const outer = box("Outer", 0, 0, 60, 60);
    const inner = box("Inner", 10, 10, 50, 30);
    const page = around(undefined, outer, inner);
    lendHelp(page, 20, 20);
    assert.equal(page.getAttribute("title"), "Inner");
    lendHelp(page, 5, 5);
    assert.equal(page.getAttribute("title"), "Outer");
    lendHelp(page, 90, 90);
    inner.covered = true;
    lendHelp(page, 20, 20);
    assert.equal(page.getAttribute("title"), "Outer");
    assert.ok(!inner.style.pointerEvents, "it takes no pointer afterwards");
    lendHelp(page, 90, 90);
});
