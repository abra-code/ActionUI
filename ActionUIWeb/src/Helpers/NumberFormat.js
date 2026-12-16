// NumberFormat.js - the number format of a formatted TextField, the web analog of NumberFormatSpec.swift (the
// "format", "fractionLength" and "currencyCode" properties) and of the Foundation format a SwiftUI value:format:
// field shows and reads, in the user locale.
//
// The model value stays a String, as on Apple: the number as Swift writes it ("10" for an integer field, "9.99" or
// "5.0" for the others). The field shows it formatted ("$9.99", "15%") and reads what the user typed when the edit ends.

const KINDS = new Set(["integer", "decimal", "percent", "currency"]);

// A fraction length as a whole number of digits, within what Intl.NumberFormat takes.
function fractionDigits(value) {
    return Number.isInteger(value) ? Math.min(Math.max(value, 0), 20) : undefined;
}

// The number format from an element's properties, or null when "format" is missing or unknown (a plain text field),
// as NumberFormatSpec.resolve. The fraction digits are a range, or absent when neither bound is given: a missing min is
// 0, a missing max the min, and a max below the min is raised to it (NumberFormatSpec.fractionRange).
export function resolveNumberFormat(properties) {
    const kind = properties?.format;
    if (!KINDS.has(kind)) return null;
    if (kind === "integer") return { kind };
    const spec = { kind };
    const length = properties.fractionLength;
    let min;
    let max;
    if (Number.isInteger(length)) {
        min = fractionDigits(length);
        max = min;
    } else if (length !== null && typeof length === "object" && !Array.isArray(length)) {
        min = fractionDigits(length.min);
        max = fractionDigits(length.max);
    }
    if (min !== undefined || max !== undefined) {
        spec.minFraction = min ?? 0;
        spec.maxFraction = Math.max(spec.minFraction, max ?? spec.minFraction);
    }
    if (kind === "currency") spec.currencyCode = typeof properties.currencyCode === "string" ? properties.currencyCode : "USD";
    return spec;
}

// The initial model value of a formatted field: "value" (a number or a String), else "text", else "0", as
// NumberFormatSpec.initialValueString.
export function initialNumberValue(properties) {
    const value = properties?.value;
    if (typeof value === "number" && Number.isFinite(value)) return String(value);
    if (typeof value === "string") return value;
    if (typeof properties?.text === "string") return properties.text;
    return "0";
}

// The number a model value holds, 0 when it holds none, as Swift Int(_:) and Double(_:) read it (no spaces, no
// grouping; an integer field takes whole numbers only).
export function numberFromModelValue(value, spec) {
    const text = String(value ?? "");
    if (spec.kind === "integer") return /^[-+]?\d+$/.test(text) ? Number.parseInt(text, 10) : 0;
    if (!/^[-+]?(\d+\.?\d*|\.\d+)([eE][-+]?\d+)?$/.test(text)) return 0;
    const number = Number(text);
    return Number.isFinite(number) ? number : 0;
}

// The model value for a number, as Swift String(_:) writes it: "12" for an Int, "5.0" or "9.99" for a Double.
export function modelValueForNumber(number, spec) {
    if (spec.kind === "integer") return String(Math.trunc(number));
    return Number.isInteger(number) && Math.abs(number) < 1e16 ? number.toFixed(1) : String(number);
}

// The Intl.NumberFormat options of a format. Without fraction lengths, a decimal or percent field shows up to 6
// fraction digits, as Foundation does (3.141593, 12.345679%); a currency field shows the digits of its currency.
function intlOptions(spec) {
    const options = {};
    if (spec.kind === "integer") options.maximumFractionDigits = 0;
    if (spec.kind === "percent") options.style = "percent";
    if (spec.kind === "currency") Object.assign(options, { style: "currency", currency: spec.currencyCode });
    if (spec.minFraction !== undefined) {
        options.minimumFractionDigits = spec.minFraction;
        options.maximumFractionDigits = spec.maxFraction;
    } else if (spec.kind === "decimal" || spec.kind === "percent") {
        options.maximumFractionDigits = 6;
    }
    return options;
}

// A digit of any script as an ASCII digit ("\u0661\u0662" is "12"), as Foundation reads them: Unicode keeps the digits of
// each script in runs of ten, 0 to 9, so a digit is its distance from the start of its run, modulo 10.
function asciiDigits(text) {
    return text.replace(/(?![0-9])\p{Nd}/gu, (digit) => {
        const code = digit.codePointAt(0);
        let start = code;
        while (/\p{Nd}/u.test(String.fromCodePoint(start - 1))) start -= 1;
        return String((code - start) % 10);
    });
}

// A formatter for a format, in the user locale (or the one given, for tests): format(number) gives the text the field
// shows, parse(text) the number the user typed, or null when there is none. A currency code Intl does not take
// ("dollars") falls back to a plain number.
export function makeNumberFormatter(spec, locale) {
    let intl;
    try {
        intl = new Intl.NumberFormat(locale, intlOptions(spec));
    } catch {
        intl = new Intl.NumberFormat(locale, intlOptions({ ...spec, kind: "decimal" }));
    }
    const parts = new Intl.NumberFormat(locale).formatToParts(12345.6);
    const group = parts.find((part) => part.type === "group")?.value ?? ",";
    const decimal = parts.find((part) => part.type === "decimal")?.value ?? ".";
    // A letter before the number is a currency code ("USD 5") in a currency field only.
    const leading = spec.kind === "currency" ? "[^\\d.\\-]" : "[^\\d.\\-\\p{L}]";
    const pattern = new RegExp(`^${leading}*?(-?)${leading}*?(\\d+(?:\\.\\d*)?|\\.\\d+)(?:[eE]([-+]?\\d+))?`, "u");
    return {
        format: (number) => intl.format(number),
        // Lenient, as Foundation reads a field: grouping and spaces are dropped, the leading number is read and what
        // follows it ignored, an integer field drops the fraction, and a percent field reads "20" as 20%.
        parse: (text) => {
            let normalized = asciiDigits(String(text)).replaceAll("\u2212", "-").replaceAll(group, "").replace(/[\s\u00a0\u202f]/g, "");
            if (decimal !== ".") normalized = normalized.replaceAll(".", "").replaceAll(decimal, ".");
            const match = pattern.exec(normalized);
            if (!match) return null;
            // A percent moves the exponent rather than dividing, so "14.3%" is 0.143 and not 0.14300000000000002.
            const exponent = (spec.kind === "integer" || match[3] === undefined ? 0 : Number(match[3])) - (spec.kind === "percent" ? 2 : 0);
            let number = Number(`${match[1]}${match[2]}e${exponent}`);
            if (!Number.isFinite(number)) return null;
            if (spec.kind === "integer") number = Math.trunc(number);
            if (spec.kind === "integer" && Math.abs(number) >= 2 ** 63) return null; // past Int, as Foundation
            return number === 0 ? 0 : number; // no -0
        },
    };
}
