// Tests for the Canvas operation parser (src/Helpers/CanvasRenderer.js). Parsing is pure;
// the drawing pass needs a real 2D canvas and is out of scope (see README.md).

import { test } from "node:test";
import assert from "node:assert/strict";
import { parseCanvasOperations, resolveCanvasColor } from "../src/Helpers/CanvasRenderer.js";

test("a shadow with no color gets SwiftUI's, black at a third opacity", () => {
    const [shadow] = parseCanvasOperations([{ type: "shadow" }]);
    assert.equal(shadow.type, "shadow");
    assert.equal(shadow.color, "rgba(0,0,0,0.33)");
    assert.equal(shadow.radius, 0.005);
});

test("a shadow keeps the color it names", () => {
    const [shadow] = parseCanvasOperations([{ type: "shadow", color: "#00000060" }]);
    assert.equal(shadow.color, "#00000060");
});

test("a Canvas color resolves own names, hex and CSS names, and not an inherited object property", () => {
    assert.equal(resolveCanvasColor("#ff0000"), "#ff0000");
    assert.equal(resolveCanvasColor("red"), "#ff383c", "the system red");
    assert.equal(resolveCanvasColor("salmon"), "salmon", "a CSS name passes through");
    assert.equal(typeof resolveCanvasColor("constructor"), "string", "not the Object constructor");
    assert.equal(typeof resolveCanvasColor("toString"), "string");
    assert.equal(resolveCanvasColor(3), null);
});
