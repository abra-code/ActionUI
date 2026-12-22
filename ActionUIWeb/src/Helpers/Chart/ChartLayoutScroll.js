// ChartLayoutScroll.js - a scrolling axis (chartScrollableAxes): the plot shows a window of the axis's domain, and the rest
// lies beyond its edges, drawn when the window moves there. The port of ChartLayout+Scroll.swift, after the Android
// library's ChartLayoutScroll.kt. Measured on macOS 27, in windows on screen:
//
// - Without a visible length the window is a third of the domain (0...100 shows 0 to 33).
// - A visible length is in data units on a number axis, seconds on a date axis. On a category axis of n categories a
//   length L shows L * n / (n - 1) bands, and without one n / 3: Swift Charts counts a category axis from the first center
//   to the last.
// - The initial position is the window's leading edge (for categories, the band's leading edge), held so the window stays
//   in the domain: 95 with a length of 20 shows 80 to 100.
// - Ticks are spaced for the window: with a visible length a number axis takes as many ticks over its domain as 4 per window
//   (0...100 with a length of 20 ticks every 5); without one it keeps the domain's own. A date axis spaces its ticks along
//   the domain drawn at the window's scale.
// - The other axis keeps the domain of all the data.
//
// The window's place is kept in the axis's units, so new rows or a new size leave it where it was. Marks are clipped to the
// plot, and only the ticks in the window draw. Not done: Swift Charts lengthens a visible length that would lay out more
// than 100 automatic marks; here only the marks in the window are laid out, so none is.
//
// A window is { lo, hi, visible, leading, pointsPerUnit } in the axis's units: a number, a date's seconds, or a band's index
// (band k from k to k + 1). `lo` and `hi` are the domain and `visible` how much of it shows; `leading` is the window's
// leading edge, the low end on a number axis and the top on a date or band y axis. `pointsPerUnit` is as drawn, negative on
// an axis that runs up the plot (numbers on y), so a move of the content by some points is that many points over it in units.

import { dateTicks, numberTicks, placeAxis } from "./ChartLayoutAxes.js";
import { swiftMax, swiftMin, swiftRounded } from "./ChartMath.js";
import { isSame } from "./ChartModel.js";
import { IDEAL_TICKS, dateStride, fractionDigitsOfStep, insideTicks } from "./ChartScales.js";

// `leading` held so the window stays in the domain.
export const heldLeading = ({ lo, hi, visible }, leading) => swiftMin(swiftMax(leading, lo), swiftMax(hi - visible, lo));

function domainAndLength({ kind, names, lo, hi }, length) {
    const given = length && (length.kind === "categories" ? length.count : length.value);
    if (kind === "bands") {
        const count = names.size;
        return count > 1 ? { lo: 0, hi: count, visible: length ? (given * count) / (count - 1) : count / 3 } : null;
    }
    return kind !== "none" && hi > lo ? { lo, hi, visible: length ? given : (hi - lo) / 3 } : null;
}

function initialPlace(scale, initial, lo) {
    if (!initial) return lo;
    const { type, value } = initial;
    if (scale.isBands) return type === "string" ? scale.names.get(value) ?? lo : lo;
    if (scale.kind === "numbers") return type === "number" || type === "integer" ? value : lo;
    return type === "date" ? value : lo;
}

// The window of an axis that scrolls, its ticks spaced for it, and its leading edge from `leading` (the window's place so
// far, null the first time: then `initial`, else the domain's start). null for an axis that does not scroll or shows all of
// its domain. Sets the axis's ticks.
export function scrollWindow(axis, { length, initial, leading, plotLength, pointsPerTick }, metrics) {
    const { scale } = axis;
    const domain = domainAndLength(scale, length);
    if (!domain) return null;
    const { lo, hi, visible } = domain;
    if (!(Number.isFinite(visible) && visible > 0 && visible < hi - lo)) return null;
    const share = visible / (hi - lo);
    const drawn = plotLength / share;
    if (scale.kind === "numbers" && length && axis.steps) {
        const inside = insideTicks(lo, hi, Math.max(swiftMin(swiftRounded(IDEAL_TICKS / share), 10000), 1));
        axis.ticks = numberTicks(inside.ticks, fractionDigitsOfStep(inside.step), metrics);
    } else if (scale.kind === "dates") {
        const count = Math.max(2, Math.min(Math.trunc(drawn / pointsPerTick), swiftRounded(8 / share)));
        axis.ticks = dateTicks(lo, hi, dateStride(lo, hi, count), metrics);
    }
    const start = leading ?? initialPlace(scale, initial, lo);
    const window = { lo, hi, visible, leading: 0, pointsPerUnit: drawn / (hi - lo) };
    return { ...window, leading: heldLeading(window, Number.isFinite(start) ? start : lo) };
}

// Puts a scrolling axis on the plot: the window where placeAxis puts an axis that does not scroll (from `from` toward `to`,
// inside its padding or on its range in points), and the rest of its domain beyond at the same scale. Returns the window
// with that scale.
export function placeScrolledAxis(axis, spec, window, from, to) {
    const shown = { ...axis, reversed: false };
    placeAxis(shown, spec, from, to);
    const pointsPerUnit = (shown.scale.end - shown.scale.start) / window.visible;
    const low = shown.scale.start - (window.leading - window.lo) * pointsPerUnit;
    const high = low + (window.hi - window.lo) * pointsPerUnit;
    axis.scale = axis.scale.with(axis.reversed ? { start: high, end: low } : { start: low, end: high });
    return { ...window, pointsPerUnit };
}

// The axis groups with only the ticks, and band lines, that fall in the plot from `low` to `high` (points).
export function ticksInView(groups, scale, low, high) {
    const inView = [low - 0.5, high + 0.5];
    const isInView = (place) => place !== null && place >= inView[0] && place <= inView[1];
    return groups.map((group) => ({ ...group, inView, ticks: group.ticks.filter(({ value }) => isInView(scale.place(value))) }));
}

// The place a chart's scrolled windows keep, { x, y } (each window's leading edge, null before the first layout), when a
// description arrives with the scroll spec `described`: kept while it is the spec the place was reached under, `before`, else
// dropped, so the windows start again at the new description's initial position. New rows alone keep the place.
export const keptScroll = (place, before, described) => (before && isSame(before, described) ? place : { x: null, y: null });
