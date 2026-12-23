// ChartSectors.js - the outline of a SectorMark, as Swift Charts draws one (measured on macOS 27): the port of
// ActionUIRendererShared/Sources/Chart/ChartSectors.swift, after the Android library's ChartSectors.kt. Angles run
// clockwise from the top, in radians. A sector is { center, inner, outer, start, end, inset, corner }.
//
// An inset moves a sector's straight edges in, parallel to themselves, so the gap between two sectors has parallel sides,
// and the outer radius stays. It stops at 5% of that radius. Where the edges meet before they reach the inner radius the
// sector ends in a point, on its middle line. Past half a turn they cannot meet: they go round the center at the inset's
// distance, as a hole would. A corner radius rounds the corners at the arcs, and stops at 10% of the outer radius, or
// where a sector is too thin or too shallow for it. At the inner arc it stops sooner: short of half a turn at what an
// outer arc of that radius would allow, and from there on at the inner radius less the inset. A point stays sharp. A
// sector of the whole circle has neither.

import { CLOSE, curveTo, lineTo, moveTo } from "./ChartCurves.js";
import { swiftMax, swiftMin } from "./ChartMath.js";

const LARGEST_INSET = 0.05;
const LARGEST_CORNER = 0.1;
const TURN = 2 * Math.PI;
// Past this a sector is the whole circle.
const WHOLE_CIRCLE = TURN - 1e-9;
const QUARTER = Math.PI / 2;
// The longest arc one curve follows, closely enough not to show.
const LONGEST_PIECE = Math.PI / 4;

// Empty for a sector too thin to show under its inset.
export function sectorOutline(sector) {
    if (!(sector.outer > 0 && sector.end > sector.start)) return [];
    return sector.end - sector.start >= WHOLE_CIRCLE ? ring(sector) : wedge(sector);
}

export const pointOnCircle = (center, angle, radius) => ({ x: center.x + radius * Math.sin(angle), y: center.y - radius * Math.cos(angle) });

// The curves of an arc, after its first point.
function arcCurves(center, radius, from, end) {
    const pieces = Math.max(Math.ceil(Math.abs(end - from) / LONGEST_PIECE), 1);
    const step = (end - from) / pieces;
    const control = ((radius * 4) / 3) * Math.tan(step / 4);
    return Array.from({ length: pieces }, (_, piece) => {
        const a = from + piece * step;
        const b = a + step;
        const p0 = pointOnCircle(center, a, radius);
        const p3 = pointOnCircle(center, b, radius);
        return curveTo({ x: p0.x + control * Math.cos(a), y: p0.y + control * Math.sin(a) },
            { x: p3.x - control * Math.cos(b), y: p3.y - control * Math.sin(b) }, p3);
    });
}

function ring({ center, inner, outer }) {
    const circle = (radius, from, end) => [moveTo(pointOnCircle(center, from, radius)), ...arcCurves(center, radius, from, end), CLOSE];
    return [...circle(outer, 0, TURN), ...(inner > 0 ? circle(inner, TURN, 0) : [])];
}

function wedge(sector) {
    const { center, outer } = sector;
    const inset = swiftMin(swiftMax(sector.inset, 0), outer * LARGEST_INSET);
    const half = (sector.end - sector.start) / 2;
    const inner = swiftMax(sector.inner, half < QUARTER ? 0 : inset);
    const spine = Math.sin(swiftMin(half, QUARTER));
    // Too thin: its edges have crossed before the outer arc.
    if (!(half >= QUARTER || outer * spine > inset)) return [];
    const roundable = swiftMin(swiftMax(sector.corner, 0), outer * LARGEST_CORNER, (outer - inner) / 2);
    // Past half a turn every corner has room: spine is 1, and these only bound the arcs.
    const outerCorner = swiftMax(swiftMin(roundable, (outer * spine - inset) / (1 + spine)), 0);
    const outerAngle = Math.asin(swiftMin((inset + outerCorner) / (outer - outerCorner), 1));
    const hasInner = inner > 0 && inner * spine >= inset;
    const innerCorner = hasInner ? swiftMax(swiftMin(roundable, half < QUARTER ? (inner * spine - inset) / (1 + spine) : inner - inset), 0) : 0;
    const innerAngle = hasInner ? Math.asin(swiftMin((inset + innerCorner) / (inner + innerCorner), 1)) : 0;

    const elements = [];
    const go = (point) => elements.push(elements.length === 0 ? moveTo(point) : lineTo(point));
    const arc = (around, radius, from, end) => {
        go(pointOnCircle(around, from, radius));
        elements.push(...arcCurves(around, radius, from, end));
    };
    // A point `along` a straight edge from the center, and `inset` in from it. Which edge is the sign of `side`: 1 at the
    // start, -1 at the end.
    const onEdge = (angle, along, side) => pointOnCircle(pointOnCircle(center, angle, along), angle + side * QUARTER, inset);
    // A corner of a sector turns clockwise, whichever arc it sits on.
    const angleOf = (point, around) => Math.atan2(point.x - around.x, around.y - point.y);
    const corner = (from, to, around, radius) => {
        const start = angleOf(from, around);
        let end = angleOf(to, around);
        while (end < start) end += TURN;
        arc(around, radius, start, end);
    };

    if (outerCorner > 0) {
        const angle = sector.start + outerAngle;
        const edge = onEdge(sector.start, (outer - outerCorner) * Math.cos(outerAngle), 1);
        corner(edge, pointOnCircle(center, angle, outer), pointOnCircle(center, angle, outer - outerCorner), outerCorner);
    }
    arc(center, outer, sector.start + outerAngle, sector.end - outerAngle);
    if (outerCorner > 0) {
        const angle = sector.end - outerAngle;
        const edge = onEdge(sector.end, (outer - outerCorner) * Math.cos(outerAngle), -1);
        corner(pointOnCircle(center, angle, outer), edge, pointOnCircle(center, angle, outer - outerCorner), outerCorner);
    }
    if (hasInner) {
        if (innerCorner > 0) {
            const angle = sector.end - innerAngle;
            const edge = onEdge(sector.end, (inner + innerCorner) * Math.cos(innerAngle), -1);
            go(edge);
            corner(edge, pointOnCircle(center, angle, inner), pointOnCircle(center, angle, inner + innerCorner), innerCorner);
        }
        arc(center, inner, sector.end - innerAngle, sector.start + innerAngle);
        if (innerCorner > 0) {
            const angle = sector.start + innerAngle;
            const edge = onEdge(sector.start, (inner + innerCorner) * Math.cos(innerAngle), 1);
            corner(pointOnCircle(center, angle, inner), edge, pointOnCircle(center, angle, inner + innerCorner), innerCorner);
        }
    } else {
        go(pointOnCircle(center, sector.start + half, inset / Math.sin(half)));
    }
    return [...elements, CLOSE];
}
