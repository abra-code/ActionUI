// ChartCurves.js - the path through a line's or an area's points, for each interpolation method. The port of
// ActionUIRendererShared/Sources/Chart/ChartCurves.swift, after the Android library's ChartCurves.kt. Points stay in the
// order given: Swift Charts joins them in data order, not by x.
//
// stepStart jumps at the start of each interval, stepEnd at its end and stepCenter halfway (measured on macOS 27). The
// curves pass through every point and are the standard ones, as in D3: cardinal is a cubic through neighbors, reflected at
// the ends; catmullRom is parameterized by chord length to the power alpha, centripetal unless given; monotone keeps each
// interval's direction (Steffen's method), so it never overshoots.

import { swiftMin } from "./ChartMath.js";

const DEFAULT_CATMULL_ROM_ALPHA = 0.5;

export const moveTo = (to) => ({ kind: "move", to });
export const lineTo = (to) => ({ kind: "line", to });
export const curveTo = (first, second, end) => ({ kind: "curve", first, second, end });
export const CLOSE = Object.freeze({ kind: "close" });

// A path through `points`, starting with a move; empty without points.
export function curvePath(points, method) {
    if (points.length === 0) return [];
    const start = moveTo(points[0]);
    if (points.length === 1) return [start];
    // The elements of each interval, from one point to the next.
    const intervals = (elements) => points.slice(1).flatMap((to, index) => elements(points[index], to, index));
    switch (method.kind) {
        case "stepStart": return [start, ...intervals((from, to) => [lineTo({ x: from.x, y: to.y }), lineTo(to)])];
        case "stepEnd": return [start, ...intervals((from, to) => [lineTo({ x: to.x, y: from.y }), lineTo(to)])];
        case "stepCenter": return [start, ...intervals((from, to) => {
            const middle = (from.x + to.x) / 2;
            return [lineTo({ x: middle, y: from.y }), lineTo({ x: middle, y: to.y }), lineTo(to)];
        })];
        case "cardinal": return [start, ...intervals(cardinal(points, method.tension ?? 0))];
        case "catmullRom": return [start, ...intervals(catmullRom(points, method.alpha ?? DEFAULT_CATMULL_ROM_ALPHA))];
        case "monotone": return [start, ...monotone(points)];
        default: return [start, ...points.slice(1).map(lineTo)];
    }
}

// The method that draws the same path walked from the last point to the first: a step that jumps at the start of an
// interval going forward jumps at its end going back.
export function backwardMethod(method) {
    if (method.kind === "stepStart") return { kind: "stepEnd" };
    return method.kind === "stepEnd" ? { kind: "stepStart" } : method;
}

function cardinal(points, tension) {
    const k = (1 - tension) / 6;
    return (p1, p2, index) => {
        // At an end, the neighbor on the other side stands in for the missing one.
        const p0 = points[index - 1] ?? p2;
        const p3 = points[index + 2] ?? p1;
        return [curveTo({ x: p1.x + k * (p2.x - p0.x), y: p1.y + k * (p2.y - p0.y) },
            { x: p2.x + k * (p1.x - p3.x), y: p2.y + k * (p1.y - p3.y) }, p2)];
    };
}

function catmullRom(points, alpha) {
    const chord = (a, b) => ((a.x - b.x) ** 2 + (a.y - b.y) ** 2) ** (alpha / 2);
    // The control point beside `near`, from the interval to `far` and the point before it.
    const control = (near, far, before, along) => {
        const back = before ? chord(before, near) : 0;
        if (!(back > 1e-12)) return near;
        const weight = 2 * back * back + 3 * back * along + along * along;
        const sum = 3 * back * (back + along);
        const mixed = (axis) => (near[axis] * weight - before[axis] * along * along + far[axis] * back * back) / sum;
        return { x: mixed("x"), y: mixed("y") };
    };
    return (p1, p2, index) => {
        const along = chord(p1, p2);
        return [curveTo(control(p1, p2, points[index - 1], along), control(p2, p1, points[index + 2], along), p2)];
    };
}

function monotone(points) {
    // Two points have no tangent to take from a neighbor: straight, as Swift Charts draws them.
    if (points.length <= 2) return points.slice(1).map(lineTo);
    const sign = (value) => (value < 0 ? -1 : 1);
    const finite = (value) => (Number.isFinite(value) ? value : 0);
    const slopes = points.map((point, index) => {
        if (index === 0 || index === points.length - 1) return 0;
        const before = points[index - 1];
        const after = points[index + 1];
        const h0 = point.x - before.x;
        const h1 = after.x - point.x;
        const s0 = (point.y - before.y) / h0;
        const s1 = (after.y - point.y) / h1;
        const p = (s0 * h1 + s1 * h0) / (h0 + h1);
        return finite((sign(s0) + sign(s1)) * swiftMin(Math.abs(s0), Math.abs(s1), 0.5 * Math.abs(p)));
    });
    const endSlope = (from, to, tangent) => {
        const h = to.x - from.x;
        return h !== 0 ? finite(((3 * (to.y - from.y)) / h - tangent) / 2) : tangent;
    };
    const last = points.length - 1;
    slopes[0] = endSlope(points[0], points[1], slopes[1]);
    slopes[last] = endSlope(points[last - 1], points[last], slopes[last - 1]);
    return points.slice(1).map((to, index) => {
        const from = points[index];
        const third = (to.x - from.x) / 3;
        return curveTo({ x: from.x + third, y: from.y + third * slopes[index] }, { x: to.x - third, y: to.y - third * slopes[index + 1] }, to);
    });
}
