// Tests for reading AxisMarks (Helpers/Chart/ChartAxisMarksParsing.js). The corpus (chart-parity.test.mjs) checks every key's
// cleaned JSON and warning; these name the rules.

import { test } from "node:test";
import assert from "node:assert/strict";
import { makeLogger } from "./dom-stub.mjs";
import { parseAxisMarks } from "../src/Helpers/Chart/ChartAxisMarksParsing.js";

const parse = (items, axisType) => {
    const logger = makeLogger();
    return { ...parseAxisMarks(items, "chartXAxis", axisType, logger), warnings: logger.messages.map(({ message }) => message) };
};

test("marks without content draw Swift's default ones, and an empty content draws none", () => {
    assert.equal(parse([{ type: "AxisMarks" }], "number").marks[0].items, null);
    assert.deepEqual(parse([{ type: "AxisMarks", content: [] }], "number").marks[0].items, []);
});

test("a stride counts calendar units on a date axis and numbers on a number axis", () => {
    const values = (stride, axisType) => parse([{ type: "AxisMarks", values: { stride } }], axisType);
    assert.deepEqual(values({ by: "month" }, "date").warnings, []);
    assert.deepEqual(values({ by: 10 }, "number").warnings, []);
    assert.equal(values({ by: "month" }, "number").warnings.length, 1);
    assert.equal(values({ by: "quarter" }, "date").warnings.length, 1);
});

test("a format goes with its axis's type", () => {
    const format = (value, axisType) => parse([{ type: "AxisMarks", format: value }], axisType);
    assert.equal(format("percent", "number").marks[0].format.spec.kind, "percent");
    assert.equal(format({ date: "abbreviated", time: "omitted" }, "date").marks[0].format.kind, "date");
    assert.deepEqual([format("percent", "date").marks[0].format, format("percent", "date").warnings.length], [null, 1]);
});

test("an axis takes 4 marks", () => {
    const five = parse(Array.from({ length: 5 }, () => ({ type: "AxisMarks" })), "number");
    assert.equal(five.marks?.length ?? 0, 4);
    assert.equal(five.warnings.length, 1);
});
