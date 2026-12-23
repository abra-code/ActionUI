// ChartLayout.js - lays out a chart for a size: its marks, axes and gridlines as drawing primitives in points. The port of
// ActionUIRendererShared/Sources/Chart/ChartLayout.swift, after the Android library's ChartLayout.kt. No DOM here: text is
// measured and formatted through the metrics, so a test checks the geometry as numbers, and the drawing only draws the
// primitives (ChartPrimitives.js).
//
// The goal is a chart comparable to Swift Charts, not a copy (Documentation/Schemas/Chart.md lists the differences). Swift
// Charts' look, as drawn on macOS 27, is written down beside the code that follows it. This file works out the room around the
// plot and puts each part in place; the parts are in ChartLayoutStacks, Axes, AxisMarks, Scroll, Legend and PlotStyle, and for
// marks Marks, Position and Bars.
//
// An axis title sits outside the labels, 8 points off: an x title at the bottom and leading along the plot, a y title at the top
// and trailing along the whole chart, or leading on an axis with its labels there. On the leading or trailing side either is
// turned to run along the plot, centered unless aligned top or bottom. Two titles on one side do not stack, each is its own
// spacing off.

import { appendMarks } from "./ChartLayoutMarks.js";
import { extentsOf, makeAxis, placeAxis } from "./ChartLayoutAxes.js";
import { appendXGroup, appendYGroup, axisGroups, labelEdges, tickRoom, xLabelRowHeight } from "./ChartLayoutAxisMarks.js";
import { legendOf } from "./ChartLayoutLegend.js";
import { ChartPlotStyle } from "./ChartLayoutPlotStyle.js";
import { placeScrolledAxis, scrollWindow, ticksInView } from "./ChartLayoutScroll.js";
import { stacksOf } from "./ChartLayoutStacks.js";
import { largest, swiftMax } from "./ChartMath.js";
import { isBottom, isLeading, isTop, isTrailing } from "./ChartModel.js";
import { LABEL_GAP, LABEL_INK, MACOS_DEFAULTS, colorInk, isDrawable, pointAt, rectAt } from "./ChartPrimitives.js";
import { ChartStyleMap } from "./ChartStyleMap.js";

// A scrolling date axis's spacing of ticks along the domain drawn at the window's scale: a date label on x is wide; on y it needs
// only its height and some air.
const POINTS_PER_X_DATE_TICK = 80;
const POINTS_PER_Y_DATE_TICK = 20;
const TITLE_GAP = 8;

// The chart of `spec` with its resolved `marks` at a size: { primitives, geometry }.
//
// `metrics` measures and formats text: size(text) -> { width, height }, number(value, decimals), formatted(value, spec) by an
// axis's own number format, and date(date, skeleton).
//
// `scroll` holds the leading edges of the scrolling axes' windows so far, { x, y }, null the first time. `defaults` is
// MACOS_DEFAULTS or IOS_DEFAULTS.
//
// The geometry is where the plot is and how its axes map values onto it, so a place in the chart reads back as a value (a
// selection): { plot, chart, x, y, hasSectors, xScroll, yScroll, annotations }, the scales (ChartAxisScale), the windows of the
// axes that scroll (ChartLayoutScroll.js) or null, and where the marks' annotations go (ChartAnnotations.js).
export function layOutChart(spec, marks, { width, height }, metrics, { scroll = { x: null, y: null }, defaults = MACOS_DEFAULTS } = {}) {
    const layout = { spec, marks, styles: new ChartStyleMap(spec, marks), metrics, width, height, defaults };
    const stacks = stacksOf(marks.instances);
    const extents = extentsOf(marks.instances, stacks);
    const lineHeight = metrics.size("0").height;
    const hasSectors = marks.instances.some(({ mark }) => mark.kind === "SectorMark");

    // The y labels' width sets the plot's width, which sets the x ticks; the height is known first. An x axis's kind and edges
    // decide the room around the plot.
    const xAxis = makeAxis(extents.x, spec.x, metrics);
    const yAxis = makeAxis(extents.y, spec.y, metrics);
    const hasX = !hasSectors && xAxis.scale.kind !== "none";
    const hasY = !hasSectors && yAxis.scale.kind !== "none";
    const yBands = yAxis.scale.isBands;
    const xRows = hasX ? labelEdges(spec.x, true) : new Set();
    const yEdges = labelEdges(spec.y, false);
    // Labels of bands take no room, so they do not count as labels on the leading edge.
    const hasLeadingLabels = !yBands && yEdges.size === 1 && yEdges.has("leading");
    const legend = legendOf(layout, lineHeight);
    const legendRoom = (edge) => legend?.room(edge) ?? 0;
    const titles = [axisTitle(spec.x, true, false), axisTitle(spec.y, false, hasLeadingLabels)].filter(Boolean);
    // Two titles on an edge share it, and a spacing past the title's size takes no room back.
    const titleRoom = (edge) => largest(titles.filter((title) => title.edge === edge).map(({ spacing }) => swiftMax(0, lineHeight + spacing))) ?? 0;

    const rowHeight = xLabelRowHeight(metrics);
    const xLabelRoom = (edge) => (xRows.has(edge) ? rowHeight : 0) + (hasX ? tickRoom(spec.x, true, edge) : 0);
    const xLabelsTop = xLabelRoom("top");
    const xLabelsBottom = xLabelRoom("bottom");
    // No room above the plot for the top y label, which is centered on the top gridline and reaches half a line above the chart:
    // Swift Charts lets it out of the chart's frame, for bands and numbers alike (measured on macOS 27: the plot starts at the
    // frame's top, the label's ink 4 points above it).
    const top = xLabelsTop + titleRoom("top") + legendRoom("top");
    const bottom = xLabelsBottom + titleRoom("bottom") + legendRoom("bottom");
    const plotHeight = swiftMax(height - top - bottom, 1);
    let yWindow = spec.scroll.vertical && !hasSectors
        ? scrollWindow(yAxis, { length: spec.scroll.yLength, initial: spec.scroll.initialY, leading: scroll.y, plotLength: plotHeight, pointsPerTick: POINTS_PER_Y_DATE_TICK }, metrics)
        : null;
    let yGroups = hasSectors ? [] : axisGroups(layout, spec.y, yAxis, false, yWindow);

    const yLabelRoom = (edge) => {
        // Labels of bands sit in the plot and take none.
        const labeled = yBands ? [] : yGroups.filter((group) => group.edge === edge && group.label);
        const widest = largest(labeled.flatMap(({ ticks }) => ticks).map(({ label }) => metrics.size(label).width)) ?? 0;
        // The gap to the plot, then the widest label rounded up to a whole point, as an x label row (measured on macOS 27.2 and
        // iOS 27.2).
        return (widest > 0 ? LABEL_GAP + Math.ceil(widest) : 0) + (hasY ? tickRoom(spec.y, false, edge, yBands) : 0);
    };
    const yLabelsLeading = yLabelRoom("leading");
    const yLabelsTrailing = yLabelRoom("trailing");
    const leading = yLabelsLeading + titleRoom("leading") + legendRoom("leading");
    const trailing = yLabelsTrailing + titleRoom("trailing") + legendRoom("trailing");
    const plotWidth = swiftMax(width - leading - trailing, 1);
    let xWindow = spec.scroll.horizontal && !hasSectors
        ? scrollWindow(xAxis, { length: spec.scroll.xLength, initial: spec.scroll.initialX, leading: scroll.x, plotLength: plotWidth, pointsPerTick: POINTS_PER_X_DATE_TICK }, metrics)
        : null;
    let xGroups = hasSectors ? [] : axisGroups(layout, spec.x, xAxis, true, xWindow);

    const style = new ChartPlotStyle(spec.plotStyle);
    const frame = style.framed(rectAt(leading, top, plotWidth, plotHeight));
    const plot = style.padded(frame);
    const right = plot.x + plot.width;
    const low = plot.y + plot.height;
    if (xWindow) {
        xWindow = placeScrolledAxis(xAxis, spec.x, xWindow, plot.x, right);
        xGroups = ticksInView(xGroups, xAxis.scale, plot.x, right);
    } else {
        placeAxis(xAxis, spec.x, plot.x, right);
    }
    // Numbers rise up the axis; bands and dates read from the top (measured on macOS 27).
    const [yFrom, yTo] = yBands || yAxis.scale.kind === "dates" ? [plot.y, low] : [low, plot.y];
    if (yWindow) {
        yWindow = placeScrolledAxis(yAxis, spec.y, yWindow, yFrom, yTo);
        yGroups = ticksInView(yGroups, yAxis.scale, plot.y, low);
    } else {
        placeAxis(yAxis, spec.y, yFrom, yTo);
    }

    const primitives = [];
    for (const group of yGroups) appendYGroup(group, yAxis.scale, plot, lineHeight, primitives);
    for (const group of xGroups) appendXGroup(group, xAxis.scale, plot, metrics, primitives);
    for (const title of titles) {
        // An x title runs along the plot and a y title along the chart inside any legend, its ends moved as far as a plot style
        // moved the plot's (measured on macOS 27).
        const start = title.isX ? plot.x : plot.x - leading + legendRoom("leading");
        const end = title.isX ? right : width - legendRoom("trailing") + (right - (leading + plotWidth));
        const across = start + (end - start) * title.along;
        // A turned title is placed by its center: its ends line up with the plot's.
        const along = plot.y + plot.height * title.along + metrics.size(title.text).width * (0.5 - title.along);
        const straight = (y, alignment) => ({ kind: "text", text: title.text, position: pointAt(across, y), alignment: pointAt(title.along, alignment), ink: LABEL_INK });
        const turned = (x) => ({ kind: "turnedText", text: title.text, center: pointAt(x, along), degrees: 90, ink: LABEL_INK });
        if (title.edge === "top") primitives.push(straight(plot.y - xLabelsTop - title.spacing, 1));
        else if (title.edge === "bottom") primitives.push(straight(low + xLabelsBottom + title.spacing, 0));
        else if (title.edge === "leading") primitives.push(turned(plot.x - yLabelsLeading - title.spacing - lineHeight / 2));
        else primitives.push(turned(right + yLabelsTrailing + title.spacing + lineHeight / 2));
    }
    // A label's row is the room under the band's top line (measured on macOS 27: it follows the font).
    const bandLabelRow = yBands && yEdges.size > 0 ? lineHeight + LABEL_GAP : 0;
    // A scrolling chart's marks stop at the plot.
    let layer = style.layer(frame);
    if (xWindow || yWindow) layer = { ...(layer ?? { rect: frame, radius: 0, opacity: 1 }), clips: true };
    if (layer) {
        primitives.push({ kind: "beginPlot", layer });
        if (style.background) primitives.push({ kind: "roundedFill", rect: frame, radius: layer.radius, ink: colorInk(style.background) });
    }
    const annotations = [];
    appendMarks(layout, stacks, { x: xAxis.scale, y: yAxis.scale }, plot, bandLabelRow, primitives, annotations);
    if (layer) primitives.push({ kind: "endPlot", layer });
    if (style.border) primitives.push({ kind: "border", rect: frame, width: style.border.width, ink: style.border.ink });
    legend?.fitted(frame).append(primitives, rectAt(frame.x - leading, frame.y - top, leading + frame.width + trailing, top + frame.height + bottom), frame);
    return {
        primitives: primitives.filter(isDrawable),
        geometry: {
            plot, chart: rectAt(0, 0, width, height), x: xAxis.scale, y: yAxis.scale, hasSectors, xScroll: xWindow, yScroll: yWindow, annotations,
        },
    };
}

// An axis title { text, isX, edge, along, spacing }, or null: `along` is how far along its side it sits, 0 at the start. On the
// leading or trailing side only the vertical part of an alignment counts, and on the top or bottom only the horizontal part
// (measured on macOS 27, for both axes).
function axisTitle(spec, isX, hasLeadingLabels) {
    if (spec.label === null) return null;
    const { labelPosition, labelAlignment: alignment } = spec;
    const edge = ["top", "bottom", "leading", "trailing"].includes(labelPosition) ? labelPosition : isX ? "bottom" : "top";
    let along;
    if (edge === "leading" || edge === "trailing") along = isTop(alignment) ? 0 : isBottom(alignment) ? 1 : 0.5;
    else if (alignment !== null) along = isLeading(alignment) ? 0 : isTrailing(alignment) ? 1 : 0.5;
    else along = isX || hasLeadingLabels ? 0 : 1;
    return { text: spec.label, isX, edge, along, spacing: spec.labelSpacing ?? TITLE_GAP };
}
