// ChartLayoutBars.js - bars and rectangles: their size and their rounded corners. The port of ChartLayout+Bars.swift, after
// the Android library's ChartLayoutBars.kt.
//
// - A bar takes 0.7 of its band or date bin, and 8 points where a value has neither.
// - A bar has a corner of 2 unless given. A stack, or a bar on its own on 0, rounds as one shape that cuts its parts: an end at
//   0 stays square, so one that stands on 0 rounds only its tip, facing its own way, and a centered stack both ends; a bar
//   from a start to an end rounds all four. A corner stops at half across, and at half the length, or the whole of it with one
//   end to round. A RectangleMark takes a bar's forms and sizes, 8 at a number on either axis, with no corner unless given, and
//   then all four.

import { barThickness, slotOf, spanInPoints, spanOnAxis } from "./ChartLayoutPosition.js";
import { swiftMax, swiftMin } from "./ChartMath.js";
import { rectAt } from "./ChartPrimitives.js";

const DEFAULT_BAR_CORNER = 2;
// Thinner bars stay plain rectangles: no corner would show.
const THINNEST_ROUNDED_BAR = 1;

// How thick a bar is in a slot, which an inset measures by its size.
function slotThickness(dimension, slotWidth) {
    const room = Math.abs(slotWidth);
    return dimension.kind === "inset" ? Math.abs(room - 2 * dimension.value) : barThickness(dimension, room);
}

// How a mark's form gives each side: across its value's band or bin, from a start to an end, or in points.
const FORM_SIDES = {
    xy: ["across", "across"], // no number on either axis: a block where the two values meet
    xPoints: ["across", "points"], yPoints: ["points", "across"],
    xPair: ["across", "span"], pairY: ["span", "across"],
    pointsPair: ["points", "span"], pairPoints: ["span", "points"],
    pairPair: ["span", "span"], pointsOnly: ["points", "points"],
};

// The rectangle of a bar or a RectangleMark, or null. `bandLabelRow` is the room a label takes of a y band.
export function barRect(layout, instance, stack, scales, plot, bandLabelRow) {
    const { mark } = instance;
    const across = (side) => {
        const scale = scales[side];
        const dimension = side === "x" ? mark.width : mark.height;
        const value = instance.values[side];
        const unit = mark.values[side]?.unit;
        const center = value ? scale.place(value, unit) : null;
        if (center === null) return null;
        let thickness;
        let middle;
        // On y a bar has what its band's label leaves of the band, in any form. Room below nothing still counts, by its size
        // (measured on macOS 27: 4.2 high on bands of 12, no minimum).
        if (side === "y" && bandLabelRow > 0) {
            const band = Math.abs(scale.bandWidth);
            const room = band - bandLabelRow;
            const slot = slotOf(layout, instance, side, scale, { room: Math.abs(room), isStacked: stack !== undefined });
            if (slot) thickness = slotThickness(dimension, slot.width);
            else thickness = dimension.kind === "inset" ? Math.abs(room - 2 * dimension.value) : barThickness(dimension, Math.abs(room));
            middle = center - band / 2 + bandLabelRow + room / 2 + (slot?.shift ?? 0);
        } else {
            const slot = slotOf(layout, instance, side, scale, { isStacked: stack !== undefined });
            thickness = slot ? slotThickness(dimension, slot.width) : barThickness(dimension, scale.binWidth(value, unit));
            middle = center + (slot?.shift ?? 0);
        }
        return [middle - thickness / 2, middle + thickness / 2];
    };
    const spanFor = (side, how) => {
        if (how === "across") return across(side);
        return how === "span" ? spanOnAxis(layout, instance, side, scales[side]) : spanInPoints(instance, side, plot);
    };

    const spans = { x: null, y: null };
    if (stack) {
        const along = stack.vertical ? "y" : "x";
        const other = stack.vertical ? "x" : "y";
        // A stacked bar stands on 0 even above another: no place for 0, no bars (measured on macOS 27).
        if (!Number.isFinite(scales[along].placeOfNumber(0))) return null;
        spans[along] = [scales[along].placeOfNumber(stack.low), scales[along].placeOfNumber(stack.high)];
        spans[other] = spanFor(other, mark.form === "xPoints" || mark.form === "yPoints" ? "points" : "across");
    } else {
        const sides = FORM_SIDES[mark.form];
        if (!sides) return null;
        spans.x = spanFor("x", sides[0]);
        spans.y = spanFor("y", sides[1]);
    }
    const { x, y } = spans;
    if (!x || !y) return null;
    return rectAt(swiftMin(x[0], x[1]), swiftMin(y[0], y[1]), Math.abs(x[1] - x[0]), Math.abs(y[1] - y[0]));
}

// The primitive of a bar's rectangle. A stack rounds as one shape, measured on macOS 27: a part under its corner is cut by it,
// an end at 0 stays square, and with one end to round a corner has the whole length. Others have four.
export function roundedBar(rect, instance, stack, scales, ink) {
    const { mark } = instance;
    const radius = mark.modifiers.find(({ kind }) => kind === "cornerRadius")?.radius ?? (mark.kind === "BarMark" ? DEFAULT_BAR_CORNER : 0);
    const plain = { kind: "rect", rect, ink };
    if (!(radius > 0)) return plain;
    const bar = (shape, topLeading, topTrailing, bottomTrailing, bottomLeading) => (
        { kind: "bar", rect, shape, corners: { topLeading, topTrailing, bottomTrailing, bottomLeading }, ink });
    if (!stack) {
        const side = swiftMin(rect.width, rect.height);
        if (!(side >= THINNEST_ROUNDED_BAR)) return plain;
        const corner = swiftMin(radius, side / 2);
        return bar(rect, corner, corner, corner, corner);
    }
    const { vertical, whole } = stack;
    const scale = vertical ? scales.y : scales.x;
    const lowEnd = scale.placeOfNumber(whole[0]);
    const highEnd = scale.placeOfNumber(whole[1]);
    const start = swiftMin(lowEnd, highEnd);
    const end = swiftMax(lowEnd, highEnd);
    const length = end - start;
    const [startValue, endValue] = lowEnd < highEnd ? whole : [whole[1], whole[0]];
    const [across, partStart, partLength] = vertical ? [rect.width, rect.y, rect.height] : [rect.height, rect.x, rect.width];
    if (!(across >= THINNEST_ROUNDED_BAR)) return plain;
    const corner = swiftMin(radius, across / 2, startValue !== 0 && endValue !== 0 ? length / 2 : length);
    const isCutAtStart = startValue !== 0 && partStart < start + corner;
    const isCutAtEnd = endValue !== 0 && partStart + partLength > end - corner;
    if (!isCutAtStart && !isCutAtEnd) return plain;
    const atStart = isCutAtStart ? corner : 0;
    const atEnd = isCutAtEnd ? corner : 0;
    if (vertical) return bar(rectAt(rect.x, start, rect.width, length), atStart, atStart, atEnd, atEnd);
    return bar(rectAt(start, rect.y, length, rect.height), atStart, atEnd, atEnd, atStart);
}
