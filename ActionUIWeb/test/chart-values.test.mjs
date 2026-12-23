// Tests for the number and text rules a chart description is read by (Helpers/Chart/ChartJSON.js, ChartMath.js): Swift's.

import { test } from "node:test";
import assert from "node:assert/strict";
import * as json from "../src/Helpers/Chart/ChartJSON.js";
import * as math from "../src/Helpers/Chart/ChartMath.js";

test("numbers are written as Swift's String(Double) writes them", () => {
    const cases = [[1, "1.0"], [-2.5, "-2.5"], [0.0001, "0.0001"], [0.00001, "1e-05"], [1.25e-7, "1.25e-07"], [1e15, "1000000000000000.0"],
        [1e16, "1e+16"], [1.5e300, "1.5e+300"], [12345678.5, "12345678.5"], [-0, "-0.0"], [0.1 + 0.2, "0.30000000000000004"], [NaN, "nan"], [-Infinity, "-inf"]];
    for (const [value, text] of cases) assert.equal(json.shortest(value), text);
});

test("numbers are read as Swift's Double(String) and Int(String) read them", () => {
    const doubles = [["1.", 1], [".5", 0.5], ["+1e3", 1000], ["0x1.8p1", 3], ["-0x10", -16], ["INF", Infinity], ["-infinity", -Infinity], ["", null], ["1,5", null],
        [" 1", null], ["0x", null], ["1e", null], ["--1", null], ["+-inf", null]];
    for (const [text, value] of doubles) assert.equal(json.parseDouble(text), value, `"${text}"`);
    assert.ok(Number.isNaN(json.parseDouble("NaN")));
    const integers = [["+7", 7], ["-007", -7], ["1.0", null], ["9223372036854775807", 2 ** 63], ["9223372036854775808", null], ["-9223372036854775808", -(2 ** 63)], ["", null]];
    for (const [text, value] of integers) assert.equal(json.parseInteger(text), value, `"${text}"`);
});

test("rounding, max, min and the remainder are Swift's", () => {
    assert.deepEqual([0.5, -0.5, 2.5, -2.4, 0.49999999999999994].map(math.swiftRounded).map((x) => x + 0), [1, -1, 3, -2, 0]);
    assert.equal(math.swiftMax(1, NaN), 1);
    assert.equal(math.swiftMin(3, 2, 5), 2);
    assert.deepEqual([[5, 3], [4, 8], [12, 8], [-5, 3], [7, 2]].map(([x, y]) => math.ieeeRemainder(x, y)), [-1, 4, -4, 1, -1]);
});
