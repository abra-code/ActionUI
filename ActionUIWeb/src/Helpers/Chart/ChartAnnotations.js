// ChartAnnotations.js - where a mark's annotation goes, as Swift Charts places one. The port of ActionUIRendererShared/
// Sources/Chart/ChartAnnotations.swift, after the Android library's ChartAnnotations.kt (measured on macOS 27, a 20 x 10 view
// beside bars, points and rules):
//
// - The mark's frame: a bar's or rectangle's rectangle; a point's symbol, 1.5 points larger on each side (a point's annotation
//   sits about 5.5 points off its symbol, 4 off a bar); a rule's line, without its width; one point of a line or area, where
//   it is plotted; a sector's bounding box, and for overlay its centroid (a quarter sector of radius 100: 60 out along its
//   middle).
// - automatic is top for every mark: bars of positive and negative values, vertical and horizontal (a negative bar's view is
//   above the bar, over its zero end), points, lines, rules, sectors (a sector at the top of a pie puts it above the chart).
// - spacing, 4 points unless given, lies between the frame and the view: top, bottom, leading and trailing put the view
//   outside that edge, centered across it unless an alignment along the edge moves it to one end (top, alignment leading: the
//   view's leading edge at the frame's); the corner positions are outside both edges; overlay centers it in the frame, an
//   alignment moving it to an edge, spacing in from it.
// - What does not fit: without an overflow resolution, or with "disabled", the view stays where it goes, drawn past the
//   chart's edges over what is around it; "fit" moves it into the chart ("plot": into the plot). padScale is taken as fit (the
//   ports do not widen the scale).
// - Along an axis that scrolls, the chart and the plot that "fit" means are the whole scrolled content, not the window shown: a
//   view moves with its mark, out of the window when the mark is, and one beside the window's edge is cut off there, by the
//   plot's clip. Only a view that would reach past the content's ends is moved in.
//
// A layout's annotation is { instance, ordinal, frame, center }: which instance's and which of its annotations, the frame it is
// placed by, and where overlay centers the view when not the frame's center (a sector's centroid), else null.

import { largest, smallest, swiftMax, swiftMin } from "./ChartMath.js";
import { isBottom, isLeading, isTop, isTrailing } from "./ChartModel.js";
import { pointOnCircle } from "./ChartSectors.js";

const DEFAULT_SPACING = 4;
// How much larger than its symbol a point's frame is, on each side.
export const POINT_MARGIN = 1.5;

// The rectangle a view of `size` takes as the annotation `spec` of a mark, in a chart `chart` with its plot `plot`.
export function placeAnnotation(spec, { frame, center = null }, size, { plot, chart }) {
    const spacing = Number.isFinite(spec.spacing) ? spec.spacing : DEFAULT_SPACING;
    const position = spec.position === "automatic" ? "top" : spec.position;
    const { alignment, overflow } = spec;
    const { width, height } = size;
    let x;
    let y;
    if (position === "overlay") {
        x = (center?.x ?? frame.x + frame.width / 2) - width / 2;
        y = (center?.y ?? frame.y + frame.height / 2) - height / 2;
        if (isLeading(alignment)) x = frame.x + spacing;
        if (isTrailing(alignment)) x = frame.x + frame.width - spacing - width;
        if (isTop(alignment)) y = frame.y + spacing;
        if (isBottom(alignment)) y = frame.y + frame.height - spacing - height;
    } else {
        if (isLeading(position)) x = frame.x - spacing - width;
        else if (isTrailing(position)) x = frame.x + frame.width + spacing;
        else if (isLeading(alignment)) x = frame.x;
        else if (isTrailing(alignment)) x = frame.x + frame.width - width;
        else x = frame.x + (frame.width - width) / 2;
        if (isTop(position)) y = frame.y - spacing - height;
        else if (isBottom(position)) y = frame.y + frame.height + spacing;
        else if (isTop(alignment)) y = frame.y;
        else if (isBottom(alignment)) y = frame.y + frame.height - height;
        else y = frame.y + (frame.height - height) / 2;
    }
    if (overflow) {
        x = fitted(x, width, overflow.x, [plot.x, plot.x + plot.width], [chart.x, chart.x + chart.width]);
        y = fitted(y, height, overflow.y, [plot.y, plot.y + plot.height], [chart.y, chart.y + chart.height]);
    }
    return { x, y, width, height };
}

function fitted(start, length, strategy, plot, chart) {
    if (strategy.kind === "automatic" || strategy.kind === "disabled") return start;
    const [low, high] = strategy.kind === "fitTo" && strategy.boundary === "plot" ? plot : chart;
    // Larger than the room: its leading or top edge at the room's.
    if (!(length < high - low)) return low;
    return swiftMin(swiftMax(start, low), high - length);
}

// The box around a sector: its arc's ends, the points where it crosses an axis, and the center or its inner arc's ends.
export function sectorBounds({ center, inner, outer, start, end }) {
    const points = [pointOnCircle(center, start, outer), pointOnCircle(center, end, outer)];
    if (inner > 0) points.push(pointOnCircle(center, start, inner), pointOnCircle(center, end, inner));
    else points.push(center);
    const quarter = Math.PI / 2;
    for (let angle = Math.ceil(start / quarter) * quarter; angle < end; angle += quarter) points.push(pointOnCircle(center, angle, outer));
    const xs = points.map(({ x }) => x);
    const ys = points.map(({ y }) => y);
    return { x: smallest(xs), y: smallest(ys), width: largest(xs) - smallest(xs), height: largest(ys) - smallest(ys) };
}

// A sector's centroid: 2/3 (R^3 - r^3) / (R^2 - r^2) sin(a/2) / (a/2) out along its middle, for an angle a between radii r
// and R.
export function sectorCentroid({ center, inner, outer, start, end }) {
    const angle = end - start;
    if (!(angle > 0 && outer > inner)) return center;
    const radial = ((2 / 3) * (outer ** 3 - inner ** 3)) / (outer * outer - inner * inner);
    return pointOnCircle(center, (start + end) / 2, (radial * Math.sin(angle / 2)) / (angle / 2));
}

// The plot and the chart that an annotation's overflow resolution fits its view into, { plot, chart }: along an axis that
// scrolls, stretched over the whole scrolled content, so that a view goes with its mark instead of being held in the window
// shown.
export function annotationBounds(geometry) {
    let { plot, chart } = geometry;
    const x = geometry.xScroll && contentBeyond(geometry.xScroll, geometry.x);
    if (x) {
        const widened = (rect) => ({ ...rect, x: rect.x - x.before, width: rect.width + x.before + x.after });
        [plot, chart] = [widened(plot), widened(chart)];
    }
    const y = geometry.yScroll && contentBeyond(geometry.yScroll, geometry.y);
    if (y) {
        const heightened = (rect) => ({ ...rect, y: rect.y - y.before, height: rect.height + y.before + y.after });
        [plot, chart] = [heightened(plot), heightened(chart)];
    }
    return { plot, chart };
}

// How far, in points, a scrolled axis's content reaches past the window shown: before it (toward lower coordinates) and after
// it. The window is where placeScrolledAxis put it, from the domain's low end as the axis runs unreversed (the way of
// pointsPerUnit): a reversed scale's start is the high end, and its window is not where its own math puts `leading`.
function contentBeyond({ lo, visible, leading, pointsPerUnit }, { start, end }) {
    const low = (end - start) * pointsPerUnit >= 0 ? start : end;
    const shownStart = low + (leading - lo) * pointsPerUnit;
    const shownEnd = shownStart + visible * pointsPerUnit;
    const before = swiftMin(shownStart, shownEnd) - swiftMin(start, end);
    const after = swiftMax(start, end) - swiftMax(shownStart, shownEnd);
    if (!Number.isFinite(before) || !Number.isFinite(after)) return null;
    return { before: swiftMax(before, 0), after: swiftMax(after, 0) };
}
