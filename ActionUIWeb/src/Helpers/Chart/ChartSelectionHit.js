// ChartSelectionHit.js - a place in a laid-out chart read as a selection, as Swift Charts' selection gestures read one. The port
// of ActionUIRendererShared/Sources/Chart/ChartSelectionHit.swift, after the Android library's ChartSelectionHit.kt.
//
// - A value on an axis is what the place stands for on its scale: the band under it on a category axis, the number or instant on a
//   number or date axis (an integer axis gives the nearest whole number). Only places in the plot select.
// - A range is the values at the two ends of a drag, in order, each end held to the plot.
// - An angle is the place's direction from the plot's center, clockwise from the top, as a share of the sum of the sectors'
//   positive values, as Swift Charts reads chartAngleSelection; its row is the first sector, in order, whose running sum reaches it.

import { swiftMax, swiftMin, swiftRounded } from "./ChartMath.js";
import { numberOf } from "./ChartLayoutStacks.js";

export const isInPlot = ({ x, y, width, height }, point) => point.x >= x && point.x <= x + width && point.y >= y && point.y <= y + height;

// The scalar at `point` on the axis "x" or "y", of the axis's `type`; null outside the plot.
export function valueAtPoint(point, axis, type, geometry) {
    return type && isInPlot(geometry.plot, point) ? geometry[axis].valueAt(point[axis], type) : null;
}

// The range a drag from `start` to `end` covers on an axis, { kind: "range", start, end }, its ends held to the plot, in order; null
// where the axis has no values.
export function rangeBetweenPoints(start, end, axis, type, geometry) {
    const { x, y, width, height } = geometry.plot;
    const inPlot = (point) => ({ x: swiftMin(swiftMax(point.x, x), x + width), y: swiftMin(swiftMax(point.y, y), y + height) });
    const first = valueAtPoint(inPlot(start), axis, type, geometry);
    const second = valueAtPoint(inPlot(end), axis, type, geometry);
    if (!first || !second) return null;
    return isInOrder(first, second) ? { kind: "range", start: first, end: second } : { kind: "range", start: second, end: first };
}

// Whether the scalar `a` comes before `b`, or is `b`.
function isInOrder(a, b) {
    if (a.type !== "string") return a.value <= b.value;
    // Swift orders text by its Unicode scalars; JavaScript's < compares UTF-16 units, which differ past U+FFFF.
    const first = Array.from(a.value, (character) => character.codePointAt(0));
    const second = Array.from(b.value, (character) => character.codePointAt(0));
    const index = first.findIndex((scalar, at) => scalar !== second[at]);
    return index < 0 || (index < second.length && first[index] < second[index]);
}

// The angle at `point` in the sectors' values, and the row of the sector there, { angle, row }; null outside the plot or without
// sectors that add up to more than 0. An integer `type` gives the nearest whole number.
export function angleAtPoint(point, instances, type, { plot }) {
    if (!isInPlot(plot, point)) return null;
    const sectors = instances.filter(({ mark, readsSelection }) => mark.kind === "SectorMark" && !readsSelection)
        .map(({ values, row }) => ({ value: numberOf(values.angle), row })).filter(({ value }) => Number.isFinite(value) && value > 0);
    const sum = sectors.reduce((total, { value }) => total + value, 0);
    const dx = point.x - (plot.x + plot.width / 2);
    const dy = point.y - (plot.y + plot.height / 2);
    if (!(sum > 0 && Number.isFinite(sum)) || (dx === 0 && dy === 0)) return null;
    let direction = Math.atan2(dx, -dy);
    if (direction < 0) direction += 2 * Math.PI;
    let angle = (direction / (2 * Math.PI)) * sum;
    if (type === "integer") angle = swiftRounded(angle);
    let end = 0;
    for (const { value, row } of sectors) {
        end += value;
        if (angle <= end) return { angle, row };
    }
    return { angle, row: sectors.at(-1).row };
}
