// The chart layout where the corpus (chart-parity.test.mjs) does not reach: descriptions an app may be handed that must lay out
// without an exception, scrolling, and annotations' bounds. After the Android library's ChartRobustnessTest,
// ChartScrollAnnotationTest, ChartScrollDateTicksTest and ChartScrollPlaceTest.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let chart; // the exports of the chart modules, in one object
let parityMetrics;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers the elements an annotation may hold
    const names = ["Annotations", "Calendar", "Description", "Layout", "LayoutScroll", "MarkInstances", "Plottables", "Scales"];
    chart = Object.assign({}, ...await Promise.all(names.map((name) => import(`../src/Helpers/Chart/Chart${name}.js`))));
    ({ parityMetrics } = await import("./chart-parity-encoding.mjs"));
});

beforeEach(() => chart.setCalendar(new chart.ChartCalendar("America/New_York", 1)));

const near = (actual, expected, message) => assert.ok(Math.abs(actual - expected) <= 1e-6, `${message ?? "value"}: ${actual}, not ${expected}`);

function parse(description) {
    return chart.parseDescription(description, makeLogger());
}

// A description laid out over its own data or `rows`: { primitives, geometry, marks }.
function layOut(description, { rows, width = 400, height = 300, ...options } = {}) {
    const { cleaned, spec } = parse(description);
    const marks = chart.resolveMarks(spec, rows ?? chart.rowStrings(cleaned.data ?? []));
    return { ...chart.layOutChart(spec, marks, { width, height }, parityMetrics, options), marks };
}

const plotted = (label, value, type) => ({ label, value, ...(type ? { type } : {}) });
const pointMark = { type: "PointMark", x: plotted("X", "$x"), y: plotted("Y", "$y") };
const xyColumns = [{ name: "x", type: "number" }, { name: "y", type: "number" }];
const hundred = Array.from({ length: 101 }, (_, index) => index);
const xyRows = hundred.map((index) => [String(index), String(index % 10)]);
const points = (extra) => ({ columns: xyColumns, ...extra, content: [{ type: "ForEach", content: [pointMark] }] });

test("a stride past every calendar's range lays out", () => {
    layOut({
        data: [["2026-01-01", 1], ["2027-01-01", 2]],
        content: [{ type: "ForEach", content: [{ type: "PointMark", x: plotted("d", "$1", "date"), y: plotted("v", "$2", "number") }] }],
        chartXAxis: [{ type: "AxisMarks", values: { stride: { by: "year", count: 2000000000 } } }],
    });
    assert.equal(chart.calendar().dateByAdding("year", 2147483647, 0), null);
});

test("thousands of marks of mixed zIndex draw lowest first, each level in the order of the content", () => {
    const content = Array.from({ length: 3000 }, (_, index) => ({ type: "RuleMark", x: plotted("x", index), zIndex: (index * 7919) % 50 }));
    const { primitives, geometry } = layOut({ content });
    const lines = primitives.filter(({ kind, stroke }) => kind === "line" && stroke.lineWidth === 2);
    assert.equal(lines.length, 3000);
    const order = lines.map(({ from }) => Math.round(geometry.x.valueAt(from.x, "number").value));
    const expected = content.map((_, index) => index).sort((a, b) => content[a].zIndex - content[b].zIndex || a - b);
    assert.deepEqual(order, expected);
});

test("an empty domain is ignored", () => {
    const content = [{ type: "BarMark", x: plotted("Day", "Mon"), y: plotted("High", 1) }];
    assert.equal(parse({ content, chartXScale: { domain: [] } }).spec.x.domain.kind, "automatic");
    assert.equal(parse({ content, chartForegroundStyleScale: { domain: [] } }).spec.styles.foregroundDomain.kind, "automatic");
    layOut({ content, chartXScale: { domain: [] } });
});

test("numbers at the ends of a double's range lay out, and what cannot be drawn is left out", () => {
    for (const value of [Number.MAX_VALUE, -Number.MAX_VALUE, Number.MIN_VALUE, 1e300]) {
        const { primitives } = layOut({ data: [["1", String(value)], ["2", "1"]], content: [{ type: "ForEach", content: [
            { type: "LineMark", x: plotted("x", "$1", "number"), y: plotted("y", "$2", "number") },
            { type: "BarMark", x: plotted("x", "$1", "number"), y: plotted("y", "$2", "number") }] }] });
        for (const { rect } of primitives) if (rect) assert.ok(Object.values(rect).every((side) => Number.isFinite(Math.fround(side))));
    }
});

test("a chart without a size or without marks lays out", () => {
    for (const [width, height] of [[0, 0], [1, 1], [10, 400]]) layOut(points({}), { rows: xyRows, width, height });
    assert.deepEqual(layOut({ content: [] }).primitives, []);
});

const scrolling = { chartScrollableAxes: "horizontal", chartXVisibleDomain: { length: 20 } };

test("a fitted annotation goes with its mark out of the window", () => {
    const { geometry } = layOut(points({ ...scrolling, chartScrollPosition: { initialX: 40 } }), { rows: xyRows });
    const at = (value) => geometry.x.placeOfNumber(value);
    const bounds = chart.annotationBounds(geometry);
    near(bounds.plot.x, at(0), "the content's start");
    near(bounds.plot.x + bounds.plot.width, at(100), "the content's end");
    near(bounds.plot.x - bounds.chart.x, geometry.plot.x - geometry.chart.x, "the chart's margins kept");
    near(bounds.plot.y, geometry.plot.y, "y does not scroll");
    near(bounds.plot.height, geometry.plot.height, "y does not scroll");
    const spec = { position: "top", alignment: "center", spacing: null, overflow: { x: { kind: "fit" }, y: { kind: "fit" } } };
    const placed = (value) => chart.placeAnnotation(spec, { frame: { x: at(value) - 5, y: geometry.plot.y + 100, width: 10, height: 10 } }, { width: 60, height: 10 }, bounds);
    near(placed(10).x, at(10) - 30, "out of the window: centered on its mark");
    near(placed(41).x, at(41) - 30, "beside the window's edge: cut off there");
    assert.ok(bounds.chart.x > at(0) - 30, "the first mark's view would reach past the content's start");
    near(placed(0).x, bounds.chart.x, "at the content's start: moved in");
});

test("the bounds reach the content's ends on reversed, vertical and band axes, wherever the window is", () => {
    const reversed = { domain: { automatic: { reversed: true } } };
    const vertical = { chartScrollableAxes: "vertical", chartYVisibleDomain: { length: 20 } };
    const yRows = xyRows.map(([x, y]) => [y, x]);
    const bands = {
        columns: ["name", { name: "n", type: "number" }], chartScrollableAxes: "horizontal", chartXVisibleDomain: { length: 3 },
        content: [{ type: "ForEach", content: [{ type: "BarMark", x: plotted("Name", "$name"), y: plotted("N", "$n") }] }],
    };
    const bandRows = [..."ABCDEFGHIJ"].map((name, index) => [name, String(index + 1)]);
    for (const place of [null, 10, 500]) {
        const cases = [
            ["reversed x", "x", points({ ...scrolling, chartXScale: reversed }), xyRows, place],
            ["vertical", "y", points(vertical), yRows, place],
            ["reversed y", "y", points({ ...vertical, chartYScale: reversed }), yRows, place],
            ["bands", "x", bands, bandRows, place === null ? null : place / 20],
        ];
        for (const [name, axis, description, rows, leading] of cases) {
            const { geometry } = layOut(description, { rows, scroll: { x: null, y: null, [axis]: leading } });
            assert.ok(geometry[`${axis}Scroll`], `${name} scrolls`);
            const { plot } = chart.annotationBounds(geometry);
            const { start, end } = geometry[axis];
            near(plot[axis], Math.min(start, end), `${name} at ${place}: the content's low end`);
            near(plot[axis] + (axis === "x" ? plot.width : plot.height), Math.max(start, end), `${name} at ${place}: the content's high end`);
        }
    }
});

test("a desiredCount on a scrolling date axis counts the window", () => {
    const start = 820000000; // seconds since 2001
    const rows = Array.from({ length: 73 }, (_, hour) => [new Date((978307200 + start + hour * 3600) * 1000).toISOString(), String(hour % 10)]);
    const { primitives, geometry } = layOut({
        columns: [{ name: "x", type: "date" }, { name: "y", type: "number" }], chartScrollableAxes: "horizontal",
        chartXVisibleDomain: { length: 86400 }, chartXAxis: [{ type: "AxisMarks", values: { automatic: { desiredCount: 5 } } }],
        content: [{ type: "ForEach", content: [{ ...pointMark, type: "LineMark" }] }],
    }, { rows, width: 1600 });
    near(geometry.xScroll.visible, 86400);
    assert.ok(primitives.filter(({ kind, text }) => kind === "text" && text.includes("|")).length >= 3);
    assert.deepEqual(chart.axisStride(start, start + 86400, 5), { unit: "hour", count: 6 });
});

test("a replaced description starts at its initial position, and new rows keep the place", () => {
    let place = { x: null, y: null };
    let keys = null;
    const show = (initialX, rows = xyRows) => {
        const description = points({ ...scrolling, chartScrollPosition: { initialX } });
        const { spec } = parse(description);
        const scroll = chart.keptScroll(place, keys, spec.scroll);
        keys = spec.scroll;
        const { leading } = layOut(description, { rows, scroll }).geometry.xScroll;
        place = { x: leading, y: null };
        return leading;
    };
    near(show(30), 30);
    place = { x: 45, y: null }; // the user scrolls
    near(show(30), 45, "the same description keeps the place");
    near(show(30, xyRows.map(([x]) => [x, "1"])), 45, "new rows keep the place");
    near(show(60), 60, "a replaced description starts at its initial position");
    place = { x: 70, y: null };
    near(show(30), 30, "and so does the first one again");
});

test("a stroke with a dash of hundreds of thousands of lengths lays out", () => {
    const dash = Array.from({ length: 300000 }, () => 1);
    const { primitives } = layOut({
        content: [{ type: "RuleMark", y: plotted("y", 1), lineStyle: { dash } }],
        chartYAxis: [{ type: "AxisMarks", stroke: { dash } }],
    });
    assert.ok(primitives.some(({ kind, stroke }) => kind === "line" && stroke.dash.length === dash.length));
});
