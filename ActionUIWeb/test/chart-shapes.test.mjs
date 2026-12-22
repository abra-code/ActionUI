// Tests for the shapes a chart draws (Helpers/Chart/ChartCurves.js, ChartSymbols.js, ChartSectors.js) and for which primitives
// can be drawn (ChartPrimitives.js).

import { test } from "node:test";
import assert from "node:assert/strict";
import { backwardMethod, curvePath } from "../src/Helpers/Chart/ChartCurves.js";
import { makeStroke } from "../src/Helpers/Chart/ChartModel.js";
import { GRID_INK, isDrawable } from "../src/Helpers/Chart/ChartPrimitives.js";
import { isHollowOnALine, symbolOutline } from "../src/Helpers/Chart/ChartSymbols.js";
import { sectorOutline } from "../src/Helpers/Chart/ChartSectors.js";

const points = [{ x: 0, y: 0 }, { x: 10, y: 20 }, { x: 20, y: 10 }];
const kinds = (elements) => elements.map(({ kind }) => kind).join(" ");

test("a line is straight, stepped or curved through its points", () => {
    assert.equal(kinds(curvePath(points, { kind: "linear" })), "move line line");
    assert.equal(kinds(curvePath(points, { kind: "monotone" })), "move curve curve");
    assert.deepEqual(curvePath(points, { kind: "monotone" }).at(-1).end, points[2]);
    assert.deepEqual(curvePath(points.slice(0, 2), { kind: "stepEnd" }).slice(1).map(({ to }) => to), [{ x: 10, y: 0 }, { x: 10, y: 20 }]);
    assert.deepEqual(curvePath([], { kind: "linear" }), []);
});

test("a step drawn backward jumps at the other end", () => {
    assert.equal(backwardMethod({ kind: "stepStart" }).kind, "stepEnd");
    assert.equal(backwardMethod({ kind: "monotone" }).kind, "monotone");
});

test("a symbol fills its box; bars of a cross stay solid on a line", () => {
    const xs = symbolOutline("square", { x: 50, y: 50 }, 8).filter(({ to }) => to).map(({ to }) => to.x);
    assert.ok(Math.min(...xs) >= 46 && Math.max(...xs) <= 54);
    assert.deepEqual(["circle", "square", "plus", "cross", "asterisk"].map(isHollowOnALine), [true, true, false, false, false]);
});

test("a sector's inset stops at 5% of its radius and its corner at 10%, and one too thin draws nothing", () => {
    const sector = { center: { x: 0, y: 0 }, inner: 40, outer: 100, start: 0, end: 1, inset: 0, corner: 0 };
    assert.deepEqual(sectorOutline({ ...sector, inset: 50 }), sectorOutline({ ...sector, inset: 5 }));
    assert.notDeepEqual(sectorOutline({ ...sector, inset: 5 }), sectorOutline({ ...sector, inset: 4 }));
    assert.deepEqual(sectorOutline({ ...sector, corner: 50 }), sectorOutline({ ...sector, corner: 10 }));
    assert.deepEqual(sectorOutline({ ...sector, end: 0.01, inset: 5 }), []);
});

test("only finite primitives with a width can be drawn", () => {
    const line = (to, stroke = {}) => ({ kind: "line", from: { x: 0, y: 0 }, to, ink: GRID_INK, stroke: makeStroke(stroke) });
    assert.ok(isDrawable(line({ x: 1, y: 1 })));
    assert.ok(!isDrawable(line({ x: 1e300, y: 1 })), "past what a drawing's float holds");
    assert.ok(!isDrawable(line({ x: 1, y: 1 }, { lineWidth: 0 })));
    assert.ok(isDrawable(line({ x: 1, y: 1 }, { dash: Array.from({ length: 300000 }, () => 1) })), "a dash of any length");
});
