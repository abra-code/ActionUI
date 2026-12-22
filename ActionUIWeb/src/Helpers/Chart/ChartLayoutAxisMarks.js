// ChartLayoutAxisMarks.js - what an axis draws, Swift Charts' default marks or its AxisMarks: gridlines, ticks and labels.
// The port of ChartLayout+AxisMarks.swift, after the Android library's ChartLayoutAxisMarks.kt.
//
// - The y axis is on the trailing side, with solid gridlines at its ticks.
// - Categories are bands of equal width, in order of first use, with dashed lines at the band edges on x and solid ones on
//   y. On y their labels take no room: each sits on the top line of its band, inside the plot at the leading edge or just
//   past it at the trailing edge, and nothing thins or clips them. A bar there has only what a label's row leaves of its
//   band; on a tight axis that is less than nothing, it draws at that size and runs past its band. Other marks stay at the
//   band's center. Automatic marks sit at the leading edge, and a tick there runs into the plot.
// - Number and date ticks on the x axis have a dashed line, and their label starts at the tick.
// - An AxisMarks chooses its ticks and draws in its own way: desiredCount is the count of ticks an automatic axis aims for,
//   and explicit values or a stride change the ticks, not the domain, which holds what each automatic AxisMarks widens it
//   to. A list of names on bands changes nothing. Marks with content draw only that content, each entry its own way. Lines
//   on x and on bands are dashed, and on bands they sit at the band edges, centered or not. A tick's given length adds to
//   the room around the plot and moves no label.
// - A label's anchor counts only in these (measured on macOS 27): on x topTrailing and bottomTrailing end it before its tick
//   or its band's end, and bottomLeading and bottomTrailing put it inside the plot; on a y axis of numbers top and bottom
//   put it under or over its tick, and the side that faces the plot puts it inside. A centered label on x numbers and dates
//   sits between its tick and the next.
//
// A group is one thing an AxisMarks draws, or Swift Charts' default marks: { ticks, edge, grid, tick, label, inView }: the
// ticks, the edge its labels and ticks are on, and what it draws at them. `grid` and `tick` are lines { ink, stroke, length }:
// a gridline across the plot, running `length` past it, or a tick that is only that part outside it. `label` is
// { ink, anchor, centered, offset }. `inView` is where lines may go on a scrolled axis, [low, high] in points: its band lines
// past the plot are left out.

import { calendar } from "./ChartCalendar.js";
import { automaticTicks, axisMarksOf, dateLabels, dateTicks, numberTicks } from "./ChartLayoutAxes.js";
import { largest, swiftMax, swiftMin } from "./ChartMath.js";
import { isBottom, isLeading, isTop, isTrailing, makeStroke } from "./ChartModel.js";
import { GRID_INK, LABEL_GAP, LABEL_INK, colorInk, pointAt } from "./ChartPrimitives.js";
import { MAX_STRIDE_MARKS, axisStride, dateSkeleton, fractionDigitsOfStep, fractionDigitsOfValues, insideTicks, multiples, strideDates } from "./ChartScales.js";

// How far an AxisTick of automatic length runs past the plot, into the labels' room.
const X_TICK_LENGTH = 6;
const Y_TICK_LENGTH = 4;
const NO_OFFSET = { width: 0, height: 0 };

const line = (from, to, { ink, stroke }) => ({ kind: "line", from, to, ink, stroke });
const text = (label, position, alignment, ink) => ({ kind: "text", text: label, position, alignment, ink });

function edgeOf({ position }, isX, isBands = false) {
    if (isX) return position === "top" ? position : "bottom";
    if (position === "leading" || position === "trailing") return position;
    return position === "automatic" && isBands ? "leading" : "trailing";
}

// The edges that hold labels, a Set, known before any tick is.
export const labelEdges = (spec, isX) => new Set(axisMarksOf(spec)
    .filter(({ items }) => items === null || items.some(({ kind }) => kind === "valueLabel")).map((marks) => edgeOf(marks, isX)));

// The height of a row of x labels: the room the plot leaves for it, which Swift Charts' default x gridline runs through to
// its far side. The gap to the plot, then a line of text rounded up to a whole point (measured on macOS 27.2 and iOS 27.2).
export const xLabelRowHeight = (metrics) => LABEL_GAP + Math.ceil(metrics.size("0").height);

// What ticks add to the room on an edge: a given length, and an automatic one on a y axis, however long the labels there;
// they run on under the labels (measured on macOS 27).
export function tickRoom(spec, isX, edge, isBands = false) {
    let room = 0;
    for (const marks of axisMarksOf(spec)) {
        if (edgeOf(marks, isX, isBands) !== edge) continue;
        for (const { kind, length } of marks.items ?? []) {
            if (kind !== "tick") continue;
            if (length.kind === "fixed") room = swiftMax(room, length.length);
            else if (length.kind === "automatic" && !isX) room = swiftMax(room, Y_TICK_LENGTH);
        }
    }
    return room;
}

export function axisGroups({ metrics, defaults }, spec, axis, isX, window) {
    // Lines are dashed on x and plain on y (measured on macOS 27 and iOS 27).
    const lineStroke = makeStroke(isX ? { dash: defaults.gridDash } : {});
    const group = (fields) => ({ grid: null, tick: null, label: null, inView: null, ...fields });
    return axisMarksOf(spec).flatMap((marks) => {
        const ticks = ticksOf(marks, axis, window, metrics);
        const edge = edgeOf(marks, isX, axis.scale.isBands);
        if (marks.items === null) {
            // Swift Charts' default: on x the dashed gridline runs on through the labels' row to its far side, and grows with
            // it (measured on macOS 27.2 and iOS 27.2, Dynamic Type too).
            const grid = { ink: GRID_INK, stroke: marks.stroke ?? lineStroke, length: isX ? xLabelRowHeight(metrics) : 0 };
            const label = { ink: LABEL_INK, anchor: null, centered: false, offset: NO_OFFSET };
            return [group({ ticks: formattedTicks(ticks, marks.format, metrics), edge, grid, label })];
        }
        // Every entry draws, two labels or gridlines of one AxisMarks too (measured on macOS 27).
        return marks.items.map((item) => {
            const ink = item.foregroundStyle && colorInk(item.foregroundStyle);
            if (item.kind === "gridLine") return group({ ticks, edge, grid: { ink: ink ?? GRID_INK, stroke: item.stroke ?? lineStroke, length: 0 } });
            if (item.kind === "tick") {
                return group({ ticks, edge, tick: { ink: ink ?? GRID_INK, stroke: item.stroke ?? lineStroke, length: tickLength(item.length, ticks, isX, metrics) } });
            }
            const label = { ink: ink ?? LABEL_INK, anchor: item.anchor, centered: item.centered === true, offset: item.offset ?? NO_OFFSET };
            return group({ ticks: formattedTicks(ticks, item.format, metrics), edge, label });
        });
    });
}

// How far a tick runs: to the far side of a label, across an axis's labels (measured on macOS 27).
function tickLength(length, ticks, isX, metrics) {
    if (length.kind === "automatic") return isX ? X_TICK_LENGTH : Y_TICK_LENGTH;
    if (length.kind === "fixed") return length.length;
    const sizes = ticks.map(({ label }) => metrics.size(label));
    return (largest(sizes.map(({ width, height }) => (isX ? height : width))) ?? 0) + LABEL_GAP + length.extendPastBy;
}

function formattedTicks(ticks, format, metrics) {
    if (!format) return ticks;
    return ticks.map((tick) => {
        const { type, value } = tick.value;
        if (format.kind === "number" && (type === "number" || type === "integer")) return { value: tick.value, label: metrics.formatted(value, format.spec) };
        if (format.kind === "date" && type === "date") return { value: tick.value, label: metrics.date(value, dateSkeleton(format.format)) };
        return tick;
    });
}

const ascending = (values) => [...values].sort((a, b) => a - b);

// The ticks an AxisMarks asks for. Values outside the domain have no tick; they do not move it. A stride or a list past
// MAX_STRIDE_MARKS is automatic values: a draw of 100,000 lines would run out of memory. A list is in the axis's order, and a
// list of names on bands changes nothing (measured on macOS 27).
function ticksOf({ values }, axis, window, metrics) {
    const { kind, lo, hi } = axis.scale;
    const chosen = (numbers) => numberTicks(numbers, fractionDigitsOfValues(numbers), metrics);
    const isShown = (value) => value >= lo && value <= hi;
    if (kind === "numbers") {
        if (values.kind === "automatic" && (values.desiredCount !== null || values.roundLowerBound !== null || values.roundUpperBound !== null)) {
            const { steps } = axis;
            if (!steps) return axis.ticks;
            const { ticks, step } = steps.exact ? insideTicks(steps.lo, steps.hi, values.desiredCount ?? undefined) : automaticTicks(steps.lo, steps.hi, values);
            return numberTicks(ticks, fractionDigitsOfStep(step), metrics);
        }
        if (values.kind === "numberStride" && hi > lo && (hi - lo) / values.step <= MAX_STRIDE_MARKS) return chosen(multiples(values.step, lo, hi));
        if (values.kind === "numbers") {
            const shown = values.values.filter(isShown);
            if (shown.length <= MAX_STRIDE_MARKS) return chosen(ascending(shown));
        }
    } else if (kind === "dates") {
        if (values.kind === "automatic" && values.desiredCount !== null) {
            // The count is axisStride's ideal (measured on macOS 27). On an axis that scrolls, it is the count in the window,
            // and the stride runs on over the rest of the domain (measured on iOS 27.2: 5 over a 24-hour window of 3 days
            // ticks every 6 hours).
            return dateTicks(lo, hi, axisStride(lo, window ? lo + window.visible : hi, values.desiredCount), metrics);
        }
        if (values.kind === "calendarStride") {
            const dates = strideDates(lo, hi, values);
            if (dates.length < MAX_STRIDE_MARKS) return dateLabels(dates, values.unit, metrics);
        }
        if (values.kind === "dates") {
            const shown = values.values.filter(isShown);
            if (shown.length <= MAX_STRIDE_MARKS) return dateLabels(ascending(shown), labelUnit(values.values), metrics);
        }
    }
    return axis.ticks;
}

// The unit listed dates are labeled in: the finest part of the day any of them sets; at midnight, the coarsest unit all of
// them start (measured on macOS 27): noon Dec 1 and Jan 1 are "12 PM" (and noon Nov 15, Dec 1, Jan 1 "Nov 15 at 12 PM" ...);
// midnight Dec 1 and Jan 1 are "Dec" and "Jan", Jan 1 of 2026, 2027 and 2028 "2026" ..., and Nov 15, Dec 1, Jan 1
// "Nov 15" .... A date written without a time is the start of its day here. Dates outside the domain count too: midnight
// Oct 15 (not drawn), Dec 1, Jan 1 are "Dec 1", "Jan 1".
function labelUnit(dates) {
    const parts = dates.map((date) => calendar().dateComponents(date));
    for (const unit of ["second", "minute", "hour"]) if (parts.some((part) => part[unit] !== 0)) return unit;
    if (!parts.every(({ day }) => day === 1)) return "day";
    return parts.every(({ month }) => month === 1) ? "year" : "month";
}

// How many bands a label takes that needs `room` points, so labels never overlap, and their lines, which would otherwise
// fill a tight axis.
function bandStride(scale, room) {
    const band = Math.abs(scale.bandWidth);
    return scale.isBands && band > 0 ? Math.max(1, swiftMin(Math.ceil(room / band), scale.names.size + 1)) : 1;
}

// A tick's place among those a tight axis thins: on bands its band, so the labels of a scrolled axis, which has only the
// ticks in view, stay on the bands of its lines; else its place in the list.
const thinnedPlace = (tick, scale, index) => (scale.isBands ? scale.names.get(tick.value.value) ?? index : index);

// A band's lines are at its edges, centered or not (measured on macOS 27).
function linePositions({ ticks, inView }, scale, every) {
    if (!scale.isBands) return ticks.map(({ value }) => scale.place(value)).filter((place) => place !== null);
    const places = [];
    for (let edge = 0; edge <= scale.names.size; edge += every) {
        const place = scale.start + edge * scale.bandWidth;
        if (!inView || (place >= inView[0] && place <= inView[1])) places.push(place);
    }
    return places;
}

export function appendYGroup(group, scale, plot, lineHeight, primitives) {
    const { grid, tick, label } = group;
    const left = plot.x;
    const right = plot.x + plot.width;
    const trailing = group.edge === "trailing";
    const { isBands } = scale;
    // Bands keep every line and label however tight; only lines under a point apart thin.
    const every = bandStride(scale, 1);
    if (grid) {
        for (const y of linePositions(group, scale, every)) {
            primitives.push(line(pointAt(trailing ? left : left - grid.length, y), pointAt(trailing ? right + grid.length : right, y), grid));
        }
    }
    if (tick) {
        for (const y of linePositions(group, scale, every)) {
            // Out from the plot, and on bands into it (measured on macOS 27).
            const start = trailing ? right : left;
            primitives.push(line(pointAt(start, y), pointAt(start + (trailing !== isBands ? tick.length : -tick.length), y), tick));
        }
    }
    if (!label) return;
    const { anchor, offset } = label;
    // The anchor's side that faces the plot puts a label inside it, on either edge. On bands a label starts past its edge,
    // unless a trailing anchor ends it there (measured on macOS 27).
    const inward = trailing ? isTrailing(anchor) : isLeading(anchor);
    const rightward = isBands ? !isTrailing(anchor) : trailing !== inward;
    const x = (trailing ? right : left) + (rightward ? LABEL_GAP : -LABEL_GAP);
    group.ticks.forEach((each, index) => {
        if (thinnedPlace(each, scale, index) % every !== 0) return;
        let y = scale.place(each.value);
        if (y === null) return;
        // A band's tick is its top line.
        if (isBands) y -= Math.abs(scale.bandWidth) / 2;
        let alignment = 0.5;
        // Under or over its tick, one that would then pass the plot's end is left out.
        if (isTop(anchor)) {
            y += LABEL_GAP;
            alignment = 0;
            if (!(y + lineHeight <= plot.y + plot.height)) return;
        } else if (isBottom(anchor)) {
            y -= LABEL_GAP;
            alignment = 1;
            if (!(y - lineHeight >= plot.y)) return;
        }
        primitives.push(text(each.label, pointAt(x + offset.width, y + offset.height), pointAt(rightward ? 0 : 1, alignment), label.ink));
    });
}

export function appendXGroup(group, scale, plot, metrics, primitives) {
    if (scale.kind === "none") return;
    const { grid, tick, label } = group;
    const top = plot.y;
    const bottom = plot.y + plot.height;
    const below = group.edge === "bottom";
    const edgeY = below ? bottom : top;
    const outward = below ? 1 : -1;
    // Labels wider than their band show every few bands.
    const every = scale.isBands ? bandStride(scale, (largest(group.ticks.map((each) => metrics.size(each.label).width)) ?? 0) + LABEL_GAP) : 1;
    if (grid) {
        for (const x of linePositions(group, scale, every)) {
            primitives.push(line(pointAt(x, below ? top : bottom), pointAt(x, edgeY + outward * grid.length), grid));
        }
    }
    if (tick) {
        for (const x of linePositions(group, scale, every)) primitives.push(line(pointAt(x, edgeY), pointAt(x, edgeY + outward * tick.length), tick));
    }
    if (!label) return;
    const { anchor, offset } = label;
    const inside = anchor === "bottomLeading" || anchor === "bottomTrailing";
    const ending = anchor === "topTrailing" || anchor === "bottomTrailing";
    const labelY = edgeY + (inside ? -outward : outward) * LABEL_GAP + offset.height;
    const textY = below !== inside ? 0 : 1;
    if (scale.isBands) {
        group.ticks.forEach((each, index) => {
            const center = scale.place(each.value);
            if (thinnedPlace(each, scale, index) % every !== 0 || center === null) return;
            const x = ending ? center + Math.abs(scale.bandWidth) / 2 - LABEL_GAP : center;
            primitives.push(text(each.label, pointAt(x + offset.width, labelY), pointAt(ending ? 1 : 0.5, textY), label.ink));
        });
        return;
    }
    const right = plot.x + plot.width;
    // On an axis that runs right to left a label ends at its tick (measured on macOS 27).
    const backward = scale.end < scale.start;
    let nextFree = backward ? Infinity : -Infinity;
    const places = group.ticks.map((each) => ({ text: each.label, x: scale.place(each.value) })).filter(({ x }) => x !== null);
    places.forEach((place, index) => {
        // A label starts at its tick; one that would pass the plot's end or the label before it is left out. A centered one
        // sits between its tick and the next, and the last, which has none, stays at its tick (measured on macOS 27).
        const { width } = metrics.size(place.text);
        let start = backward || ending ? place.x - LABEL_GAP - width : place.x + LABEL_GAP;
        if (label.centered && index + 1 < places.length) start = (place.x + places[index + 1].x - width) / 2;
        const fits = backward ? start + width <= nextFree && start >= plot.x
            : start >= nextFree && start + width <= right && (!ending || start >= plot.x);
        if (!fits) return;
        primitives.push(text(place.text, pointAt(start + offset.width, labelY), pointAt(0, textY), label.ink));
        nextFree = backward ? start - LABEL_GAP : start + width + LABEL_GAP;
    });
}
