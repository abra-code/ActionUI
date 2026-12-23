// ChartPrimitives.js - what the chart layout gives the drawing: a chart as drawing primitives in points, free of the
// DOM, and the inks and strokes Swift Charts draws with by default. The port of ActionUIRendererShared/Sources/Chart/
// ChartPrimitive.swift, after the Android library's ChartPrimitive.kt.
//
// A point is { x, y }, a rectangle { x, y, width, height }, a size { width, height }. An ink is { kind: "color", color },
// { kind: "text", opacity } (the view's text color at that opacity, so axes follow the theme) or
// { kind: "blend", colors, at } (a point along even stops, 0 to 1). A path is a list of { kind: "move", to },
// { kind: "line", to }, { kind: "curve", first, second, end } and { kind: "close" }.
//
// The primitives, by `kind`:
// - line { from, to, ink, stroke }, rect { rect, ink }, fill { elements, ink }, path { elements, ink, stroke }
// - bar { rect, shape, corners: { topLeading, topTrailing, bottomTrailing, bottomLeading }, ink }: a rectangle seen
//   through `shape` with rounded corners; a stack's parts share one shape
// - symbol { symbol, center, side, ink }: `side` is the box of ChartSymbols
// - markedLine { elements, ink, stroke, symbols: [{ symbol, center, side, lineWidth }] }: a line with symbols on its
//   points, which it may be too short to join; a symbol's lineWidth is its outline's
// - text { text, position, alignment, ink }: `alignment` is the point of the text placed at `position`, as fractions of
//   its size; turnedText { text, center, degrees, ink } is turned clockwise around its center
// - beginEffect { effect }, endEffect { effect }: what is between them is one mark under
//   { opacity, offset, blur, shadow: { color, radius, x, y } or null }, the color null for SwiftUI's own
// - beginPlot { layer }, endPlot { layer }: what is between them draws as one layer { rect, radius, opacity, clips }
// - roundedFill { rect, radius, ink }, border { rect, width, ink }
// - gradientBar { rect, stops: [{ color, offset }], vertical }: along `rect`, or across, its ends past the stops in
//   their colors

import { isFiniteAsFloat } from "./ChartMath.js";
import { makeStroke } from "./ChartModel.js";

export const colorInk = (color) => ({ kind: "color", color });
export const textInk = (opacity) => ({ kind: "text", opacity });
export const pointAt = (x, y) => ({ x, y });
export const rectAt = (x, y, width, height) => ({ x, y, width, height });

// Swift Charts' order for series, in ActionUI's named colors.
export const SERIES_COLORS = ["blue", "green", "orange", "purple", "red", "cyan", "yellow"].map((name) => ({ kind: "named", name }));
// Half of .tertiary on both Apple platforms (measured on macOS 27.2 and the iOS 27.2 simulator).
export const GRID_INK = textInk(0.15);
export const LABEL_INK = textInk(0.6);
export const DEFAULT_LINE = makeStroke({ lineWidth: 2, lineCap: "round", lineJoin: "round" });
// From the plot's edge to the labels.
export const LABEL_GAP = 4;

// The defaults Swift Charts draws with that differ between the platforms it runs on: macOS for a desktop, iOS for a
// phone. gridDash is the dash of the default x gridlines and ticks, of category band edges, and of an AxisMarks' own
// AxisGridLine without a stroke (measured on macOS 27 and iOS 27).
export const MACOS_DEFAULTS = Object.freeze({ gridDash: [3, 3] });
export const IOS_DEFAULTS = Object.freeze({ gridDash: [2, 2] });

const finite = (...values) => values.every(isFiniteAsFloat);
const finitePoint = ({ x, y }) => finite(x, y);
const finiteRect = ({ x, y, width, height }) => finite(x, y, width, height);
// The dash is checked apart: spread into a call, a dash of some 100,000 lengths from ActionUI JSON overflows the stack.
const finiteStroke = (stroke) => finite(stroke.lineWidth, stroke.miterLimit, stroke.dashPhase) && stroke.dash.every(isFiniteAsFloat);
const hasWidth = (stroke) => Math.fround(stroke.lineWidth) > 0;
const finitePath = (elements) => elements.every((element) => {
    switch (element.kind) {
        case "move": case "line": return finitePoint(element.to);
        case "curve": return finitePoint(element.first) && finitePoint(element.second) && finitePoint(element.end);
        default: return true;
    }
});
const finiteEffect = ({ offset, opacity, blur, shadow }) => finite(offset.x, offset.y, opacity, blur)
    && (shadow === null || finite(shadow.radius, shadow.x, shadow.y));
const finiteLayer = ({ rect, radius, opacity }) => finiteRect(rect) && finite(radius, opacity);

// Whether a primitive can be drawn: values from ActionUI JSON or rows can pass what a drawing API's float holds, and a
// line needs a width.
export function isDrawable(primitive) {
    switch (primitive.kind) {
        case "line": return hasWidth(primitive.stroke) && finitePoint(primitive.from) && finitePoint(primitive.to) && finiteStroke(primitive.stroke);
        case "rect": return finiteRect(primitive.rect);
        case "bar": return finiteRect(primitive.rect) && finiteRect(primitive.shape) && finite(...Object.values(primitive.corners));
        case "symbol": return finitePoint(primitive.center) && finite(primitive.side);
        case "path": return hasWidth(primitive.stroke) && finiteStroke(primitive.stroke) && finitePath(primitive.elements);
        case "markedLine": return finiteStroke(primitive.stroke) && finitePath(primitive.elements)
            && primitive.symbols.every((symbol) => finitePoint(symbol.center) && finite(symbol.side));
        case "fill": return finitePath(primitive.elements);
        case "text": return finitePoint(primitive.position);
        case "turnedText": return finitePoint(primitive.center);
        case "beginEffect": case "endEffect": return finiteEffect(primitive.effect);
        case "beginPlot": case "endPlot": return finiteLayer(primitive.layer);
        case "roundedFill": return finiteRect(primitive.rect) && finite(primitive.radius);
        case "border": return primitive.width > 0 && finiteRect(primitive.rect) && finite(primitive.width);
        case "gradientBar": return finiteRect(primitive.rect) && primitive.stops.every(({ offset }) => offset >= 0 && offset <= 1);
        default: return false;
    }
}
