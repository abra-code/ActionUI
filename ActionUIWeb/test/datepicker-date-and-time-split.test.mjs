// Tests for the dateAndTime DatePicker on a phone (src/Views/DatePicker.js buildSplit, theme.css): a date input and a
// time input beside the datetime-local one, as iOS 27.2 draws a date capsule and a time capsule (the DatePicker demo:
// "Jun 27, 2026" 120 wide and "2:15 PM" 83.7, 6.67 apart), where macOS draws one field. The CSS shows one form or the
// other by the size class; the three inputs stay in step and the datetime-local one holds the value.

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement;
before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});

const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");

function build(properties, ctxExtra = {}) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const actions = [];
    model.dispatchAction = (actionID) => actions.push(actionID);
    const element = ActionUIElement.fromObject({ type: "DatePicker", id: 1, properties }, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx), ...ctxExtra };
    return { view: buildElementView(element, ctx), model, actions };
}

function all(node, test, found = []) {
    if (test(node)) found.push(node);
    for (const child of node.children ?? []) all(child, test, found);
    return found;
}
const inputs = (view) => all(view, (n) => n.tagName === "INPUT");

test("dateAndTime holds the joined field and a date and a time input in step with it", () => {
    const { view } = build({ title: "When", displayedComponents: "dateAndTime", selectedDate: "2026-06-27T14:15:00" });
    const [joined, date, time] = inputs(view);
    assert.equal(joined.type, "datetime-local");
    assert.ok(joined.classList.contains("aui-datepicker-joined"));
    assert.equal(date.type, "date");
    assert.equal(time.type, "time");
    assert.equal(date.value, "2026-06-27");
    assert.equal(time.value, "14:15");
    assert.equal(date.getAttribute("aria-label"), "When");
    assert.equal(time.getAttribute("aria-label"), "When");
    assert.ok(all(view, (n) => n.classList?.contains("aui-datepicker-split")).length === 1);
});

test("a change in either part is the value and runs the action; a value set by the host is shown silently", () => {
    const { view, model, actions } = build({ displayedComponents: "dateAndTime", selectedDate: "2026-06-27T14:15:00", valueChangeActionID: "dt" });
    const [joined, date, time] = inputs(view);
    date.value = "2026-07-01";
    date.fire("change");
    assert.equal(model.getElementValue(1), "2026-07-01T14:15:00");
    time.value = "09:05";
    time.fire("change");
    assert.equal(model.getElementValue(1), "2026-07-01T09:05:00");
    assert.deepEqual(actions, ["dt", "dt"]);
    model.setElementValue(1, 0, "2027-01-02T03:04:00");
    assert.equal(date.value, "2027-01-02");
    assert.equal(time.value, "03:04");
    assert.equal(actions.length, 2, "silent");
    joined.value = "2028-05-06T07:08";
    joined.fire("change");
    assert.equal(date.value, "2028-05-06");
    assert.equal(time.value, "07:08");
});

test("a cleared part shows the value again and runs nothing", () => {
    const { view, model, actions } = build({ displayedComponents: "dateAndTime", selectedDate: "2026-06-27T14:15:00", valueChangeActionID: "dt" });
    const [, date] = inputs(view);
    date.value = "";
    date.fire("change");
    assert.equal(date.value, "2026-06-27");
    assert.equal(model.getElementValue(1), "2026-06-27T14:15:00");
    assert.deepEqual(actions, []);
});

test("with no value (a host set one that does not parse) a part change still makes one, the other part at now", () => {
    const { view, model, actions } = build({ displayedComponents: "dateAndTime", valueChangeActionID: "dt" });
    const [joined, date, time] = inputs(view);
    model.setElementValue(1, 0, "not a date");
    assert.equal(joined.value, "");
    date.value = "2026-07-01";
    date.fire("change");
    assert.match(model.getElementValue(1), /^2026-07-01T\d{2}:\d{2}:00$/);
    assert.match(time.value, /^\d{2}:\d{2}$/);
    assert.deepEqual(actions, ["dt"]);
});

test("the date part takes the range's days", () => {
    const { view } = build({ displayedComponents: "dateAndTime", selectedDate: "2026-06-27T14:15:00", range: { start: "2026-01-01", end: "2026-12-31" } });
    const [, date] = inputs(view);
    assert.equal(date.min, "2026-01-01");
    assert.equal(date.max, "2026-12-31");
});

test("with labelsHidden the inputs are in one box; the other modes have no parts", () => {
    const hidden = build({ title: "When", displayedComponents: "dateAndTime" }, { labelsHidden: true }).view;
    assert.ok(hidden.classList.contains("aui-datepicker-both"));
    assert.equal(inputs(hidden).length, 3);
    for (const mode of ["date", "hourAndMinute"]) assert.equal(inputs(build({ displayedComponents: mode }).view).length, 1);
});

test("the desktop shows the joined field and a phone the two parts", () => {
    assert.match(css, /\n\.aui-datepicker-split \{ display: none; \}/);
    assert.match(css, /\n    \.aui-datepicker\.aui-datepicker-joined \{ display: none; \}\n/);
    // In a row too narrow for both parts the title wraps, then the time goes under the date: the time ran out of the row.
    assert.match(css, /\n    \.aui-datepicker-split \{ display: flex; flex-wrap: wrap; justify-content: flex-end; gap: 6\.67px; flex: 0 1 auto; \}/);
    const phone = css.indexOf(":where(.aui-size-compact) {\n    .aui-datepicker.aui-datepicker {");
    assert.ok(phone > 0 && css.indexOf(".aui-datepicker.aui-datepicker-joined { display: none; }") > phone);
});
