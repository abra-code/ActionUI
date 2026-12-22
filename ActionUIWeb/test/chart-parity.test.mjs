// Parses every chart fixture in ChartParity/fixtures with the web's port of the chart description and compares the
// result with what the Swift code recorded in ChartParity/expected (ChartParity/README.md): the cleaned description and
// the warnings. The web counterpart of the Android library's ChartParityTest.kt.

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { installDom, makeLogger } from "./dom-stub.mjs";

const corpus = new URL("../../ChartParity/", import.meta.url);
const read = (folder, name) => JSON.parse(readFileSync(new URL(`${folder}/${name}`, corpus), "utf8"));
const names = readdirSync(new URL("fixtures/", corpus)).filter((name) => name.endsWith(".json")).sort();

let parseDescription;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers the elements an annotation may hold
    ({ parseDescription } = await import("../src/Helpers/Chart/ChartDescription.js"));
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
}
