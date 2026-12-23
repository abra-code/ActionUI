// ChartLayoutAxes.js - an axis from what the marks plot: its domain, its scale and its ticks, and its place on the plot.
// The port of ChartLayout+Axes.swift, after the Android library's ChartLayoutAxes.kt.
//
// - An automatic number domain includes 0 and is widened to whole steps, and a date axis covers each value's whole bin. An
//   explicit domain is exact; marks past it still draw, and a category it does not name does not. Labels of one axis share
//   their decimals. A domain of one value has no ticks and puts every mark in the middle.
// - Numbers rise up a y axis, and dates read down it, the earliest at the top.
//
// An axis is { scale, ticks, steps, reversed }: its scale without its points until it is placed; its ticks
// { value (a scalar), label } as a plain axis has them (an AxisMarks that says how makes its own); and `steps`, what an
// automatic AxisMarks steps over and whether that is an explicit domain, { lo, hi, exact }, null where a count of ticks
// means nothing: on a log scale, or over one value (measured on macOS 27).

import { largest, smallest, swiftMax, swiftMin } from "./ChartMath.js";
import {
    ChartAxisScale, IDEAL_TICKS, axisStride, dateBin, dateStride, fractionDigitsOfStep, insideTicks, powersOfTen, strideDates,
    symmetricLogTicks, transformOf, widenedTicks,
} from "./ChartScales.js";

const SIDES = { x: ["x", "xStart", "xEnd"], y: ["y", "yStart", "yEnd"] };

// What one axis plots, before it has points.
class ChartExtent {
    categories = new Set();
    lo = Infinity;
    hi = -Infinity;
    dates = null; // [first, last]

    add({ type, value }, unit) {
        if (type === "string") {
            this.categories.add(value);
        } else if (type === "date") {
            const [start, end] = dateBin(value, unit);
            this.dates = this.dates ? [Math.min(this.dates[0], start), Math.max(this.dates[1], end)] : [start, end];
        } else {
            this.addNumber(value);
        }
    }

    addNumber(number) {
        if (!Number.isFinite(number)) return;
        this.lo = swiftMin(this.lo, number);
        this.hi = swiftMax(this.hi, number);
    }
}

// What each axis plots: { x, y }.
export function extentsOf(instances, stacks) {
    const extents = { x: new ChartExtent(), y: new ChartExtent() };
    instances.forEach((instance, index) => {
        const stack = stacks.get(index);
        const stacksOn = stack ? (stack.vertical ? "y" : "x") : null;
        for (const [side, keys] of Object.entries(SIDES)) {
            if (side === stacksOn) continue;
            // As Apple's ChartContentBuilder opens them, a start and end share one unit.
            const unit = keys.map((key) => instance.mark.values[key]?.unit).find(Boolean) ?? null;
            for (const key of keys) if (instance.values[key]) extents[side].add(instance.values[key], unit);
        }
        if (stack) {
            extents[stacksOn].addNumber(stack.low);
            extents[stacksOn].addNumber(stack.high);
        }
    });
    return extents;
}

// The AxisMarks an axis draws; `marks` null or empty is Swift Charts' default one.
const DEFAULT_MARKS = [{ preset: "automatic", position: "automatic", values: { kind: "automatic", desiredCount: null, roundLowerBound: null, roundUpperBound: null },
    format: null, stroke: null, items: null }];
export function axisMarksOf(spec) {
    if (spec.visibility === "hidden") return [];
    return spec.marks?.length > 0 ? spec.marks : DEFAULT_MARKS;
}

export function makeAxis(extent, spec, metrics) {
    const { domain } = spec;
    const reversed = domain.kind === "automatic" && domain.reversed === true;
    if (domain.kind === "numbers") return numberAxis(spec, domain.low, domain.high, { exact: true, reversed }, metrics);
    // A name given twice is one band here. Swift Charts keeps a band for each, the first empty.
    const categories = [...(domain.kind === "strings" ? new Set(domain.names) : extent.categories)];
    if (categories.length > 0) {
        const names = new Map(categories.map((name, index) => [name, index]));
        const ticks = categories.map((name) => ({ value: { type: "string", value: name }, label: name }));
        return { scale: new ChartAxisScale({ kind: "bands", names }), ticks, steps: null, reversed };
    }
    const dates = domain.kind === "dates" ? [domain.low, domain.high] : extent.dates;
    if (dates) {
        const [lo, hi] = dates;
        // The stride comes from the span alone, not the plot's length; a label that would overlap the one before it is left
        // out (appendXGroup).
        return { scale: new ChartAxisScale({ kind: "dates", lo, hi }), ticks: dateTicks(lo, hi, axisStride(lo, hi), metrics), steps: null, reversed };
    }
    if (!(extent.lo <= extent.hi)) return { scale: new ChartAxisScale(), ticks: [], steps: null, reversed };
    const includesZero = domain.kind !== "automatic" || (domain.includesZero ?? true);
    const lo = includesZero ? swiftMin(extent.lo, 0) : extent.lo;
    const hi = includesZero ? swiftMax(extent.hi, 0) : extent.hi;
    return numberAxis(spec, lo, hi, { exact: false, reversed }, metrics);
}

function numberAxis(spec, lo, hi, { exact, reversed }, metrics) {
    const transform = transformOf(spec.scaleType);
    const scale = new ChartAxisScale({ kind: "numbers", lo, hi, transform });
    // One value, explicit or the only one plotted (measured on macOS 27).
    if (!(hi > lo)) return { scale, ticks: [], steps: null, reversed };
    if (transform.kind === "log") {
        const ticks = powersOfTen(lo, hi);
        return { scale, ticks: numberTicks(ticks, smallestDigits(ticks), metrics), steps: null, reversed };
    }
    if (transform.kind === "symmetricLog") {
        const axis = symmetricLogTicks(lo, hi, !exact);
        return { scale: scale.with({ lo: axis.lo, hi: axis.hi }), ticks: numberTicks(axis.ticks, smallestDigits(axis.ticks), metrics), steps: null, reversed };
    }
    const steps = { lo, hi, exact };
    if (exact) {
        const inside = insideTicks(lo, hi);
        return { scale, ticks: numberTicks(inside.ticks, fractionDigitsOfStep(inside.step), metrics), steps, reversed };
    }
    const plain = widenedTicks(lo, hi);
    // The domain holds what each automatic AxisMarks widens it to (measured on macOS 27: 4 and 8 ticks over values up to 90
    // are 0...100, in either order). A plain axis has one, and so has an axis whose AxisMarks all give their own values.
    const automatic = axisMarksOf(spec).filter(({ values }) => values.kind === "automatic");
    const domains = automatic.length === 0 ? [plain] : automatic.map(({ values }) => automaticTicks(lo, hi, values));
    return {
        scale: scale.with({ lo: smallest(domains.map((domain) => domain.lo)), hi: largest(domains.map((domain) => domain.hi)) }),
        ticks: numberTicks(plain.ticks, fractionDigitsOfStep(plain.step), metrics), steps, reversed,
    };
}

// The ticks of an automatic AxisMarks over a domain that widens.
export const automaticTicks = (lo, hi, values) => widenedTicks(lo, hi, {
    ideal: values.desiredCount ?? IDEAL_TICKS, roundLower: values.roundLowerBound ?? true, roundUpper: values.roundUpperBound ?? true,
});

// Ticks at numbers, labeled with this many decimals and 0 with none.
export const numberTicks = (numbers, digits, metrics) => numbers.map((number) => (
    { value: { type: "number", value: number }, label: metrics.number(number, number === 0 ? 0 : digits) }));

// Powers of ten have no step: their labels take the decimals of the smallest, as 0.01 and 100.00.
const smallestDigits = (ticks) => fractionDigitsOfStep(smallest(ticks.map(Math.abs).filter((tick) => tick > 0)) ?? 0);

export const dateTicks = (lo, hi, stride, metrics) => dateLabels(strideDates(lo, hi, stride), stride.unit, metrics);

// Ticks at dates, labeled as Swift Charts writes them for a stride of `unit` (measured on macOS 27): a month "Feb", a week
// or day "Feb 1", a time "6 PM", "6:30 PM", "6:30:15 PM".
//
// Every label also names the year ("Nov 2026", "Dec 30, 2026"), and a time its day ("Jan 5 at 6 PM", with the year too
// across years), when the dates without the last one cross into another. Weeks Dec 13 to Jan 3 have no year and Dec 27 to
// Jan 10 have it; months over a year ending on Jan 1 have none, and Oct to Jan, Jan drawn, have none either.
//
// `countingLast` counts the last date too, for a pair of ends.
export function dateLabels(dates, unit, metrics, countingLast = false) {
    const counted = countingLast ? dates : dates.slice(0, -1);
    const crosses = (component) => {
        if (counted.length === 0) return false;
        const [first] = dateBin(counted[0], component);
        return counted.some((date) => dateBin(date, component)[0] !== first);
    };
    const year = unit !== "year" && crosses("year") ? "y" : "";
    let skeleton;
    switch (unit) {
        case "year": skeleton = "y"; break;
        case "month": skeleton = `${year}MMM`; break;
        case "weekOfYear": case "weekOfMonth": case "day": skeleton = `${year}MMMd`; break;
        default: {
            const time = { hour: "j", minute: "jm" }[unit] ?? "jms";
            skeleton = (year === "" && !crosses("day") ? "" : `${year}MMMd`) + time;
        }
    }
    return dates.map((date) => ({ value: { type: "date", value: date }, label: metrics.date(date, skeleton) }));
}

// The ticks at the two ends of a span of dates, for a legend's bar.
const LEGEND_DATE_TICKS = 4;
export const dateEnds = (lo, hi, metrics) => dateLabels([lo, hi], dateStride(lo, hi, LEGEND_DATE_TICKS).unit, metrics, true);

// Puts an axis on the plot, between `from` and `to` in the direction it reads, with its padding or its range in points,
// which count from the plot's corner.
export function placeAxis(axis, { range }, from, to) {
    let start = from;
    let end = to;
    if (range.kind === "plotDimension") {
        const direction = to >= from ? 1 : -1;
        start += direction * range.startPadding;
        end -= direction * range.endPadding;
    } else if (range.kind === "points") {
        const corner = swiftMin(from, to);
        start = corner + range.low;
        end = corner + range.high;
    }
    axis.scale = axis.scale.with(axis.reversed ? { start: end, end: start } : { start, end });
}
