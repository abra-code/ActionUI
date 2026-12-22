// ChartStyleMap.js - what a chart's style scales come to over its marks: the names on each, what a name draws, and the
// legend's entries (measured on macOS 27). The port of ActionUIRendererShared/Sources/Chart/ChartStyleMap.swift, after the
// Android library's ChartStyleMap.kt.
//
// A color scale has names from its domain alone. A symbol or line style scale needs a mark wearing its {"by"}, and a
// domain then is the whole list: a value outside it draws in the first automatic style, whatever range is given. Only
// points and lines wear a symbol's, and only lines and rules a line style's. Symbols come in one order of seven, or of
// five once any line wears a symbol. Scales over the same names share their legend entries, however they were reached;
// others follow in the order color, symbol, line style, size. An entry without a color is the first series color, even
// over marks of a fixed one.
//
// A {"by"} over numbers or dates is a scale of its own kind:
// - A color runs along a gradient over the data's lowest and highest, or a domain, and stops at its ends. Without a range
//   the gradient is the first series color from nearly clear to full. Named colors make bins of one width and no legend.
//   Its legend is a bar over that span widened to whole steps (0 only if a step lands there), so the bar can run on past
//   the gradient's end, and a date's over its own span, labeled at its two ends: Apple writes seconds there, and a bar this
//   short has room for little more. A single value sits halfway and has no bar. The bar comes after all other entries.
// - A size is an area in line with the value, over 0 and the data's highest, or a domain, onto 0 to 1200 or a range, and no
//   end stops it. A category takes its place among the names, the first drawing nothing, and one outside a domain is the
//   default size. Its legend is a circle at each tick of the same automatic axis that has an area, and a single value has
//   none. A size changes points, and a line's symbols where they are a {"by"} too; a line lists it either way.
// - A line style is a width, 0 to 5 over the data's lowest and highest, so the lowest does not show, with no legend. A
//   single value is halfway.
// - A symbol has no such scale: a point is a circle and a line has none, with no legend.

import { largest, smallest, swiftMax, swiftMin } from "./ChartMath.js";
import { AUTOMATIC_DOMAIN } from "./ChartModel.js";
import { positionName } from "./ChartMarkInstances.js";
import { DEFAULT_LINE, SERIES_COLORS, colorInk } from "./ChartPrimitives.js";
import { fractionDigitsOfStep, widenedTicks } from "./ChartScales.js";

const POINT_SYMBOLS = ["circle", "cross", "triangle", "plus", "square", "asterisk", "diamond"];
const LINE_SYMBOLS = ["circle", "square", "triangle", "diamond", "pentagon"];
const LINE_STYLES = [[], [4, 4], [8, 4], [8, 4, 2, 4], [0, 3]].map((dash) => ({ ...DEFAULT_LINE, dash }));
const LOWEST_COLOR_OPACITY = 0.2;
const WIDEST_LINE = 5;
const AUTOMATIC_SIZES = { low: 0, high: 1200 };
const SYMBOL_KINDS = ["PointMark", "LineMark"];
const LINE_KINDS = ["LineMark", "RuleMark"];

// Where values fall from `lo` to `hi`, 0 to 1: a single value is halfway. Halved, so the widest doubles do not overflow;
// the smallest can halve to no span at all.
function share({ lo, hi }, value) {
    const span = hi / 2 - lo / 2;
    return span > 0 ? (value / 2 - lo / 2) / span : 0.5;
}

// The span of values, or null without any.
const spanOf = (values) => (values.length === 0 ? null : { lo: smallest(values), hi: largest(values) });
const spanOfDomain = (domain) => (domain.kind === "numbers" || domain.kind === "dates" ? { lo: domain.low, hi: domain.high } : null);
// A scalar as a finite number (a date's seconds), or null.
const numberOf = (scalar) => (scalar !== null && scalar.type !== "string" && Number.isFinite(scalar.value) ? scalar.value : null);
const isValue = (value) => value !== null;

// The side of a symbol's box for the area of a circle in it.
const sideOfArea = (area) => 2 * Math.sqrt(swiftMax(area, 0) / Math.PI);

// The names in order of use, or the domain's once a mark uses any.
function namesOf(instances, key, domain = AUTOMATIC_DOMAIN) {
    const names = [...new Set(instances.map(key).filter(isValue))];
    return domain.kind === "strings" && names.length > 0 ? domain.names : names;
}

// Each name's place; a name given twice has its last.
const placesOf = (names) => new Map(names.map((name, index) => [name, index]));

export class ChartStyleMap {
    #colorRange; #symbols; #strokes;
    #colorNames; #symbolNames; #lineStyleNames; #sizeNames;
    #colorPlaces; #symbolPlaces; #lineStylePlaces; #sizePlaces; #positionPlaces;
    #positionSpan; #colorSpan; #lineWidthSpan; #sizeSpan;
    #sizes; #colorsAreDates; #colorBins; #gradient;

    constructor({ styles }, { instances }) {
        const { foregroundRange, foregroundDomain } = styles;
        const givenColors = foregroundRange !== null && foregroundRange.colors.length > 0 ? foregroundRange : null;
        this.#colorBins = givenColors?.kind === "colors" ? givenColors.colors : null;
        this.#gradient = givenColors?.kind === "gradient" ? givenColors.colors
            : [{ kind: "withOpacity", base: SERIES_COLORS[0], opacity: LOWEST_COLOR_OPACITY }, SERIES_COLORS[0]];
        this.#colorRange = this.#colorBins ?? SERIES_COLORS;

        const ofKinds = (kinds) => instances.filter((instance) => kinds.includes(instance.mark.kind));
        const symbolled = ofKinds(SYMBOL_KINDS);
        const lined = ofKinds(LINE_KINDS);
        const linesWearSymbols = instances.some(({ mark }) => mark.kind === "LineMark"
            && mark.modifiers.some(({ kind }) => kind === "symbol" || kind === "symbolBy"));
        this.#symbols = styles.symbolRange.length > 0 ? styles.symbolRange : linesWearSymbols ? LINE_SYMBOLS : POINT_SYMBOLS;
        this.#strokes = styles.lineStyleRange.length > 0 ? styles.lineStyleRange : LINE_STYLES;

        this.#colorNames = foregroundDomain.kind === "strings" ? foregroundDomain.names : namesOf(instances, ({ styleKey }) => styleKey);
        this.#symbolNames = namesOf(symbolled, ({ symbolKey }) => symbolKey, styles.symbolDomain);
        this.#lineStyleNames = namesOf(lined, ({ lineStyleKey }) => lineStyleKey, styles.lineStyleDomain);
        this.#sizeNames = namesOf(symbolled, ({ sizeKey }) => sizeKey, styles.symbolSizeDomain);
        this.#colorPlaces = placesOf(this.#colorNames);
        this.#symbolPlaces = placesOf(this.#symbolNames);
        this.#lineStylePlaces = placesOf(this.#lineStyleNames);
        this.#sizePlaces = placesOf(this.#sizeNames);

        this.#positionPlaces = placesOf(namesOf(instances, positionName));
        this.#positionSpan = spanOf(instances.map(({ positionValue }) => positionValue).filter(isValue).flatMap(({ start, end }) => [start, end]));
        const positioned = instances.find(({ positionKey }) => positionKey !== null);
        // The first position modifier's axis and span, { axis, span }, which bars and rectangles without one go by.
        this.firstPosition = positioned ? { axis: positioned.positionAxis, span: positioned.positionSpan } : null;

        this.#sizes = styles.symbolSizeRange ?? AUTOMATIC_SIZES;
        this.#lineWidthSpan = spanOf(lined.map(({ lineStyleValue }) => numberOf(lineStyleValue)).filter(isValue));
        const sized = spanOf(symbolled.map(({ sizeValue }) => numberOf(sizeValue)).filter(isValue));
        this.#sizeSpan = sized && (spanOfDomain(styles.symbolSizeDomain) ?? { lo: swiftMin(sized.lo, 0), hi: swiftMax(sized.hi, 0) });
        const colorValues = instances.map(({ colorValue }) => colorValue).filter(isValue);
        const colored = spanOf(colorValues.map(numberOf).filter(isValue));
        this.#colorSpan = colored && (spanOfDomain(foregroundDomain) ?? colored);
        this.#colorsAreDates = colorValues.some(({ type }) => type === "date");
    }

    ink(instance) {
        const value = numberOf(instance.colorValue);
        if (this.#colorSpan && value !== null) {
            const at = swiftMin(swiftMax(share(this.#colorSpan, value), 0), 1);
            const bins = this.#colorBins;
            if (bins) return colorInk(bins[Math.min(Math.trunc(at * bins.length), bins.length - 1)]);
            return { kind: "blend", colors: this.#gradient, at };
        }
        const place = this.#colorPlaces.get(instance.styleKey);
        if (place !== undefined) return colorInk(this.#colorRange[place % this.#colorRange.length]);
        const fixed = instance.mark.modifiers.find(({ kind }) => kind === "foregroundStyle");
        return colorInk(fixed ? fixed.color : SERIES_COLORS[0]);
    }

    // Where a position scale puts a name, or undefined: every name has a place in every band.
    positionSlot(name) {
        return this.#positionPlaces.get(name);
    }

    // How many slots a band has.
    get positionSlots() {
        return this.#positionPlaces.size;
    }

    // How far along a position's numbers or dates a value falls, halfway if they are all one.
    positionShare(value) {
        return this.#positionSpan ? share(this.#positionSpan, value) : 0.5;
    }

    symbolNamed(name) {
        const place = this.#symbolPlaces.get(name);
        return place === undefined ? "circle" : this.#symbols[place % this.#symbols.length];
    }

    strokeNamed(name) {
        const place = this.#lineStylePlaces.get(name);
        return place === undefined ? DEFAULT_LINE : this.#strokes[place % this.#strokes.length];
    }

    // A line's width by a number.
    strokeOfValue(scalar) {
        const number = numberOf(scalar);
        if (!this.#lineWidthSpan || number === null) return DEFAULT_LINE;
        return { ...DEFAULT_LINE, lineWidth: WIDEST_LINE * share(this.#lineWidthSpan, number) };
    }

    #areaAt(part) {
        return this.#sizes.low + (this.#sizes.high - this.#sizes.low) * part;
    }

    #areaNamed(name) {
        const place = this.#sizePlaces.get(name);
        if (place === undefined) return null;
        return this.#areaAt(this.#sizeNames.length > 1 ? place / (this.#sizeNames.length - 1) : 0.5);
    }

    // The area a size scale gives a mark's symbol; null where it gives none.
    area(instance) {
        const { kind } = instance.mark;
        if (!(kind === "PointMark" || (kind === "LineMark" && instance.symbolKey !== null))) return null;
        if (instance.sizeKey !== null) return this.#areaNamed(instance.sizeKey);
        const value = numberOf(instance.sizeValue);
        return this.#sizeSpan && value !== null ? this.#areaAt(share(this.#sizeSpan, value)) : null;
    }

    #sizeEntries(number) {
        const span = this.#sizeSpan;
        if (!span || !(span.hi > span.lo)) return [];
        const axis = widenedTicks(span.lo, span.hi);
        const digits = fractionDigitsOfStep(axis.step);
        return axis.ticks.map((tick) => ({ tick, area: this.#areaAt(share(span, tick)) })).filter(({ area }) => area > 0)
            .map(({ tick, area }) => legendEntry({ name: number(tick, tick === 0 ? 0 : digits), symbol: "circle", side: sideOfArea(area) }));
    }

    #barEntries(number, dateEnds) {
        const span = this.#colorSpan;
        if (this.#colorBins || !span || !(span.hi > span.lo)) return [];
        let axis = span;
        let ticks;
        if (this.#colorsAreDates) {
            ticks = dateEnds(span.lo, span.hi).map(({ value, label }) => ({ at: value.value, label }));
        } else {
            axis = widenedTicks(span.lo, span.hi);
            const digits = fractionDigitsOfStep(axis.step);
            ticks = axis.ticks.map((tick) => ({ at: tick, label: number(tick, tick === 0 ? 0 : digits) }));
        }
        const colors = this.#gradient.length > 1 ? this.#gradient : [this.#gradient[0], this.#gradient[0]];
        // Weighed, so the widest doubles do not overflow. Rounding can still pass the axis's end or step back, and a
        // gradient takes offsets only in order from 0 to 1.
        let reached = 0;
        const stops = colors.map((color, index) => {
            const along = index / (colors.length - 1);
            reached = swiftMax(reached, swiftMin(share(axis, span.lo * (1 - along) + span.hi * along), 1));
            return { color, offset: reached };
        });
        return [legendEntry({ name: "", bar: { stops, ticks: ticks.map(({ at, label }) => ({ offset: share(axis, at), label })) } })];
    }

    // The legend's entries { name, ink, symbol, stroke, side, bar }: a symbol, a sample of a line or a symbol on one, the
    // side of the symbol's own box where a size scale sets one, or { stops: [{ color, offset }], ticks: [{ offset, label }] }
    // in place of all the rest. `number` writes a number with a count of decimals, `dateEnds` gives two dates' ticks.
    legendEntries(number, dateEnds) {
        const groups = [];
        const add = (names, channel) => {
            if (names.length === 0) return;
            const set = new Set(names);
            let group = groups.find((other) => other.set.size === set.size && names.every((name) => other.set.has(name)));
            if (!group) {
                group = { names, set, channels: new Set() };
                groups.push(group);
            }
            group.channels.add(channel);
        };
        add(this.#colorNames, "color");
        add(this.#symbolNames, "symbol");
        add(this.#lineStyleNames, "line");
        add(this.#sizeNames, "size");
        const listed = groups.flatMap(({ names, channels }) => names.map((name) => {
            const place = channels.has("color") ? this.#colorPlaces.get(name) : undefined;
            const area = channels.has("size") ? this.#areaNamed(name) : null;
            const lined = channels.has("line");
            return legendEntry({
                name,
                ink: colorInk(place === undefined ? SERIES_COLORS[0] : this.#colorRange[place % this.#colorRange.length]),
                symbol: channels.has("symbol") ? this.symbolNamed(name) : lined && !channels.has("size") ? null : "circle",
                stroke: lined ? this.strokeNamed(name) : null,
                side: area === null ? null : sideOfArea(area),
            });
        }));
        return [...listed, ...this.#sizeEntries(number), ...this.#barEntries(number, dateEnds)];
    }
}

const legendEntry = (fields) => ({ ink: colorInk(SERIES_COLORS[0]), symbol: null, stroke: null, side: null, bar: null, ...fields });
