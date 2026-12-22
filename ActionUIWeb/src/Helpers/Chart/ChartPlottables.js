// ChartPlottables.js - the columns, inline rows and plotted values of a chart description: the parts of
// ActionUI/Core/Helpers/Chart/ChartDescription.swift that the marks' parse uses too, after the Android library's
// ChartDescription.kt. Every warning is Swift's word for word (ChartParity/ checks them).

import { calendar, parseDate } from "./ChartCalendar.js";
import {
    asArray, asObject, asString, exactInt, isIdentifier, oneOf, parseInteger, plainNumber, shortest, warn,
} from "./ChartJSON.js";
import { CALENDAR_UNITS, COLUMN_TYPES } from "./ChartModel.js";

// Kotlin's Int range, which every port holds a column index and a count to.
export const MAX_INDEX = 2147483647;

// The plotted value that reads the selection, outside a ForEach.
export const SELECTION_REFERENCE = "$selection";

// A description's `columns` as { name, type, isBareName }, the name and type null when absent; [] when there are none.
// Sets cleaned.columns.
export function parseColumns(value, cleaned, logger) {
    if (value === undefined) return [];
    const items = asArray(value);
    if (!items) {
        warn(logger, "Chart: 'columns' must be an array; ignoring");
        return [];
    }
    const columns = [];
    const cleanedItems = [];
    const names = new Set();
    for (const item of items) {
        let name = null;
        let type = null;
        const plain = asString(item);
        const object = asObject(item);
        if (plain !== null) {
            name = plain;
        } else if (object) {
            name = asString(object.name);
            const typeName = asString(object.type);
            if (typeName !== null) {
                type = oneOf(typeName, COLUMN_TYPES);
                if (!type) warn(logger, `Chart: column type '${typeName}' must be string, number, integer or date; leaving it untyped`);
            }
        } else {
            warn(logger, "Chart: a column must be a name or {\"name\", \"type\"}; leaving it unnamed");
        }
        if (name !== null && (!isIdentifier(name) || names.has(name))) {
            warn(logger, `Chart: column name '${name}' must be a unique identifier (letters, digits, _); leaving it unnamed`);
            name = null;
        }
        if (name !== null) names.add(name);
        const isBareName = plain !== null && name !== null;
        columns.push({ name, type, isBareName });
        if (isBareName) {
            cleanedItems.push(name);
        } else {
            // An untyped {"name"} stays an object: as a bare name it would become a string column.
            cleanedItems.push({ ...(name !== null && { name }), ...(type !== null && { type }) });
        }
    }
    cleaned.columns = cleanedItems;
    return columns;
}

// A column given by bare name ("platform") is a string column.
const effectiveType = (column) => column?.type ?? (column?.isBareName ? "string" : null);

export function isDataRow(row) {
    return Array.isArray(row) && row.every((cell) => cell === null || ["string", "number", "boolean"].includes(typeof cell));
}

// Inline `data` rows as row strings, by one rule on every platform.
export const rowStrings = (data) => data.filter(Array.isArray).map((row) => row.map(cellString));

export function cellString(cell) {
    if (typeof cell === "string") return cell;
    if (typeof cell === "boolean") return cell ? "true" : "false";
    if (typeof cell !== "number") return "";
    if (cell === 0) return "0";
    return Number.isSafeInteger(cell) ? String(cell) : shortest(cell);
}

// A plotted value { label, source, type, unit } from its JSON, with the cleaned JSON; null, with a warning, when it
// cannot be read. The source is { kind: "column", index } (from 0), { kind: "literal", scalar } or
// { kind: "selection", axis }. `role` names the value in warnings; `selectionAxis` is the axis "$selection" reads there.
export function parsePlottable(object, role, insideForEach, columns, selectionAxis, logger) {
    const label = asString(object.label);
    if (label === null) {
        warn(logger, `Chart: ${role} requires a 'label' string; ignoring the mark`);
        return null;
    }
    const cleaned = { label };
    const result = (source, type, unit = null) => ({ value: { label, source, type, unit }, cleaned });
    const typeName = asString(object.type);
    const declaredType = oneOf(typeName, COLUMN_TYPES);
    if (declaredType) {
        cleaned.type = declaredType;
    } else if (typeName !== null) {
        warn(logger, `Chart: ${role} type '${typeName}' must be string, number, integer or date; ignoring the type`);
    }
    const unitName = asString(object.unit);
    const unit = oneOf(unitName, CALENDAR_UNITS);
    if (unit) {
        cleaned.unit = unit;
    } else if (unitName !== null) {
        warn(logger, `Chart: ${role} unit '${unitName}' is not supported; ignoring the unit`);
    }

    const raw = object.value;
    const reference = asString(raw);
    if (insideForEach && reference !== null) {
        const index = columnIndex(reference, columns);
        if (index !== null) {
            const type = declaredType ?? effectiveType(columns[index]) ?? (unit ? "date" : null);
            cleaned.value = reference;
            if (!type) {
                warn(logger, `Chart: ${role} refers to column ${reference}, which has no type; give the column or the value a "type". Plotting it as text`);
                cleaned.type = "string";
                return result({ kind: "column", index }, "string");
            }
            return result({ kind: "column", index }, type, type === "date" ? unit : null);
        }
    }
    // "$selection" outside a ForEach reads the selection; its type is the axis's, set once known.
    if (!insideForEach && reference === SELECTION_REFERENCE && declaredType !== "string") {
        cleaned.value = SELECTION_REFERENCE;
        if (!selectionAxis) {
            warn(logger, `Chart: ${role} value '${SELECTION_REFERENCE}' reads the selection only as a plotted x or y value (x, xStart, xEnd, y, yStart, yEnd); plotting it as literal text`);
            cleaned.type = "string";
            return result({ kind: "literal", scalar: { type: "string", value: SELECTION_REFERENCE } }, "string");
        }
        delete cleaned.type;
        return result({ kind: "selection", axis: selectionAxis }, "string");
    }
    // An explicit "type": "string" says the text is meant literally.
    const looksLikeReference = reference !== null && isReferenceShaped(reference) && declaredType !== "string";
    if (looksLikeReference) {
        const reason = insideForEach ? "names no column" : "is outside a ForEach";
        warn(logger, `Chart: ${role} value '${reference}' looks like a column reference but ${reason}; plotting it as literal text`);
    }

    const number = plainNumber(raw);
    if (number !== null) {
        cleaned.value = raw;
        if (declaredType === "integer") {
            const whole = exactInt(number);
            if (whole === null) {
                warn(logger, `Chart: ${role} value ${shortest(number)} is not a whole number in Int's range but the type is integer; ignoring the mark`);
                return null;
            }
            return result({ kind: "literal", scalar: { type: "integer", value: whole } }, "integer");
        }
        return result({ kind: "literal", scalar: { type: "number", value: number } }, "number");
    }
    if (reference !== null) {
        cleaned.value = reference;
        if (declaredType === "date" || unit) {
            const date = parseDate(reference);
            if (date === null) {
                warn(logger, `Chart: ${role} value '${reference}' is not an ISO 8601 date; ignoring the mark`);
                return null;
            }
            cleaned.type = "date";
            return result({ kind: "literal", scalar: { type: "date", value: date } }, "date", unit);
        }
        if (looksLikeReference) cleaned.type = "string";
        return result({ kind: "literal", scalar: { type: "string", value: reference } }, "string");
    }
    warn(logger, `Chart: ${role} requires a 'value' (a column reference, a number or a string); ignoring the mark`);
    return null;
}

// The 0-based column of "$N" (from 1) or "$name"; null when it is neither or names no column.
export function columnIndex(reference, columns) {
    if (!reference.startsWith("$")) return null;
    const body = reference.slice(1);
    const number = parseInteger(body);
    // A positional reference may go past the declared columns: rows can be wider.
    if (number !== null) return number >= 1 ? Math.min(number - 1, MAX_INDEX) : null;
    const index = columns.findIndex((column) => column.name === body);
    return index >= 0 ? index : null;
}

function isReferenceShaped(text) {
    if (!text.startsWith("$")) return false;
    const body = text.slice(1);
    return isIdentifier(body) || parseInteger(body) !== null;
}

// `text` with its "$name" references as "$N", and whether it refers to any column.
export function resolvingNames(text, columns) {
    let found = false;
    const resolved = text.replace(/\$([A-Za-z_][A-Za-z0-9_]*|[0-9]+)/g, (token) => {
        const index = columnIndex(token, columns);
        if (index === null) return token;
        found = true;
        return `$${index + 1}`;
    });
    return { resolved, found };
}

// A calendar day ("2026-09-20") places an axis at the start of that day; a time of day is kept.
export const axisDate = (date, text) => (text.includes("-") && !text.includes("T") ? calendar().startOfDay(date) : date);

// parseDate and axisDate in one: the axis place of an ISO 8601 text, or null.
export function parseAxisDate(text) {
    const date = parseDate(text);
    return date === null ? null : axisDate(date, text);
}

// A JSON value as a scalar of `type`, or null: a part of a selection, or a scroll position.
export function parseScalar(raw, type) {
    let value = null;
    if (type === "string") {
        value = asString(raw);
    } else if (type === "date") {
        value = asString(raw) === null ? null : parseDate(raw);
    } else {
        const number = plainNumber(raw);
        if (type === "integer") value = number === null ? null : exactInt(number);
        else value = Number.isFinite(number) ? number : null;
    }
    return value === null ? null : { type, value };
}
