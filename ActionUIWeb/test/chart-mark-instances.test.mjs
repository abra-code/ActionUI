// Tests for a chart's marks read over its rows (Helpers/Chart/ChartMarkInstances.js).

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let resolveMarks, parseDescription;

before(async () => {
    installDom();
    await import("../src/ActionUI.js");
    ({ resolveMarks } = await import("../src/Helpers/Chart/ChartMarkInstances.js"));
    ({ parseDescription } = await import("../src/Helpers/Chart/ChartDescription.js"));
});

const plotted = (label, value, type) => ({ label, value, ...(type && { type }) });
const resolve = (description, rows, selection) => resolveMarks(parseDescription(description, makeLogger()).spec, rows, selection);
const columns = [{ name: "x", type: "number" }, { name: "y", type: "number" }];
const point = { type: "PointMark", x: plotted("X", "$x"), y: plotted("Y", "$y") };

test("a ForEach draws its marks once per row, and a mark outside it once", () => {
    const { instances } = resolve({ columns, content: [{ type: "ForEach", content: [point] }, { type: "RuleMark", y: plotted("Goal", 5) }] }, [["1", "2"], ["3", "4"]]);
    assert.deepEqual(instances.map(({ mark, row }) => [mark.kind, row]), [["PointMark", 0], ["PointMark", 1], ["RuleMark", null]]);
    assert.deepEqual(instances[1].values.y, { type: "number", value: 4 });
});

test("a row with a cell that does not parse is skipped whole, and the first such cell is told", () => {
    const marks = resolve({ columns, content: [{ type: "ForEach", content: [point] }] }, [["1", "2"], ["3", "high"], ["x", "4"], ["5", "6"]]);
    assert.equal(marks.instances.length, 2);
    assert.equal(marks.skippedRows, 2);
    assert.deepEqual(marks.firstSkip, { row: 1, column: 1, type: "number", inlineData: false });
});

test("a mark that reads the selection is drawn while there is one, on a category the chart plots", () => {
    const bar = { type: "BarMark", x: plotted("Day", "$1"), y: plotted("Y", 1) };
    const rule = { type: "RuleMark", x: plotted("Selected", "$selection") };
    const description = { chartXSelection: "value", content: [{ type: "ForEach", content: [bar] }, rule] };
    const count = (value) => resolve(description, [["Mon"], ["Tue"]],
        { x: value && { kind: "value", scalar: { type: "string", value } }, y: null, angle: null, row: null }).instances.length;
    assert.deepEqual([count(null), count("Tue"), count("Sun")], [2, 3, 2]);
});

test("the accessible name says what the marks say", () => {
    const labeled = { ...point, accessibilityLabel: "Day $x", accessibilityValue: "$y users" };
    const { accessibleName } = resolve({ columns, content: [{ type: "ForEach", content: [labeled] }] }, [["1", "20"], ["2", "30"]]);
    assert.match(accessibleName, /^Day 1.*20 users; Day 2.*30 users$/);
    assert.equal(resolve({ columns, content: [{ type: "ForEach", content: [point] }] }, [["1", "20"]]).accessibleName, null);
});
