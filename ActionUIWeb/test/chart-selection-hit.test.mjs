// Tests for a place in a chart's plot read as a value (Helpers/Chart/ChartSelectionHit.js), as the pointer selects it.

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let chart; // the exports of the chart modules, in one object
let parityMetrics;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers the elements an annotation may hold
    const names = ["Description", "Layout", "MarkInstances", "Plottables", "SelectionHit"];
    chart = Object.assign({}, ...await Promise.all(names.map((name) => import(`../src/Helpers/Chart/Chart${name}.js`))));
    ({ parityMetrics } = await import("./chart-parity-encoding.mjs"));
});

const near = (actual, expected, message) => assert.ok(Math.abs(actual - expected) <= 1e-6, `${message ?? "value"}: ${actual}, not ${expected}`);

// A description laid out over its own data or `rows`: { primitives, geometry, marks }.
function layOut(description, rows) {
    const { cleaned, spec } = chart.parseDescription(description, makeLogger());
    const marks = chart.resolveMarks(spec, rows ?? chart.rowStrings(cleaned.data ?? []));
    return { ...chart.layOutChart(spec, marks, { width: 400, height: 300 }, parityMetrics), marks };
}

const plotted = (label, value, type) => ({ label, value, ...(type ? { type } : {}) });
const pointMark = { type: "PointMark", x: plotted("X", "$x"), y: plotted("Y", "$y") };
const xyColumns = [{ name: "x", type: "number" }, { name: "y", type: "number" }];
const xyRows = Array.from({ length: 101 }, (_, index) => [String(index), String(index % 10)]);
const points = { columns: xyColumns, content: [{ type: "ForEach", content: [pointMark] }] };

test("a place in the plot reads back as a value, a range in order, and an angle with its row", () => {
    const { geometry } = layOut(points, xyRows);
    const { plot, x, y } = geometry;
    const middle = { x: x.placeOfNumber(40), y: y.placeOfNumber(5) };
    near(chart.valueAtPoint(middle, "x", "number", geometry).value, 40);
    near(chart.valueAtPoint(middle, "y", "number", geometry).value, 5);
    assert.deepEqual(chart.valueAtPoint({ ...middle, x: middle.x + 0.4 }, "x", "integer", geometry), { type: "integer", value: 40 });
    assert.equal(chart.valueAtPoint({ x: plot.x - 1, y: middle.y }, "x", "number", geometry), null, "outside the plot");
    const range = chart.rangeBetweenPoints({ x: 1e6, y: 0 }, middle, "x", "number", geometry);
    near(range.start.value, 40, "dragged backward, still in order");
    near(range.end.value, 100, "held to the plot");

    const pie = layOut({ data: [["1"], ["3"]], content: [{ type: "ForEach", content: [{ type: "SectorMark", angle: plotted("v", "$1", "number") }] }] });
    const box = pie.geometry.plot;
    const center = { x: box.x + box.width / 2, y: box.y + box.height / 2 };
    const angleAt = (dx, dy) => chart.angleAtPoint({ x: center.x + dx, y: center.y + dy }, pie.marks.instances, "number", pie.geometry);
    near(angleAt(10, -10).angle, 0.5);
    assert.equal(angleAt(10, -10).row, 0);
    assert.equal(angleAt(-10, 0).row, 1);
    near(angleAt(-10, 0).angle, 3);
    assert.equal(angleAt(0, 0), null);
});

test("bands read back as the band under a place, the nearest past either end", () => {
    const { geometry } = layOut({ data: [["A"], ["B"]], content: [{ type: "ForEach", content: [{ type: "BarMark", x: plotted("n", "$1"), y: plotted("v", 1) }] }] });
    const { x } = geometry;
    assert.equal(x.valueAt(x.start + x.bandWidth * 1.2, "string").value, "B");
    assert.equal(x.valueAt(-1000, "string").value, "A");
    assert.equal(x.valueAt(1000, "string").value, "B");
});
