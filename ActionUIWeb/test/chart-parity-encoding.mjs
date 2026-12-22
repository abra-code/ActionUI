// The text metrics and the encoding of the chart corpus (ChartParity/README.md), for the web's chart tests: the port of the
// Android library's ChartParityEncoding.kt and ChartParityMetrics.

import { dayFromNumber, epochSeconds } from "../src/Helpers/Chart/ChartCalendar.js";
import { layOutChart } from "../src/Helpers/Chart/ChartLayout.js";
import { resolveMarks } from "../src/Helpers/Chart/ChartMarkInstances.js";
import { rowStrings } from "../src/Helpers/Chart/ChartPlottables.js";
import { IOS_DEFAULTS, MACOS_DEFAULTS } from "../src/Helpers/Chart/ChartPrimitives.js";
import { decodeSelection } from "../src/Helpers/Chart/ChartSelection.js";
import { swiftRounded } from "../src/Helpers/Chart/ChartMath.js";

const CHARACTER_WIDTH = 6;
const LINE_HEIGHT = 13;

// `value` with `decimals` decimals, rounded half away from zero in double arithmetic, no grouping.
export function fixed(value, decimals) {
    const places = Math.max(0, Math.min(decimals, 6));
    if (!Number.isFinite(value) || Math.abs(value) >= 1e15) return "big";
    let scale = 1;
    for (let place = 0; place < places; place += 1) scale *= 10;
    const units = swiftRounded(Math.abs(value) * scale);
    if (units >= 1e18) return "big";
    let digits = BigInt(units).toString();
    if (places > 0) {
        digits = digits.padStart(places + 1, "0");
        digits = `${digits.slice(0, -places)}.${digits.slice(-places)}`;
    }
    return (value < 0 && units !== 0 ? "-" : "") + digits;
}

function formatted(value, { kind, minFraction, maxFraction, code }) {
    switch (kind) {
        case "integer": return fixed(value, 0);
        case "decimal": return fixed(value, maxFraction ?? minFraction ?? 2);
        case "percent": return `${fixed(value * 100, maxFraction ?? minFraction ?? 0)}%`;
        default: return `${code} ${fixed(value, maxFraction ?? minFraction ?? 2)}`;
    }
}

// The days from 1970 to October 15, 1582, the first day of the Gregorian calendar.
const FIRST_GREGORIAN_DAY = -141427;

// A day number as a day of the Julian calendar.
function julianDay(number) {
    // Days since March 1, 0000 of the Julian calendar, in years that end with February.
    const days = number + 719470;
    const cycle = Math.floor(days / 1461);
    const inCycle = days - cycle * 1461;
    const yearInCycle = Math.min(Math.floor(inCycle / 365), 3);
    const dayOfYear = inCycle - yearInCycle * 365;
    const month = Math.floor((5 * dayOfYear + 2) / 153);
    return {
        year: cycle * 4 + yearInCycle + (month >= 10 ? 1 : 0), month: month < 10 ? month + 3 : month - 9,
        day: dayOfYear - Math.floor((153 * month + 2) / 5) + 1,
    };
}

// "yyyy-MM-dd HH:mm:ss|skeleton" in GMT on the Julian-Gregorian calendar, the fraction of a second dropped.
export function dateText(date, skeleton) {
    const epoch = Math.floor(epochSeconds(date));
    const number = Math.floor(epoch / 86400);
    const second = epoch - number * 86400;
    const { year, month, day } = number < FIRST_GREGORIAN_DAY ? julianDay(number) : dayFromNumber(number);
    const two = (value) => String(value).padStart(2, "0");
    return `${String(year).padStart(4, "0")}-${two(month)}-${two(day)} `
        + `${two(Math.floor(second / 3600))}:${two(Math.floor(second / 60) % 60)}:${two(second % 60)}|${skeleton}`;
}

export const parityMetrics = {
    size: (text) => ({ width: [...text].length * CHARACTER_WIDTH, height: LINE_HEIGHT }),
    number: fixed, formatted, date: dateText,
};

function number(value) {
    if (!Number.isFinite(value)) return Number.isNaN(value) ? "nan" : value > 0 ? "inf" : "-inf";
    // Past 1e15 a double has no sixth decimal to round. -0 and 0 are one number to the corpus.
    return (Math.abs(value) < 1e15 ? swiftRounded(value * 1e6) / 1e6 : value) + 0;
}

const point = ({ x, y }) => [number(x), number(y)];
const rect = ({ x, y, width, height }) => [x, y, width, height].map(number);
function color(spec) {
    if (spec.kind === "rgba") return { rgba: [spec.red, spec.green, spec.blue, spec.alpha].map(number) };
    return spec.kind === "named" ? { named: spec.name } : { base: color(spec.base), opacity: number(spec.opacity) };
}
function ink(spec) {
    if (spec.kind === "color") return { color: color(spec.color) };
    return spec.kind === "text" ? { text: number(spec.opacity) } : { blend: spec.colors.map(color), at: number(spec.at) };
}
const stroke = ({ lineWidth, lineCap, lineJoin, miterLimit, dash, dashPhase }) => ({
    width: number(lineWidth), cap: lineCap, join: lineJoin, miterLimit: number(miterLimit), dash: dash.map(number), dashPhase: number(dashPhase) });
const path = (elements) => elements.map((element) => {
    switch (element.kind) {
        case "move": return ["M", point(element.to)];
        case "line": return ["L", point(element.to)];
        case "curve": return ["C", point(element.first), point(element.second), point(element.end)];
        default: return ["Z"];
    }
});
function effect({ opacity, offset, blur, shadow }) {
    const fields = { opacity: number(opacity), offset: point(offset), blur: number(blur) };
    if (shadow) {
        fields.shadow = { radius: number(shadow.radius), x: number(shadow.x), y: number(shadow.y) };
        if (shadow.color) fields.shadow.color = color(shadow.color);
    }
    return fields;
}
const layer = (spec) => ({ rect: rect(spec.rect), radius: number(spec.radius), opacity: number(spec.opacity), clips: spec.clips });

// A primitive as the corpus writes it: each field by its own encoding.
const FIELDS = {
    from: ["from", point], to: ["to", point], center: ["center", point], position: ["position", point], alignment: ["alignment", point],
    rect: ["rect", rect], shape: ["shape", rect], ink: ["ink", ink], stroke: ["stroke", stroke], elements: ["path", path],
    corners: ["corners", (corners) => [corners.topLeading, corners.topTrailing, corners.bottomTrailing, corners.bottomLeading].map(number)],
    side: ["side", number], degrees: ["degrees", number], radius: ["radius", number], width: ["width", number], lineWidth: ["lineWidth", number],
    effect: ["effect", effect], layer: ["layer", layer], symbols: ["symbols", (symbols) => symbols.map(primitive)],
    stops: ["stops", (stops) => stops.map((stop) => ({ color: color(stop.color), offset: number(stop.offset) }))],
};
function primitive(spec) {
    return Object.fromEntries(Object.entries(spec).map(([key, value]) => {
        const [name, encode] = FIELDS[key] ?? [key, (same) => same];
        return [name, encode(value)];
    }));
}

function transform({ kind, exponent, slope }) {
    if (kind === "power") return { power: number(exponent) };
    return kind === "symmetricLog" ? { symmetricLog: number(slope) } : kind;
}
function scale(axis) {
    const fields = { start: number(axis.start), end: number(axis.end), transform: transform(axis.transform), kind: axis.kind };
    if (axis.kind === "bands") fields.bands = [...axis.names].sort((a, b) => a[1] - b[1]).map(([name]) => name);
    if (axis.kind === "numbers" || axis.kind === "dates") fields.domain = [number(axis.lo), number(axis.hi)];
    return fields;
}
const scrollWindow = (spec) => spec && Object.fromEntries(Object.entries(spec).map(([key, value]) => [key, number(value)]));

function encodedGeometry(geometry) {
    return {
        plot: rect(geometry.plot), chart: rect(geometry.chart), x: scale(geometry.x), y: scale(geometry.y), hasSectors: geometry.hasSectors,
        xScroll: scrollWindow(geometry.xScroll), yScroll: scrollWindow(geometry.yScroll),
        annotations: geometry.annotations.map(({ instance, ordinal, frame, center }) => (
            { instance, ordinal, frame: rect(frame), ...(center ? { center: point(center) } : {}) })),
    };
}

// The geometry and primitives of a fixture laid out with the web's port, as the corpus writes them.
export function layOutFixture(fixture, cleaned, spec) {
    const marks = resolveMarks(spec, rowStrings(cleaned.data ?? []), decodeSelection(fixture.selection ?? "", spec.selection));
    const { primitives, geometry } = layOutChart(spec, marks, { width: fixture.width ?? 300, height: fixture.height ?? 200 }, parityMetrics, {
        scroll: { x: fixture.scroll?.x ?? null, y: fixture.scroll?.y ?? null },
        defaults: fixture.defaults === "iOS" ? IOS_DEFAULTS : MACOS_DEFAULTS,
    });
    return { geometry: encodedGeometry(geometry), primitives: primitives.map(primitive) };
}

const TOLERANCE = 0.001;

// Where `actual` differs from `expected`, numbers within the tolerance counting as equal.
export function differences(expected, actual, at = "") {
    if (typeof expected === "number" && typeof actual === "number") {
        return Math.abs(expected - actual) <= TOLERANCE ? [] : [`${at}: ${expected} expected, ${actual} laid out`];
    }
    const isList = Array.isArray(expected);
    if (expected !== null && actual !== null && typeof expected === "object" && typeof actual === "object" && isList === Array.isArray(actual)) {
        if (isList && expected.length !== actual.length) return [`${at}: ${expected.length} items expected, ${actual.length} laid out`];
        const keys = Object.keys(expected).sort();
        if (!isList && keys.join() !== Object.keys(actual).sort().join()) return [`${at}: keys ${keys} expected, ${Object.keys(actual).sort()} laid out`];
        return keys.flatMap((key) => differences(expected[key], actual[key], `${at}.${key}`));
    }
    return expected === actual ? [] : [`${at}: ${JSON.stringify(expected)} expected, ${JSON.stringify(actual)} laid out`];
}

