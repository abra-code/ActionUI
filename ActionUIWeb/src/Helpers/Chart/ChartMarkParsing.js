// ChartMarkParsing.js - the marks of a chart description and their modifiers: the port of
// ActionUI/Core/Helpers/Chart/ChartMarkParsing.swift, after the Android library's ChartDescription.kt
// (ChartMarkParsing). Every warning is Swift's word for word (ChartParity/ checks them).

import { ActionUIElement } from "../../Common/ActionUIElement.js";
import { getConstruction } from "../../Common/ActionUIRegistry.js";
import {
    asArray, asBoolean, asObject, asString, hasOnlyKeys, isOneKeyObject, looseDouble, numberOrBoolean, oneOf, plainNumber, warn,
} from "./ChartJSON.js";
import {
    ALIGNMENTS, AUTOMATIC, LINE_CAPS, LINE_JOINS, MARK_KINDS, POSITIONS, STACKINGS, SYMBOLS, makeStroke, parseColor, readsSelection,
} from "./ChartModel.js";
import { isDataRow, parseColumns, parsePlottable, resolvingNames, rowStrings } from "./ChartPlottables.js";

const ARGUMENT_KEYS = ["x", "y", "xStart", "xEnd", "yStart", "yEnd", "series", "angle", "angularInset"];
const DIMENSION_KEYS = ["width", "height", "stacking", "innerRadius", "outerRadius"];
// Applied in this order.
const MODIFIER_KEYS = [
    "foregroundStyle", "symbol", "symbolSize", "lineStyle", "interpolationMethod", "position", "cornerRadius",
    "opacity", "zIndex", "offset", "blur", "shadow", "alignsMarkStylesWithPlotArea",
    "accessibilityLabel", "accessibilityValue", "accessibilityIdentifier", "accessibilityHidden", "annotation",
];

export const STROKE_FORMS = "a stroke style {\"lineWidth\", \"lineCap\", \"lineJoin\", \"miterLimit\", \"dash\", \"dashPhase\"}";

const pattern = (form, values, points, dimensions, text) => ({ form, values, points, dimensions, text });

// The argument shapes of each mark, from the SDK's initializers (Charts.swiftinterface): the plotted values an
// initializer needs, the point arguments it may take, and its sizes.
const PATTERNS = {
    BarMark: [
        pattern("xy", ["x", "y"], [], ["width", "height", "stacking"], "x + y"),
        pattern("xPoints", ["x"], ["yStart", "yEnd"], ["width", "stacking"], "x (+ yStart/yEnd points)"),
        pattern("xPair", ["x", "yStart", "yEnd"], [], ["width"], "x + yStart + yEnd"),
        pattern("yPoints", ["y"], ["xStart", "xEnd"], ["height", "stacking"], "(xStart/xEnd points +) y"),
        pattern("pointsPair", ["yStart", "yEnd"], ["xStart", "xEnd"], [], "(xStart/xEnd points +) yStart + yEnd"),
        pattern("pairY", ["xStart", "xEnd", "y"], [], ["height"], "xStart + xEnd + y"),
        pattern("pairPoints", ["xStart", "xEnd"], ["yStart", "yEnd"], [], "xStart + xEnd (+ yStart/yEnd points)"),
    ],
    LineMark: [
        pattern("xy", ["x", "y"], [], [], "x + y"),
        pattern("xySeries", ["x", "y", "series"], [], [], "x + y + series"),
    ],
    PointMark: [
        pattern("xy", ["x", "y"], [], [], "x + y"),
        pattern("yPoints", ["y"], ["x"], [], "(x point +) y"),
        pattern("xPoints", ["x"], ["y"], [], "x (+ y point)"),
    ],
    RuleMark: [
        pattern("pointsPair", ["yStart", "yEnd"], ["x"], [], "(x point +) yStart + yEnd"),
        pattern("xPoints", ["x"], ["yStart", "yEnd"], [], "x (+ yStart/yEnd points)"),
        pattern("xPair", ["x", "yStart", "yEnd"], [], [], "x + yStart + yEnd"),
        pattern("yPoints", ["y"], ["xStart", "xEnd"], [], "(xStart/xEnd points +) y"),
        pattern("pairPoints", ["xStart", "xEnd"], ["y"], [], "xStart + xEnd (+ y point)"),
        pattern("pairY", ["xStart", "xEnd", "y"], [], [], "xStart + xEnd + y"),
    ],
    AreaMark: [
        pattern("xy", ["x", "y"], [], ["stacking"], "x + y"),
        pattern("pairY", ["xStart", "xEnd", "y"], [], [], "xStart + xEnd + y"),
        pattern("xPair", ["x", "yStart", "yEnd"], [], [], "x + yStart + yEnd"),
        pattern("xySeries", ["x", "y", "series"], [], ["stacking"], "x + y + series"),
        pattern("pairYSeries", ["xStart", "xEnd", "y", "series"], [], [], "xStart + xEnd + y + series"),
        pattern("xPairSeries", ["x", "yStart", "yEnd", "series"], [], [], "x + yStart + yEnd + series"),
    ],
    RectangleMark: [
        pattern("xy", ["x", "y"], [], ["width", "height"], "x + y"),
        pattern("xPoints", ["x"], ["yStart", "yEnd"], ["width"], "x (+ yStart/yEnd points)"),
        pattern("yPoints", ["y"], ["xStart", "xEnd"], ["height"], "(xStart/xEnd points +) y"),
        pattern("pairY", ["xStart", "xEnd", "y"], [], ["height"], "xStart + xEnd + y"),
        pattern("pairPoints", ["xStart", "xEnd"], ["yStart", "yEnd"], [], "xStart + xEnd (+ yStart/yEnd points)"),
        pattern("xPair", ["x", "yStart", "yEnd"], [], ["width"], "x + yStart + yEnd"),
        pattern("pointsPair", ["yStart", "yEnd"], ["xStart", "xEnd"], [], "(xStart/xEnd points +) yStart + yEnd"),
        pattern("pairPair", ["xStart", "xEnd", "yStart", "yEnd"], [], [], "xStart + xEnd + yStart + yEnd"),
        pattern("pointsOnly", [], ["xStart", "xEnd", "yStart", "yEnd"], [], "xStart/xEnd/yStart/yEnd points"),
    ],
    SectorMark: [
        pattern("angle", ["angle"], ["angularInset"], ["innerRadius", "outerRadius"], "angle (+ angularInset points)"),
    ],
};

// The entries of a `content` array; their cleaned JSON is appended to `cleaned`.
export function parseEntries(entries, insideForEach, columns, cleaned, logger) {
    const result = [];
    for (const item of entries) {
        const entry = asObject(item);
        const type = asString(entry?.type);
        if (type === null) {
            warn(logger, "Chart: a content entry must be an object with a 'type'; ignoring it");
        } else if (type === "ForEach") {
            const parsed = parseForEach(entry, insideForEach, columns, cleaned, logger);
            if (parsed) result.push(parsed);
        } else if (type === "Plot") {
            const parsed = parsePlot(entry, insideForEach, columns, cleaned, logger);
            if (parsed) result.push(parsed);
        } else if (!MARK_KINDS.includes(type)) {
            warn(logger, `Chart: content type '${type}' is not supported; ignoring it`);
        } else {
            const parsed = parseMark(type, entry, insideForEach, columns, logger);
            if (parsed) {
                result.push({ kind: "mark", mark: parsed.mark });
                cleaned.push(parsed.cleaned);
            }
        }
    }
    return result;
}

function parseForEach(entry, insideForEach, columns, cleaned, logger) {
    if (insideForEach) {
        warn(logger, "Chart: a ForEach cannot be inside another ForEach; ignoring it");
        return null;
    }
    const children = asArray(entry.content);
    if (!children) {
        warn(logger, "Chart: ForEach requires 'content' (an array); ignoring it");
        return null;
    }
    for (const key of Object.keys(entry)) {
        if (!["type", "content", "data", "columns"].includes(key)) warn(logger, `Chart: '${key}' is not supported on ForEach; ignoring it`);
    }
    const cleanedEntry = { type: "ForEach" };
    // Its own inline rows stay in the description, laid out by its own columns when it has them.
    let data = null;
    let rowColumns = columns;
    if (entry.data !== undefined) {
        if (Array.isArray(entry.data) && entry.data.every(isDataRow)) {
            data = rowStrings(entry.data);
            cleanedEntry.data = entry.data;
        } else {
            warn(logger, "Chart: ForEach 'data' must be an array of rows, each an array of strings, numbers, booleans or null; drawing it over the chart's rows");
        }
    }
    if (entry.columns !== undefined) {
        if (data) {
            const own = parseColumns(entry.columns, cleanedEntry, logger);
            // Columns that are not an array are ignored (and not kept), so the chart's lay out the data.
            if (cleanedEntry.columns !== undefined) rowColumns = own;
        } else {
            warn(logger, "Chart: ForEach 'columns' lay out its own 'data', which it does not have; ignoring them");
        }
    }
    cleanedEntry.content = [];
    const entries = parseEntries(children, true, rowColumns, cleanedEntry.content, logger);
    cleaned.push(cleanedEntry);
    return { kind: "forEach", entries, data };
}

function parsePlot(entry, insideForEach, columns, cleaned, logger) {
    for (const key of Object.keys(entry)) {
        if (key !== "type" && key !== "content" && !MODIFIER_KEYS.includes(key)) warn(logger, `Chart: '${key}' is not supported on Plot; ignoring it`);
    }
    const children = asArray(entry.content);
    if (!children) {
        warn(logger, "Chart: Plot requires 'content' (an array); ignoring it");
        return null;
    }
    const cleanedEntry = { type: "Plot" };
    const modifiers = parseModifiers(entry, "Plot", insideForEach, columns, cleanedEntry, logger);
    cleanedEntry.content = [];
    const entries = parseEntries(children, insideForEach, columns, cleanedEntry.content, logger);
    cleaned.push(cleanedEntry);
    // Swift applies a Plot's modifiers to everything inside it, after the content's own.
    return { kind: "plot", entries: entries.map((child) => appendingModifiers(modifiers, child)) };
}

function appendingModifiers(modifiers, entry) {
    if (entry.kind === "mark") return { kind: "mark", mark: { ...entry.mark, modifiers: [...entry.mark.modifiers, ...modifiers] } };
    return { ...entry, entries: entry.entries.map((child) => appendingModifiers(modifiers, child)) };
}

const AXIS_OF_ARGUMENT = { x: "horizontal", xStart: "horizontal", xEnd: "horizontal", y: "vertical", yStart: "vertical", yEnd: "vertical" };

// A mark { kind, form, values, points, width, height, stacking, innerRadius, outerRadius, modifiers } with its cleaned
// JSON, or null: `values` are the plotted values and `points` the plain numbers, by argument name.
function parseMark(kind, entry, insideForEach, columns, logger) {
    const cleaned = { type: kind };
    for (const key of Object.keys(entry)) {
        if (key !== "type" && !ARGUMENT_KEYS.includes(key) && !DIMENSION_KEYS.includes(key) && !MODIFIER_KEYS.includes(key)) {
            warn(logger, `Chart: '${key}' is not supported on ${kind}; ignoring it`);
        }
    }
    const values = {};
    const points = {};
    for (const key of ARGUMENT_KEYS) {
        const raw = entry[key];
        if (raw === undefined) continue;
        if (typeof raw === "number") {
            points[key] = raw;
            cleaned[key] = raw;
        } else if (asObject(raw)) {
            const parsed = parsePlottable(raw, `${kind}.${key}`, insideForEach, columns, AXIS_OF_ARGUMENT[key] ?? null, logger);
            if (!parsed) return null;
            values[key] = parsed.value;
            cleaned[key] = parsed.cleaned;
        } else {
            warn(logger, `Chart: ${kind}.${key} must be {"label", "value"} or a number in points; ignoring the mark`);
            return null;
        }
    }
    const given = Object.keys(values);
    const matched = PATTERNS[kind].find((one) => one.values.length === given.length && hasOnlyKeys(values, one.values)
        && hasOnlyKeys(points, one.points));
    if (!matched) {
        const forms = PATTERNS[kind].map((one) => one.text).join(" | ");
        warn(logger, `Chart: ${kind} arguments do not match an initializer (plottable values are objects, points are numbers). Accepted: ${forms}; ignoring it`);
        return null;
    }
    for (const [start, end] of [["xStart", "xEnd"], ["yStart", "yEnd"]]) {
        const [a, b] = [values[start], values[end]];
        // A selection value takes its axis's type later, so it has none to compare yet.
        if (a && b && !readsSelection(a) && !readsSelection(b) && a.type !== b.type) {
            warn(logger, `Chart: ${kind} ${start} is ${a.type} but ${end} is ${b.type}; a start and end must have one type. Ignoring the mark`);
            return null;
        }
    }
    // A sector's size is its share of the angle values' sum, so the angle is a quantity.
    if (values.angle && values.angle.type !== "number" && values.angle.type !== "integer") {
        warn(logger, `Chart: ${kind}.angle must be a number or integer value, not ${values.angle.type}; ignoring the mark`);
        return null;
    }
    const mark = {
        kind, form: matched.form, values, points, width: AUTOMATIC, height: AUTOMATIC, stacking: "standard",
        innerRadius: AUTOMATIC, outerRadius: AUTOMATIC, modifiers: [],
    };
    for (const key of DIMENSION_KEYS) {
        const raw = entry[key];
        if (raw === undefined) continue;
        if (!matched.dimensions.includes(key)) {
            warn(logger, `Chart: ${kind} (${matched.text}) takes no '${key}'; ignoring it`);
            continue;
        }
        const parsed = key === "stacking" ? oneOf(raw, STACKINGS) : parseDimension(raw);
        if (parsed) {
            mark[key] = parsed;
            cleaned[key] = raw;
        } else if (key === "stacking") {
            warn(logger, `Chart: ${kind}.stacking must be standard, normalized, center or unstacked; ignoring it`);
        } else {
            warn(logger, `Chart: ${kind}.${key} must be a number, "automatic", {"ratio"}, {"inset"} or {"fixed"}; ignoring it`);
        }
    }
    mark.modifiers = parseModifiers(entry, kind, insideForEach, columns, cleaned, logger);
    return { mark, cleaned };
}

// Mark and Plot modifiers, each { kind, ... }: "foregroundStyle" { color }, "symbol" { symbol }, "symbolArea" { area },
// "symbolSize" { width, height }, "lineStyle" { stroke }, those four by a plotted value "...By" { value },
// "interpolationMethod" { method }, "position" { value, axis, span }, "cornerRadius" { radius, style },
// "opacity" "zIndex" { value }, "blur" { radius }, "offset" { offset }, "shadow" { color, radius, x, y },
// "alignsMarkStylesWithPlotArea" "accessibilityHidden" { value }, the accessibility texts { text }, "annotation" { spec }.
function parseModifiers(entry, role, insideForEach, columns, cleaned, logger) {
    const modifiers = [];
    const invalid = (key, expected) => warn(logger, `Chart: ${role}.${key} must be ${expected}; ignoring it`);
    for (const key of MODIFIER_KEYS) {
        const raw = entry[key];
        if (raw === undefined) continue;
        const object = asObject(raw);
        // Keeps the modifier, and the JSON it came from.
        const accept = (modifier, json = raw) => {
            modifiers.push(modifier);
            cleaned[key] = json;
        };
        switch (key) {
            case "foregroundStyle": case "symbol": case "symbolSize": case "lineStyle": {
                if (object?.by === undefined) {
                    const modifier = PLAIN_STYLES[key].parse(raw);
                    if (modifier) accept(modifier);
                    else invalid(key, PLAIN_STYLES[key].expected);
                    break;
                }
                if (!isOneKeyObject(object) || !asObject(object.by)) {
                    warn(logger, `Chart: ${role}.${key} must be {"by": {"label", "value"}} with no other keys; ignoring it`);
                    break;
                }
                const parsed = parsePlottable(object.by, `${role}.${key}.by`, insideForEach, columns, null, logger);
                if (parsed) accept({ kind: `${key}By`, value: parsed.value }, { by: parsed.cleaned });
                break;
            }
            case "interpolationMethod": {
                const method = parseInterpolation(raw);
                if (method) accept({ kind: key, method });
                else invalid(key, "linear, cardinal, catmullRom, monotone, stepStart, stepCenter, stepEnd, {\"cardinal\": {\"tension\"}} or {\"catmullRom\": {\"alpha\"}}");
                break;
            }
            case "position": {
                const by = asObject(object?.by);
                if (!by || !hasOnlyKeys(object, ["by", "axis", "span"])) {
                    invalid(key, "{\"by\": {\"label\", \"value\"}, \"axis\": \"horizontal\"|\"vertical\", \"span\": ...}");
                    break;
                }
                const parsed = parsePlottable(by, `${role}.position.by`, insideForEach, columns, null, logger);
                if (!parsed) break;
                const cleanedPosition = { by: parsed.cleaned };
                const axis = oneOf(object.axis, ["horizontal", "vertical"]);
                if (axis) cleanedPosition.axis = axis;
                else if (object.axis !== undefined) invalid("position.axis", "horizontal or vertical");
                const span = object.span === undefined ? null : parseDimension(object.span);
                if (span) cleanedPosition.span = object.span;
                else if (object.span !== undefined) invalid("position.span", "a number, \"automatic\", {\"ratio\"}, {\"inset\"} or {\"fixed\"}");
                accept({ kind: key, value: parsed.value, axis, span: span ?? AUTOMATIC }, cleanedPosition);
                break;
            }
            case "cornerRadius": {
                const radius = plainNumber(raw) ?? plainNumber(object?.radius);
                const style = object?.style === undefined ? "continuous" : oneOf(object.style, ["continuous", "circular"]);
                if (radius !== null && style && (!object || hasOnlyKeys(object, ["radius", "style"]))) accept({ kind: key, radius, style });
                else invalid(key, "a number or {\"radius\", \"style\": \"continuous\"|\"circular\"}");
                break;
            }
            case "opacity": case "zIndex": case "blur":
                if (plainNumber(raw) === null) invalid(key, "a number");
                else accept(key === "blur" ? { kind: key, radius: raw } : { kind: key, value: raw });
                break;
            case "offset": {
                const offset = object && parseOffset(object);
                if (offset) accept({ kind: key, offset });
                else invalid(key, "{\"x\", \"y\"}, {\"x\", \"yStart\", \"yEnd\"}, {\"xStart\", \"xEnd\", \"y\"} or {\"xStart\", \"xEnd\", \"yStart\", \"yEnd\"} (numbers)");
                break;
            }
            case "shadow": {
                const radius = plainNumber(object?.radius);
                if (radius === null || !hasOnlyKeys(object, ["color", "radius", "x", "y"])) {
                    invalid(key, "{\"radius\", \"color\", \"x\", \"y\"} with a numeric radius");
                    break;
                }
                const color = parseColor(object.color);
                if (object.color !== undefined && !color) invalid("shadow.color", "a color");
                else accept({ kind: key, color, radius, x: plainNumber(object.x) ?? 0, y: plainNumber(object.y) ?? 0 });
                break;
            }
            case "alignsMarkStylesWithPlotArea": case "accessibilityHidden":
                if (asBoolean(raw) === null) invalid(key, "true or false");
                else accept({ kind: key, value: raw });
                break;
            case "annotation": {
                if (!object) {
                    invalid(key, "{\"content\": {an element}, \"position\", \"alignment\", \"spacing\", \"overflowResolution\"}");
                    break;
                }
                const parsed = parseAnnotation(object, `${role}.annotation`, insideForEach, columns, logger);
                if (parsed) accept({ kind: key, spec: parsed.spec }, parsed.cleaned);
                break;
            }
            default: { // accessibilityLabel, accessibilityValue, accessibilityIdentifier
                const text = asString(raw);
                if (text === null) {
                    invalid(key, "text");
                    break;
                }
                // Inside a ForEach the text may embed "$N" or "$name"; names become "$N", so each row only substitutes
                // positions.
                const { resolved, found } = insideForEach ? resolvingNames(text, columns) : { resolved: text, found: false };
                accept({ kind: key, text: { kind: found ? "perRow" : "literal", text: found ? resolved : text } });
            }
        }
    }
    return modifiers;
}

// The styles given plainly, not by a plotted value.
const PLAIN_STYLES = {
    foregroundStyle: {
        expected: "a color or {\"by\": {\"label\", \"value\"}}",
        parse: (raw) => {
            const color = parseColor(raw);
            return color && { kind: "foregroundStyle", color };
        },
    },
    symbol: {
        expected: "circle, square, triangle, diamond, pentagon, plus, cross, asterisk or {\"by\": ...}",
        parse: (raw) => (oneOf(raw, SYMBOLS) ? { kind: "symbol", symbol: raw } : null),
    },
    symbolSize: {
        expected: "an area number, {\"width\", \"height\"} or {\"by\": ...}",
        parse: (raw) => {
            if (typeof raw === "number") return { kind: "symbolArea", area: raw };
            const object = asObject(raw);
            const width = plainNumber(object?.width);
            const height = plainNumber(object?.height);
            return width !== null && height !== null && Object.keys(object).length === 2 ? { kind: "symbolSize", width, height } : null;
        },
    },
    lineStyle: {
        expected: `${STROKE_FORMS} or {"by": ...}`,
        parse: (raw) => {
            const stroke = parseStrokeStyle(raw);
            return stroke && { kind: "lineStyle", stroke };
        },
    },
};

// An annotation { position, alignment, spacing, overflow, content, readsRows } with its cleaned JSON, or null: a view
// drawn next to a mark, its content an ActionUI element built for each row as a template row is.
function parseAnnotation(object, role, insideForEach, columns, logger) {
    for (const key of Object.keys(object)) {
        if (!["content", "position", "alignment", "spacing", "overflowResolution"].includes(key)) {
            warn(logger, `Chart: '${key}' is not supported in ${role}; ignoring it`);
        }
    }
    const content = asObject(object.content);
    if (!content) {
        warn(logger, `Chart: ${role} requires 'content', a view element such as {"type": "Text", "properties": {"text": "..."}}; ignoring the annotation`);
        return null;
    }
    if (asString(content.type) === null || !getConstruction(content.type)) {
        warn(logger, `Chart: ${role}.content must be a view element with a known 'type'; ignoring the annotation`);
        return null;
    }
    if (containsChart(content)) {
        warn(logger, `Chart: ${role}.content cannot hold a Chart; ignoring the annotation`);
        return null;
    }
    const element = ActionUIElement.fromObject(insideForEach ? resolvingNamesInside(content, columns) : content, logger ?? SILENT);
    if (!element) {
        warn(logger, `Chart: ${role}.content is not a valid element; ignoring the annotation`);
        return null;
    }
    const spec = { position: "automatic", alignment: "center", spacing: null, overflow: null, content: element, readsRows: insideForEach };
    const cleaned = { content };
    const read = (key, parsed, field, expected) => {
        if (object[key] === undefined) return;
        if (parsed !== null) {
            spec[field] = parsed;
            cleaned[key] = object[key];
        } else {
            warn(logger, `Chart: ${role}.${key} must be ${expected}; ignoring it`);
        }
    };
    read("position", oneOf(object.position, POSITIONS), "position",
        "automatic, overlay, top, bottom, leading, trailing, topLeading, topTrailing, bottomLeading or bottomTrailing");
    read("alignment", oneOf(object.alignment, ALIGNMENTS), "alignment",
        "center, leading, trailing, top, bottom, topLeading, topTrailing, bottomLeading or bottomTrailing");
    read("spacing", plainNumber(object.spacing), "spacing", "a number");
    read("overflowResolution", parseOverflowResolution(object.overflowResolution), "overflow",
        "{\"x\", \"y\"}, each automatic, fit, padScale, disabled or {\"fit\": \"plot\"|\"chart\"|\"automatic\"}");
    return { spec, cleaned };
}

// A parse without a logger is of a description cleaned before, whose problems were logged then.
const SILENT = { log: () => {} };

function containsChart(value) {
    if (Array.isArray(value)) return value.some(containsChart);
    return asObject(value) !== null && (value.type === "Chart" || Object.values(value).some(containsChart));
}

// Every string in an annotation's element, its children's included, with "$name" turned into "$N".
function resolvingNamesInside(value, columns) {
    if (typeof value === "string") return resolvingNames(value, columns).resolved;
    if (Array.isArray(value)) return value.map((item) => resolvingNamesInside(item, columns));
    if (asObject(value)) return Object.fromEntries(Object.entries(value).map(([key, item]) => [key, resolvingNamesInside(item, columns)]));
    return value;
}

// { x, y }, each { kind: "automatic" | "fit" | "padScale" | "disabled" } or { kind: "fitTo", boundary }.
function parseOverflowResolution(raw) {
    const object = asObject(raw);
    if (!object || !hasOnlyKeys(object, ["x", "y"])) return null;
    const strategies = { x: AUTOMATIC, y: AUTOMATIC };
    for (const [axis, value] of Object.entries(object)) {
        const strategy = parseOverflowStrategy(value);
        if (!strategy) return null;
        strategies[axis] = strategy;
    }
    return strategies;
}

function parseOverflowStrategy(raw) {
    if (typeof raw === "string") return oneOf(raw, ["automatic", "fit", "padScale", "disabled"]) && { kind: raw };
    const object = asObject(raw);
    const boundary = isOneKeyObject(object) ? oneOf(object.fit, ["plot", "chart", "automatic"]) : null;
    return boundary && { kind: "fitTo", boundary };
}

// A mark's width, height or radius: { kind: "automatic" } or { kind: "fixed" | "ratio" | "inset", value }; null when it
// is none.
export function parseDimension(raw) {
    if (typeof raw === "number") return { kind: "fixed", value: raw };
    if (raw === "automatic") return AUTOMATIC;
    const object = asObject(raw);
    if (!isOneKeyObject(object)) return null;
    const kind = oneOf(Object.keys(object)[0], ["ratio", "inset", "fixed"]);
    const value = kind && plainNumber(object[kind]);
    return kind && value !== null ? { kind, value } : null;
}

// { kind }, "cardinal" with its tension and "catmullRom" with its alpha, null for Swift's own; null when it is none.
function parseInterpolation(raw) {
    switch (raw) {
        case "linear": case "monotone": case "stepStart": case "stepCenter": case "stepEnd": return { kind: raw };
        case "cardinal": return { kind: raw, tension: null };
        case "catmullRom": return { kind: raw, alpha: null };
        default: break;
    }
    const object = asObject(raw);
    if (!isOneKeyObject(object)) return null;
    const tension = numberOrBoolean(asObject(object.cardinal)?.tension);
    if (tension !== null) return { kind: "cardinal", tension };
    const alpha = numberOrBoolean(asObject(object.catmullRom)?.alpha);
    return alpha === null ? null : { kind: "catmullRom", alpha };
}

// A stroke from Canvas's stroke keys, every present key valid; null otherwise.
export function parseStrokeStyle(raw) {
    const object = asObject(raw);
    if (!object || !hasOnlyKeys(object, ["lineWidth", "lineCap", "lineJoin", "miterLimit", "dash", "dashPhase"])) return null;
    const stroke = makeStroke();
    for (const key of ["lineWidth", "miterLimit", "dashPhase"]) {
        if (object[key] === undefined) continue;
        const number = looseDouble(object[key]);
        if (number === null) return null;
        stroke[key] = number;
    }
    for (const [key, names] of [["lineCap", LINE_CAPS], ["lineJoin", LINE_JOINS]]) {
        if (object[key] === undefined) continue;
        if (!oneOf(object[key], names)) return null;
        stroke[key] = object[key];
    }
    if (object.dash !== undefined) {
        if (!Array.isArray(object.dash)) return null;
        stroke.dash = object.dash.map((length) => numberOrBoolean(length) ?? 0);
    }
    return stroke;
}

// { x, y, xStart, xEnd, yStart, yEnd }, 0 when absent: x and y move the whole mark, the others one of its ends.
function parseOffset(object) {
    const none = { x: 0, y: 0, xStart: 0, xEnd: 0, yStart: 0, yEnd: 0 };
    const keys = Object.keys(object);
    if (keys.length === 0 || !hasOnlyKeys(object, Object.keys(none)) || !keys.every((key) => typeof object[key] === "number")) return null;
    const mixes = (axis) => keys.includes(axis) && (keys.includes(`${axis}Start`) || keys.includes(`${axis}End`));
    return mixes("x") || mixes("y") ? null : { ...none, ...object };
}
