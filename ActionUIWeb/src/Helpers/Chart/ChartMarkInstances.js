// ChartMarkInstances.js - what a chart's entries come to over its rows: one instance per drawn mark, with its plotted
// values read, following Apple's ChartContentBuilder. The port of ActionUIRendererShared/Sources/Chart/
// ChartMarkInstances.swift, after the Android library's ChartMarkInstances.kt. A mark in a ForEach is drawn once per row,
// a ForEach with its own data over those rows, and a row with a cell that does not parse is skipped whole.
//
// A mark that reads the selection ("$selection", outside a ForEach) is drawn only while there is a selection it can read,
// as on Apple: x, xStart and xEnd read the x selection's value, and xStart and xEnd a range's start and end (y likewise).
// A selected category that no other mark plots on that axis is not drawn, as it would add a category. Selection marks say
// nothing in the chart's accessible name, which would otherwise change as the pointer moves.
//
// An instance is:
//   mark             its spec
//   values           plotted scalars by argument name (x, y, xStart, ...)
//   styleKey         the series a {"by"} foreground style puts it in, unless a style nearer the mark sets its color;
//                    symbolKey, lineStyleKey and sizeKey the same for a symbol, line style and symbol size
//   colorValue       a {"by"} over numbers or dates has no series to name: where it falls on its scale instead;
//                    lineStyleValue and sizeValue likewise
//   accessibleText   its accessibility label and value for this row, unless hidden or past what a name holds
//   positionKey      what a position scale groups it by, one key for a date bin however the dates in it differ, and
//   positionSpan     the room the group shares
//   positionValue    where a number or date falls, a bin { start, end }; null for a name, which takes a slot
//   positionAxis     "x" or "y", the one axis a position can spread it over, with or without a position; or null
//   seriesKey        what joins it to other lines or areas: its series, or without one the {"by"} styles it wears: of
//                    color, line and symbol on a line, of color alone on an area. Marks that share this are one line, in
//                    the style of the first. A {"by"} that a style nearer the mark replaces, a symbol's size and a
//                    position do not split a line (measured on macOS 27).
//   row              the row it was read from (of a ForEach's own data when it has some); null outside a ForEach
//   readsSelection   whether one of its values reads the selection
//   annotationRow    the cells of its row, for an annotation that reads them ("$N"); empty when it has none

import { substituteString } from "../TemplateHelper.js";
import { shortest } from "./ChartJSON.js";
import { AUTOMATIC, NO_SELECTION, modifierPlottable, readsSelection, referencedColumns } from "./ChartModel.js";
import { dateBin } from "./ChartScales.js";
import { ChartTypedColumns } from "./ChartTypedColumns.js";

// The chart's accessible name is made of the first marks that say anything; no more is worked out.
const NAMED_MARKS = 100;
const SERIES_SEPARATOR = String.fromCharCode(0x1F);
const X_KEYS = ["x", "xStart", "xEnd"];

// The marks of `spec` over `rows` (lists of text):
// { instances, skippedRows, firstSkip: { row, column, type, inlineData } or null, accessibleName: text or null }.
export function resolveMarks(spec, rows, selection = NO_SELECTION) {
    const resolver = new MarkResolver(new ChartTypedColumns(rows, referencedColumns(spec.content)), selection);
    resolver.append(spec.content);
    resolver.dropUnplottedSelections();
    const { instances, skippedRows, firstSkip, said } = resolver;
    return { instances, skippedRows, firstSkip, accessibleName: said.length === 0 ? null : said.join("; ") };
}

// The name that gives an instance a slot: a number or date falls along the room instead.
export const positionName = (instance) => (instance.positionValue === null ? instance.positionKey : null);

class MarkResolver {
    inlineData = false;
    instances = [];
    skippedRows = 0;
    firstSkip = null;
    said = [];

    constructor(columns, selection) {
        this.columns = columns;
        this.selection = selection;
    }

    // Drops a selection mark at a category that no other mark plots on its axis.
    dropUnplottedSelections() {
        if (!this.instances.some((instance) => instance.readsSelection)) return;
        const plotted = { x: new Set(), y: new Set() };
        const axisOf = (key) => (X_KEYS.includes(key) ? "x" : "y");
        for (const instance of this.instances) {
            if (instance.readsSelection) continue;
            for (const [key, scalar] of Object.entries(instance.values)) {
                if (scalar.type === "string" && key !== "series" && key !== "angle") plotted[axisOf(key)].add(scalar.value);
            }
        }
        this.instances = this.instances.filter((instance) => !instance.readsSelection
            || !Object.entries(instance.mark.values).some(([key, plottable]) => readsSelection(plottable)
                && instance.values[key].type === "string" && !plotted[axisOf(key)].has(instance.values[key].value)));
    }

    append(entries) {
        for (const entry of entries) {
            if (entry.kind === "mark") {
                const instance = this.#instance(entry.mark, null);
                if (instance) this.#keep(instance);
            } else if (entry.kind === "plot") {
                this.append(entry.entries);
            } else {
                const chartColumns = this.columns;
                if (entry.data !== null) {
                    this.columns = new ChartTypedColumns(entry.data, referencedColumns(entry.entries));
                    this.inlineData = true;
                }
                this.#appendRows(entry.entries);
                this.columns = chartColumns;
                this.inlineData = false;
            }
        }
    }

    #appendRows(entries) {
        for (let row = 0; row < this.columns.rowCount; row += 1) {
            const instances = [];
            if (this.#appendRow(entries, row, instances)) instances.forEach((instance) => this.#keep(instance));
            else this.skippedRows += 1;
        }
    }

    #keep(instance) {
        this.instances.push(instance);
        if (!instance.readsSelection && instance.accessibleText !== null && this.said.length < NAMED_MARKS) this.said.push(instance.accessibleText);
    }

    // One row's marks; false as soon as one cannot be read.
    #appendRow(entries, row, into) {
        return entries.every((entry) => {
            if (entry.kind === "plot") return this.#appendRow(entry.entries, row, into);
            const instance = entry.kind === "mark" ? this.#instance(entry.mark, row) : null;
            if (instance) into.push(instance);
            return instance !== null;
        });
    }

    #read({ source, type }, row, key = "") {
        if (source.kind === "literal") return source.scalar;
        if (source.kind === "selection") {
            const part = source.axis === "horizontal" ? this.selection.x : this.selection.y;
            if (part?.kind === "value") return part.scalar;
            if (part?.kind === "range") return key.endsWith("Start") ? part.start : key.endsWith("End") ? part.end : null;
            return null;
        }
        if (row === null) return null;
        const scalar = this.columns.scalar(row, { index: source.index, type });
        if (scalar === null) this.firstSkip ??= { row, column: source.index, type, inlineData: this.inlineData };
        return scalar;
    }

    #instance(mark, row) {
        const values = {};
        for (const [key, plottable] of Object.entries(mark.values)) {
            const scalar = this.#read(plottable, row, key);
            if (scalar === null) return null;
            values[key] = scalar;
        }
        const instance = {
            mark, values, styleKey: null, symbolKey: null, lineStyleKey: null, sizeKey: null, colorValue: null, lineStyleValue: null,
            sizeValue: null, accessibleText: this.said.length < NAMED_MARKS ? this.#accessibleText(mark, row) : null,
            positionKey: null, positionValue: null, positionSpan: AUTOMATIC, positionAxis: positionAxis(values), seriesKey: "", row,
            readsSelection: Object.values(mark.values).some(readsSelection), annotationRow: this.#annotationRow(mark, row),
        };
        const { series } = values;
        const seriesParts = [series ? keyOf(series) : ""];
        const splits = series === undefined;
        const splitsLine = splits && mark.kind !== "AreaMark";
        // The mark's own modifiers come first, a Plot's after them, and the first of each kind wins.
        let styled = false;
        let lined = false;
        let marked = false;
        let sized = false;
        for (const modifier of mark.modifiers) {
            switch (modifier.kind) {
                case "foregroundStyle": styled = true; break;
                case "lineStyle": lined = true; break;
                case "symbol": marked = true; break;
                case "symbolArea": case "symbolSize": sized = true; break;
                default: break;
            }
            const plottable = modifierPlottable(modifier);
            if (plottable === null) continue;
            const scalar = this.#read(plottable, row);
            if (scalar === null) return null;
            const name = scalar.type === "string" ? scalar.value : null;
            if (modifier.kind === "foregroundStyleBy" && !styled) {
                if (name !== null) instance.styleKey = name;
                else instance.colorValue = scalar;
                if (splits) seriesParts.push(keyOf(scalar));
                styled = true;
            } else if (modifier.kind === "lineStyleBy" && !lined) {
                if (name !== null) instance.lineStyleKey = name;
                else instance.lineStyleValue = scalar;
                if (splitsLine) seriesParts.push(keyOf(scalar));
                lined = true;
            } else if (modifier.kind === "symbolBy" && !marked) {
                instance.symbolKey = name;
                if (splitsLine) seriesParts.push(keyOf(scalar));
                marked = true;
            } else if (modifier.kind === "symbolSizeBy" && !sized) {
                if (name !== null) instance.sizeKey = name;
                else instance.sizeValue = scalar;
                sized = true;
            } else if (modifier.kind === "position" && instance.positionKey === null && spreads(modifier.axis, instance.positionAxis)) {
                if (name !== null) {
                    instance.positionKey = name;
                } else {
                    const bin = positionBin(scalar, plottable.unit);
                    if (!bin) continue;
                    instance.positionKey = shortest(bin.start);
                    instance.positionValue = bin;
                }
                instance.positionSpan = modifier.span;
            }
        }
        instance.seriesKey = seriesParts.join(SERIES_SEPARATOR);
        return instance;
    }

    #annotationRow(mark, row) {
        const reads = row !== null && mark.modifiers.some((modifier) => modifier.kind === "annotation" && modifier.spec.readsRows);
        return reads ? this.columns.rows[row] : [];
    }

    // The modifier nearest the mark is the one that counts.
    #accessibleText(mark, row) {
        const nearest = (kind) => mark.modifiers.find((modifier) => modifier.kind === kind);
        if (nearest("accessibilityHidden")?.value) return null;
        const said = [nearest("accessibilityLabel"), nearest("accessibilityValue")].filter(Boolean)
            .map(({ text }) => (text.kind === "perRow" && row !== null ? substituteString(text.text, this.columns.rows[row]) : text.text))
            .filter((text) => text !== "");
        return said.length === 0 ? null : said.join(", ");
    }
}

// The one axis a position can spread a mark over, a start counting as its axis: x with bands or dates, or y with them
// beside something on x, or x between two numbers. A mark on one axis alone has none, unless that is x with bands or
// dates (measured on macOS 27).
function positionAxis(values) {
    const hasBands = (scalar) => scalar?.type === "string" || scalar?.type === "date";
    const x = values.x ?? values.xStart;
    const y = values.y ?? values.yStart;
    if (hasBands(x)) return "x";
    if (!x) return null;
    if (hasBands(y)) return "y";
    return y ? "x" : null;
}

// An axis named against the one a mark has changes nothing, and leaves a Plot's position to apply (measured on macOS 27).
function spreads(axis, key) {
    if (axis === "horizontal") return key === "x";
    if (axis === "vertical") return key === "y";
    return key !== null;
}

// A number, or a date at its bin, which ends where the bin does. null for one that is no number.
function positionBin({ type, value }, unit) {
    if (type === "date") {
        const [start, end] = dateBin(value, unit);
        return { start, end };
    }
    return Number.isFinite(value) ? { start: value, end: value } : null;
}

const keyOf = ({ type, value }) => (type === "number" || type === "date" ? shortest(value) : String(value));
