// Tests for a chart's rows read as values (Helpers/Chart/ChartTypedColumns.js) and for its scales and ticks (ChartScales.js),
// with the cases measured from Swift Charts on macOS 27.

import { test } from "node:test";
import assert from "node:assert/strict";
import { ChartCalendar, dateFromEpochSeconds, setCalendar } from "../src/Helpers/Chart/ChartCalendar.js";
import { ChartAxisScale, axisStride, dateSkeleton, dateStride, fractionDigitsOfStep, fractionDigitsOfValues, insideTicks, multiples, powersOfTen,
    strideDates, symmetricLogTicks, transformOf, widenedTicks } from "../src/Helpers/Chart/ChartScales.js";
import { parseCell } from "../src/Helpers/Chart/ChartTypedColumns.js";

setCalendar(new ChartCalendar("UTC", 1));
const at = (text) => dateFromEpochSeconds(Date.parse(text) / 1000);

test("a cell is read as its column's type, spaces around it left out", () => {
    assert.deepEqual(parseCell("\u00a0 12.5\t", "number"), { type: "number", value: 12.5 });
    assert.equal(parseCell("12.5\n", "number"), null, "a line break is no space");
    assert.equal(parseCell("12.5", "integer"), null);
    assert.deepEqual(parseCell("2026-07-16T10:00Z", "date"), { type: "date", value: at("2026-07-16T10:00:00Z") });
});

test("an automatic domain widens to whole steps, and an explicit one keeps the ticks inside it", () => {
    assert.deepEqual(widenedTicks(0, 21), { lo: 0, hi: 30, step: 10, ticks: [0, 10, 20, 30] });
    assert.deepEqual(insideTicks(3, 21), { step: 5, ticks: [5, 10, 15, 20] });
});

test("a stride of numbers draws at most 1000 marks", () => {
    assert.deepEqual(multiples(5, 3, 21), [5, 10, 15, 20]);
    assert.deepEqual(multiples(0.001, 0, 1000), []);
});

test("an axis's labels share their decimals", () => {
    assert.deepEqual([10, 1, 0.5, 0.25, 0.001].map(fractionDigitsOfStep), [0, 0, 1, 1, 3]);
    assert.equal(fractionDigitsOfValues([0.5, 1.25]), 2);
    assert.equal(fractionDigitsOfValues([1, 2]), 0);
});

test("log scales tick at powers of ten", () => {
    assert.deepEqual(powersOfTen(0.5, 200), [1, 10, 100]);
    assert.deepEqual(symmetricLogTicks(0, 2, true).ticks, [10]);
    assert.deepEqual(symmetricLogTicks(-5, 5, true).ticks, [-10, 0, 10]);
    assert.deepEqual(symmetricLogTicks(2, 3, true).ticks, [1, 10]);
});

test("a date axis strides by calendar units", () => {
    assert.deepEqual(axisStride(at("2026-08-03T00:00:00Z"), at("2026-08-08T00:00:00Z")), { unit: "day", count: 2 });
    assert.deepEqual(dateStride(at("2026-01-01T00:00:00Z"), at("2026-12-31T00:00:00Z"), 5), { unit: "month", count: 3 });
    assert.deepEqual(strideDates(at("2026-01-15T00:00:00Z"), at("2026-04-01T00:00:00Z"), { unit: "month", count: 1 }),
        ["2026-02-01", "2026-03-01", "2026-04-01"].map((day) => at(`${day}T00:00:00Z`)));
});

test("a date format asks for its fields", () => {
    assert.equal(dateSkeleton({ kind: "fields", fields: ["month.abbreviated", "day.defaultDigits"] }), "MMMd");
    assert.equal(dateSkeleton({ kind: "styles", date: "abbreviated", time: "omitted" }), "yMMMd");
    assert.equal(dateSkeleton({ kind: "styles", date: "omitted", time: "omitted" }), "yMdjm");
});

test("a scale places a value, and reads the value back from its place", () => {
    const linear = new ChartAxisScale({ kind: "numbers", lo: 0, hi: 10, start: 200, end: 0 });
    assert.equal(linear.place({ type: "number", value: 2.5 }), 150);
    assert.equal(linear.valueAt(150, "number").value, 2.5);
    assert.deepEqual(linear.valueAt(149, "integer"), { type: "integer", value: 3 });
    const log = linear.with({ lo: 1, hi: 100, transform: transformOf({ kind: "log" }) });
    assert.ok(Math.abs(log.place({ type: "number", value: 10 }) - 100) < 1e-9);
    assert.equal(log.place({ type: "number", value: 0 }), null, "no place on a log scale");
    const bands = new ChartAxisScale({ kind: "bands", names: new Map([["A", 0], ["B", 1]]), start: 0, end: 100 });
    assert.equal(bands.place({ type: "string", value: "B" }), 75);
    assert.equal(bands.place({ type: "string", value: "C" }), null);
    assert.equal(bands.valueAt(1000, "string").value, "B", "the nearest past an end");
    const dates = new ChartAxisScale({ kind: "dates", lo: at("2026-08-01T00:00:00Z"), hi: at("2026-08-03T00:00:00Z"), start: 0, end: 200 });
    assert.equal(dates.place({ type: "date", value: at("2026-08-01T00:00:00Z") }, "day"), 50, "the middle of its bin");
});
