// Tests for selecting in a Chart by mouse and touch (src/Helpers/Chart/ChartInput.js), its value and its action.

import { test } from "node:test";
import assert from "node:assert/strict";
import { bars, points, presentChart } from "./chart-element.mjs";

const week = [["Mon", 3], ["Tue", 5]];
const rule = { type: "RuleMark", x: { label: "Selected", value: "$selection" } };
const middleOf = ({ plot }) => ({ x: plot.x + plot.width / 2, y: plot.y + plot.height / 2 });

test("a mouse over the plot selects, and leaving the chart clears it", async (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { win, chart, actions, fire } = await presentChart(bars(week, { chartXSelection: "value" }), { valueChangeActionID: "picked" });
    const { plot } = chart.geometry;
    const [left, right] = [0.25, 0.75].map((share) => ({ x: plot.x + plot.width * share, y: plot.y + 20 }));
    fire("pointermove", left);
    assert.equal(win.getString(10), "{\"x\":\"Mon\"}");
    t.mock.timers.tick(100);
    fire("pointermove", right);
    assert.equal(win.getString(10), "{\"x\":\"Tue\"}");
    t.mock.timers.tick(149);
    assert.deepEqual(actions, [], "the selection has not rested yet");
    t.mock.timers.tick(1);
    assert.deepEqual(actions, [["picked", 10, 0]]);
    fire("pointerleave", right);
    assert.equal(win.getString(10), "");
    assert.equal(actions.length, 2, "a cleared selection is told at once");
});

test("a continuous selection tells every change, and the same value only once", async () => {
    const { chart, actions, fire } = await presentChart(bars(week, { chartXSelection: "value" }), { valueChangeActionID: "picked", selectionActionTiming: "continuous" });
    const { plot } = chart.geometry;
    fire("pointermove", { x: plot.x + 10, y: plot.y + 10 });
    fire("pointermove", { x: plot.x + 12, y: plot.y + 10 });
    fire("pointermove", { x: plot.x + plot.width - 10, y: plot.y + 10 });
    assert.equal(actions.length, 2);
});

test("a host's value draws the selection and fires nothing", async (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { win, chart, actions } = await presentChart(bars(week, { chartXSelection: "value", content: [...bars(week).content, rule] }), { valueChangeActionID: "picked" });
    const count = () => chart.marks.instances.length;
    assert.equal(count(), 2);
    win.setString(10, 0, "{\"x\":\"Tue\"}");
    assert.equal(count(), 3);
    t.mock.timers.tick(1000);
    assert.deepEqual(actions, []);
});

test("a replaced description clears a selection it cannot hold", async () => {
    const { win } = await presentChart(bars(week, { chartXSelection: "value" }));
    win.setString(10, 0, "{\"x\":\"Tue\"}");
    win.setElementProperty(10, "chart", bars(week, { chartXSelection: "value" }));
    assert.equal(win.getString(10), "{\"x\":\"Tue\"}");
    win.setElementProperty(10, "chart", points({ chartXSelection: "value" }));
    assert.equal(win.getString(10), "");
});

test("a drag with the button down selects a range, which goes when the button is released", async () => {
    const { win, chart, fire } = await presentChart(points({ chartXSelection: "range" }));
    const { x, plot } = chart.geometry;
    const at = (value) => ({ x: x.placeOfNumber(value), y: plot.y + 20 });
    const range = () => JSON.parse(win.getString(10) || "{}").x?.map(Math.round);
    fire("pointermove", at(20));
    assert.equal(range(), undefined, "a hover selects no range");
    fire("pointerdown", at(20), { buttons: 1 });
    assert.equal(range(), undefined);
    fire("pointermove", at(50), { buttons: 1 });
    assert.deepEqual(range(), [20, 50]);
    fire("pointermove", at(10), { buttons: 1 });
    assert.deepEqual(range(), [10, 20], "in order when dragged back");
    fire("pointerup", at(10));
    assert.equal(win.getString(10), "");
});

test("a touch selects under the finger until it lifts or the page takes it", async () => {
    const { win, chart, node, fire } = await presentChart(points({ chartXSelection: "value" }));
    assert.equal(node.style.touchAction, "pan-y");
    const touch = { pointerType: "touch" };
    for (const end of ["pointerup", "pointercancel"]) {
        fire("pointermove", middleOf(chart.geometry), touch);
        assert.equal(win.getString(10), "", "no finger is down");
        fire("pointerdown", middleOf(chart.geometry), touch);
        assert.ok(win.getString(10).startsWith("{\"x\":"));
        fire(end, middleOf(chart.geometry), touch);
        assert.equal(win.getString(10), "");
    }
});

test("a mouse over a pie selects the angle and its row", async () => {
    const pie = { columns: [{ name: "n", type: "number" }], data: [[1], [3]], chartAngleSelection: "value",
        content: [{ type: "ForEach", content: [{ type: "SectorMark", angle: { label: "N", value: "$n" } }] }] };
    const { win, chart, fire } = await presentChart(pie);
    const { x, y } = middleOf(chart.geometry);
    fire("pointermove", { x: x + 20, y: y - 20 });
    const { angle, row } = JSON.parse(win.getString(10));
    assert.deepEqual([Math.round(angle * 1000) / 1000, row], [0.5, 0]);
});

test("a chart without an id, or without a selection key, selects nothing", async () => {
    const withoutID = await presentChart(bars(week, { chartXSelection: "value" }), { valueChangeActionID: "picked" }, { id: null });
    withoutID.fire("pointermove", middleOf(withoutID.chart.geometry));
    assert.deepEqual([withoutID.chart.value, withoutID.node.style.touchAction], ["", "auto"]);
    const plain = await presentChart(bars(week));
    plain.fire("pointermove", middleOf(plain.chart.geometry));
    assert.equal(plain.win.getString(10), "");
});

test("a chart scaled by an effect reads the pointer in its own points", async () => {
    const { win, chart, node, fire } = await presentChart(points({ chartXSelection: "value" }));
    node.getBoundingClientRect = () => ({ left: 100, top: 0, width: 800, height: 600 });
    fire("pointermove", { x: 100 + chart.geometry.x.placeOfNumber(40) * 2, y: middleOf(chart.geometry).y * 2 });
    assert.equal(Math.round(JSON.parse(win.getString(10)).x), 40);
});

test("a first finger down ends a touch whose end the chart did not see", async () => {
    const { win, chart, fire } = await presentChart(points({ chartXSelection: "value" }));
    const { x, plot } = chart.geometry;
    const at = (value) => ({ x: x.placeOfNumber(value), y: plot.y + 20 });
    const selected = () => Math.round(JSON.parse(win.getString(10) || "{}").x ?? Number.NaN);
    fire("pointerdown", at(20), { pointerType: "touch", pointerId: 1, isPrimary: true });
    assert.equal(selected(), 20);
    // The finger lifted where the chart did not hear it; the next one is the first finger again.
    fire("pointerdown", at(60), { pointerType: "touch", pointerId: 2, isPrimary: true });
    assert.equal(selected(), 60);
    fire("pointerup", at(60), { pointerType: "touch", pointerId: 2 });
    assert.equal(win.getString(10), "");
    assert.equal(chart.isSelecting, false);
});

test("a long press whose finger lifted unseen selects nothing when its time comes", async (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { win, chart, node, fire } = await presentChart(points({ chartScrollableAxes: "horizontal", chartXVisibleDomain: { length: 20 }, chartXSelection: "value" }));
    node.setPointerCapture = () => { throw new DOMException("No active pointer", "NotFoundError"); };
    fire("pointerdown", middleOf(chart.geometry), { pointerType: "touch" });
    t.mock.timers.tick(500);
    assert.equal(win.getString(10), "");
    assert.equal(chart.isSelecting, false);
});
