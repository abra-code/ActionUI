// ChartSymbols.js - the outlines of Swift Charts' symbols, as paths: the port of ActionUIRendererShared/Sources/Chart/
// ChartSymbols.swift, after the Android library's ChartSymbols.kt. Each sits in a box of one side, which a circle fills
// exactly; the others reach past it or stop short of it by their own amounts, and their corners are rounded (measured on
// macOS 27, at an area of 900). Each is centered by what it covers.

import { CLOSE, curveTo, lineTo, moveTo } from "./ChartCurves.js";
import { swiftMin } from "./ChartMath.js";

const CORNER_RADIUS = 0.09;
// From a corner of a circle's quarter to its curve's control points, for a radius of 1.
const CIRCLE_CONTROL = 0.5523;
const SQUARE_HALF = 0.455;
const DIAMOND_HALF = 0.577;
const point = (x, y) => ({ x, y });

const POLYGONS = {
    square: [point(-SQUARE_HALF, -SQUARE_HALF), point(SQUARE_HALF, -SQUARE_HALF), point(SQUARE_HALF, SQUARE_HALF), point(-SQUARE_HALF, SQUARE_HALF)],
    triangle: [point(0, -0.551), point(0.61, 0.485), point(-0.61, 0.485)],
    diamond: [point(0, -DIAMOND_HALF), point(DIAMOND_HALF, 0), point(0, DIAMOND_HALF), point(-DIAMOND_HALF, 0)],
    pentagon: [0, 1, 2, 3, 4].map((index) => {
        const angle = -Math.PI / 2 + (index * 2 * Math.PI) / 5;
        return point(0.584 * Math.cos(angle), 0.584 * Math.sin(angle) + 0.046);
    }),
};
const BARS = {
    plus: { length: 1.14, thickness: 0.37, degrees: [0, 90] },
    cross: { length: 1.08, thickness: 0.37, degrees: [45, 135] },
    asterisk: { length: 1.15, thickness: 0.295, degrees: [0, 60, 120] },
};

// Whether a symbol has an inside: on a line it is then an outline, and the line stops at it. Plus, cross and asterisk
// stay solid there.
export const isHollowOnALine = (symbol) => BARS[symbol] === undefined;

export function symbolOutline(symbol, center, side) {
    if (symbol === "circle") return circle(center, side / 2);
    return BARS[symbol] ? bars(BARS[symbol], center, side) : rounded(POLYGONS[symbol], center, side);
}

function circle(center, radius) {
    const control = radius * CIRCLE_CONTROL;
    const at = (x, y) => point(center.x + x, center.y + y);
    return [
        moveTo(at(radius, 0)),
        curveTo(at(radius, control), at(control, radius), at(0, radius)),
        curveTo(at(-control, radius), at(-radius, control), at(-radius, 0)),
        curveTo(at(-radius, -control), at(-control, -radius), at(0, -radius)),
        curveTo(at(control, -radius), at(radius, -control), at(radius, 0)),
        CLOSE,
    ];
}

// Upright bars turned around the middle. They overlap, and a nonzero fill draws them as one.
function bars({ length, thickness, degrees }, center, side) {
    const halfLength = length / 2;
    const half = thickness / 2;
    return degrees.flatMap((angle) => {
        const sine = Math.sin((angle * Math.PI) / 180);
        const cosine = Math.cos((angle * Math.PI) / 180);
        const corners = [[-half, -halfLength], [half, -halfLength], [half, halfLength], [-half, halfLength]];
        return rounded(corners.map(([x, y]) => point(x * cosine - y * sine, x * sine + y * cosine)), center, side);
    });
}

// A closed shape of `corners`, in a box of 1 around 0, each corner rounded to the same radius.
function rounded(corners, center, side) {
    const placed = ({ x, y }) => point(center.x + x * side, center.y + y * side);
    const toward = (from, to, share) => point(from.x + (to.x - from.x) * share, from.y + (to.y - from.y) * share);
    const elements = corners.flatMap((corner, index) => {
        const before = corners[(index + corners.length - 1) % corners.length];
        const after = corners[(index + 1) % corners.length];
        const backward = point(before.x - corner.x, before.y - corner.y);
        const forward = point(after.x - corner.x, after.y - corner.y);
        const toBefore = Math.hypot(backward.x, backward.y);
        const toAfter = Math.hypot(forward.x, forward.y);
        const cosine = (backward.x * forward.x + backward.y * forward.y) / (toBefore * toAfter);
        // Where a circle of the radius touches the two sides.
        const reach = swiftMin(CORNER_RADIUS / Math.sqrt((1 - cosine) / (1 + cosine)), swiftMin(toBefore, toAfter) / 2);
        const start = toward(corner, before, reach / toBefore);
        const end = toward(corner, after, reach / toAfter);
        return [index === 0 ? moveTo(placed(start)) : lineTo(placed(start)),
            curveTo(placed(toward(start, corner, 2 / 3)), placed(toward(end, corner, 2 / 3)), placed(end))];
    });
    return [...elements, CLOSE];
}
