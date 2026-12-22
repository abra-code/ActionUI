// ChartLayoutMarks.js - a chart's marks, in drawing order, each under its effects: points and rules, which are a single shape
// each, lines and areas, which join many marks into one shape, and sectors. Bars have a file of their own. The port of
// ChartLayout+Marks.swift, ChartLayout+Lines.swift and ChartLayout+Sectors.swift, after the Android library's.
//
// - A value the scale's math has no answer for is not drawn, and a bar stands on 0, so a log scale draws no bars at all, not
//   even the upper bar of a stack. Stacked areas draw the layers that have both edges. A value past a domain goes where the
//   math puts it, on every scale type.
// - A point's size is the area of a circle in its box, 50 unless given, or the shorter side of a width and a height, and no
//   symbol stretches. A rule is 2 wide unless given.
// - The modifier nearest a mark wins: its own over its Plot's.
// - Marks draw in the order of the content, over the grid, lowest zIndex first.
// - A mark's opacity, offset, shadow and blur take the mark alone, not its legend entry, and the nearest opacity and shadow
//   win: a Plot's opacity does not multiply a mark's. Offsets add, and blurs nest. An offset moves a whole mark, past its axis
//   too. One with a start or an end moves those edges of a rule along it, or of a range bar or a rectangle, start being the one
//   nearer the top or leading side. A bar on 0 moves only across its axis, so it narrows.
//
// - A line or an area joins its points in data order, not by x. Marks with one series are one line, whatever {"by"} styles they
//   wear, and without a series so are marks with the same ones, in the style of the first, drawn where that one is. A value that
//   is not finite breaks it in two, and one point alone draws nothing. A line is 2 wide, an area is opaque, and stacked areas
//   stack as bars do, each kind on its own. A start and end on an axis of categories run from edge to edge, as a bar's do.
// - On a line a symbol shows only where one is asked for, with its own mark's line width as its outline, its size unchanged, and
//   it still shows on a line 0 wide. Its inside is a hole in that line alone, so the plot shows through and a later line crosses
//   it; plus, cross and asterisk are solid. Each point has its own symbol, in the line's color, and a size {"by"} reaches it
//   only where the symbol is a {"by"} too. A point on its own still has its symbol, and a line takes its dash but its symbols do
//   not.
//
// - Sectors share one circle in the middle of the plot, as wide as its short side, each the share of the sum its size makes, in
//   order from the top, negatives first with the last of them leading. Outer radii count from that circle and stop at it, and
//   inner ones count from the outer. A chart with sectors has no axes, even when asked, and a zero draws nothing but keeps its
//   color and its legend entry.

import { POINT_MARGIN, sectorBounds, sectorOverlayCenter } from "./ChartAnnotations.js";
import { backwardMethod, curvePath, lineTo } from "./ChartCurves.js";
import { barRect, roundedBar } from "./ChartLayoutBars.js";
import { coordinateOf, placeOf, spanInPoints, spanOnAxis } from "./ChartLayoutPosition.js";
import { numberOf } from "./ChartLayoutStacks.js";
import { isFiniteAsFloat, largest, swiftMax, swiftMin } from "./ChartMath.js";
import { DEFAULT_LINE, pointAt, rectAt } from "./ChartPrimitives.js";
import { sectorOutline } from "./ChartSectors.js";

const DEFAULT_SYMBOL_AREA = 50;
const LINEAR_METHOD = { kind: "linear" };

const nearestModifier = ({ modifiers }, kind) => modifiers.find((modifier) => modifier.kind === kind);

// Appends what the marks draw to `primitives` and where their annotations go to `annotations`. `scales` is { x, y }.
export function appendMarks(layout, stacks, scales, plot, bandLabelRow, primitives, annotations) {
    const { instances } = layout.marks;
    const angles = sectorAngles(instances);
    // The marks that draw as one line or one area.
    const joined = new Map();
    const joinKey = ({ mark, seriesKey }) => `${mark.kind} ${seriesKey}`;
    instances.forEach((instance, index) => {
        if (instance.mark.kind !== "LineMark" && instance.mark.kind !== "AreaMark") return;
        const key = joinKey(instance);
        if (joined.has(key)) joined.get(key).push(index);
        else joined.set(key, [index]);
    });

    for (const index of drawingOrder(instances)) {
        const instance = instances[index];
        const { mark } = instance;
        const ink = layout.styles.ink(instance);
        const drawn = drawMark(index, instance, ink);
        if (drawn.frame) {
            mark.modifiers.filter(({ kind }) => kind === "annotation")
                .forEach((_, ordinal) => annotations.push({ instance: index, ordinal, frame: drawn.frame, center: drawn.center ?? null }));
        }
        if (!drawn.primitive) continue;
        const effect = effectOf(mark);
        if (effect) primitives.push({ kind: "beginEffect", effect }, drawn.primitive, { kind: "endEffect", effect });
        else primitives.push(drawn.primitive);
    }

    // What a mark draws, or null, and the frame its annotations are placed by: { primitive, frame, center }.
    function drawMark(index, instance, ink) {
        const { mark } = instance;
        switch (mark.kind) {
            case "BarMark": case "RectangleMark": {
                const stack = stacks.get(index);
                const placed = barRect(layout, instance, stack, scales, plot, bandLabelRow);
                if (!placed) return {};
                const edges = edgeOffsets(mark);
                if (stack?.vertical === true) edges.yStart = edges.yEnd = 0;
                else if (stack) edges.xStart = edges.xEnd = 0;
                const frame = movedRect(placed, edges);
                return { primitive: roundedBar(frame, instance, stack, scales, ink), frame };
            }
            case "PointMark": {
                const x = coordinateOf(layout, instance, "x", scales.x, plot.x, plot.width);
                const y = coordinateOf(layout, instance, "y", scales.y, plot.y, plot.height);
                if (x === null || y === null) return {};
                const { symbol, side } = symbolOf(layout, instance);
                const half = side / 2 + POINT_MARGIN;
                return {
                    primitive: { kind: "symbol", symbol: symbol ?? "circle", center: pointAt(x, y), side, ink },
                    frame: rectAt(x - half, y - half, half * 2, half * 2),
                };
            }
            case "RuleMark": {
                const primitive = ruleLine(layout, instance, scales, plot, ink);
                if (!primitive) return {};
                const { from, to } = primitive;
                return { primitive, frame: rectAt(swiftMin(from.x, to.x), swiftMin(from.y, to.y), Math.abs(to.x - from.x), Math.abs(to.y - from.y)) };
            }
            case "SectorMark": {
                const angle = angles.get(index);
                const sector = angle && sectorOf(mark, angle, plot);
                const elements = sector ? sectorOutline(sector) : [];
                if (elements.length === 0) return {};
                return { primitive: { kind: "fill", elements, ink }, frame: sectorBounds(sector), center: sectorOverlayCenter(sector) };
            }
            default: {
                // Joined marks draw at the first one's place, zIndex included, whichever comes up first. An annotation of a line
                // or area belongs to one of its points.
                const x = placeOf(layout, instance, "x", scales.x);
                const y = placeOf(layout, instance, "y", scales.y);
                const frame = x === null || y === null ? null : rectAt(x, y, 0, 0);
                const indices = joined.get(joinKey(instance));
                if (indices[0] !== index) return { primitive: null, frame };
                const members = indices.map((each) => instances[each]);
                const primitive = mark.kind === "LineMark" ? joinedLine(layout, members, scales, ink)
                    : joinedArea(layout, members, indices.map((each) => stacks.get(each)), scales, ink);
                return { primitive, frame };
            }
        }
    }
}

// The instances' indices, lowest zIndex first, each level in the order of the content. A zIndex that is no number is as if
// absent.
function drawingOrder(instances) {
    const levels = instances.map(({ mark }) => nearestModifier(mark, "zIndex")?.value || 0);
    const indices = levels.map((_, index) => index);
    // Compared, not subtracted: two infinities have no difference.
    return levels.some((level) => level !== 0) ? indices.sort((a, b) => (levels[a] < levels[b] ? -1 : levels[a] > levels[b] ? 1 : a - b)) : indices;
}

// What a mark asks of its drawing, nearest modifier first; null for nothing.
function effectOf(mark) {
    const opacity = swiftMin(swiftMax(nearestModifier(mark, "opacity")?.value ?? 1, 0), 1);
    const given = nearestModifier(mark, "shadow");
    const shadow = given ? { color: given.color, radius: given.radius, x: given.x, y: given.y } : null;
    const offset = pointAt(0, 0);
    let blur = 0;
    for (const modifier of [...mark.modifiers].reverse()) {
        if (modifier.kind === "blur") {
            const added = swiftMax(modifier.radius, 0);
            blur = Math.sqrt(blur * blur + added * added);
        } else if (modifier.kind === "offset") {
            offset.x += modifier.offset.x;
            offset.y += modifier.offset.y;
        }
    }
    return opacity === 1 && offset.x === 0 && offset.y === 0 && blur === 0 && !shadow ? null : { opacity, offset, blur, shadow };
}

// How far the offsets move a mark's edges: start nearer the top or leading side.
function edgeOffsets(mark) {
    const edges = { xStart: 0, xEnd: 0, yStart: 0, yEnd: 0 };
    for (const { kind, offset } of [...mark.modifiers].reverse()) {
        if (kind === "offset") for (const edge of Object.keys(edges)) edges[edge] += offset[edge];
    }
    return edges;
}

function movedRect(rect, edges) {
    const width = rect.width + edges.xEnd - edges.xStart;
    const height = rect.height + edges.yEnd - edges.yStart;
    return rectAt(rect.x + edges.xStart + swiftMin(width, 0), rect.y + edges.yStart + swiftMin(height, 0), Math.abs(width), Math.abs(height));
}

// A mark's symbol, null if it names none, and its box's side.
function symbolOf({ styles }, instance) {
    let symbol = null;
    let area = DEFAULT_SYMBOL_AREA;
    let size = null;
    // Backward, so the modifier nearest the mark is the one that stays.
    for (const modifier of [...instance.mark.modifiers].reverse()) {
        if (modifier.kind === "symbol") {
            symbol = modifier.symbol;
        } else if (modifier.kind === "symbolBy") {
            symbol = instance.symbolKey === null ? null : styles.symbolNamed(instance.symbolKey);
        } else if (modifier.kind === "symbolSize") {
            size = modifier;
        } else if (modifier.kind === "symbolArea" || modifier.kind === "symbolSizeBy") {
            const given = modifier.kind === "symbolArea" ? modifier.area : styles.area(instance);
            if (given === null) continue;
            area = swiftMax(given, 0);
            size = null;
        }
    }
    return { symbol, side: size ? swiftMax(swiftMin(size.width, size.height), 0) : 2 * Math.sqrt(area / Math.PI) };
}

function strokeOf({ styles }, instance) {
    if (instance.lineStyleKey !== null) return styles.strokeNamed(instance.lineStyleKey);
    if (instance.lineStyleValue !== null) return styles.strokeOfValue(instance.lineStyleValue);
    return nearestModifier(instance.mark, "lineStyle")?.stroke ?? DEFAULT_LINE;
}

// How a rule's form gives the span it runs along.
const RULE_SPANS = {
    xPoints: ["y", "points"], xPair: ["y", "span"], pointsPair: ["y", "span"],
    yPoints: ["x", "points"], pairY: ["x", "span"], pairPoints: ["x", "span"],
};

function ruleLine(layout, instance, scales, plot, ink) {
    const { mark } = instance;
    const [along, how] = RULE_SPANS[mark.form] ?? [];
    if (!along) return null;
    const span = how === "points" ? spanInPoints(instance, along, plot) : spanOnAxis(layout, instance, along, scales[along]);
    const isVertical = along === "y";
    const at = isVertical ? coordinateOf(layout, instance, "x", scales.x, plot.x, plot.width)
        : coordinateOf(layout, instance, "y", scales.y, plot.y, plot.height);
    if (!span || at === null) return null;
    // Its ends are its only edges: an offset across a rule moves nothing (measured on macOS 27).
    const edges = edgeOffsets(mark);
    const [startOffset, endOffset] = isVertical ? [edges.yStart, edges.yEnd] : [edges.xStart, edges.xEnd];
    const [first, second] = span[0] <= span[1] ? [span[0] + startOffset, span[1] + endOffset] : [span[0] + endOffset, span[1] + startOffset];
    const end = (place) => (isVertical ? pointAt(at, place) : pointAt(place, at));
    return { kind: "line", from: end(first), to: end(second), ink, stroke: strokeOf(layout, instance) };
}

// The interpolation of a mark, nearest modifier first.
const interpolationOf = (mark) => nearestModifier(mark, "interpolationMethod")?.method ?? LINEAR_METHOD;

// A value that has no place on its axis breaks the line (measured on macOS 27, not a number on either axis), and a piece of
// one point draws only its symbol.
function joinedLine(layout, members, scales, ink) {
    const method = interpolationOf(members[0].mark);
    const elements = [];
    const symbols = [];
    let piece = [];
    const endPiece = () => {
        if (piece.length > 1) for (const element of curvePath(piece, method)) elements.push(element);
        piece = [];
    };
    for (const instance of members) {
        const x = placeOf(layout, instance, "x", scales.x);
        const y = placeOf(layout, instance, "y", scales.y);
        if (x === null || y === null) {
            endPiece();
            continue;
        }
        const center = pointAt(x, y);
        piece.push(center);
        const { symbol, side } = symbolOf(layout, instance);
        // A size a drawing API cannot take costs this symbol, not the line.
        if (symbol !== null && isFiniteAsFloat(side)) {
            symbols.push({ symbol, center, side, lineWidth: swiftMax(strokeOf(layout, instance).lineWidth, 0) });
        }
    }
    endPiece();
    const stroke = strokeOf(layout, members[0]);
    if (symbols.length > 0) return { kind: "markedLine", elements, ink, stroke, symbols };
    return elements.length === 0 ? null : { kind: "path", elements, ink, stroke };
}

// Where an area's two edges are at one mark, [upper, lower]: null where it has no place on an axis.
function areaEdges(layout, instance, stack, scales) {
    const x = placeOf(layout, instance, "x", scales.x);
    const y = placeOf(layout, instance, "y", scales.y);
    if (stack) {
        if (stack.vertical) return x === null ? null : [stack.high, stack.low].map((value) => pointAt(x, scales.y.placeOfNumber(value)));
        return y === null ? null : [stack.high, stack.low].map((value) => pointAt(scales.x.placeOfNumber(value), y));
    }
    const ys = x === null ? null : spanOnAxis(layout, instance, "y", scales.y);
    if (ys) return [pointAt(x, ys[1]), pointAt(x, ys[0])];
    const xs = y === null ? null : spanOnAxis(layout, instance, "x", scales.x);
    return xs ? [pointAt(xs[1], y), pointAt(xs[0], y)] : null;
}

function joinedArea(layout, members, stacks, scales, ink) {
    const method = interpolationOf(members[0].mark);
    const elements = [];
    let upper = [];
    let lower = [];
    // Along the top in data order, and back along the bottom, joined by straight ends. Both edges take the method going forward
    // (measured on macOS 27), so stacked areas share theirs.
    const endPiece = () => {
        if (upper.length > 1) {
            for (const element of curvePath(upper, method)) elements.push(element);
            for (const element of curvePath(lower.reverse(), backwardMethod(method))) elements.push(element.kind === "move" ? lineTo(element.to) : element);
        }
        upper = [];
        lower = [];
    };
    members.forEach((instance, index) => {
        const edges = areaEdges(layout, instance, stacks[index], scales);
        if (edges) {
            upper.push(edges[0]);
            lower.push(edges[1]);
        } else {
            endPiece();
        }
    });
    endPiece();
    return elements.length === 0 ? null : { kind: "fill", elements, ink };
}

// Each sector's start and end in radians, clockwise from the top, a Map by instance. Values stack as bars do, out from 0 on
// each side, and the whole span runs from the top, so negatives come first, the last of them first (measured on macOS 27).
// Each is first measured against the largest, so a sum of large values stays finite.
function sectorAngles(instances) {
    const angles = new Map();
    const values = instances.map(({ mark, values: plotted }, index) => ({ index, value: mark.kind === "SectorMark" ? numberOf(plotted.angle) : null }))
        .filter(({ value }) => Number.isFinite(value) && value !== 0);
    if (values.length === 0) return angles;
    const longest = largest(values.map(({ value }) => Math.abs(value)));
    let sum = 0;
    let negative = 0;
    for (const { value } of values) {
        sum += Math.abs(value) / longest;
        if (value < 0) negative -= value / longest;
    }
    const turn = 2 * Math.PI;
    let above = negative;
    let below = negative;
    for (const { index, value } of values) {
        const share = Math.abs(value) / longest;
        if (value > 0) {
            angles.set(index, [(above / sum) * turn, swiftMin((above + share) / sum, 1) * turn]);
            above += share;
        } else {
            angles.set(index, [(swiftMax(below - share, 0) / sum) * turn, (below / sum) * turn]);
            below -= share;
        }
    }
    return angles;
}

function radiusOf(dimension, whole, automatic) {
    switch (dimension.kind) {
        case "fixed": return dimension.value;
        case "ratio": return whole * dimension.value;
        case "inset": return whole - dimension.value;
        default: return automatic;
    }
}

function sectorOf(mark, [start, end], plot) {
    const whole = swiftMin(plot.width, plot.height) / 2;
    const outer = swiftMax(swiftMin(radiusOf(mark.outerRadius, whole, whole), whole), 0);
    const inner = swiftMin(swiftMax(radiusOf(mark.innerRadius, outer, 0), 0), outer);
    return {
        center: pointAt(plot.x + plot.width / 2, plot.y + plot.height / 2), inner, outer, start, end,
        inset: mark.points.angularInset ?? 0, corner: nearestModifier(mark, "cornerRadius")?.radius ?? 0,
    };
}
