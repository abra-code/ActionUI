// ChartJSON.js - reading a chart description's JSON as the Swift parser reads its [String: Any], and Swift's text to
// number and number to text rules (Dictionary+Numeric.swift's JSONNumber, PlainText's trimming, Double(String),
// Int(String) and String(Double)), so every port accepts and refuses the same values. The port of the Android
// library's ChartJson.kt.
//
// A key that is absent reads as undefined and a JSON null as null; a present null is a value of the wrong kind. The
// readers below return null when the value is not of their kind.

export const asString = (value) => (typeof value === "string" ? value : null);
export const asBoolean = (value) => (typeof value === "boolean" ? value : null);
export const asArray = (value) => (Array.isArray(value) ? value : null);
export const asObject = (value) => (value !== null && typeof value === "object" && !Array.isArray(value) ? value : null);

// JSONNumber.plain: a number, and not a boolean.
export const plainNumber = (value) => (typeof value === "number" ? value : null);

// JSONNumber.numberOrBoolean: a number, or a boolean as 1 or 0.
export const numberOrBoolean = (value) => (typeof value === "boolean" ? (value ? 1 : 0) : plainNumber(value));

// JSONNumber.double: a number, or "inf" or "infinity" in any case.
export function looseDouble(value) {
    if (typeof value === "number") return value;
    return typeof value === "string" && /^inf(inity)?$/i.test(value) ? Infinity : null;
}

// Int(exactly:) for a 64-bit Int: the value when it is whole and in Int's range. (Past 2^53 a JavaScript number holds
// only some whole numbers; an integer that far out is rounded to one of them.)
export function exactInt(value) {
    return Number.isInteger(value) && value >= -(2 ** 63) && value < 2 ** 63 ? value : null;
}

// A JSON number that is whole and in Int's range.
export const wholeNumber = (value) => (typeof value === "number" ? exactInt(value) : null);

// Whether every key of the object is one of `keys`.
export const hasOnlyKeys = (object, keys) => Object.keys(object).every((key) => keys.includes(key));

export const isOneKeyObject = (object) => object !== null && Object.keys(object).length === 1;

// The name when it is one of `names`, else null: an enum read from its case name.
export const oneOf = (value, names) => (typeof value === "string" && names.includes(value) ? value : null);

// Unicode's White_Space, which Swift's Character.isWhitespace reads, and U+200B.
const isWhite = (code) => (code >= 0x09 && code <= 0x0D) || code === 0x20 || code === 0x85 || code === 0xA0 || code === 0x1680
    || (code >= 0x2000 && code <= 0x200B) || code === 0x2028 || code === 0x2029 || code === 0x202F || code === 0x205F || code === 0x3000;

// Foundation's .whitespaces: the space separators, a tab and U+200B.
const isSpace = (code) => isWhite(code) && !(code >= 0x0A && code <= 0x0D) && code !== 0x85 && code !== 0x2028 && code !== 0x2029;

// Every character dropped is one UTF-16 unit, so the text can be read by units.
function trimming(text, drop) {
    let start = 0;
    let end = text.length;
    while (start < end && drop(text.charCodeAt(start))) start += 1;
    while (end > start && drop(text.charCodeAt(end - 1))) end -= 1;
    return text.slice(start, end);
}

// PlainText.trimmed: white space and line breaks off both ends.
export const trimmed = (text) => trimming(text, isWhite);

// PlainText.trimmedSpaces: spaces and tabs off both ends; line breaks stay.
export const trimmedSpaces = (text) => trimming(text, isSpace);

const DECIMAL = /^[+-]?(?:[0-9]+\.?[0-9]*|\.[0-9]+)(?:[eE][+-]?[0-9]+)?$/;
const HEXADECIMAL = /^([+-]?)0[xX]([0-9a-fA-F]*)(?:\.([0-9a-fA-F]*))?(?:[pP]([+-]?[0-9]+))?$/;
const NOT_FINITE = /^([+-]?)(inf|infinity|nan)$/i;

// Swift's Double(String): decimal and hexadecimal forms, "inf", "infinity" and "nan" in any case, nothing else; null
// for any other text.
export function parseDouble(text) {
    if (DECIMAL.test(text)) return Number(text);
    const named = NOT_FINITE.exec(text);
    if (named) {
        if (named[2].toLowerCase() === "nan") return NaN;
        return named[1] === "-" ? -Infinity : Infinity;
    }
    const hex = HEXADECIMAL.exec(text);
    if (!hex) return null;
    const whole = hex[2];
    const fraction = hex[3] ?? "";
    if (whole === "" && fraction === "") return null;
    let value = 0;
    for (const digit of whole) value = value * 16 + Number.parseInt(digit, 16);
    let scale = 1 / 16;
    for (const digit of fraction) {
        value += Number.parseInt(digit, 16) * scale;
        scale /= 16;
    }
    value *= 2 ** Number(hex[4] ?? 0);
    return hex[1] === "-" ? -value : value;
}

// Swift's Int(String): an optional sign and ASCII digits, in Int's range; null for any other text.
export function parseInteger(text) {
    if (!/^[+-]?[0-9]+$/.test(text)) return null;
    const digits = text.replace(/^[+-]/, "").replace(/^0+(?=[0-9])/, "");
    if (digits.length > 19) return null;
    const value = text.startsWith("-") ? -BigInt(digits) : BigInt(digits);
    if (BigInt.asIntN(64, value) !== value) return null;
    return Number(value);
}

// Swift's String(Double): the shortest digits that read back the same, in exponent form below 1e-4 and from 1e16
// ("1e-05", "1e+16"), plainly between ("12345678.5", "2.0").
export function shortest(value) {
    if (Number.isNaN(value)) return "nan";
    if (!Number.isFinite(value)) return value > 0 ? "inf" : "-inf";
    if (value === 0) return Object.is(value, -0) ? "-0.0" : "0.0";
    const sign = value < 0 ? "-" : "";
    // The shortest digits, as "d.ddde+x".
    const [mantissa, power] = Math.abs(value).toExponential().split("e");
    const exponent = Number(power);
    if (exponent < -4 || exponent >= 16) {
        return `${sign}${mantissa}e${exponent < 0 ? "-" : "+"}${String(Math.abs(exponent)).padStart(2, "0")}`;
    }
    const digits = mantissa.replace(".", "");
    if (exponent < 0) return `${sign}0.${"0".repeat(-exponent - 1)}${digits}`;
    const whole = digits.slice(0, exponent + 1).padEnd(exponent + 1, "0");
    return `${sign}${whole}.${digits.slice(exponent + 1) || "0"}`;
}

export const isIdentifier = (name) => /^[A-Za-z_][A-Za-z0-9_]*$/.test(name);

// Logs a warning, when there is a logger: a description that was cleaned already is parsed without one.
export function warn(logger, message) {
    logger?.log(message, "warning");
}
