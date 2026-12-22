// Tests for reading marks and their modifiers (Helpers/Chart/ChartMarkParsing.js). The corpus (chart-parity.test.mjs) checks
// every key's cleaned JSON and warning; these name the rules.

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let marks;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers the elements an annotation may hold
    marks = await import("../src/Helpers/Chart/ChartMarkParsing.js");
});

// Entries outside a ForEach, or inside one: { entries, cleaned, warnings }.
function parse(content, insideForEach = false) {
    const cleaned = [];
    const logger = makeLogger();
    const entries = marks.parseEntries(content, insideForEach, [], cleaned, logger);
    return { entries, cleaned, warnings: logger.messages.map(({ message }) => message) };
}
const number = (value) => ({ label: "v", value });

test("a mark takes the arguments of one initializer", () => {
    const bar = parse([{ type: "BarMark", x: number(1), yStart: number(2), yEnd: number(3), width: 12 }]);
    assert.equal(bar.entries[0].mark.kind, "BarMark");
    assert.deepEqual(bar.warnings, []);
    const mixed = parse([{ type: "BarMark", x: number(1), yStart: number(2) }]);
    assert.deepEqual([mixed.entries, mixed.cleaned, mixed.warnings.length], [[], [], 1]);
});

test("a modifier with an invalid value is dropped with a warning, and the mark stays", () => {
    const { entries, cleaned, warnings } = parse([{ type: "PointMark", x: number(1), y: number(2), opacity: 0.5, symbol: "star" }]);
    assert.deepEqual(entries[0].mark.modifiers, [{ kind: "opacity", value: 0.5 }]);
    assert.ok(!("symbol" in cleaned[0]) && cleaned[0].opacity === 0.5);
    assert.equal(warnings.length, 1);
});

test("a dimension is points, a ratio or an inset", () => {
    assert.deepEqual(marks.parseDimension("automatic"), { kind: "automatic" });
    assert.deepEqual(marks.parseDimension(8), { kind: "fixed", value: 8 });
    assert.deepEqual(marks.parseDimension({ ratio: 0.6 }), { kind: "ratio", value: 0.6 });
    assert.equal(marks.parseDimension({ ratio: 0.6, inset: 2 }), null);
});

test("a stroke is taken only when all of its keys are valid", () => {
    assert.deepEqual(marks.parseStrokeStyle({ lineWidth: 2, dash: [4, 3] }),
        { lineWidth: 2, lineCap: "butt", lineJoin: "miter", miterLimit: 10, dash: [4, 3], dashPhase: 0 });
    for (const stroke of [{ lineWidth: "2" }, { lineCap: "flat" }, { width: 2 }, null]) assert.equal(marks.parseStrokeStyle(stroke), null);
});

test("an annotation holds an element, but no chart", () => {
    const annotated = (content) => parse([{ type: "RuleMark", y: number(1), annotation: { content } }]);
    const [modifier] = annotated({ type: "Text", properties: { text: "Goal" } }).entries[0].mark.modifiers;
    assert.deepEqual([modifier.spec.content.type, modifier.spec.readsRows], ["Text", false]);
    for (const content of [{ type: "Chart" }, { type: "VStack", children: [{ type: "Chart" }] }, { type: "Nothing" }, "Goal"]) {
        const { entries, warnings } = annotated(content);
        assert.deepEqual([entries[0].mark.modifiers, warnings.length], [[], 1]);
    }
});
