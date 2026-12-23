// Tests for the colors, symbols and line styles a chart gives its series (Helpers/Chart/ChartStyleMap.js).

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let ChartStyleMap, resolveMarks, parseDescription;

before(async () => {
    installDom();
    await import("../src/ActionUI.js");
    ({ ChartStyleMap } = await import("../src/Helpers/Chart/ChartStyleMap.js"));
    ({ resolveMarks } = await import("../src/Helpers/Chart/ChartMarkInstances.js"));
    ({ parseDescription } = await import("../src/Helpers/Chart/ChartDescription.js"));
});

// The ink of each row's point, colored by its first cell of `type`.
function inks(cells, type, extra = {}) {
    const value = { label: "Kind", value: "$1", type };
    const { spec } = parseDescription({ ...extra,
        content: [{ type: "ForEach", content: [{ type: "PointMark", x: { label: "x", value: 1 }, y: { label: "y", value: 1 }, foregroundStyle: { by: value } }] }] }, makeLogger());
    const marks = resolveMarks(spec, cells.map((cell) => [cell]));
    const styles = new ChartStyleMap(spec, marks);
    return marks.instances.map((instance) => styles.ink(instance));
}
const named = (...names) => names.map((name) => ({ kind: "color", color: { kind: "named", name } }));

test("series take Swift Charts' colors in the order they appear, and start again past the last", () => {
    assert.deepEqual(inks(["b", "a", "b"], "string"), named("blue", "green", "blue"));
    assert.deepEqual(inks([..."abcdefgh"], "string"), named("blue", "green", "orange", "purple", "red", "cyan", "yellow", "blue"));
});

test("a scale's domain and range give each name its color", () => {
    assert.deepEqual(inks(["b", "a"], "string", { chartForegroundStyleScale: { domain: ["a", "b"], range: ["pink", "teal"] } }), named("teal", "pink"));
});

test("numbers take a place along a gradient", () => {
    const [low, middle, high] = inks(["0", "5", "10"], "number", { chartForegroundStyleScale: { range: { gradient: ["yellow", "red"] } } });
    assert.deepEqual([low.at, middle.at, high.at], [0, 0.5, 1]);
    assert.deepEqual(middle.colors, [{ kind: "named", name: "yellow" }, { kind: "named", name: "red" }]);
});
