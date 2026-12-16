// Tests for the number format of a formatted TextField (Helpers/NumberFormat.js): the properties read as
// NumberFormatSpec.swift reads them, and the text shown and read as Foundation shows and reads it (checked with
// FormatStyle on macOS 27, en_US).

import { test } from "node:test";
import assert from "node:assert/strict";
import {
    resolveNumberFormat, initialNumberValue, numberFromModelValue, modelValueForNumber, makeNumberFormatter,
} from "../src/Helpers/NumberFormat.js";

test("the format, its fraction lengths and its currency come from the properties", () => {
    assert.equal(resolveNumberFormat({}), null);
    assert.equal(resolveNumberFormat({ format: "date" }), null);
    assert.equal(resolveNumberFormat({ format: 3 }), null);
    assert.deepEqual(resolveNumberFormat({ format: "integer", fractionLength: 2 }), { kind: "integer" });
    assert.deepEqual(resolveNumberFormat({ format: "decimal" }), { kind: "decimal" });
    assert.deepEqual(resolveNumberFormat({ format: "decimal", fractionLength: 2 }), { kind: "decimal", minFraction: 2, maxFraction: 2 });
    assert.deepEqual(resolveNumberFormat({ format: "percent", fractionLength: { min: 0, max: 2 } }), { kind: "percent", minFraction: 0, maxFraction: 2 });
    // A missing min is 0, a missing max the min, a max below the min raised to it.
    assert.deepEqual(resolveNumberFormat({ format: "decimal", fractionLength: { max: 3 } }), { kind: "decimal", minFraction: 0, maxFraction: 3 });
    assert.deepEqual(resolveNumberFormat({ format: "decimal", fractionLength: { min: 2 } }), { kind: "decimal", minFraction: 2, maxFraction: 2 });
    assert.deepEqual(resolveNumberFormat({ format: "decimal", fractionLength: { min: 3, max: 1 } }), { kind: "decimal", minFraction: 3, maxFraction: 3 });
    for (const bad of ["2", 1.5, [2], null, {}]) assert.deepEqual(resolveNumberFormat({ format: "decimal", fractionLength: bad }), { kind: "decimal" }, JSON.stringify(bad));
    assert.deepEqual(resolveNumberFormat({ format: "currency" }), { kind: "currency", currencyCode: "USD" });
    assert.deepEqual(resolveNumberFormat({ format: "currency", currencyCode: "EUR", fractionLength: 2 }), { kind: "currency", currencyCode: "EUR", minFraction: 2, maxFraction: 2 });
});

test("the initial value is the value, else the text, else 0, as text", () => {
    assert.equal(initialNumberValue({ value: 10 }), "10");
    assert.equal(initialNumberValue({ value: 3.14, text: "1" }), "3.14");
    assert.equal(initialNumberValue({ value: "2.5" }), "2.5");
    assert.equal(initialNumberValue({ value: true, text: "7" }), "7");
    assert.equal(initialNumberValue({}), "0");
});

test("a model value is read as Swift reads a number, and a number written as Swift writes it", () => {
    const integer = { kind: "integer" };
    const decimal = { kind: "decimal" };
    assert.equal(numberFromModelValue("12", integer), 12);
    assert.equal(numberFromModelValue("-4", integer), -4);
    for (const bad of ["3.5", " 12", "1,234", "", "abc", null]) assert.equal(numberFromModelValue(bad, integer), 0, String(bad));
    assert.equal(numberFromModelValue("9.99", decimal), 9.99);
    assert.equal(numberFromModelValue("5.0", decimal), 5);
    assert.equal(numberFromModelValue(".5", decimal), 0.5);
    assert.equal(numberFromModelValue("1e3", decimal), 1000);
    for (const bad of ["$5", "1,234.5", "", "abc", "1e999"]) assert.equal(numberFromModelValue(bad, decimal), 0, bad);
    assert.equal(modelValueForNumber(12, integer), "12");
    assert.equal(modelValueForNumber(5, decimal), "5.0");
    assert.equal(modelValueForNumber(-3, { kind: "currency" }), "-3.0");
    assert.equal(modelValueForNumber(9.99, decimal), "9.99");
    assert.equal(modelValueForNumber(0.2, { kind: "percent" }), "0.2");
});

test("a number shows as Foundation formats it", () => {
    const show = (properties, number) => makeNumberFormatter(resolveNumberFormat(properties), "en-US").format(number);
    assert.equal(show({ format: "integer" }, 10), "10");
    assert.equal(show({ format: "integer" }, 1234567), "1,234,567");
    assert.equal(show({ format: "decimal" }, 3.14), "3.14");
    assert.equal(show({ format: "decimal" }, 3.14159265), "3.141593");
    assert.equal(show({ format: "decimal" }, 1234.5), "1,234.5");
    assert.equal(show({ format: "decimal" }, 0), "0");
    assert.equal(show({ format: "decimal", fractionLength: { min: 0, max: 2 } }, 3.14159), "3.14");
    assert.equal(show({ format: "decimal", fractionLength: { min: 0, max: 2 } }, 3), "3");
    assert.equal(show({ format: "percent" }, 0.15), "15%");
    assert.equal(show({ format: "percent" }, 0.1234), "12.34%");
    assert.equal(show({ format: "percent" }, 0.123456789), "12.345679%");
    assert.equal(show({ format: "currency" }, 9.99), "$9.99");
    assert.equal(show({ format: "currency" }, 9.999), "$10.00");
    assert.equal(show({ format: "currency", currencyCode: "EUR" }, 1234.5), "\u20ac1,234.50");
    assert.equal(show({ format: "currency" }, -5), "-$5.00");
    assert.equal(show({ format: "currency", currencyCode: "USD", fractionLength: 2 }, 9.99), "$9.99");
    // A code Intl does not take shows a plain number.
    assert.equal(show({ format: "currency", currencyCode: "dollars" }, 9.5), "9.5");
});

test("typed text is read as Foundation reads it, leniently", () => {
    const read = (format, text) => makeNumberFormatter(resolveNumberFormat({ format }), "en-US").parse(text);
    const cases = {
        integer: [["12", 12], ["1,234", 1234], ["3.7", 3], [" 12 ", 12], ["abc", null], ["12abc", 12], ["-4", -4], ["", null]],
        decimal: [["3.5", 3.5], ["1,234.5", 1234.5], ["abc", null], ["3.5x", 3.5], [".5", 0.5], ["1e3", 1000], ["x3", null]],
        percent: [["20%", 0.2], ["20", 0.2], ["12.5 %", 0.125], ["abc", null]],
        currency: [["$5", 5], ["5", 5], ["5.255", 5.255], ["$1,234.50", 1234.5], ["USD 5", 5], ["-$3", -3], ["abc", null]],
    };
    for (const [format, list] of Object.entries(cases)) {
        for (const [text, number] of list) assert.equal(read(format, text), number, `${format} ${JSON.stringify(text)}`);
    }
});

test("a locale with a decimal comma reads and shows the comma", () => {
    const formatter = makeNumberFormatter(resolveNumberFormat({ format: "decimal" }), "de-DE");
    assert.equal(formatter.format(1234.5), "1.234,5");
    assert.equal(formatter.parse("1.234,5"), 1234.5);
    assert.equal(formatter.parse("3,25"), 3.25);
});

test("a locale with its own digits reads the text it shows, and any script digits read as digits", () => {
    for (const locale of ["ar-EG", "fa-IR", "bn-BD", "mr-IN"]) {
        for (const format of ["integer", "decimal", "percent", "currency"]) {
            const formatter = makeNumberFormatter(resolveNumberFormat({ format }), locale);
            for (const number of [1234.5, -5, 0.143]) {
                const shown = formatter.format(number);
                assert.equal(formatter.format(formatter.parse(shown)), shown, `${locale} ${format} ${number}`);
            }
        }
    }
    const read = makeNumberFormatter(resolveNumberFormat({ format: "decimal" }), "en-US").parse;
    assert.equal(read("\u0661\u0662"), 12); // Arabic-Indic, as Foundation reads it in en_US
    assert.equal(read("\uff11\uff12"), 12); // full width
    assert.equal(read("\u{1d7d9}\u{1d7e2}"), 10); // mathematical double-struck 1, then sans-serif 0 (runs of ten in one block)
});

test("a percent reads exactly, and an integer past Int reads as no number (Foundation)", () => {
    const percent = makeNumberFormatter(resolveNumberFormat({ format: "percent" }), "en-US");
    assert.equal(percent.parse("14.3%"), 0.143);
    assert.equal(percent.parse("0.7%"), 0.007);
    assert.equal(percent.parse("1e2%"), 1);
    const integer = makeNumberFormatter(resolveNumberFormat({ format: "integer" }), "en-US");
    assert.equal(integer.parse("1152921504606846977"), 1152921504606846977);
    assert.equal(integer.parse("1000000000000000000000"), null);
});
