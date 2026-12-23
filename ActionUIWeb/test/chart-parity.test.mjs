// Parses every chart fixture in ChartParity/fixtures with the web's port of the chart description and compares the
// result with what the Swift code recorded in ChartParity/expected (ChartParity/README.md): the cleaned description, the
// warnings, the geometry and the primitives, numbers within 0.001. The web counterpart of the Android library's
// ChartParityTest.kt.

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { installDom, makeLogger } from "./dom-stub.mjs";

const corpus = new URL("../../ChartParity/", import.meta.url);
const read = (folder, name) => JSON.parse(readFileSync(new URL(`${folder}/${name}`, corpus), "utf8"));
const names = readdirSync(new URL("fixtures/", corpus)).filter((name) => name.endsWith(".json")).sort();

let parseDescription;
let encoding;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers the elements an annotation may hold
    ({ parseDescription } = await import("../src/Helpers/Chart/ChartDescription.js"));
    encoding = await import("./chart-parity-encoding.mjs");
    const { ChartCalendar, setCalendar } = await import("../src/Helpers/Chart/ChartCalendar.js");
    setCalendar(new ChartCalendar("UTC", 1));
});

test("the corpus has fixtures", () => assert.ok(names.length > 0));

for (const name of names) {
    test(`${name}: the description is cleaned, with its warnings, as recorded`, () => {
        const expected = read("expected", name);
        const logger = makeLogger();
        const { cleaned } = parseDescription(read("fixtures", name).chart ?? {}, logger);
        assert.deepEqual(cleaned, expected.cleaned);
        assert.deepEqual(logger.messages.map(({ message }) => message).sort(), expected.warnings);
        // Cleaning is idempotent, and what it keeps has nothing to warn about.
        const again = makeLogger();
        assert.deepEqual(parseDescription(cleaned, again).cleaned, cleaned);
        assert.deepEqual(again.messages, []);
    });

    test(`${name}: the chart is laid out as recorded`, () => {
        const expected = read("expected", name);
        const fixture = read("fixtures", name);
        const { cleaned, spec } = parseDescription(fixture.chart ?? {}, makeLogger());
        const { geometry, primitives } = encoding.layOutFixture(fixture, cleaned, spec);
        const found = encoding.differences({ geometry: expected.geometry, primitives: expected.primitives }, { geometry, primitives });
        assert.equal(found.length, 0, found.slice(0, 5).join("; "));
    });
}

test("the fixed metrics round and pad as the corpus README says", () => {
    const { fixed, dateText, parityMetrics } = encoding;
    const texts = [[2.5, 0, "3"], [-2.5, 0, "-3"], [0.05, 2, "0.05"], [-0.0001, 2, "0.00"], [1250, 1, "1250.0"], [1.005, 2, "1.00"], [2e13, 6, "big"]];
    for (const [value, decimals, text] of texts) assert.equal(fixed(value, decimals), text);
    assert.equal(parityMetrics.formatted(0.25, { kind: "percent", minFraction: null, maxFraction: null }), "25%");
    assert.equal(dateText(-978307200, "MMMd"), "1970-01-01 00:00:00|MMMd");
    assert.equal(dateText(59.75, "j"), "2001-01-01 00:00:59|j");
    // The Gregorian calendar starts on October 15, 1582, the day after October 4.
    assert.equal(dateText(-141427 * 86400 - 978307200, "y"), "1582-10-15 00:00:00|y");
    assert.equal(dateText(-141428 * 86400 - 978307200, "y"), "1582-10-04 00:00:00|y");
});
