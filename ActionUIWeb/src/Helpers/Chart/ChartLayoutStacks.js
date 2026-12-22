// ChartLayoutStacks.js - how bars and areas stack: each stacking mark's reach along its value axis, known before any axis
// is. The port of ChartLayout+Stacks.swift, after the Android library's ChartLayoutStacks.kt.
//
// Bars at one position stack in row order, those below 0 downward. A normalized stack is that as a percentage of the longer
// side, on an axis of plain numbers (a rule at 40 sits at 40 of 100); a centered one is that moved so its two ends are as
// far from 0.

import { swiftMax, swiftMin } from "./ChartMath.js";
import { dateBin } from "./ChartScales.js";

const PERCENT = 100;

// A number or an integer scalar's value; null for any other.
export const numberOf = (scalar) => (scalar?.type === "number" || scalar?.type === "integer" ? scalar.value : null);

// What marks stack by: their kind (a bar and an area at one place do not stack, measured on macOS 27), direction and
// position, one for a date bin however the dates in it differ and one for a number written as an integer or not, and a
// position scale's name, as only marks in one slot stack.
function stackKey(instance, vertical, positionAxis) {
    const { kind, values } = instance.mark;
    const scalar = positionAxis === null ? undefined : instance.values[positionAxis];
    let position = ["none"];
    if (scalar?.type === "string") position = ["category", scalar.value];
    else if (scalar?.type === "date") position = ["date", String(dateBin(scalar.value, values[positionAxis]?.unit)[0])];
    else if (scalar) position = ["number", String(scalar.value)];
    return JSON.stringify([kind, vertical, position, instance.positionKey]);
}

// The value of a bar or an area that stacks, and where: { value, vertical, key }. null for one that spans two values of its
// own or has no number.
function stackedValue(instance) {
    const { kind, form } = instance.mark;
    if (kind !== "BarMark" && kind !== "AreaMark") return null;
    const x = numberOf(instance.values.x);
    const y = numberOf(instance.values.y);
    let vertical;
    let positionAxis = null;
    if (form === "xy" || form === "xySeries") {
        vertical = !(x !== null && y === null);
        positionAxis = vertical ? "x" : "y";
    } else if (form === "xPoints") {
        vertical = false;
    } else if (form === "yPoints") {
        vertical = true;
    } else {
        return null;
    }
    const value = vertical ? y : x;
    return value === null ? null : { value, vertical, key: stackKey(instance, vertical, positionAxis) };
}

// Each stacking bar's span, a Map from its instance's index to { vertical, low, high, whole }: `whole` is the reach
// [low, high] of its whole stack, which rounds as one shape. Bars at one position and in one direction stack in row order,
// out from 0 on each side. Normalized divides that by the longer side; center moves it so its ends are as far from 0
// (measured on macOS 27, negatives included).
export function stacksOf(instances) {
    const entries = [];
    const totals = new Map();
    const sidesIn = (map, key) => {
        if (!map.has(key)) map.set(key, { positive: 0, negative: 0 });
        return map.get(key);
    };
    instances.forEach((instance, index) => {
        const stacked = stackedValue(instance);
        if (!stacked || !Number.isFinite(stacked.value)) return;
        entries.push({ index, stacking: instance.mark.stacking, ...stacked });
        sidesIn(totals, stacked.key)[stacked.value >= 0 ? "positive" : "negative"] += stacked.value;
    });
    const reached = new Map();
    const wholes = new Map();
    const spans = new Map();
    for (const { index, value, vertical, key, stacking } of entries) {
        let low = 0;
        let high = value;
        if (stacking !== "unstacked") {
            const sides = sidesIn(reached, key);
            const side = value >= 0 ? "positive" : "negative";
            low = sides[side];
            high = low + value;
            sides[side] = high;
        }
        const total = totals.get(key);
        if (stacking === "normalized") {
            const longest = swiftMax(total.positive, -total.negative);
            low = longest === 0 ? 0 : (low / longest) * PERCENT;
            high = longest === 0 ? 0 : (high / longest) * PERCENT;
        } else if (stacking === "center") {
            const shift = (total.positive + total.negative) / 2;
            low -= shift;
            high -= shift;
        }
        if (stacking !== "unstacked") {
            const known = wholes.get(key) ?? [low, high];
            wholes.set(key, [swiftMin(known[0], low, high), swiftMax(known[1], low, high)]);
        }
        spans.set(index, { vertical, low, high, whole: [swiftMin(low, high), swiftMax(low, high)] });
    }
    for (const { index, key, stacking } of entries) if (stacking !== "unstacked") spans.get(index).whole = wholes.get(key);
    return spans;
}
