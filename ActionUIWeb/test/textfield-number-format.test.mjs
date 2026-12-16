// Tests for a TextField with a number format, as SwiftUI value:format: edits a number: it shows its value formatted,
// reads what was typed when the edit ends, keeps the number as text as its value ("5.0" as Swift writes a Double), and
// fires valueChangeActionID only when the edit ends with a new number.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, resolveNumberFormat, makeNumberFormatter;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
    ({ resolveNumberFormat, makeNumberFormatter } = await import("../src/Helpers/NumberFormat.js"));
});
beforeEach(() => installDom());

function build(properties) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const actions = [];
    model.dispatchAction = (actionID) => actions.push(actionID);
    const element = ActionUIElement.fromObject({ type: "TextField", id: 1, properties }, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const field = buildElementView(element, ctx);
    // The text shown for a number, in the locale the field uses.
    const shown = (number) => makeNumberFormatter(resolveNumberFormat(properties)).format(number);
    return { field, model, actions, shown };
}

const PRICE = { format: "currency", currencyCode: "USD", fractionLength: { min: 2, max: 2 }, value: 9.99, actionID: "done", valueChangeActionID: "changed" };

test("a formatted field shows its value formatted and keeps the number as its value", () => {
    const { field, model, shown } = build(PRICE);
    assert.equal(field.tagName, "INPUT");
    assert.equal(field.value, shown(9.99));
    assert.equal(model.getElementValue(1), "9.99");
    const rate = build({ format: "percent", value: 0.15 });
    assert.equal(rate.field.value, rate.shown(0.15));
    assert.equal(rate.model.getElementValue(1), "0.15");
    // With no value it starts from the text, else 0.
    assert.equal(build({ format: "integer", text: "7" }).model.getElementValue(1), "7");
    assert.equal(build({ format: "decimal" }).model.getElementValue(1), "0");
});

test("typing changes nothing until the edit ends; then the number typed becomes the value", () => {
    const { field, model, actions, shown } = build(PRICE);
    field.value = "5";
    field.fire("input");
    assert.equal(model.getElementValue(1), "9.99");
    assert.deepEqual(actions, []);
    field.fire("keydown", { key: "Enter" });
    assert.equal(model.getElementValue(1), "5.0");
    assert.equal(field.value, shown(5));
    assert.deepEqual(actions, ["changed", "done"]);
    // The same number again changes nothing; the edit still ends with the actionID.
    field.value = "5.00";
    field.fire("change");
    assert.deepEqual(actions, ["changed", "done", "done"]);
});

test("text with no number in it goes back to the last number", () => {
    const { field, model, actions, shown } = build(PRICE);
    field.value = "abc";
    field.fire("change");
    assert.equal(model.getElementValue(1), "9.99");
    assert.equal(field.value, shown(9.99));
    assert.deepEqual(actions, ["done"]);
});

test("an integer field drops the fraction, and a percent field reads a bare number as percent", () => {
    const quantity = build({ format: "integer", value: 10 });
    quantity.field.value = "3.7";
    quantity.field.fire("change");
    assert.equal(quantity.model.getElementValue(1), "3");
    const rate = build({ format: "percent", value: 0.15 });
    rate.field.value = "20";
    rate.field.fire("change");
    assert.equal(rate.model.getElementValue(1), "0.2");
    assert.equal(rate.field.value, rate.shown(0.2));
});

test("a value set by the host is shown formatted and notifies", () => {
    const { field, model, actions, shown } = build({ format: "percent", value: 0.15, valueChangeActionID: "changed" });
    model.setElementValue(1, 0, "0.5");
    assert.equal(model.getElementValue(1), "0.5");
    assert.equal(field.value, shown(0.5));
    assert.deepEqual(actions, ["changed"]);
});

test("a field with no format, or one it does not know, is a text field", () => {
    for (const format of [undefined, "date"]) {
        const { field, model, actions } = build({ format, text: "abc", value: 3, valueChangeActionID: "changed" });
        assert.equal(field.value, "abc");
        field.value = "abcd";
        field.fire("input");
        assert.equal(model.getElementValue(1), "abcd");
        assert.deepEqual(actions, ["changed"]);
    }
});

test("a formatted field is one line whatever its axis, as on Apple", () => {
    const { field, shown } = build({ format: "decimal", value: 2.5, axis: "vertical", lineLimit: 3 });
    assert.equal(field.tagName, "INPUT");
    assert.equal(field.value, shown(2.5));
});

test("ending an edit that left the text as it was keeps the number, even where the text is rounded", () => {
    const { field, model, actions } = build({ format: "decimal", value: 3.14159265, actionID: "done", valueChangeActionID: "changed" });
    field.fire("keydown", { key: "Enter" });
    assert.equal(model.getElementValue(1), "3.14159265");
    assert.deepEqual(actions, ["done"]);
});
