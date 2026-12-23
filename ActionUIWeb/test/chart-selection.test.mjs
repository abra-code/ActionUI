// Tests for a chart's selection as the element's value (Helpers/Chart/ChartSelection.js).

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let selection, description;

before(async () => {
    installDom();
    await import("../src/ActionUI.js");
    selection = await import("../src/Helpers/Chart/ChartSelection.js");
    description = await import("../src/Helpers/Chart/ChartDescription.js");
    const { ChartCalendar, setCalendar } = await import("../src/Helpers/Chart/ChartCalendar.js");
    setCalendar(new ChartCalendar("UTC", 1));
});

const point = (x, y) => ({ type: "PointMark", x: { label: "x", value: x.value, type: x.type, ...(x.unit && { unit: x.unit }) }, y: { label: "y", value: y } });
const selectionSpec = (chart) => description.parseDescription(chart, makeLogger()).spec.selection;

test("a selection is written with sorted keys and read back; a part that does not fit is left out", () => {
    const { decodeSelection, encodeSelection } = selection;
    const spec = selectionSpec({ chartXSelection: "range", chartYSelection: "value", content: [point({ value: "2026-07-16", type: "date", unit: "day" }, 1)] });
    const value = "{\"x\":[\"2026-07-10\",\"2026-07-12\"],\"y\":2.5}";
    assert.equal(encodeSelection(decodeSelection(value, spec), spec), value);
    assert.equal(encodeSelection(decodeSelection("{\"y\":3,\"x\":[\"2026-07-12\",\"2026-07-10\"]}", spec), spec), "{\"y\":3}", "a range runs forward");
    for (const text of ["", "[1]", "not JSON", "{\"y\":\"3\"}", null]) assert.equal(encodeSelection(decodeSelection(text, spec), spec), "");
    const timed = selectionSpec({ chartXSelection: "value", content: [point({ value: "2026-07-16T10:00", type: "date" }, 1)] });
    assert.equal(encodeSelection(decodeSelection("{\"x\":\"2026-07-16T10:05\"}", timed), timed), "{\"x\":\"2026-07-16T10:05:00\"}");
});

test("an angle selection carries its row", () => {
    const { decodeSelection, encodeSelection } = selection;
    const spec = selectionSpec({ chartAngleSelection: "value", content: [{ type: "SectorMark", angle: { label: "a", value: 1 } }] });
    assert.equal(encodeSelection(decodeSelection("{\"row\":2,\"angle\":7.0}", spec), spec), "{\"angle\":7,\"row\":2}");
    assert.equal(encodeSelection(decodeSelection("{\"row\":-1,\"angle\":7.5}", spec), spec), "{\"angle\":7.5}");
    assert.equal(encodeSelection(decodeSelection("{\"row\":2}", spec), spec), "");
});
