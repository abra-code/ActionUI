// Tests for scrolling a Chart by wheel and touch (src/Helpers/Chart/ChartScrolling.js).

import { test } from "node:test";
import assert from "node:assert/strict";
import { points, presentChart } from "./chart-element.mjs";

const sideways = { chartScrollableAxes: "horizontal", chartXVisibleDomain: { length: 20 } };
const touch = { pointerType: "touch" };
const center = { x: 200, y: 100 };

test("a wheel moves the window, held at the ends, where the page takes over", async () => {
    const { chart, fire } = await presentChart(points(sideways));
    const start = chart.scroll.x;
    const perUnit = chart.geometry.xScroll.pointsPerUnit;
    const event = fire("wheel", center, { deltaX: 50, deltaY: 0, deltaMode: 0 });
    assert.ok(event.defaultPrevented);
    assert.ok(Math.abs(chart.scroll.x - (start + 50 / perUnit)) < 1e-9);
    fire("wheel", center, { deltaX: 1e6, deltaY: 0, deltaMode: 0 });
    const end = chart.scroll.x;
    assert.equal(fire("wheel", center, { deltaX: 50, deltaY: 0, deltaMode: 0 }).defaultPrevented, false);
    assert.equal(chart.scroll.x, end);
});

test("a chart that scrolls sideways leaves a scroll down and a zoom to the page", async () => {
    const { chart, fire } = await presentChart(points(sideways));
    const start = chart.scroll.x;
    assert.equal(fire("wheel", center, { deltaX: 3, deltaY: 40, deltaMode: 0 }).defaultPrevented, false);
    assert.equal(fire("wheel", center, { deltaX: 50, deltaY: 0, deltaMode: 0, ctrlKey: true }).defaultPrevented, false);
    assert.equal(chart.scroll.x, start);
});

test("a finger drags the content along", async () => {
    const { chart, node, fire } = await presentChart(points({ ...sideways, chartScrollPosition: { initialX: 40 } }));
    assert.equal(node.style.touchAction, "pan-y");
    const perUnit = chart.geometry.xScroll.pointsPerUnit;
    fire("pointerdown", center, touch);
    fire("pointermove", { x: center.x - 5, y: center.y }, touch);
    assert.equal(chart.scroll.x, 40, "not a drag yet");
    fire("pointermove", { x: center.x - 60, y: center.y }, touch);
    assert.ok(Math.abs(chart.scroll.x - (40 + 60 / perUnit)) < 1e-9);
    fire("pointerup", center, touch);
    fire("pointermove", { x: 0, y: center.y }, touch);
    assert.ok(Math.abs(chart.scroll.x - (40 + 60 / perUnit)) < 1e-9);
});

test("on a chart that scrolls a touch selects after a long press, and then does not scroll", async (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { win, chart, fire } = await presentChart(points({ ...sideways, chartXSelection: "value" }));
    fire("pointerdown", center, touch);
    t.mock.timers.tick(499);
    assert.equal(win.getString(10), "");
    t.mock.timers.tick(1);
    const first = win.getString(10);
    assert.notEqual(first, "");
    const start = chart.scroll.x;
    fire("pointermove", { x: center.x + 60, y: center.y }, touch);
    assert.notEqual(win.getString(10), first, "the selection follows the finger");
    assert.equal(chart.scroll.x, start);
    fire("pointerup", center, touch);
    assert.equal(win.getString(10), "");

    fire("pointerdown", center, touch);
    fire("pointermove", { x: center.x - 60, y: center.y }, touch);
    t.mock.timers.tick(1000);
    assert.equal(win.getString(10), "", "a finger that scrolls does not select");
});

test("new rows keep the window's place, and a description that starts elsewhere moves it", async () => {
    const { win, chart, fire } = await presentChart(points(sideways));
    fire("wheel", center, { deltaX: 100, deltaY: 0, deltaMode: 0 });
    const place = chart.scroll.x;
    win.appendElementRows(10, [["100", "3"]]);
    assert.equal(chart.scroll.x, place);
    win.setElementProperty(10, "chart", points({ ...sideways, chartScrollPosition: { initialX: 70 } }));
    assert.equal(chart.scroll.x, 70);
});

test("a first finger down drags even when the last one lifted unseen", async () => {
    const { chart, fire } = await presentChart(points({ ...sideways, chartScrollPosition: { initialX: 40 } }));
    const perUnit = chart.geometry.xScroll.pointsPerUnit;
    fire("pointerdown", center, { ...touch, pointerId: 1, isPrimary: true });
    fire("pointerdown", center, { ...touch, pointerId: 2, isPrimary: true });
    fire("pointermove", { x: center.x - 60, y: center.y }, { ...touch, pointerId: 2 });
    assert.ok(Math.abs(chart.scroll.x - (40 + 60 / perUnit)) < 1e-9);
});

test("a second finger does not take the drag", async () => {
    const { chart, fire } = await presentChart(points({ ...sideways, chartScrollPosition: { initialX: 40 } }));
    fire("pointerdown", center, { ...touch, pointerId: 1, isPrimary: true });
    fire("pointerdown", center, { ...touch, pointerId: 2, isPrimary: false });
    fire("pointermove", { x: center.x - 60, y: center.y }, { ...touch, pointerId: 2 });
    assert.equal(chart.scroll.x, 40);
});
