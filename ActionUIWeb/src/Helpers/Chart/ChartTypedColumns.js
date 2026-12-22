// ChartTypedColumns.js - rows parsed once per (column, type) pair: the port of ActionUI/Core/Helpers/Chart/
// ChartTypedColumns.swift, after the Android library's ChartTypedColumns.kt. A null cell is missing or did not parse.
// The raw rows are kept for text with "$N" references.

import { parseDate } from "./ChartCalendar.js";
import { parseDouble, parseInteger, trimmedSpaces } from "./ChartJSON.js";

// A cell as a scalar { type, value } of the type, or null.
export function parseCell(cell, type) {
    let value;
    switch (type) {
        case "string": value = String(cell); break;
        case "number": value = parseDouble(trimmedSpaces(String(cell))); break;
        case "integer": value = parseInteger(trimmedSpaces(String(cell))); break;
        default: value = parseDate(String(cell));
    }
    return value === null ? null : { type, value };
}

export class ChartTypedColumns {
    #cells = new Map(); // "index type" -> one scalar or null for each row

    // `refs` are { index, type }, the index from 0.
    constructor(rows, refs) {
        this.rows = rows;
        for (const { index, type } of refs) {
            this.#cells.set(`${index} ${type}`, rows.map((row) => (index < row.length ? parseCell(row[index], type) : null)));
        }
    }

    get rowCount() {
        return this.rows.length;
    }

    scalar(row, { index, type }) {
        return this.#cells.get(`${index} ${type}`)?.[row] ?? null;
    }
}
