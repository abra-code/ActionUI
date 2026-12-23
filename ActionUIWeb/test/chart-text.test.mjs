// Tests for how a chart writes numbers and dates (Helpers/Chart/ChartText.js), in given locales and in UTC.

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { installDom } from "./dom-stub.mjs";

let makeTextMeasure, metrics, german, at;

before(async () => {
    installDom();
    const text = await import("../src/Helpers/Chart/ChartText.js");
    const { dateFromEpochSeconds } = await import("../src/Helpers/Chart/ChartCalendar.js");
    makeTextMeasure = text.makeTextMeasure;
    const measure = makeTextMeasure("10px sans-serif", 10);
    metrics = text.makeTextMetrics(measure, "UTC", "en-US");
    german = text.makeTextMetrics(measure, "UTC", "de-DE");
    at = (iso) => dateFromEpochSeconds(Date.parse(iso) / 1000);
});

// Intl puts a narrow no-break space before AM and PM.
const plain = (text) => text.replace(/[\u00a0\u202f]/g, " ");

test("without a canvas a text has an estimated size", () => {
    assert.deepEqual(makeTextMeasure("10px sans-serif", 10).size("1234"), { width: 24, height: 12 });
});

test("tick numbers have the digits asked for, grouped by the locale", () => {
    assert.equal(metrics.number(1250, 0), "1,250");
    assert.equal(metrics.number(0.5, 2), "0.50");
    assert.equal(german.number(1250.5, 1), "1.250,5");
    assert.equal(metrics.number(Number.NaN, 0), "");
});

test("a formatted number takes its fraction lengths, a percent none and a decimal two without them", () => {
    const none = { minFraction: null, maxFraction: null };
    assert.equal(metrics.formatted(2.5, { kind: "integer" }), "2"); // half to even
    assert.equal(metrics.formatted(3.5, { kind: "integer" }), "4");
    assert.equal(metrics.formatted(1.5, { kind: "decimal", ...none }), "1.50");
    assert.equal(metrics.formatted(1.5, { kind: "decimal", minFraction: null, maxFraction: 3 }), "1.5");
    assert.equal(metrics.formatted(0.256, { kind: "percent", ...none }), "26%");
    assert.equal(metrics.formatted(9.5, { kind: "currency", code: "USD", ...none }), "$9.50");
    assert.equal(metrics.formatted(9.5, { kind: "currency", code: "dollars", ...none }), "dollars 9.50");
    assert.equal(metrics.formatted(1, { kind: "decimal", minFraction: 99, maxFraction: 99 }), "1.000000000000000");
});

test("dates follow the skeleton and the locale", () => {
    const date = at("2024-07-16T15:05:09Z");
    assert.equal(metrics.date(date, "MMMd"), "Jul 16");
    assert.equal(metrics.date(date, "yMMMd"), "Jul 16, 2024");
    assert.equal(german.date(date, "yMMMd"), "16. Juli 2024");
    assert.equal(metrics.date(date, "yMMMMEEEEd"), "Tuesday, July 16, 2024");
    assert.equal(plain(metrics.date(date, "j")), "3 PM");
    assert.equal(plain(metrics.date(date, "jms")), "3:05:09 PM");
    assert.equal(metrics.date(date, "mm"), "05");
    assert.equal(metrics.date(date, "EEEEEE"), "Tue"); // Intl has no two-letter weekday
    assert.equal(metrics.date(1e300, "y"), "");
});

test("a quarter is written before the other fields", () => {
    const date = at("2024-07-16T15:05:09Z");
    assert.equal(metrics.date(date, "Q"), "3");
    assert.equal(metrics.date(date, "QQ"), "03");
    assert.equal(metrics.date(date, "yQQQ"), "Q3 2024");
});
