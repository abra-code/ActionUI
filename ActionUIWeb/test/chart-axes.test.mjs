// Tests for how a chart's bars stack (Helpers/Chart/ChartLayoutStacks.js) and what its axes cover (ChartLayoutAxes.js).

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let chart;

before(async () => {
    installDom();
    await import("../src/ActionUI.js");
    const names = ["Description", "LayoutAxes", "LayoutStacks", "MarkInstances"];
    chart = Object.assign({}, ...await Promise.all(names.map((name) => import(`../src/Helpers/Chart/Chart${name}.js`))));
});

const metrics = { size: (text) => ({ width: text.length * 6, height: 13 }), number: (value, digits) => value.toFixed(digits) };
const read = (description, rows) => {
    const { spec } = chart.parseDescription(description, makeLogger());
    return { spec, instances: chart.resolveMarks(spec, rows).instances };
};
const bar = (stacking) => ({ content: [{ type: "ForEach", content: [{ type: "BarMark", x: { label: "x", value: "$1" }, y: { label: "y", value: "$2", type: "number" },
    ...(stacking && { stacking }) }] }] });
const spans = (stacking, rows) => [...chart.stacksOf(read(bar(stacking), rows).instances).values()].map(({ low, high }) => [low, high]);

test("bars at one place stack in row order, out from 0 on each side", () => {
    assert.deepEqual(spans(undefined, [["A", "3"], ["A", "2"], ["B", "4"], ["A", "-1"]]), [[0, 3], [3, 5], [0, 4], [0, -1]]);
    assert.deepEqual(spans("normalized", [["A", "3"], ["A", "1"]]), [[0, 75], [75, 100]]);
    assert.deepEqual(spans("center", [["A", "3"], ["A", "1"]]), [[-2, 1], [1, 2]]);
});

test("an axis covers its values, from 0 under bars, widened to whole steps", () => {
    const { spec, instances } = read(bar(), [["A", "12"], ["B", "21"]]);
    const { x, y } = chart.extentsOf(instances, chart.stacksOf(instances));
    const yAxis = chart.makeAxis(y, spec.y, metrics);
    assert.deepEqual([yAxis.scale.kind, yAxis.scale.lo, yAxis.scale.hi], ["numbers", 0, 30]);
    assert.deepEqual([...chart.makeAxis(x, spec.x, metrics).scale.names.keys()], ["A", "B"]);
});

test("a hidden axis draws no marks, and an automatic one Swift's default", () => {
    assert.deepEqual(chart.axisMarksOf({ visibility: "hidden", marks: null }), []);
    assert.equal(chart.axisMarksOf({ visibility: "automatic", marks: null }).length, 1);
});
