// ChartModel.js - the vocabulary of a chart description, free of the DOM: the port of the Swift chart model
// (ActionUI/Core/Helpers/Chart/ChartModel.swift and the types of ChartDescription.swift, ChartMarkParsing.swift,
// ChartAxisMarks.swift, ChartSelection.swift and ChartScrolling.swift), after the Android library's ChartModel.kt.
//
// How the Swift types read here:
// - An enum without values is its case name, which is also the name a description writes ("standard", "topLeading").
// - An enum with values is an object with `kind`, its case name, and the values: { kind: "fixed", value: 12 },
//   { kind: "numbers", low, high }. A case without values is { kind } too (AUTOMATIC).
// - A struct is a plain object, its optional fields null when absent. Specs are not changed after the parse.
// - A scalar is { type: "string" | "number" | "integer" | "date", value }, a date as seconds since 2001-01-01 GMT.
// - Lengths are points, which are CSS pixels.

import { asString, parseDouble, trimmed } from "./ChartJSON.js";

export const COLUMN_TYPES = ["string", "number", "integer", "date"];
export const CALENDAR_UNITS = ["year", "quarter", "month", "weekOfYear", "weekOfMonth", "day", "hour", "minute", "second"];
export const STACKINGS = ["standard", "normalized", "center", "unstacked"];
export const SYMBOLS = ["circle", "square", "triangle", "diamond", "pentagon", "plus", "cross", "asterisk"];
export const LINE_CAPS = ["butt", "round", "square"];
export const LINE_JOINS = ["miter", "round", "bevel"];
// Where an annotation, an axis label or the legend goes.
export const POSITIONS = ["automatic", "overlay", "top", "bottom", "leading", "trailing", "topLeading", "topTrailing", "bottomLeading", "bottomTrailing"];
export const ALIGNMENTS = ["center", "leading", "trailing", "top", "bottom", "topLeading", "topTrailing", "bottomLeading", "bottomTrailing"];
export const VISIBILITIES = ["automatic", "visible", "hidden"];
export const AXIS_PRESETS = ["automatic", "extended", "aligned", "inset"];
export const AXIS_MARK_POSITIONS = ["automatic", "leading", "trailing", "top", "bottom"];
export const LABEL_ORIENTATIONS = ["automatic", "horizontal", "vertical", "verticalReversed"];
export const SELECTION_MODES = ["value", "range"];
export const MARK_KINDS = ["BarMark", "LineMark", "PointMark", "RuleMark", "AreaMark", "RectangleMark", "SectorMark"];
export const DATE_STYLES = ["omitted", "numeric", "abbreviated", "long", "complete"];
export const TIME_STYLES = ["omitted", "shortened", "standard", "complete"];
// The fields of a date format with their widths, as "field.width".
export const DATE_FIELDS = [
    "year.defaultDigits", "year.twoDigits", "quarter.oneDigit", "quarter.twoDigits", "quarter.abbreviated", "quarter.wide", "quarter.narrow",
    "month.defaultDigits", "month.twoDigits", "month.abbreviated", "month.wide", "month.narrow", "day.defaultDigits", "day.twoDigits",
    "weekday.abbreviated", "weekday.wide", "weekday.narrow", "weekday.short", "hour.defaultDigits", "hour.twoDigits",
    "minute.defaultDigits", "minute.twoDigits", "second.defaultDigits", "second.twoDigits",
];
export const FONT_TEXT_STYLES = ["largeTitle", "title", "title2", "title3", "headline", "subheadline", "body", "callout", "caption", "caption2", "footnote"];
export const FONT_WEIGHTS = ["ultraLight", "thin", "light", "regular", "medium", "semibold", "bold", "heavy", "black"];
export const FONT_DESIGNS = ["default", "monospaced", "rounded", "serif"];

export const isLeading = (alignment) => alignment === "leading" || alignment === "topLeading" || alignment === "bottomLeading";
export const isTrailing = (alignment) => alignment === "trailing" || alignment === "topTrailing" || alignment === "bottomTrailing";
export const isTop = (alignment) => alignment === "top" || alignment === "topLeading" || alignment === "topTrailing";
export const isBottom = (alignment) => alignment === "bottom" || alignment === "bottomLeading" || alignment === "bottomTrailing";

export const AUTOMATIC = Object.freeze({ kind: "automatic" });
export const AUTOMATIC_DOMAIN = Object.freeze({ kind: "automatic", includesZero: null, reversed: null });
export const AUTOMATIC_VALUES = Object.freeze({ kind: "automatic", desiredCount: null, roundLowerBound: null, roundUpperBound: null });
export const DEFAULT_PLOT_DIMENSION = Object.freeze({ kind: "defaultPlotDimension" });

export function makeStroke(fields = {}) {
    return { lineWidth: 1, lineCap: "butt", lineJoin: "miter", miterLimit: 10, dash: [], dashPhase: 0, ...fields };
}

const COLOR_NAMES = new Set(["red", "blue", "green", "yellow", "orange", "purple", "pink", "mint", "teal", "cyan", "indigo", "brown", "gray",
    "black", "white", "clear", "primary", "secondary", "accentcolor"]);

// ColorSpec.parse: a color name, "#hex", or "<color>.opacity(<fraction>)"; null when the text names none. The result is
// { kind: "named", name }, { kind: "rgba", red, green, blue, alpha } with components 0 to 1, or
// { kind: "withOpacity", base, opacity }.
export function parseColor(text) {
    if (asString(text) === null) return null;
    const normalized = trimmed(text).toLowerCase();
    if (COLOR_NAMES.has(normalized)) return { kind: "named", name: normalized };
    if (normalized.endsWith(")")) {
        const marker = normalized.indexOf(".opacity(");
        if (marker >= 0) {
            const fraction = parseDouble(trimmed(normalized.slice(marker + ".opacity(".length, -1)));
            const base = parseColor(normalized.slice(0, marker));
            if (fraction !== null && base) return { kind: "withOpacity", base, opacity: Math.min(1, Math.max(0, fraction)) };
        }
    }
    return parseHexColor(normalized.replaceAll("#", ""));
}

function parseHexColor(digits) {
    if (![3, 4, 6, 8].includes(digits.length) || !/^[0-9a-f]+$/.test(digits)) return null;
    const width = digits.length <= 4 ? 1 : 2;
    const channel = (index) => {
        const text = digits.slice(index * width, (index + 1) * width);
        return text === "" ? 1 : Number.parseInt(text, 16) / (width === 1 ? 15 : 255);
    };
    return { kind: "rgba", red: channel(0), green: channel(1), blue: channel(2), alpha: channel(3) };
}

export function makeAxisSpec() {
    return {
        domain: AUTOMATIC_DOMAIN, range: DEFAULT_PLOT_DIMENSION, scaleType: null, visibility: "automatic",
        marks: null, // AxisMarks content; null draws Swift's default axis
        label: null, labelPosition: "automatic", labelAlignment: null, labelSpacing: null,
    };
}

// The style scales: each domain is typed by the values its channel's {"by"} modifiers plot.
export function makeStyleScales() {
    return {
        foregroundDomain: AUTOMATIC_DOMAIN, foregroundRange: null, symbolDomain: AUTOMATIC_DOMAIN, symbolRange: [],
        lineStyleDomain: AUTOMATIC_DOMAIN, lineStyleRange: [], symbolSizeDomain: AUTOMATIC_DOMAIN, symbolSizeRange: null,
    };
}

export function makeSelectionSpec() {
    // xDateOnly: a date axis whose first mark has a unit of a day or coarser writes its selection as a calendar day.
    return { x: null, y: null, angle: false, xType: null, yType: null, angleType: null, xDateOnly: false, yDateOnly: false };
}

export const selectsNothing = (selectionSpec) => selectionSpec.x === null && selectionSpec.y === null && !selectionSpec.angle;

// What is selected: x and y are { kind: "value", scalar } or { kind: "range", start, end }; angle a number, and row the
// 0-based row of its sector.
export const NO_SELECTION = Object.freeze({ x: null, y: null, angle: null, row: null });

export function makeScrollSpec() {
    // The lengths are { kind: "amount", value } (data units, or seconds) or { kind: "categories", count }; the initial
    // places are scalars.
    return { horizontal: false, vertical: false, xLength: null, yLength: null, initialX: null, initialY: null, xType: null, yType: null };
}

export function makeChartSpec() {
    return {
        columnCount: 0, content: [], x: makeAxisSpec(), y: makeAxisSpec(), styles: makeStyleScales(),
        legendVisibility: "automatic", legendPosition: "automatic",
        plotStyle: {}, // View modifier properties for the plot area, as given
        selection: makeSelectionSpec(), scroll: makeScrollSpec(),
    };
}

// Entries are { kind: "mark", mark }, { kind: "forEach", entries, data } (its own inline rows; null draws it over the
// chart's) and { kind: "plot", entries }, a Plot's modifiers already appended to every mark inside.
export const entryChildren = (entry) => (entry.kind === "mark" ? [] : entry.entries);

const valuesNamed = (mark, names) => names.map((name) => mark.values[name]).filter((value) => value !== undefined);
export const xValues = (mark) => valuesNamed(mark, ["x", "xStart", "xEnd"]);
export const yValues = (mark) => valuesNamed(mark, ["y", "yStart", "yEnd"]);

// The plotted value a modifier reads, or null.
const BY_MODIFIERS = new Set(["foregroundStyleBy", "symbolBy", "symbolSizeBy", "lineStyleBy", "position"]);
export const modifierPlottable = (modifier) => (BY_MODIFIERS.has(modifier.kind) ? modifier.value : null);

export function markPlottables(mark) {
    return [...valuesNamed(mark, ["x", "y", "xStart", "xEnd", "yStart", "yEnd", "series", "angle"]),
        ...mark.modifiers.map(modifierPlottable).filter((value) => value !== null)];
}

export const readsSelection = (plottable) => plottable.source.kind === "selection";

// Every { index, type } the marks read from the chart's rows. A ForEach with its own data reads its own rows.
export function referencedColumns(entries) {
    const refs = [];
    const visit = (list) => {
        for (const entry of list) {
            if (entry.kind === "mark") {
                for (const { source, type } of markPlottables(entry.mark)) {
                    if (source.kind === "column" && !refs.some((ref) => ref.index === source.index && ref.type === type)) {
                        refs.push({ index: source.index, type });
                    }
                }
            } else if (entry.kind === "plot" || entry.data === null) {
                visit(entry.entries);
            }
        }
    };
    visit(entries);
    return refs;
}

// Whether two values of the model hold the same: the `==` of the Swift structs and enums.
export function isSame(a, b) {
    if (Object.is(a, b) || (a === 0 && b === 0)) return true;
    if (a === null || b === null || typeof a !== "object" || typeof b !== "object" || Array.isArray(a) !== Array.isArray(b)) return false;
    const keys = Object.keys(a);
    return keys.length === Object.keys(b).length && keys.every((key) => Object.hasOwn(b, key) && isSame(a[key], b[key]));
}
