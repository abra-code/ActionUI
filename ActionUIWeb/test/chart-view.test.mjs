// Tests for the Chart element (src/Views/Chart.js): what it draws and when, its rows, its replaced description and its name.

import { test } from "node:test";
import assert from "node:assert/strict";
import { bars, points, presentChart } from "./chart-element.mjs";

const week = [["Mon", 3], ["Tue", 5]];

test("a chart draws at the size its layout gives it, and again at another", async () => {
    const { chart, texts, resize, logger } = await presentChart(bars(week));
    for (const text of ["Mon", "Tue"]) assert.ok(texts().includes(text), text);
    assert.equal(chart.svg.children.length > 0, true);
    const { plot } = chart.geometry;
    resize({ width: 800, height: 300 });
    assert.ok(chart.geometry.plot.width > plot.width + 390);
    assert.equal(logger.warningCount(), 0);
});

test("a chart without a size waits for one", async () => {
    const { chart, resize } = await presentChart(bars(week), {}, { width: 0 });
    assert.equal(chart.geometry, undefined);
    resize({ width: 300, height: 200 });
    assert.ok(chart.geometry);
});

test("a chart without a description, or with one that is no object, draws an empty plot", async () => {
    const absent = await presentChart(undefined);
    assert.ok(absent.chart.geometry);
    assert.equal(absent.logger.warningCount(), 0);
    const wrong = await presentChart("bars");
    assert.ok(wrong.logger.warned("Chart 'chart' must be an object"));
});

test("inline data becomes the rows, which a host reads and changes", async () => {
    const { win, texts } = await presentChart(bars(week));
    assert.deepEqual(win.getElementRows(10), [["Mon", "3"], ["Tue", "5"]]);
    win.appendElementRows(10, [["Wed", "4"]]);
    assert.ok(texts().includes("Wed"));
    win.setElementRows(10, [["Sun", "1"]]);
    assert.ok(texts().includes("Sun") && !texts().includes("Mon"));
    win.clearElementRows(10);
    assert.deepEqual(win.getElementRows(10), []);
});

test("a replaced description keeps the rows unless it has its own", async () => {
    const { win, texts, logger } = await presentChart(bars(week));
    const { data, ...withoutData } = bars(week, { chartXAxisLabel: "Weekday" });
    win.setElementProperty(10, "chart", withoutData);
    assert.ok(texts().includes("Weekday") && texts().includes("Tue"));
    win.setElementProperty(10, "chart", bars([["Sat", 1]]));
    assert.deepEqual(win.getElementRows(10), [["Sat", "1"]]);
    assert.equal(logger.warningCount(), 0);
});

test("rows with a cell that does not parse are reported once, until others are skipped", async () => {
    const { win, logger } = await presentChart(bars(week));
    win.setElementRows(10, [["Mon", "many"], ["Tue", "5"]]);
    assert.ok(logger.warned("skipped 1 row(s) with a cell that does not parse; first: row 1, column 2 is not a number"));
    win.appendElementRows(10, [["Wed", "4"]]);
    assert.equal(logger.warningCount(), 1);
    win.appendElementRows(10, [["Thu", "few"]]);
    assert.equal(logger.warningCount(), 2);
});

test("a phone draws the gridlines of a chart on iOS, with shorter dashes", async () => {
    const dashes = ({ node }) => new Set(node.querySelectorAll("line").map((line) => line.getAttribute("stroke-dasharray")).filter(Boolean));
    assert.deepEqual([...dashes(await presentChart(points()))].map(String), ["3 3"]);
    assert.deepEqual([...dashes(await presentChart(points(), {}, { isPhone: true }))].map(String), ["2 2"]);
});

test("the drawing is named by what the marks say, or by the chart's own label", async () => {
    const mark = { accessibilityLabel: "$day", accessibilityValue: "$count" };
    const { win, chart } = await presentChart(bars(week, { mark }));
    assert.deepEqual([chart.svg.getAttribute("role"), chart.svg.getAttribute("aria-label")], ["img", "Mon, 3; Tue, 5"]);
    win.setElementRows(10, [["Wed", "6"]]);
    assert.equal(chart.svg.getAttribute("aria-label"), "Wed, 6");
    win.clearElementRows(10);
    assert.equal(chart.svg.getAttribute("aria-label"), null);
    const labeled = await presentChart(bars(week, { mark }), { accessibilityLabel: "Users by day" });
    assert.equal(labeled.chart.svg.getAttribute("aria-label"), "Users by day");
});
