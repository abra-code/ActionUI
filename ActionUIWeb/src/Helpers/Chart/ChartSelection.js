// ChartSelection.js - a chart's selection as the element's value, a JSON string: the port of
// ActionUI/Core/Helpers/Chart/ChartSelection.swift, after the Android library's ChartDescription.kt
// (ChartSelectionCodec). {"x": 3, "y": [1, 2], "angle": 12.5, "row": 0}, "" when nothing is selected.

import { formatDate, formatDateTime } from "./ChartCalendar.js";
import { asObject, exactInt, plainNumber, shortest } from "./ChartJSON.js";
import { NO_SELECTION, selectsNothing } from "./ChartModel.js";
import { MAX_INDEX, parseScalar } from "./ChartPlottables.js";

// The selection { x, y, angle, row } a value holds for a selection spec; a part that does not fit the spec is left out.
export function decodeSelection(value, spec) {
    if (typeof value !== "string" || value === "" || selectsNothing(spec)) return NO_SELECTION;
    let object;
    try {
        object = asObject(JSON.parse(value));
    } catch {
        object = null;
    }
    if (!object) return NO_SELECTION;
    const selection = { ...NO_SELECTION, x: parsePart(object.x, spec.x, spec.xType), y: parsePart(object.y, spec.y, spec.yType) };
    if (spec.angle && Number.isFinite(object.angle)) {
        selection.angle = object.angle;
        const row = exactInt(plainNumber(object.row));
        if (row !== null && row >= 0 && row <= MAX_INDEX) selection.row = row;
    }
    return selection;
}

function parsePart(raw, mode, type) {
    if (raw === undefined || !mode || !type) return null;
    if (mode === "value") {
        const scalar = parseScalar(raw, type);
        return scalar && { kind: "value", scalar };
    }
    if (!Array.isArray(raw) || raw.length !== 2) return null;
    const [start, end] = raw.map((item) => parseScalar(item, type));
    return start && end && start.value <= end.value ? { kind: "range", start, end } : null;
}

// The JSON value, keys sorted; "" when nothing is selected.
export function encodeSelection(selection, spec) {
    const parts = [];
    if (selection.angle !== null) {
        if (!Number.isFinite(selection.angle)) return "";
        parts.push(`"angle":${numberText(selection.angle)}`);
        if (selection.row !== null) parts.push(`"row":${selection.row}`);
    }
    for (const axis of ["x", "y"]) {
        const text = selection[axis] && partText(selection[axis], spec[`${axis}DateOnly`]);
        if (text) parts.push(`"${axis}":${text}`);
    }
    return parts.length === 0 ? "" : `{${parts.join(",")}}`;
}

function partText(part, dateOnly) {
    if (part.kind === "value") return scalarText(part.scalar, dateOnly);
    const [start, end] = [scalarText(part.start, dateOnly), scalarText(part.end, dateOnly)];
    return start !== null && end !== null ? `[${start},${end}]` : null;
}

function scalarText({ type, value }, dateOnly) {
    switch (type) {
        case "string": return JSON.stringify(value);
        case "date": return JSON.stringify(dateOnly ? formatDate(value) : formatDateTime(value));
        case "integer": return String(value);
        default: return Number.isFinite(value) ? numberText(value) : null;
    }
}

// JSONWriter's number: the shortest text, without a trailing ".0".
const numberText = (value) => shortest(value).replace(/\.0$/, "");
