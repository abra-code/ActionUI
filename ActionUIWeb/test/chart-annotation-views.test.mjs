// Tests for the views of a Chart's annotations (src/Helpers/Chart/ChartAnnotationViews.js).

import { test } from "node:test";
import assert from "node:assert/strict";
import { bars, points, presentChart } from "./chart-element.mjs";

const week = [["Mon", 3], ["Tue", 5]];
const label = { annotation: { content: { type: "Text", properties: { text: "$count" } } } };
const boxesOf = (chart) => chart.annotations.layer.children;

test("each mark's annotation is a view of its row, placed above it", async () => {
    const { chart, resize } = await presentChart(bars(week, { mark: label }));
    const boxes = boxesOf(chart);
    assert.equal(boxes.length, 2);
    assert.deepEqual(boxes.map((box) => box.children[0].textContent), ["3", "5"]);
    boxes.forEach((box) => { box.offsetWidth = 20; box.offsetHeight = 10; });
    resize({ width: 400, height: 300 });
    const [{ frame }] = chart.geometry.annotations;
    assert.equal(Number.parseFloat(boxes[0].style.left), frame.x + frame.width / 2 - 10);
    assert.equal(Number.parseFloat(boxes[0].style.top), frame.y - 4 - 10);
});

test("a view stays while its row does, and goes with it", async () => {
    const { win, chart } = await presentChart(bars(week, { mark: label }));
    const [monday, tuesday] = boxesOf(chart);
    win.setElementRows(10, [["Mon", "3"], ["Tue", "9"]]);
    assert.equal(boxesOf(chart)[0], monday);
    assert.ok(!boxesOf(chart).includes(tuesday));
    win.setElementRows(10, []);
    assert.equal(boxesOf(chart).length, 0);
});

test("a control in an annotation acts with the chart's id and its row", async () => {
    const button = { annotation: { content: { type: "Button", properties: { title: "Open", actionID: "open" } } } };
    const { node, actions } = await presentChart(bars(week, { mark: button }));
    node.querySelectorAll("button")[1].fire("click");
    assert.deepEqual(actions, [["open", 10, 1]]);
});

test("past 1000 annotations the marks are drawn without them, with one warning", async () => {
    const rows = Array.from({ length: 1001 }, (_, index) => [`d${index}`, 1]);
    const { win, chart, logger } = await presentChart(bars(rows, { mark: label }));
    assert.equal(boxesOf(chart).length, 0);
    assert.equal(chart.marks.instances.length, 1001);
    win.setString(10, 0, "");
    assert.equal(logger.messages.filter(({ message }) => message.includes("1001 annotations (more than 1000)")).length, 1);
    win.setElementRows(10, [["a", "1"]]);
    assert.equal(boxesOf(chart).length, 1);
});

test("on a chart that scrolls the views stop at the plot, as the marks do", async () => {
    const goal = { type: "RuleMark", y: { label: "Goal", value: 5 }, annotation: { content: { type: "Text", properties: { text: "Goal" } } } };
    const description = points({ chartScrollableAxes: "horizontal", chartXVisibleDomain: { length: 20 } });
    const { chart } = await presentChart({ ...description, content: [...description.content, goal] });
    assert.match(chart.annotations.layer.style.clipPath, /^inset\(-100000px .*px -100000px .*px\)$/);
    assert.deepEqual([chart.annotations.layer.style.overflowX, chart.annotations.layer.style.overflowY], ["clip", ""], "the page does not scroll to the views past the window");
    const still = await presentChart(bars(week, { mark: label }));
    assert.equal(still.chart.annotations.layer.style.clipPath, "");
    assert.equal(still.chart.annotations.layer.style.overflowX, "");
});
