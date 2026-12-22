// ChartDescription.js - parses a Chart element's `chart` description into a typed spec (ChartModel.js): the port of
// ActionUI/Core/Helpers/Chart/ChartDescription.swift, after the Android library's ChartDescription.kt. Every warning is
// Swift's word for word, and the cleaned JSON is Swift's (ChartParity/ checks both).
//
// The same parse serves the element's store, which keeps the cleaned JSON and logs what it dropped, and the renderer,
// which parses the stored JSON again without a logger. Cleaning is idempotent.

import { parseAxisMarks } from "./ChartAxisMarksParsing.js";
import {
    asArray, asBoolean, asObject, asString, hasOnlyKeys, isOneKeyObject, numberOrBoolean, oneOf, plainNumber, warn,
} from "./ChartJSON.js";
import { parseEntries, parseStrokeStyle } from "./ChartMarkParsing.js";
import {
    ALIGNMENTS, POSITIONS, SELECTION_MODES, SYMBOLS, VISIBILITIES, entryChildren, makeAxisSpec, makeChartSpec, makeScrollSpec,
    makeSelectionSpec, makeStyleScales, parseColor, readsSelection, xValues, yValues,
} from "./ChartModel.js";
import { MAX_INDEX, axisDate, isDataRow, parseAxisDate, parseColumns, parseScalar } from "./ChartPlottables.js";

const SUPPORTED_KEYS = new Set([
    "columns", "data", "content", "chartXScale", "chartYScale", "chartXAxis", "chartYAxis",
    "chartXAxisLabel", "chartYAxisLabel", "chartLegend", "chartPlotStyle",
    "chartForegroundStyleScale", "chartSymbolScale", "chartLineStyleScale", "chartSymbolSizeScale",
    "chartXSelection", "chartYSelection", "chartAngleSelection",
    "chartScrollableAxes", "chartXVisibleDomain", "chartYVisibleDomain", "chartScrollPosition",
]);
const PLOT_STYLE_KEYS = ["background", "border", "clipShape", "cornerRadius", "foregroundStyle", "frame", "offset", "opacity", "padding", "shadow"];

// Parses a description, a JSON object: { cleaned, spec }, the JSON without its unsupported or invalid parts and the spec.
export function parseDescription(description, logger) {
    const cleaned = {};
    for (const key of Object.keys(description)) {
        if (!SUPPORTED_KEYS.has(key)) warn(logger, `Chart: '${key}' is not supported in a chart description; ignoring`);
    }
    const columns = parseColumns(description.columns, cleaned, logger);
    if (description.data !== undefined) {
        if (Array.isArray(description.data) && description.data.every(isDataRow)) cleaned.data = description.data;
        else warn(logger, "Chart: 'data' must be an array of rows, each an array of strings, numbers, booleans or null; ignoring");
    }

    let content = [];
    if (Array.isArray(description.content)) {
        cleaned.content = [];
        content = parseEntries(description.content, false, columns, cleaned.content, logger);
    } else if (description.content !== undefined) {
        warn(logger, "Chart: 'content' must be an array of chart content entries; ignoring");
    }

    // One type per axis: number and integer may share an axis, string and date may not share it with anything else.
    // Marks that disagree with the first mark are dropped.
    const xType = axisType(content, xValues);
    const yType = axisType(content, yValues);
    if (cleaned.content) {
        const kept = dropMismatched(content, cleaned.content, xType, yType, logger);
        content = kept.entries;
        cleaned.content = kept.cleaned;
    }

    const spec = makeChartSpec();
    spec.columnCount = columns.length;
    spec.x = parseAxis("X", xType, description, cleaned, logger);
    spec.y = parseAxis("Y", yType, description, cleaned, logger);
    spec.styles = parseStyleScales(content, description, cleaned, logger);
    spec.selection = parseSelection(content, xType, yType, description, cleaned, logger);
    spec.content = typingSelectionValues(content, spec.selection, logger);
    spec.scroll = parseScroll(xType, yType, description, cleaned, logger);

    const legend = description.chartLegend;
    if (legend !== undefined) {
        const visibility = oneOf(legend, VISIBILITIES);
        const position = oneOf(asObject(legend)?.position, POSITIONS);
        if (visibility) {
            spec.legendVisibility = visibility;
            cleaned.chartLegend = legend;
        } else if (position) {
            spec.legendPosition = position;
            cleaned.chartLegend = { position };
        } else {
            warn(logger, "Chart: 'chartLegend' must be \"automatic\", \"visible\", \"hidden\" or {\"position\": ...}; ignoring");
        }
    }

    const plotStyle = description.chartPlotStyle;
    if (asObject(plotStyle)) {
        for (const [key, value] of Object.entries(plotStyle)) {
            if (PLOT_STYLE_KEYS.includes(key)) spec.plotStyle[key] = value;
            else warn(logger, `Chart: '${key}' does not apply in chartPlotStyle (it takes ${PLOT_STYLE_KEYS.join(", ")}); ignoring it`);
        }
        cleaned.chartPlotStyle = spec.plotStyle;
    } else if (plotStyle !== undefined) {
        warn(logger, "Chart: 'chartPlotStyle' must be an object of View properties; ignoring");
    }
    return { cleaned, spec };
}

// ---- Axis types ----

const family = (type) => (type === "integer" ? "number" : type);

// The type of the first value `valueOf` finds in the marks, or null.
function firstType(entries, valueOf) {
    for (const entry of entries) {
        const type = entry.kind === "mark" ? valueOf(entry.mark)?.type : firstType(entry.entries, valueOf);
        if (type) return type;
    }
    return null;
}

// Selection values take their axis's type, so they never decide it.
const axisType = (entries, values) => firstType(entries, (mark) => values(mark).find((value) => !readsSelection(value)));

const styleType = (entries, kind) => firstType(entries, (mark) => mark.modifiers.find((modifier) => modifier.kind === kind)?.value);

function dropMismatched(entries, cleaned, xType, yType, logger) {
    const kept = { entries: [], cleaned: [] };
    entries.forEach((entry, index) => {
        if (entry.kind !== "mark") {
            // The group keeps its own keys (a Plot's modifiers, a ForEach's data); only its content shrinks.
            const inside = dropMismatched(entry.entries, cleaned[index].content, xType, yType, logger);
            kept.entries.push({ ...entry, entries: inside.entries });
            kept.cleaned.push({ ...cleaned[index], content: inside.cleaned });
            return;
        }
        for (const [axis, type, values] of [["x", xType, xValues(entry.mark)], ["y", yType, yValues(entry.mark)]]) {
            const other = type && values.find((value) => !readsSelection(value) && family(value.type) !== family(type));
            if (other) {
                warn(logger, `Chart: ${entry.mark.kind} plots ${other.type} on ${axis === "x" ? "an x" : "a y"} axis of ${type} values; ignoring it`);
                return;
            }
        }
        kept.entries.push(entry);
        kept.cleaned.push(cleaned[index]);
    });
    return kept;
}

// ---- Selection ----

function parseSelection(entries, xType, yType, description, cleaned, logger) {
    const spec = makeSelectionSpec();
    for (const [axis, type, values] of [["X", xType, xValues], ["Y", yType, yValues]]) {
        const key = `chart${axis}Selection`;
        if (description[key] === undefined) continue;
        const mode = oneOf(description[key], SELECTION_MODES);
        if (!mode) {
            warn(logger, `Chart: '${key}' must be "value" or "range"; ignoring it`);
        } else if (!type) {
            warn(logger, `Chart: '${key}' needs a mark that plots a value on the ${axis.toLowerCase()} axis; ignoring it`);
        } else if (mode === "range" && type === "string") {
            // Swift orders a range of strings alphabetically, not as the categories stand on the axis.
            warn(logger, `Chart: '${key}' "range" needs a number or date axis, not categories; ignoring it`);
        } else {
            cleaned[key] = mode;
            const name = axis.toLowerCase();
            spec[name] = mode;
            spec[`${name}Type`] = type;
            spec[`${name}DateOnly`] = type === "date" && plotsWholeDays(entries, values);
        }
    }
    if (description.chartAngleSelection !== undefined) {
        const angleType = firstType(entries, (mark) => (mark.kind === "SectorMark" ? mark.values.angle : undefined));
        if (description.chartAngleSelection !== "value") {
            warn(logger, "Chart: 'chartAngleSelection' must be \"value\"; ignoring it");
        } else if (!angleType) {
            warn(logger, "Chart: 'chartAngleSelection' needs a SectorMark; ignoring it");
        } else {
            cleaned.chartAngleSelection = "value";
            spec.angle = true;
            spec.angleType = angleType;
        }
    }
    return spec;
}

// Whether the first value plotted on an axis has a unit of a day or coarser.
function plotsWholeDays(entries, values) {
    const first = (list) => {
        for (const entry of list) {
            const found = entry.kind === "mark" ? values(entry.mark).find((value) => !readsSelection(value)) : first(entryChildren(entry));
            if (found) return found;
        }
        return null;
    };
    const unit = first(entries)?.unit ?? null;
    return unit !== null && !["hour", "minute", "second"].includes(unit);
}

// "$selection" values take the type of the axis they are plotted on (only outside a ForEach).
function typingSelectionValues(entries, spec, logger) {
    return entries.map((entry) => {
        if (entry.kind === "forEach") return entry;
        if (entry.kind === "plot") return { ...entry, entries: typingSelectionValues(entry.entries, spec, logger) };
        const values = { ...entry.mark.values };
        for (const [key, value] of Object.entries(values)) {
            if (!readsSelection(value)) continue;
            const axis = value.source.axis === "horizontal" ? "x" : "y";
            const mode = spec[axis];
            if (!mode) {
                warn(logger, `Chart: ${entry.mark.kind}.${key} reads the selection, but the description has no chart${axis.toUpperCase()}Selection; the mark is never drawn`);
            } else if (mode === "range" && (key === "x" || key === "y")) {
                warn(logger, `Chart: ${entry.mark.kind}.${key} reads a range selection, which only ${key}Start and ${key}End can read; the mark is never drawn`);
            }
            values[key] = { label: value.label, source: value.source, type: spec[`${axis}Type`] ?? "string", unit: null };
        }
        return { kind: "mark", mark: { ...entry.mark, values } };
    });
}

// ---- Scrolling ----

// The longest visible length of a date axis, in seconds: about 30 million years. Swift Charts stops the app at a date
// length of about 1e19 seconds (Int's range).
const MAX_DATE_VISIBLE_LENGTH = 1e15;

function parseVisibleLength(length, type) {
    const number = plainNumber(length);
    if (type === "string") return Number.isInteger(number) && number >= 1 && number <= MAX_INDEX ? { kind: "categories", count: number } : null;
    const longest = type === "date" ? MAX_DATE_VISIBLE_LENGTH : Number.MAX_VALUE;
    return number > 0 && number <= longest ? { kind: "amount", value: number } : null;
}

function parseScroll(xType, yType, description, cleaned, logger) {
    const spec = { ...makeScrollSpec(), xType, yType };
    const axes = [
        { name: "X", type: xType, direction: "horizontal" },
        { name: "Y", type: yType, direction: "vertical" },
    ];
    const scrollable = description.chartScrollableAxes;
    if (scrollable !== undefined) {
        // A repeated axis merges into one, as the verifier accepts it.
        const names = Array.isArray(scrollable) ? scrollable : [scrollable];
        if (names.length > 0 && names.every((name) => name === "horizontal" || name === "vertical")) {
            for (const name of names) spec[name] = true;
            cleaned.chartScrollableAxes = scrollable;
        } else {
            warn(logger, "Chart: 'chartScrollableAxes' must be \"horizontal\", \"vertical\" or both in an array; ignoring it");
        }
    }
    for (const { name, type, direction } of axes) {
        const key = `chart${name}VisibleDomain`;
        const raw = description[key];
        if (raw === undefined) continue;
        if (!spec[direction]) {
            warn(logger, `Chart: '${key}' needs chartScrollableAxes with "${direction}"; ignoring it`);
            continue;
        }
        if (!type) {
            warn(logger, `Chart: '${key}' needs a mark that plots a value on the ${name.toLowerCase()} axis; ignoring it`);
            continue;
        }
        const object = asObject(raw) ?? {};
        for (const other of Object.keys(object)) {
            if (other !== "length") warn(logger, `Chart: ${key}.${other} is not supported; ignoring it`);
        }
        const length = parseVisibleLength(object.length, type);
        if (!length) {
            const unit = { string: "a whole count of categories", date: "a number of seconds above 0 and at most 1e15" }[type] ?? "a number above 0";
            warn(logger, `Chart: '${key}' must be {"length": n}, n ${unit} on this axis; ignoring it`);
            continue;
        }
        cleaned[key] = { length: object.length };
        spec[`${name.toLowerCase()}Length`] = length;
    }
    const position = description.chartScrollPosition;
    if (position === undefined) return spec;
    if (!asObject(position)) {
        warn(logger, "Chart: 'chartScrollPosition' must be {\"initialX\", \"initialY\"}; ignoring it");
        return spec;
    }
    for (const key of Object.keys(position)) {
        if (key !== "initialX" && key !== "initialY") warn(logger, `Chart: chartScrollPosition.${key} is not supported; ignoring it`);
    }
    const cleanedPosition = {};
    for (const { name, type, direction } of axes) {
        const key = `initial${name}`;
        const value = position[key];
        if (value === undefined) continue;
        if (!spec[direction]) {
            warn(logger, `Chart: chartScrollPosition.${key} needs chartScrollableAxes with "${direction}"; ignoring it`);
            continue;
        }
        const scalar = type && parseScalar(value, type);
        if (!scalar) {
            warn(logger, `Chart: chartScrollPosition.${key} must be a value of the axis's type${type ? ` (${type})` : ""}; ignoring it`);
            continue;
        }
        spec[key] = type === "date" ? { type, value: axisDate(scalar.value, value) } : scalar;
        cleanedPosition[key] = value;
    }
    if (Object.keys(cleanedPosition).length > 0) cleaned.chartScrollPosition = cleanedPosition;
    return spec;
}

// ---- Axes ----

const DOMAIN_FORMS = "two numbers or two dates (a range), a list of one or more strings, or {\"automatic\": {...}}, typed by";

function parseAxis(axis, type, description, cleaned, logger) {
    const spec = makeAxisSpec();
    parseAxisScale(`chart${axis}Scale`, type, description, cleaned, spec, logger);

    const axisKey = `chart${axis}Axis`;
    const axisValue = description[axisKey];
    if (oneOf(axisValue, VISIBILITIES)) {
        spec.visibility = axisValue;
        cleaned[axisKey] = axisValue;
    } else if (Array.isArray(axisValue)) {
        const parsed = parseAxisMarks(axisValue, axisKey, type, logger);
        spec.marks = parsed.marks;
        cleaned[axisKey] = parsed.cleaned;
    } else if (axisValue !== undefined) {
        warn(logger, `Chart: ${axisKey} must be "automatic", "visible", "hidden" or an array of AxisMarks; ignoring it`);
    }

    const labelKey = `chart${axis}AxisLabel`;
    const label = description[labelKey];
    const object = asObject(label);
    if (typeof label === "string") {
        spec.label = label;
        cleaned[labelKey] = label;
    } else if (asString(object?.text) !== null) {
        spec.label = object.text;
        const cleanedLabel = { text: object.text };
        const read = (key, field, value) => {
            if (value === null) return;
            spec[field] = value;
            cleanedLabel[key] = value;
        };
        read("position", "labelPosition", oneOf(object.position, POSITIONS));
        read("alignment", "labelAlignment", oneOf(object.alignment, ALIGNMENTS));
        read("spacing", "labelSpacing", plainNumber(object.spacing));
        for (const key of Object.keys(object)) {
            if (!Object.hasOwn(cleanedLabel, key)) warn(logger, `Chart: '${key}' in ${labelKey} is not supported or not valid; ignoring it`);
        }
        cleaned[labelKey] = cleanedLabel;
    } else if (label !== undefined) {
        warn(logger, `Chart: ${labelKey} must be a string or {"text", "position", "alignment", "spacing"}; ignoring it`);
    }
    return spec;
}

function parseAxisScale(key, axisType, description, cleaned, spec, logger) {
    const scale = description[key];
    if (scale === undefined) return;
    const object = asObject(scale);
    if (!object) {
        warn(logger, `Chart: ${key} must be an object with 'domain', 'range' or 'type'; ignoring it`);
        return;
    }
    const cleanedScale = {};
    if (object.domain !== undefined) {
        const domain = parseDomain(object.domain, axisType);
        if (domain) {
            spec.domain = domain;
            cleanedScale.domain = object.domain;
        } else {
            warn(logger, `Chart: ${key}.domain must be ${DOMAIN_FORMS} the axis; ignoring it`);
        }
    }
    if (object.range !== undefined) {
        const range = parsePositionRange(object.range);
        if (range) {
            spec.range = range;
            cleanedScale.range = object.range;
        } else {
            warn(logger, `Chart: ${key}.range must be {"startPadding", "endPadding"}, {"padding"} or two numbers (points); ignoring it`);
        }
    }
    if (object.type !== undefined) {
        const type = parseScaleType(object.type);
        const problem = type && scaleTypeProblem(object.type, axisType, spec.domain);
        if (!type) {
            warn(logger, `Chart: ${key}.type must be linear, log, date, category, squareRoot, symmetricLog, {"power": {"exponent"}} or {"symmetricLog": {"slopeAtZero"}}; ignoring it`);
        } else if (problem) {
            warn(logger, `Chart: ${key}.type ${problem}; ignoring it`);
        } else {
            spec.scaleType = type;
            cleanedScale.type = object.type;
        }
    }
    for (const name of Object.keys(object)) {
        if (!["domain", "range", "type"].includes(name)) warn(logger, `Chart: '${name}' in ${key} is not supported; ignoring it`);
    }
    cleaned[key] = cleanedScale;
}

// The points a position scale maps its domain onto: { kind: "plotDimension", startPadding, endPadding } or
// { kind: "points", low, high }; null when it is neither.
function parsePositionRange(value) {
    const object = asObject(value);
    if (object) {
        const padding = isOneKeyObject(object) ? numberOrBoolean(object.padding) : null;
        if (padding !== null) return { kind: "plotDimension", startPadding: padding, endPadding: padding };
        if (Object.keys(object).length === 0 || !hasOnlyKeys(object, ["startPadding", "endPadding"])
            || !Object.values(object).every((item) => numberOrBoolean(item) !== null)) return null;
        return { kind: "plotDimension", startPadding: numberOrBoolean(object.startPadding) ?? 0, endPadding: numberOrBoolean(object.endPadding) ?? 0 };
    }
    if (!Array.isArray(value) || value.length !== 2) return null;
    const [low, high] = value.map(numberOrBoolean);
    return low !== null && high !== null && low <= high ? { kind: "points", low, high } : null;
}

// { kind: "linear" | "log" | "date" | "category" | "squareRoot" }, { kind: "symmetricLog", slopeAtZero } or
// { kind: "power", exponent }; null when it is none.
function parseScaleType(value) {
    if (value === "symmetricLog") return { kind: value, slopeAtZero: null };
    if (typeof value === "string") return oneOf(value, ["linear", "log", "date", "category", "squareRoot"]) && { kind: value };
    const object = asObject(value);
    if (!isOneKeyObject(object)) return null;
    const exponent = numberOrBoolean(asObject(object.power)?.exponent);
    if (exponent !== null) return { kind: "power", exponent };
    const slopeAtZero = numberOrBoolean(asObject(object.symmetricLog)?.slopeAtZero);
    return slopeAtZero === null ? null : { kind: "symmetricLog", slopeAtZero };
}

// Swift Charts stops the app (a fatal error) for some scale types on a number or date axis: "date" and "category"
// always, and log, squareRoot or power whenever a plotted value, a bar's zero baseline included, is outside the type's
// domain (measured on macOS 27). An explicit domain inside the type's own avoids that, so those three need one. A string
// axis, or an axis that plots no values, takes any type unharmed.
function scaleTypeProblem(raw, axisType, domain) {
    if (!axisType || axisType === "string") return null;
    const name = asString(raw) ?? Object.keys(raw)[0];
    if (name === "date" || name === "category") return `${name} does not apply to an axis of ${axisType} values`;
    if (!["log", "squareRoot", "power"].includes(name)) return null;
    if (axisType === "date") return `${name} does not apply to an axis of dates`;
    // A power of 0 always fails; a negative power, like log, fails at 0.
    const exponent = numberOrBoolean(asObject(asObject(raw)?.power)?.exponent) ?? 1;
    if (exponent === 0) return "power needs a nonzero exponent";
    const aboveZero = name === "log" || exponent < 0;
    if (domain.kind !== "numbers" || !(aboveZero ? domain.low > 0 : domain.low >= 0)) {
        return `${name} needs a 'domain' of two numbers whose low end is ${aboveZero ? "above 0" : "0 or more"}`;
    }
    return null;
}

// The values a scale covers, typed by what is plotted on it: { kind: "automatic", includesZero, reversed },
// { kind: "numbers" | "dates", low, high } or { kind: "strings", names }; null when it is none.
function parseDomain(value, type) {
    const object = asObject(value);
    const automatic = isOneKeyObject(object) ? asObject(object.automatic) : null;
    if (automatic) return { kind: "automatic", includesZero: asBoolean(automatic.includesZero), reversed: asBoolean(automatic.reversed) };
    const items = asArray(value);
    if (!items) return null;
    if ((!type || family(type) === "number") && items.length === 2 && items.every((item) => typeof item === "number") && items[0] <= items[1]) {
        return { kind: "numbers", low: items[0], high: items[1] };
    }
    // An empty list would type as strings: a scale with no categories.
    if (items.length === 0 || !items.every((item) => typeof item === "string")) return null;
    if (type === "date") {
        if (items.length !== 2) return null;
        const [low, high] = items.map(parseAxisDate);
        return low !== null && high !== null && low <= high ? { kind: "dates", low, high } : null;
    }
    return !type || type === "string" ? { kind: "strings", names: items } : null;
}

// ---- Style scales ----

// A list of one item or more, each read by `parse`; null when it is none or an item does not parse.
function parseList(raw, parse) {
    if (!Array.isArray(raw) || raw.length === 0) return null;
    const items = raw.map((item) => parse(item));
    return items.includes(null) ? null : items;
}

// { kind: "colors" | "gradient", colors }, or null.
function parseColorRange(raw) {
    const object = asObject(raw);
    const isGradient = isOneKeyObject(object) && object.gradient !== undefined;
    const colors = parseList(isGradient ? object.gradient : raw, parseColor);
    return colors && { kind: isGradient ? "gradient" : "colors", colors };
}

// Two numbers, the smallest and the largest symbol area.
function parseAreaRange(raw) {
    if (!Array.isArray(raw) || raw.length !== 2 || !raw.every((item) => typeof item === "number")) return null;
    const [low, high] = raw;
    return low >= 0 && low <= high ? { low, high } : null;
}

const STYLE_SCALES = [
    { key: "chartForegroundStyleScale", modifier: "foregroundStyleBy", field: "foreground", parse: parseColorRange,
        expected: "a list of colors or {\"gradient\": [colors]}" },
    { key: "chartSymbolScale", modifier: "symbolBy", field: "symbol", parse: (raw) => parseList(raw, (item) => oneOf(item, SYMBOLS)),
        expected: "a list of circle, square, triangle, diamond, pentagon, plus, cross or asterisk" },
    { key: "chartLineStyleScale", modifier: "lineStyleBy", field: "lineStyle", parse: (raw) => parseList(raw, parseStrokeStyle),
        expected: "a list of stroke styles {\"lineWidth\", \"lineCap\", \"lineJoin\", \"miterLimit\", \"dash\", \"dashPhase\"}" },
    { key: "chartSymbolSizeScale", modifier: "symbolSizeBy", field: "symbolSize", parse: parseAreaRange,
        expected: "two numbers 0 or more, the smallest and largest symbol area" },
];

// Each scale is {"domain", "range"}; the domain is typed by its channel's by-values.
function parseStyleScales(content, description, cleaned, logger) {
    const styles = makeStyleScales();
    for (const { key, modifier, field, parse, expected } of STYLE_SCALES) {
        const raw = description[key];
        if (raw === undefined) continue;
        const object = asObject(raw);
        if (!object) {
            warn(logger, `Chart: ${key} must be an object with 'domain' and/or 'range'; ignoring it`);
            continue;
        }
        const cleanedScale = {};
        if (object.domain !== undefined) {
            const domain = parseDomain(object.domain, styleType(content, modifier));
            if (domain) {
                styles[`${field}Domain`] = domain;
                cleanedScale.domain = object.domain;
            } else {
                warn(logger, `Chart: ${key}.domain must be ${DOMAIN_FORMS} the {"by"} values it styles; ignoring it`);
            }
        }
        if (object.range !== undefined) {
            const range = parse(object.range);
            if (range) {
                styles[`${field}Range`] = range;
                cleanedScale.range = object.range;
            } else {
                warn(logger, `Chart: ${key}.range must be ${expected}; ignoring it`);
            }
        }
        for (const name of Object.keys(object)) {
            if (name !== "domain" && name !== "range") warn(logger, `Chart: '${name}' in ${key} is not supported; ignoring it`);
        }
        cleaned[key] = cleanedScale;
    }
    return styles;
}
