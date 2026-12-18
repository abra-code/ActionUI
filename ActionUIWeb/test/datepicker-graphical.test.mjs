// Tests for the graphical DatePicker (DatePicker.js, Helpers/Calendar.js, theme.css): a month calendar drawn as macOS
// 27 draws it on a desktop and as iOS 27.2 draws it on a phone (the DatePicker demo, "Birthday").

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, calendarTest;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
    ({ __test__: calendarTest } = await import("../src/Helpers/Calendar.js"));
});
beforeEach(() => installDom());

const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");

function build(properties) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const actions = [];
    model.dispatchAction = (actionID) => actions.push(actionID);
    const element = ActionUIElement.fromObject({ type: "DatePicker", id: 1, properties: { displayStyle: "graphical", ...properties } }, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const view = buildElementView(element, ctx);
    return { view, model, actions };
}

function all(node, test, found = []) {
    if (test(node)) found.push(node);
    for (const child of node.children ?? []) all(child, test, found);
    return found;
}
const days = (view) => all(view, (n) => n.classList?.contains("aui-calendar-day"));
const inMonth = (view) => days(view).filter((b) => !b.classList.contains("aui-calendar-outside"));
const one = (view, cls) => all(view, (n) => n.classList?.contains(cls))[0];

test("a graphical DatePicker is a calendar of six weeks showing the month of the selected day", () => {
    const { view, model } = build({ title: "Birthday", selectedDate: "2000-01-01", valueChangeActionID: "picked" });
    assert.ok(view.classList.contains("aui-datepicker-graphical-field"));
    assert.equal(one(view, "aui-field-label").textContent, "Birthday");
    assert.equal(days(view).length, 42);
    const month = inMonth(view);
    assert.equal(month.length, 31);
    assert.equal(month[0].textContent, "1");
    assert.ok(month[0].classList.contains("aui-calendar-selected"));
    assert.equal(month[0].getAttribute("aria-pressed"), "true");
    assert.equal(month[0].tabIndex, 0, "the selected day takes the focus with Tab");
    assert.equal(model.getElementValue(1), "2000-01-01");
});

test("a picked day is the value and runs the action; a value set by the host is shown silently", () => {
    const { view, model, actions } = build({ selectedDate: "2000-01-01", valueChangeActionID: "picked" });
    inMonth(view)[14].fire("click");
    assert.equal(model.getElementValue(1), "2000-01-15");
    assert.deepEqual(actions, ["picked"]);
    assert.ok(inMonth(view)[14].classList.contains("aui-calendar-selected"));
    model.setElementValue(1, 0, "2024-02-29");
    assert.equal(model.getElementValue(1), "2024-02-29");
    assert.equal(inMonth(view).length, 29, "the month of the set day is shown");
    assert.ok(inMonth(view)[28].classList.contains("aui-calendar-selected"));
    assert.deepEqual(actions, ["picked"], "setting the value runs no action");
});

test("the arrows show the months around it, and the days outside the range cannot be picked", () => {
    const { view, model } = build({ selectedDate: "2024-07-16", range: { start: "2024-07-10", end: "2024-08-05" } });
    const previous = one(view, "aui-calendar-previous");
    const next = one(view, "aui-calendar-next");
    assert.ok(previous.disabled, "June is before the range");
    assert.ok(!next.disabled);
    assert.ok(inMonth(view)[8].disabled, "July 9");
    assert.ok(!inMonth(view)[9].disabled, "July 10");
    inMonth(view)[8].fire("click");
    assert.equal(model.getElementValue(1), "2024-07-16", "a day outside the range is not picked");
    next.fire("click");
    assert.equal(inMonth(view).length, 31);
    assert.ok(next.disabled, "September is after the range");
    assert.ok(inMonth(view)[5].disabled, "August 6");
    previous.fire("click");
    assert.ok(inMonth(view)[15].classList.contains("aui-calendar-selected"));
});

test("the arrow keys move the focus by day and week, into the month around it", () => {
    const { view } = build({ selectedDate: "2000-01-31" });
    const selected = one(view, "aui-calendar-selected");
    let event = selected.fire("keydown", { key: "ArrowRight" });
    assert.ok(event.defaultPrevented);
    assert.equal(document.activeElement.textContent, "1");
    assert.ok(!document.activeElement.classList.contains("aui-calendar-outside"), "February is shown");
    document.activeElement.fire("keydown", { key: "ArrowUp" });
    assert.equal(document.activeElement.textContent, "25", "a week back, in January");
    document.activeElement.fire("keydown", { key: "PageDown" });
    assert.equal(document.activeElement.textContent, "25", "the same day of the next month");
    event = document.activeElement.fire("keydown", { key: "a" });
    assert.ok(!event.defaultPrevented);
});

test("with a time the calendar has a time field under it; a time alone keeps the time field", () => {
    const { view, model } = build({ selectedDate: "2000-01-01T09:30:00", displayedComponents: "dateAndTime" });
    const time = all(view, (n) => n.tagName === "INPUT")[0];
    assert.equal(time.type, "time");
    assert.equal(time.value, "09:30");
    time.value = "18:05";
    time.fire("change");
    assert.equal(model.getElementValue(1), "2000-01-01T18:05:00");
    inMonth(view)[1].fire("click");
    assert.equal(model.getElementValue(1), "2000-01-02T18:05:00", "picking a day keeps the time");
    const timeOnly = build({ selectedDate: "09:30", displayedComponents: "hourAndMinute" }).view;
    assert.equal(days(timeOnly).length, 0);
    assert.equal(all(timeOnly, (n) => n.tagName === "INPUT")[0].type, "time");
});

test("hidden labels leave the calendar alone, named by its title", () => {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const element = ActionUIElement.fromObject({ type: "VStack", properties: { labelsHidden: true }, children: [
        { type: "DatePicker", id: 1, properties: { title: "Birthday", displayStyle: "graphical", selectedDate: "2000-01-01" } },
    ] }, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const view = buildElementView(element, ctx);
    assert.equal(all(view, (n) => n.classList?.contains("aui-field-label")).length, 0);
    assert.equal(one(view, "aui-calendar").getAttribute("aria-label"), "Birthday");
});

test("days count in whole days across a daylight saving change", () => {
    const { dayNumber, fromDayNumber } = calendarTest;
    assert.equal(dayNumber(2024, 3, 11) - dayNumber(2024, 3, 10), 1);
    assert.deepEqual(fromDayNumber(dayNumber(2024, 2, 29) + 1), { y: 2024, mo: 3, d: 1 });
});

test("the theme draws the desktop box and the phone calendar as measured", () => {
    assert.match(css, /\.aui-calendar \{\n\s+position: relative;\n\s+box-sizing: border-box;\n\s+flex: none;\n\s+width: 137\.5px;\n\s+height: 147\.5px;/);
    assert.match(css, /\.aui-calendar-days \{ display: grid; grid-template-columns: repeat\(7, 1fr\); grid-auto-rows: 18px; \}/);
    const phone = css.slice(css.indexOf("/* The graphical style on a phone"));
    assert.match(phone, /\.aui-calendar-days \{ grid-auto-rows: 46\.33px; \}/);
    assert.match(phone, /> \.aui-field-label \{ display: none; \}/);
    assert.match(phone, /&\.aui-calendar-outside \{ visibility: hidden; \}/);
    assert.match(phone, /\.aui-calendar-previous:dir\(rtl\)::before \{ transform: translateX\(-2px\) rotate\(-135deg\); \}/,
        "right to left the phone back arrow points right, not the desktop mirror of a corner");
});

test("a day in a range that starts mid-month takes the focus with Tab, not a disabled day", () => {
    const tabStop = (view) => days(view).filter((b) => b.tabIndex === 0);
    const before = build({ selectedDate: "2024-07-05", range: { start: "2024-07-10", end: "2024-09-30" } }).view;
    assert.deepEqual(tabStop(before).map((b) => [b.textContent, b.disabled]), [["10", false]], "the selected day is out of range");
    const { view } = build({ selectedDate: "2024-08-15", range: { start: "2024-07-10", end: "2024-09-30" } });
    one(view, "aui-calendar-previous").fire("click");
    assert.deepEqual(tabStop(view).map((b) => [b.textContent, b.disabled]), [["10", false]], "July starts before the range");
});

test("the arrow keys on a day in a selectable List row move the calendar focus, not the row selection", () => {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject({ type: "List", id: 5, properties: { actionID: "row" }, children: [
        { type: "Text", id: 6, properties: { text: "Row" } },
        { type: "DatePicker", id: 1, properties: { displayStyle: "graphical", selectedDate: "2000-01-12" } },
        { type: "Text", id: 7, properties: { text: "Row" } },
    ] }, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const view = buildElementView(element, ctx);
    const selectedBefore = model.getElementValue(5);
    one(view, "aui-calendar-selected").fire("keydown", { key: "ArrowDown" });
    assert.equal(document.activeElement.textContent, "19");
    assert.equal(model.getElementValue(5), selectedBefore, "the List selection stays");
});

test("a disabled graphical DatePicker keeps its days disabled when the host sets a value", () => {
    const { view, model } = build({ selectedDate: "2000-01-01", disabled: true });
    assert.ok(days(view).every((b) => b.disabled), "disabled when built");
    model.setElementValue(1, 0, "2000-03-01");
    assert.ok(days(view).every((b) => b.disabled), "still disabled after the month changes");
    assert.ok(one(view, "aui-calendar-next").disabled);
    model.findNode = () => view;
    model.setElementProperty(1, "disabled", false);
    assert.ok(days(view).every((b) => !b.disabled), "enabled again");
});

test("a click on a focused day of the month around it keeps the focus on that day", () => {
    const { view, model } = build({ selectedDate: "2000-01-15" });
    const february = days(view).find((b) => b.classList.contains("aui-calendar-outside") && b.textContent === "1");
    february.focus();
    february.fire("click");
    assert.equal(model.getElementValue(1), "2000-02-01");
    assert.equal(document.activeElement.textContent, "1");
    assert.ok(document.activeElement.classList.contains("aui-calendar-selected"));
});

test("a cleared time field shows the time of the value again", () => {
    const { view, model } = build({ selectedDate: "2000-01-01T09:30:00", displayedComponents: "dateAndTime" });
    const time = all(view, (n) => n.tagName === "INPUT")[0];
    time.value = "";
    time.fire("change");
    assert.equal(time.value, "09:30");
    assert.equal(model.getElementValue(1), "2000-01-01T09:30:00");
});

test("weekday names are told apart in two letters, else narrow; the month title is Gregorian", () => {
    const { weekdayLabels, monthTitles } = calendarTest;
    assert.deepEqual(weekdayLabels("en-US", 0).map((w) => w.short), ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"]);
    for (const lang of ["ar", "he"]) {
        const short = weekdayLabels(lang, 0).map((w) => w.short);
        assert.equal(new Set(short).size, 7, `${lang}: ${short.join(" ")}`);
    }
    assert.match(monthTitles("fa").short.format(new Date(Date.UTC(2000, 0, 1))), /2000|\u06f2\u06f0\u06f0\u06f0/u, "not the Persian year 1378");
});

test("the phone day padding and margin win over the desktop button reset", () => {
    assert.ok(/\.aui-calendar \{[^}]*& :where\(button\) \{/.test(css), "the button reset has no specificity");
    const day = css.slice(css.indexOf(".aui-calendar-day {"), css.indexOf(".aui-calendar-day {") + 300);
    assert.ok(!day.includes("!important"), "the desktop day padding is not important, so the phone rule takes it off");
});
