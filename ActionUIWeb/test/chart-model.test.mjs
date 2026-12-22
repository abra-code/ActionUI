// Tests for the parts of a chart description that every mark reads (Helpers/Chart/ChartModel.js, ChartPlottables.js): colors,
// rows, columns and plotted values.

import { test } from "node:test";
import assert from "node:assert/strict";
import { makeLogger } from "./dom-stub.mjs";
import { parseColor } from "../src/Helpers/Chart/ChartModel.js";
import { parseColumns, parsePlottable, resolvingNames, rowStrings } from "../src/Helpers/Chart/ChartPlottables.js";

test("a color is a name, a hex text or a fraction of either", () => {
    assert.deepEqual(parseColor(" Blue "), { kind: "named", name: "blue" });
    assert.deepEqual(parseColor("#f00"), { kind: "rgba", red: 1, green: 0, blue: 0, alpha: 1 });
    assert.deepEqual(parseColor("#ff000033"), { kind: "rgba", red: 1, green: 0, blue: 0, alpha: 0.2 });
    assert.deepEqual(parseColor("gray.opacity(0.5)"), { kind: "withOpacity", base: { kind: "named", name: "gray" }, opacity: 0.5 });
    for (const text of ["bluish", "#12", "constructor", 7, null]) assert.equal(parseColor(text), null);
});

test("inline rows become text, as the rows API gives it", () => {
    assert.deepEqual(rowStrings([["Mon", 3, 2.5, true, null], "no row"]), [["Mon", "3", "2.5", "true", ""]]);
});

const columnsOf = (value, logger = makeLogger()) => parseColumns(value, {}, logger);

test("a plotted value reads a column by name or number, of the type the column or the value gives", () => {
    const columns = columnsOf(["day", { name: "count", type: "integer" }]);
    const parse = (value, type) => parsePlottable({ label: "l", value, ...(type && { type }) }, "Mark.y", true, columns, null, makeLogger()).value;
    assert.deepEqual([parse("$count").source, parse("$count").type], [{ kind: "column", index: 1 }, "integer"]);
    assert.deepEqual([parse("$1").source, parse("$1").type], [{ kind: "column", index: 0 }, "string"]);
    assert.equal(parse("$count", "number").type, "number", "the value's own type wins");
    assert.deepEqual(parse(12).source, { kind: "literal", scalar: { type: "number", value: 12 } });
});

test("outside a ForEach a reference is text, except the selection", () => {
    const logger = makeLogger();
    const parse = (value) => parsePlottable({ label: "l", value }, "RuleMark.x", false, columnsOf(["day"]), "horizontal", logger).value;
    assert.deepEqual(parse("$selection").source, { kind: "selection", axis: "horizontal" });
    assert.equal(logger.messages.length, 0);
    assert.deepEqual(parse("$day").source, { kind: "literal", scalar: { type: "string", value: "$day" } });
    assert.equal(logger.messages.length, 1);
});

test("names in a text become column numbers", () => {
    assert.deepEqual(resolvingNames("$day: $count of $other", columnsOf(["day", "count"])), { resolved: "$1: $2 of $other", found: true });
});
