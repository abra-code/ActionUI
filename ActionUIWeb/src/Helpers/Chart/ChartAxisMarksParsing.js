// ChartAxisMarksParsing.js - the AxisMarks of a chart description's axes: the port of
// ActionUI/Core/Helpers/Chart/ChartAxisMarks.swift, after the Android library's ChartDescription.kt
// (ChartAxisMarksParsing). Every warning is Swift's word for word (ChartParity/ checks them).

import {
    asArray, asBoolean, asObject, asString, hasOnlyKeys, isOneKeyObject, looseDouble, oneOf, plainNumber, warn, wholeNumber,
} from "./ChartJSON.js";
import {
    ALIGNMENTS, AUTOMATIC, AUTOMATIC_VALUES, AXIS_MARK_POSITIONS, AXIS_PRESETS, CALENDAR_UNITS, DATE_FIELDS, DATE_STYLES,
    FONT_DESIGNS, FONT_TEXT_STYLES, FONT_WEIGHTS, LABEL_ORIENTATIONS, TIME_STYLES, parseColor,
} from "./ChartModel.js";
import { STROKE_FORMS, parseStrokeStyle } from "./ChartMarkParsing.js";
import { MAX_INDEX, parseAxisDate } from "./ChartPlottables.js";

const MAX_AXIS_MARKS = 4;
// Swift Charts lays out as many marks as asked; a huge count stalls the main thread.
const MAX_DESIRED_COUNT = 100;

const isNumeric = (type) => type === "number" || type === "integer";

// An axis's AxisMarks { preset, position, values, format, stroke, items }, with their cleaned JSON. `format` and
// `stroke` go with Swift's default marks, `items` null; an empty `items` draws none.
export function parseAxisMarks(items, key, axisType, logger) {
    const marks = [];
    const cleaned = [];
    items.forEach((item, index) => {
        const role = `${key}[${index}]`;
        const object = asObject(item);
        if (object?.type !== "AxisMarks") {
            warn(logger, `Chart: ${role} must be {"type": "AxisMarks", ...}; ignoring it`);
        } else if (marks.length >= MAX_AXIS_MARKS) {
            warn(logger, `Chart: ${key} takes at most ${MAX_AXIS_MARKS} AxisMarks; ignoring ${role}`);
        } else {
            const parsed = parseOneAxisMarks(object, role, axisType, logger);
            marks.push(parsed.spec);
            cleaned.push(parsed.cleaned);
        }
    });
    return { marks, cleaned };
}

function parseOneAxisMarks(object, role, axisType, logger) {
    const spec = { preset: "automatic", position: "automatic", values: AUTOMATIC_VALUES, format: null, stroke: null, items: null };
    const cleaned = { type: "AxisMarks" };
    const known = ["type", "preset", "position", "values", "format", "fractionLength", "currencyCode", "stroke", "content"];
    for (const key of Object.keys(object)) {
        if (!known.includes(key)) warn(logger, `Chart: '${key}' is not supported on AxisMarks (${role}); ignoring it`);
    }
    const read = (key, parsed, expected) => {
        if (object[key] === undefined) return;
        if (parsed) {
            spec[key] = parsed;
            cleaned[key] = object[key];
        } else {
            warn(logger, `Chart: ${role}.${key} must be ${expected}; ignoring it`);
        }
    };
    read("preset", oneOf(object.preset, AXIS_PRESETS), "automatic, extended, aligned or inset");
    read("position", oneOf(object.position, AXIS_MARK_POSITIONS), "automatic, leading, trailing, top or bottom");
    read("values", parseAxisValues(object.values, axisType), "\"automatic\", {\"automatic\": {\"desiredCount\" (1 to 100), \"roundLowerBound\", \"roundUpperBound\"}}, {\"stride\": {\"by\": a calendar unit but quarter or weekOfMonth (dates) or a step above 0 (numbers), \"count\"}}, or a list of values typed by the axis");

    const hasContent = object.content !== undefined;
    if (object.format === undefined) {
        warnOfNumberFormatKeys(object, role, "applies only with a number 'format'", logger);
    } else if (hasContent) {
        warn(logger, `Chart: ${role}.format applies only without 'content' (give the AxisValueLabel a format); ignoring it`);
    } else {
        const parsed = parseAxisFormat(object, role, axisType, logger);
        if (parsed) {
            spec.format = parsed.format;
            Object.assign(cleaned, parsed.cleaned);
        }
    }
    if (object.stroke !== undefined && hasContent) {
        warn(logger, `Chart: ${role}.stroke applies only without 'content' (give the marks a stroke); ignoring it`);
    } else {
        read("stroke", parseStrokeStyle(object.stroke), STROKE_FORMS);
    }
    if (!hasContent) return { spec, cleaned };

    const entries = asArray(object.content);
    if (!entries) {
        warn(logger, `Chart: ${role}.content must be an array of AxisGridLine, AxisTick and AxisValueLabel entries; ignoring it`);
        return { spec, cleaned };
    }
    spec.items = [];
    cleaned.content = [];
    entries.forEach((entry, index) => {
        const itemRole = `${role}.content[${index}]`;
        if (spec.items.length >= MAX_AXIS_MARKS) {
            warn(logger, `Chart: an AxisMarks takes at most ${MAX_AXIS_MARKS} content entries; ignoring ${itemRole}`);
            return;
        }
        const parsed = parseAxisMarkItem(entry, itemRole, axisType, logger);
        if (!parsed) return;
        spec.items.push(parsed.item);
        cleaned.content.push(parsed.cleaned);
    });
    return { spec, cleaned };
}

function warnOfNumberFormatKeys(object, role, reason, logger) {
    for (const key of ["fractionLength", "currencyCode"]) {
        if (object[key] !== undefined) warn(logger, `Chart: ${role}.${key} ${reason}; ignoring it`);
    }
}

const ITEM_KEYS = {
    AxisGridLine: ["centered", "stroke"],
    AxisTick: ["centered", "length", "stroke"],
    AxisValueLabel: ["format", "fractionLength", "currencyCode", "centered", "anchor", "multiLabelAlignment", "collisionResolution",
        "offsetsMarks", "orientation", "horizontalSpacing", "verticalSpacing"],
};

// An item of an AxisMarks' content, { kind: "gridLine" | "tick" | "valueLabel", ...its own fields, foregroundStyle, font,
// offset }, with its cleaned JSON, or null.
function parseAxisMarkItem(entry, role, axisType, logger) {
    const object = asObject(entry);
    const type = oneOf(object?.type, Object.keys(ITEM_KEYS));
    if (!type) {
        warn(logger, `Chart: ${role} must be an AxisGridLine, AxisTick or AxisValueLabel entry; ignoring it`);
        return null;
    }
    const cleaned = { type };
    const item = {};
    // Reads one key into the item: `fallback` when it is absent or not valid.
    const read = (key, parsed, expected, fallback = null) => {
        item[key] = fallback;
        if (object[key] === undefined) return;
        if (parsed !== null) {
            item[key] = parsed;
            cleaned[key] = object[key];
        } else {
            warn(logger, `Chart: ${role}.${key} must be ${expected}; ignoring it`);
        }
    };
    const readFlag = (key) => read(key, asBoolean(object[key]), "true or false");

    if (type === "AxisGridLine" || type === "AxisTick") {
        item.kind = type === "AxisTick" ? "tick" : "gridLine";
        if (type === "AxisTick") {
            read("length", parseTickLength(object.length), "a number, \"automatic\", \"label\", \"longestLabel\", {\"label\": {\"extendPastBy\"}} or {\"longestLabel\": {\"extendPastBy\"}}", AUTOMATIC);
        }
        readFlag("centered");
        read("stroke", parseStrokeStyle(object.stroke), STROKE_FORMS);
    } else {
        item.kind = "valueLabel";
        item.format = null;
        if (object.format === undefined) {
            warnOfNumberFormatKeys(object, role, "applies only with a number 'format'", logger);
        } else {
            const parsed = parseAxisFormat(object, role, axisType, logger);
            if (parsed) {
                item.format = parsed.format;
                Object.assign(cleaned, parsed.cleaned);
            }
        }
        // Swift Charts supports only the named points here.
        read("anchor", oneOf(object.anchor, ALIGNMENTS), "center, leading, trailing, top, bottom, topLeading, topTrailing, bottomLeading or bottomTrailing");
        read("multiLabelAlignment", oneOf(object.multiLabelAlignment, ALIGNMENTS), "an alignment such as leading or center");
        read("collisionResolution", parseCollisionResolution(object.collisionResolution), "automatic, greedy, truncate, disabled or {\"greedy\": {\"priority\", \"minimumSpacing\"}}", AUTOMATIC);
        read("orientation", oneOf(object.orientation, LABEL_ORIENTATIONS), "automatic, horizontal, vertical or verticalReversed", "automatic");
        readFlag("centered");
        readFlag("offsetsMarks");
        read("horizontalSpacing", plainNumber(object.horizontalSpacing), "a number");
        read("verticalSpacing", plainNumber(object.verticalSpacing), "a number");
    }
    for (const key of Object.keys(object)) {
        if (!["type", "foregroundStyle", "font", "offset"].includes(key) && !ITEM_KEYS[type].includes(key)) {
            warn(logger, `Chart: '${key}' is not supported on ${type} (${role}); ignoring it`);
        }
    }

    read("foregroundStyle", parseColor(object.foregroundStyle), "a color");
    // A font with a problem is dropped whole, so the cleaned description parses again without a warning.
    const problems = [];
    const font = typeof object.font === "string" || asObject(object.font) ? parseFont(object.font, problems) : null;
    const detail = problems.length === 0 ? "" : ` (${problems.join("; ")})`;
    read("font", detail ? null : font, `a text style or font name, or {"name", "size", "weight", "design"}${detail}`);
    read("offset", parseItemOffset(object.offset), "{\"x\", \"y\"} (numbers)");
    return { item, cleaned };
}

function parseItemOffset(raw) {
    const object = asObject(raw);
    if (!object || Object.keys(object).length === 0 || !hasOnlyKeys(object, ["x", "y"])
        || !Object.values(object).every((value) => typeof value === "number")) return null;
    return { width: object.x ?? 0, height: object.y ?? 0 };
}

// FontSpec.parse, its warnings in `problems`: { kind: "textStyle", style }, { kind: "named", name } or
// { kind: "sized", name, size, weight, design }.
function parseFont(value, problems) {
    if (typeof value === "string") return FONT_TEXT_STYLES.includes(value) ? { kind: "textStyle", style: value } : { kind: "named", name: value };
    const size = looseDouble(value.size);
    if (size === null) {
        problems.push("Font dictionary requires 'size'; defaulting to body");
        return { kind: "textStyle", style: "body" };
    }
    const weight = oneOf(value.weight, FONT_WEIGHTS);
    if (!weight && typeof value.weight === "string") problems.push(`Unknown font weight '${value.weight}'; ignoring`);
    const design = oneOf(value.design, FONT_DESIGNS);
    if (!design && typeof value.design === "string") problems.push(`Unknown font design '${value.design}'; using default`);
    return { kind: "sized", name: asString(value.name), size, weight, design: design ?? "default" };
}

// NumberFormatSpec.resolve: { kind: "integer" | "decimal" | "percent" | "currency", minFraction, maxFraction, code },
// or null without a "format" key or with an unknown one.
function resolveNumberFormat(properties) {
    const kind = oneOf(properties.format, ["integer", "decimal", "percent", "currency"]);
    if (!kind) return null;
    if (kind === "integer") return { kind };
    const { fractionLength } = properties;
    const exact = wholeNumber(fractionLength);
    const range = asObject(fractionLength);
    const spec = { kind, minFraction: exact ?? wholeNumber(range?.min), maxFraction: exact ?? wholeNumber(range?.max) };
    if (kind === "currency") spec.code = asString(properties.currencyCode) ?? "USD";
    return spec;
}

const isLength = (value) => (wholeNumber(value) ?? -1) >= 0;

// The format keys of an AxisMarks or AxisValueLabel, checked against the axis type: { kind: "number", spec } or
// { kind: "date", format }, with the cleaned keys; or null.
function parseAxisFormat(object, role, axisType, logger) {
    const raw = object.format;
    if (typeof raw === "string") {
        if (!resolveNumberFormat(object)) {
            warn(logger, `Chart: ${role}.format must be integer, decimal, percent or currency, or a date format object; ignoring it`);
            return null;
        }
        if (!isNumeric(axisType)) {
            warn(logger, `Chart: ${role}.format '${raw}' formats numbers, but the axis plots ${axisType ?? "no values"}; ignoring it`);
            return null;
        }
        const cleaned = { format: raw };
        const { fractionLength, currencyCode } = object;
        if (fractionLength !== undefined) {
            const range = asObject(fractionLength);
            const isRange = range !== null && Object.keys(range).length > 0 && hasOnlyKeys(range, ["min", "max"]) && Object.values(range).every(isLength);
            if (isLength(fractionLength) || isRange) cleaned.fractionLength = fractionLength;
            else warn(logger, `Chart: ${role}.fractionLength must be a whole number or {"min", "max"}; ignoring it`);
        }
        if (currencyCode !== undefined) {
            if (raw === "currency" && typeof currencyCode === "string") cleaned.currencyCode = currencyCode;
            else warn(logger, `Chart: ${role}.currencyCode applies to a currency format and must be text; ignoring it`);
        }
        // Resolved from the accepted keys only, so an ignored key changes nothing.
        return { format: { kind: "number", spec: resolveNumberFormat(cleaned) }, cleaned };
    }
    const format = parseDateFormat(raw);
    if (!format) {
        warn(logger, `Chart: ${role}.format must be integer, decimal, percent or currency, {"dateTime": {...}} or {"date", "time"}; ignoring it`);
        return null;
    }
    if (axisType !== "date") {
        warn(logger, `Chart: ${role}.format formats dates, but the axis plots ${axisType ?? "no values"}; ignoring it`);
        return null;
    }
    warnOfNumberFormatKeys(object, role, "applies only with a number format", logger);
    return { format: { kind: "date", format }, cleaned: { format: raw } };
}

// {"dateTime": {"year": ..., "month": ...}} as { kind: "fields", fields: ["month.wide", ...] }, or {"date": style,
// "time": style} as { kind: "styles", date, time }; null unless every key is valid.
function parseDateFormat(raw) {
    const object = asObject(raw);
    if (!object) return null;
    const dateTime = asObject(object.dateTime);
    if (isOneKeyObject(object) && dateTime && Object.keys(dateTime).length > 0) {
        const fields = Object.entries(dateTime).map(([field, width]) => oneOf(typeof width === "string" ? `${field}.${width}` : null, DATE_FIELDS));
        // Sorted: an object's order must not make two equal descriptions differ.
        return fields.includes(null) ? null : { kind: "fields", fields: fields.sort() };
    }
    if (Object.keys(object).length === 0 || !hasOnlyKeys(object, ["date", "time"])) return null;
    const date = object.date === undefined ? "omitted" : oneOf(object.date, DATE_STYLES);
    const time = object.time === undefined ? "omitted" : oneOf(object.time, TIME_STYLES);
    return date && time ? { kind: "styles", date, time } : null;
}

// Where an axis's marks go: { kind: "automatic", desiredCount, roundLowerBound, roundUpperBound },
// { kind: "calendarStride", unit, count }, { kind: "numberStride", step }, or { kind: "numbers" | "dates" | "strings",
// values }; null when the JSON is none that suits the axis.
function parseAxisValues(raw, axisType) {
    if (raw === "automatic") return AUTOMATIC_VALUES;
    const object = asObject(raw);
    if (object) return isOneKeyObject(object) ? parseAutomaticValues(asObject(object.automatic)) ?? parseStride(asObject(object.stride), axisType) : null;
    if (!Array.isArray(raw) || raw.length === 0) return null;
    if (isNumeric(axisType)) return raw.every((value) => typeof value === "number") ? { kind: "numbers", values: raw } : null;
    if (axisType === null || !raw.every((value) => typeof value === "string")) return null;
    if (axisType === "string") return { kind: "strings", values: raw };
    // A calendar day's tick is at the start of that day, as in SwiftUI.
    const values = raw.map(parseAxisDate);
    return values.includes(null) ? null : { kind: "dates", values };
}

function parseAutomaticValues(options) {
    if (!options || !hasOnlyKeys(options, ["desiredCount", "roundLowerBound", "roundUpperBound"])) return null;
    const { desiredCount, roundLowerBound, roundUpperBound } = options;
    const count = wholeNumber(desiredCount);
    if (desiredCount !== undefined && !(count > 0 && count <= MAX_DESIRED_COUNT)) return null;
    if ([roundLowerBound, roundUpperBound].some((flag) => flag !== undefined && typeof flag !== "boolean")) return null;
    return { kind: "automatic", desiredCount: count, roundLowerBound: roundLowerBound ?? null, roundUpperBound: roundUpperBound ?? null };
}

function parseStride(stride, axisType) {
    if (!stride) return null;
    const unit = oneOf(stride.by, CALENDAR_UNITS);
    if (unit) {
        // Swift Charts stops the app for these two units: "Component is not supported" (macOS 27).
        if (axisType !== "date" || !hasOnlyKeys(stride, ["by", "count"]) || unit === "quarter" || unit === "weekOfMonth") return null;
        const count = wholeNumber(stride.count);
        if (stride.count !== undefined && !(count > 0)) return null;
        return { kind: "calendarStride", unit, count: Math.min(count ?? 1, MAX_INDEX) };
    }
    const step = plainNumber(stride.by);
    return step > 0 && isNumeric(axisType) && isOneKeyObject(stride) ? { kind: "numberStride", step } : null;
}

// { kind: "automatic" }, { kind: "fixed", length }, { kind: "label" | "longestLabel", extendPastBy }, or null.
function parseTickLength(raw) {
    if (typeof raw === "number") return raw >= 0 ? { kind: "fixed", length: raw } : null;
    if (raw === "automatic") return AUTOMATIC;
    if (raw === "label" || raw === "longestLabel") return { kind: raw, extendPastBy: 0 };
    const object = asObject(raw);
    const kind = isOneKeyObject(object) ? oneOf(Object.keys(object)[0], ["label", "longestLabel"]) : null;
    const options = kind && asObject(object[kind]);
    const extendPastBy = isOneKeyObject(options) ? plainNumber(options.extendPastBy) : null;
    return extendPastBy === null ? null : { kind, extendPastBy };
}

// { kind: "automatic" | "truncate" | "disabled" } or { kind: "greedy", priority, minimumSpacing }, or null.
function parseCollisionResolution(raw) {
    if (raw === "greedy") return { kind: raw, priority: null, minimumSpacing: null };
    if (typeof raw === "string") return oneOf(raw, ["automatic", "truncate", "disabled"]) && { kind: raw };
    const object = asObject(raw);
    const options = isOneKeyObject(object) ? asObject(object.greedy) : null;
    if (!options || !hasOnlyKeys(options, ["priority", "minimumSpacing"])
        || !Object.values(options).every((value) => typeof value === "number")) return null;
    return { kind: "greedy", priority: options.priority ?? 0, minimumSpacing: options.minimumSpacing ?? null };
}
