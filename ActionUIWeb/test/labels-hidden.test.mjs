// Tests for labelsHidden on the Toggle, Stepper and ProgressView of the web renderer, as SwiftUI hides them (an
// environment value: the view's own labels and those of every view inside it): the title is not shown and still
// names the control. The Form, Picker, TextField and LabeledContent cases are in form-columns.test.mjs.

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

const texts = (node) => [...node.children].map((child) => child.textContent ?? "");

test("a Toggle with hidden labels shows no title and is named by it", () => {
    for (const style of ["switch", "checkbox"]) {
        const toggle = build({ type: "Toggle", id: 2, properties: { title: "Wi-Fi", style, labelsHidden: true } });
        assert.ok(!texts(toggle).includes("Wi-Fi"), `${style}: no title shown`);
        const input = [...toggle.children].find((child) => child.tagName === "INPUT");
        assert.equal(input.getAttribute("aria-label"), "Wi-Fi");
    }
    const shown = build({ type: "Toggle", id: 2, properties: { title: "Wi-Fi" } });
    assert.ok(texts(shown).includes("Wi-Fi"), "without labelsHidden the title shows");
});

test("a Stepper with hidden labels hides its label and is named by it", () => {
    const stepper = build({ type: "Stepper", id: 2, properties: { label: "Count", value: 1, labelsHidden: true } });
    const label = stepper.children[0];
    assert.equal(label.style.display, "none");
    assert.equal(stepper.getAttribute("role"), "group");
    assert.equal(stepper.getAttribute("aria-label"), "Count");
});

test("a ProgressView with hidden labels is the bare bar, named by its title", () => {
    const bar = build({ type: "ProgressView", id: 2, properties: { title: "Loading", value: 0.5, labelsHidden: true } });
    assert.equal(bar.tagName, "PROGRESS", "the size of an untitled bar");
    assert.equal(bar.getAttribute("aria-label"), "Loading");
});

test("labelsHidden on a stack reaches the controls inside it, not its siblings", () => {
    const root = build({ type: "VStack", id: 1, children: [
        { type: "VStack", id: 2, properties: { labelsHidden: true }, children: [{ type: "Toggle", id: 3, properties: { title: "Inside" } }] },
        { type: "Toggle", id: 4, properties: { title: "Beside" } },
    ] });
    const inside = root.children[0].children[0];
    const beside = root.children[1];
    assert.ok(!texts(inside).includes("Inside"));
    assert.ok(texts(beside).includes("Beside"));
});

test("a hidden Stepper label still names the stepper after a step", () => {
    const stepper = build({ type: "Stepper", id: 2, properties: { labelFormat: "Count: %d", value: 1, labelsHidden: true } });
    assert.equal(stepper.getAttribute("aria-label"), "Count: 1");
    const plus = stepper.children[1].children[1];
    plus.fire("click");
    assert.equal(stepper.getAttribute("aria-label"), "Count: 2");
    assert.equal(stepper.children[0].style.display, "none");
    const unnamed = build({ type: "Stepper", id: 3, properties: { value: 1, labelsHidden: true } });
    assert.equal(unnamed.getAttribute("role"), null, "no unnamed group");
});

