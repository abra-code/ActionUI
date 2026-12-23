// ChartLayoutPosition.js - where a mark's values land on the plot: on its axes, and in a position scale's slots. The port of
// ChartLayout+Position.swift, after the Android library's ChartLayoutPosition.kt.
//
// - A position scale gives each of its names a slot in every band or bin, in order of first use, so a band without a name
//   leaves that slot empty. The slots share what a bar would take, unless a span says otherwise, and on y a bar's room is
//   what the label's row leaves, while other marks have the whole band. A bar takes its usual part of its slot, and others
//   sit at its center. Stacks are per slot, and a position does not split a line. A date's bin is room for bars and
//   rectangles alone. A position acts on one axis, the mark's own: a start and end of categories move by a slot as a value
//   does, dates and numbers do not, and an inset past the room reverses the slots. A number or date falls along the room
//   from the middle of the band, all of it a bar's slot. A bar that stacks and has no position takes the first slot, and one
//   that does not, or a rectangle, the whole room, each in the first position's span.
// - A start and end on an axis of categories run from the edge of one band to the far edge of the other; dates with a unit go
//   in the middle of their bins, as a single value does.
// - Points given to a mark count from the plot's top leading corner.

import { swiftMax } from "./ChartMath.js";
import { positionName } from "./ChartMarkInstances.js";

const BAR_RATIO = 0.7;
const UNBINNED_BAR_THICKNESS = 8;

// How thick a bar is in `room`, the width of its band or bin. A value that has neither gives no room: automatic is a fixed
// size there and a ratio nothing (measured on macOS 27).
export function barThickness(dimension, room) {
    switch (dimension.kind) {
        case "fixed": return dimension.value;
        case "ratio": return room * dimension.value;
        case "inset": return swiftMax(room - 2 * dimension.value, 0);
        default: return room > 0 ? room * BAR_RATIO : UNBINNED_BAR_THICKNESS;
    }
}

const isSized = ({ kind }) => kind === "BarMark" || kind === "RectangleMark";

// Where a mark's value goes on `key`'s axis, moved to its slot; null when it has none.
export function placeOf(layout, instance, key, scale) {
    const value = instance.values[key];
    const place = value ? scale.place(value, instance.mark.values[key]?.unit) : null;
    return place === null ? null : place + (slotOf(layout, instance, key, scale)?.shift ?? 0);
}

// Where a position scale puts a mark on `key`'s axis: { shift, width }, how far it moves from the middle of its band or bin
// and its slot's width, negative when an inset passes the room. `room` is that of a bar on y bands, and a bar without a
// position takes the first slot if it stacks. null without one (all measured on macOS 27).
export function slotOf({ styles }, instance, key, scale, { room = null, isStacked = false } = {}) {
    if (instance.positionAxis !== key) return null;
    const sized = isSized(instance.mark);
    const first = styles.firstPosition;
    let span;
    if (instance.positionKey !== null) span = instance.positionSpan;
    else if (sized && first?.axis === key) span = first.span;
    else return null;
    const value = instance.values[key];
    const unit = instance.mark.values[key]?.unit;
    const whole = room ?? (sized ? (value ? scale.binWidth(value, unit) : 0) : Math.abs(scale.bandWidth));
    let all;
    if (span.kind === "automatic" && whole <= 0 && !sized) all = 0;
    else if (span.kind === "inset") all = whole - 2 * span.value;
    else all = barThickness(span, whole);
    // A bar's or a rectangle's slots run with a date bin on an axis that runs backward. Other marks and dates without a unit,
    // which have no bin, keep their order (measured on macOS 27).
    const along = scale.kind === "dates" && sized && unit && scale.end < scale.start ? -1 : 1;
    if (instance.positionValue) return { shift: along * styles.positionShare(instance.positionValue.start) * all, width: all };
    const name = positionName(instance);
    if (name === null) {
        if (!isStacked) return { shift: 0, width: all };
        const width = all / Math.max(styles.positionSlots, 1);
        return { shift: along * (width / 2 - all / 2), width };
    }
    const place = styles.positionSlot(name);
    if (place === undefined) return null;
    const width = all / styles.positionSlots;
    return { shift: along * ((place + 0.5) * width - all / 2), width };
}

// Where a mark's value goes on an axis. A coordinate in points counts from the plot's corner; a missing one is its middle.
export function coordinateOf(layout, instance, key, scale, origin, length) {
    if (instance.values[key]) return placeOf(layout, instance, key, scale);
    const point = instance.mark.points[key];
    return origin + (point ?? length / 2);
}

// The points a start and an end span on an axis, [start, end]: the middles of their date bins, or the outer edges of their
// bands (measured on macOS 27: a pair of categories covers both whole). null when either has no place.
export function spanOnAxis(layout, instance, side, scale) {
    const startKey = `${side}Start`;
    const endKey = `${side}End`;
    const { values } = instance;
    if (!values[startKey] || !values[endKey]) return null;
    const unit = instance.mark.values[startKey]?.unit ?? instance.mark.values[endKey]?.unit;
    const low = scale.place(values[startKey], unit);
    const high = scale.place(values[endKey], unit);
    if (low === null || high === null) return null;
    const shift = scale.isBands ? slotOf(layout, instance, side, scale, { room: Math.abs(scale.bandWidth) })?.shift ?? 0 : 0;
    return [low - scale.bandWidth / 2 + shift, high + scale.bandWidth / 2 + shift];
}

// A span in points from the plot's corner, or the plot's whole run where a mark gives none.
export function spanInPoints({ mark }, side, plot) {
    const [origin, length] = side === "x" ? [plot.x, plot.width] : [plot.y, plot.height];
    const start = mark.points[`${side}Start`];
    const end = mark.points[`${side}End`];
    return [origin + (start ?? 0), origin + (end ?? length)];
}
