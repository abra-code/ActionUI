// ChartText.js - the text of a chart's axes, legend and titles: how large it is, and how numbers and dates are written.
// The web's counterpart of the text part of the Android library's ChartDrawing.kt.
//
// Text is measured in the font it is drawn in, with a canvas. Numbers and dates are written in the user's locale by Intl;
// numbers round half to even, as ICU (the Unicode library the other platforms format with) and Foundation round.

import { epochSeconds } from "./ChartCalendar.js";

const MOST_FRACTION_DIGITS = 15;

let measuringContext = null;

// The size of a text and the place of its baseline, in the font a CSS font shorthand names: { size(text), ascent }.
// Without a canvas (a test's DOM) a character counts as 0.6 of the font's size.
export function makeTextMeasure(font, fontSize) {
    measuringContext ??= document.createElement("canvas").getContext?.("2d") ?? null;
    if (!measuringContext) {
        return { size: (text) => ({ width: [...text].length * fontSize * 0.6, height: fontSize * 1.2 }), ascent: fontSize * 0.95 };
    }
    measuringContext.font = font;
    const line = measuringContext.measureText("0");
    const ascent = line.fontBoundingBoxAscent ?? fontSize * 0.95;
    const height = ascent + (line.fontBoundingBoxDescent ?? fontSize * 0.25);
    const widths = new Map();
    const widthOf = (text) => {
        let width = widths.get(text);
        if (width === undefined) {
            measuringContext.font = font; // another chart may have measured since
            width = measuringContext.measureText(text).width;
            widths.set(text, width);
        }
        return width;
    };
    return { size: (text) => ({ width: widthOf(text), height }), ascent };
}

const formatters = new Map();

function cached(key, make) {
    let formatter = formatters.get(key);
    if (!formatter) {
        formatter = make();
        formatters.set(key, formatter);
    }
    return formatter;
}

const heldDigits = (digits) => Math.min(Math.max(digits, 0), MOST_FRACTION_DIGITS);

function numberText(value, options, min, max, locale) {
    if (!Number.isFinite(value)) return "";
    return cached(JSON.stringify(["number", locale, options, min, max]), () => new Intl.NumberFormat(locale,
        { ...options, minimumFractionDigits: min, maximumFractionDigits: max, roundingMode: "halfEven" })).format(value);
}

// The fewest and most fraction digits of a format, `fallback` when it gives none.
function fractionLengths({ minFraction, maxFraction }, fallback) {
    const max = heldDigits(maxFraction ?? minFraction ?? fallback);
    const min = Math.min(heldDigits(minFraction ?? (maxFraction === null || maxFraction === undefined ? max : 0)), max);
    return [min, max];
}

function formattedNumber(value, spec, locale) {
    switch (spec.kind) {
        case "integer": return numberText(value, {}, 0, 0, locale);
        case "decimal": return numberText(value, {}, ...fractionLengths(spec, 2), locale);
        case "percent": return numberText(value, { style: "percent" }, ...fractionLengths(spec, 0), locale);
        default: {
            const lengths = fractionLengths(spec, 2);
            try {
                return numberText(value, { style: "currency", currency: spec.code }, ...lengths, locale);
            } catch {
                return `${spec.code} ${numberText(value, {}, ...lengths, locale)}`; // no currency code
            }
        }
    }
}

const BY_WIDTH = { 1: "numeric", 2: "2-digit", 3: "short", 4: "long", 5: "narrow" };
const digitsOf = (letters) => (letters.length === 2 ? "2-digit" : "numeric");
// Intl's options for each letter of a date skeleton. Intl has no two-letter weekday (EEEEEE), so that one is short.
const DATE_OPTIONS = {
    y: (letters) => ({ year: digitsOf(letters) }),
    M: (letters) => ({ month: BY_WIDTH[letters.length] }),
    d: (letters) => ({ day: digitsOf(letters) }),
    E: (letters) => ({ weekday: { 4: "long", 5: "narrow" }[letters.length] ?? "short" }),
    j: (letters) => ({ hour: digitsOf(letters) }),
    m: (letters) => ({ minute: digitsOf(letters) }),
    s: (letters) => ({ second: digitsOf(letters) }),
    z: () => ({ timeZoneName: "short" }),
};

// A date formatter for a skeleton such as "MMMd", in a time zone: (Date) => text.
function dateFormatter(skeleton, timeZone, locale) {
    const fields = skeleton.match(/(.)\1*/gu) ?? [];
    const quarter = fields.find((letters) => letters.startsWith("Q"));
    const others = fields.filter((letters) => letters !== quarter);
    const options = Object.assign({}, ...others.map((letters) => DATE_OPTIONS[letters[0]]?.(letters)));
    const intl = others.length > 0 ? new Intl.DateTimeFormat(locale, { ...options, timeZone }) : null;
    // A lone minute or second of two digits comes from Intl without its 0.
    const isPadded = others.length === 1 && /^(mm|ss)$/.test(others[0]);
    const rest = (date) => (isPadded ? intl.format(date).padStart(2, "0") : intl.format(date));
    if (!quarter) return rest;
    // Intl writes no quarter: "Q3" stands before the other fields.
    const month = new Intl.DateTimeFormat("en-US", { month: "numeric", timeZone, calendar: "gregory" });
    return (date) => {
        const number = Math.ceil(Number(month.format(date)) / 3);
        const text = { 1: `${number}`, 2: `0${number}`, 5: `${number}` }[quarter.length] ?? `Q${number}`;
        return intl ? `${text} ${rest(date)}` : text;
    };
}

function dateText(value, skeleton, timeZone, locale) {
    const date = new Date(epochSeconds(value) * 1000);
    if (Number.isNaN(date.getTime())) return "";
    return cached(JSON.stringify(["date", locale, skeleton, timeZone]), () => dateFormatter(skeleton, timeZone, locale))(date);
}

// The text metrics a layout takes (ChartLayout.js), with a measure's sizes, dates in `timeZone` and numbers and dates in
// the user's locale, or in the one given.
export function makeTextMetrics(measure, timeZone, locale) {
    return {
        size: measure.size,
        number: (value, decimals) => numberText(value, {}, heldDigits(decimals), heldDigits(decimals), locale),
        formatted: (value, spec) => formattedNumber(value, spec, locale),
        date: (value, skeleton) => dateText(value, skeleton, timeZone, locale),
    };
}
