// ChartLayoutLegend.js - a chart's legend, from what ChartStyleMap lists. The port of ChartLayout+Legend.swift, after the
// Android library's ChartLayoutLegend.kt.
//
// A legend shows the names of the color scale's domain, or without one those of the series a {"by"} color makes, a dot and a
// name each, in that order, and then those of a symbol or line style or size scale, and a color scale over numbers or dates as
// a bar. A series outside a domain is not listed. A color domain alone is enough, even over marks of a fixed color, and with no
// names there is no legend, however visible it is asked to be. It takes room outside everything else, at the bottom unless told
// otherwise, starting at the chart's own edge and in columns that line up. A plot style's frame centers the plot and all around
// it, and the legend stays with them. Across, it fills rows; at a side it fills columns as high as the chart. A name that does
// not fit is not shortened, and one too long for a side leaves the plot a point wide. The overlay position sits on the plot at
// its top trailing corner and the corner positions at its top leading corner, taking no room and wrapping inside the plot.

import { dateEnds } from "./ChartLayoutAxes.js";
import { largest, swiftMax } from "./ChartMath.js";
import { makeStroke } from "./ChartModel.js";
import { LABEL_INK, pointAt, rectAt, textInk } from "./ChartPrimitives.js";

const DOT = 8;
const DOT_GAP = 5;
const COLUMN_GAP = 8;
const ROW_GAP = 8;
// A line's sample runs the whole of its room, and its caps past that; with a size scale it runs past the symbol's box instead,
// however small (measured on macOS 27).
const SAMPLE = 16;
const SIZED_SAMPLE_ENDS = 10;
const SAMPLE_GAP = 5;
// A color bar and the ticks past it, then a small gap to their labels.
const BAR_LENGTH = 120;
const BAR_THICKNESS = 12;
const BAR_TICK = 4;
const BAR_LABEL_GAP = 2;
const BAR_TICK_INK = textInk(0.25);
const BAR_TICK_STROKE = makeStroke();
// From a legend across the chart to what it shares an edge with, and from one at a side.
const ACROSS_GAP = 4;
const SIDE_GAP = 8;
const PLOT_INSET = 8;

const PLACES = {
    automatic: "bottom", bottom: "bottom", top: "top", leading: "leading", trailing: "trailing", overlay: "overPlotTrailing",
    topLeading: "overPlotLeading", topTrailing: "overPlotLeading", bottomLeading: "overPlotLeading", bottomTrailing: "overPlotLeading",
};

// The legend of a layout, or null.
export function legendOf({ spec, styles, metrics, width, height }, lineHeight) {
    if (spec.legendVisibility === "hidden") return null;
    const place = PLACES[spec.legendPosition];
    const entries = styles.legendEntries(metrics.number, (lo, hi) => dateEnds(lo, hi, metrics))
        .map((style) => measuredEntry(style, lineHeight, fillsDown(place), (text) => metrics.size(text).width));
    return entries.length === 0 ? null : new ChartLegend(place, entries, lineHeight, width, height);
}

// Rows fill first across the chart, columns first at a side.
const fillsDown = (place) => place === "leading" || place === "trailing";

// An entry with its size { style, width, height, barStart, sampleLength, textStart }: `barStart` is how far a bar across the chart
// starts in, half its first label, which stays inside.
function measuredEntry(style, lineHeight, down, measure) {
    const { side, bar } = style;
    const sampleLength = side === null ? SAMPLE : side + SIZED_SAMPLE_ENDS;
    const textStart = style.stroke === null ? (side ?? DOT) + DOT_GAP : sampleLength + SAMPLE_GAP;
    if (!bar) {
        return { style, sampleLength, textStart, barStart: 0, width: textStart + measure(style.name), height: swiftMax(lineHeight, side ?? 0) };
    }
    const labels = bar.ticks.map(({ label }) => measure(label));
    const beside = BAR_THICKNESS + BAR_TICK + BAR_LABEL_GAP;
    const barStart = down ? 0 : (labels[0] ?? 0) / 2;
    return {
        style, sampleLength, textStart, barStart,
        width: down ? beside + (largest(labels) ?? 0) : barStart + BAR_LENGTH + (labels.at(-1) ?? 0) / 2,
        height: down ? BAR_LENGTH + lineHeight : beside + lineHeight,
    };
}

const sum = (values) => values.reduce((total, value) => total + value, 0);
const total = (sizes, gap) => sum(sizes) + gap * Math.max(sizes.length - 1, 0);

// As many rows as every column holds, each counted by its own entries' heights, down to a single row. Rows then line up, so a
// tall entry can still push others past the edge (measured on macOS 27).
function rowsFitting(entries, height) {
    let rows = 0;
    let used = 0;
    for (const entry of entries) {
        const next = used + (rows > 0 ? ROW_GAP : 0) + entry.height;
        if (rows > 0 && next > height) break;
        used = next;
        rows += 1;
    }
    const fits = (count) => {
        for (let start = 0; start < entries.length; start += count) {
            if (total(entries.slice(start, start + count).map((entry) => entry.height), ROW_GAP) > height) return false;
        }
        return true;
    };
    while (rows > 1 && !fits(rows)) rows -= 1;
    return Math.max(rows, 1);
}

// Apple takes as many as fit the row as they come, then lines them up, which can push the last past the edge. Here the columns
// stop where the lined up grid still fits.
function columnsFitting(entries, width) {
    let columns = 0;
    let used = 0;
    for (const entry of entries) {
        const next = used + (columns > 0 ? COLUMN_GAP : 0) + entry.width;
        if (columns > 0 && next > width) break;
        used = next;
        columns += 1;
    }
    while (columns > 1 && total(largestIn(entries, columns, (index) => index % columns, "width"), COLUMN_GAP) > width) columns -= 1;
    return Math.max(columns, 1);
}

// The largest size of the entries in each of `count` columns or rows.
function largestIn(entries, count, placeOf, dimension) {
    const sizes = new Array(count).fill(0);
    entries.forEach((entry, index) => {
        sizes[placeOf(index)] = swiftMax(sizes[placeOf(index)], entry[dimension]);
    });
    return sizes;
}

// A chart's legend, sized and laid out in a grid (measured on macOS 27).
class ChartLegend {
    constructor(place, entries, lineHeight, width, height) {
        this.place = place;
        this.entries = entries;
        this.lineHeight = lineHeight;
        this.down = fillsDown(place);
        const across = this.down ? rowsFitting(entries, height) : columnsFitting(entries, width);
        const along = Math.ceil(entries.length / across);
        const [rows, columns] = this.down ? [across, along] : [along, across];
        this.columnOf = (index) => (this.down ? Math.floor(index / rows) : index % columns);
        this.rowOf = (index) => (this.down ? index % rows : Math.floor(index / columns));
        this.columnWidths = largestIn(entries, columns, this.columnOf, "width");
        this.rowHeights = largestIn(entries, rows, this.rowOf, "height");
        this.width = total(this.columnWidths, COLUMN_GAP);
        this.height = total(this.rowHeights, ROW_GAP);
    }

    // What it takes from the plot on the edge it sits at, and nothing on any other.
    room(edge) {
        if (edge !== this.place) return 0;
        return this.down ? this.width + SIDE_GAP : this.height + ACROSS_GAP;
    }

    // Over the plot it wraps inside it, which takes the plot's size, and that takes no room.
    fitted(plot) {
        if (this.place !== "overPlotLeading" && this.place !== "overPlotTrailing") return this;
        return new ChartLegend(this.place, this.entries, this.lineHeight, plot.width - PLOT_INSET * 2, plot.height);
    }

    // `area` holds the plot and all around it: the chart, unless a frame sized the plot or what it holds does not fit. `plot` is
    // the plot's frame, before any padding.
    append(primitives, area, plot) {
        let { x, y } = area;
        if (this.place === "bottom") y += area.height - this.height;
        else if (this.place === "trailing") x += area.width - this.width;
        else if (this.place === "overPlotLeading") [x, y] = [plot.x + PLOT_INSET, plot.y + PLOT_INSET];
        else if (this.place === "overPlotTrailing") [x, y] = [plot.x + plot.width - PLOT_INSET - this.width, plot.y + PLOT_INSET];
        const starts = (sizes, from, gap) => {
            let next = from;
            return sizes.map((size) => {
                const start = next;
                next += size + gap;
                return start;
            });
        };
        const columnStarts = starts(this.columnWidths, x, COLUMN_GAP);
        const rowTops = starts(this.rowHeights, y, ROW_GAP);
        this.entries.forEach((entry, index) => {
            const row = this.rowOf(index);
            const middle = rowTops[row] + this.rowHeights[row] / 2;
            const start = columnStarts[this.columnOf(index)];
            if (entry.style.bar) this.#appendBar(entry, start, middle - entry.height / 2, primitives);
            else appendEntry(entry, start, middle, primitives);
        });
    }

    // Down the chart's side a bar runs from the top, half a label in, with its labels past its ticks.
    #appendBar({ style: { bar }, barStart }, x, top, primitives) {
        const { down } = this;
        const start = down ? top + this.lineHeight / 2 : x + barStart;
        const near = down ? x : top;
        const tickStart = near + BAR_THICKNESS;
        const tickEnd = tickStart + BAR_TICK;
        const at = (along, across) => (down ? pointAt(across, along) : pointAt(along, across));
        const rect = down ? rectAt(x, start, BAR_THICKNESS, BAR_LENGTH) : rectAt(start, top, BAR_LENGTH, BAR_THICKNESS);
        primitives.push({ kind: "gradientBar", rect, stops: bar.stops, vertical: down });
        for (const { offset, label } of bar.ticks) {
            const along = start + offset * BAR_LENGTH;
            primitives.push(
                { kind: "line", from: at(along, tickStart), to: at(along, tickEnd), ink: BAR_TICK_INK, stroke: BAR_TICK_STROKE },
                { kind: "text", text: label, position: at(along, tickEnd + BAR_LABEL_GAP), alignment: at(0.5, 0), ink: LABEL_INK },
            );
        }
    }
}

function appendEntry({ style, sampleLength, textStart }, x, middle, primitives) {
    const { ink, stroke, symbol, name } = style;
    if (stroke) primitives.push({ kind: "line", from: pointAt(x, middle), to: pointAt(x + sampleLength, middle), ink, stroke });
    const side = style.side ?? DOT;
    if (symbol && side > 0) primitives.push({ kind: "symbol", symbol, center: pointAt(x + (stroke ? sampleLength : side) / 2, middle), side, ink });
    primitives.push({ kind: "text", text: name, position: pointAt(x + textStart, middle), alignment: pointAt(0, 0.5), ink: LABEL_INK });
}
