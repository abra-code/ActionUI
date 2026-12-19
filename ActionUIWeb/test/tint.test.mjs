// Tests for the tint view property (ModifierResolver.js applyTint, theme.css): SwiftUI .tint(_:), the accent of the
// view and of every view in it, as iOS 27.2 draws it (View.tint and a probe with tinted Buttons, Toggles, a Slider and
// a ProgressView, measured on the iPhone 18 Pro simulator).

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeElement, makeLogger } from "./dom-stub.mjs";

before(() => installDom());
import { applyViewModifiers, applyElementProperty, TINT_VARIABLES } from "../src/Common/ModifierResolver.js";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
const VARIABLES = ["--aui-color-accent", "--aui-tint", "--aui-link"];

test("a tint sets the accent, tint and link colors of the view and marks it", () => {
    const node = makeElement("button");
    applyViewModifiers(node, { id: 1, type: "Button" }, { tint: "purple" }, { logger: makeLogger() });
    for (const name of VARIABLES) assert.equal(node.style.getPropertyValue(name), "var(--aui-color-purple)", name);
    assert.ok(node.classList.contains("aui-tinted"));
});

test("a view with no tint sets nothing", () => {
    const node = makeElement("button");
    applyViewModifiers(node, { id: 1, type: "Button" }, { title: "OK" }, { logger: makeLogger() });
    for (const name of VARIABLES) assert.equal(node.style.getPropertyValue(name), "", name);
    assert.ok(!node.classList.contains("aui-tinted"));
});

test("a hex or faded tint is used as it is", () => {
    const node = makeElement("div");
    applyViewModifiers(node, { id: 1, type: "VStack" }, { tint: "red.opacity(0.5)" }, { logger: makeLogger() });
    assert.equal(node.style.getPropertyValue("--aui-color-accent"), "color-mix(in srgb, var(--aui-color-red) 50%, transparent)");
    const hex = makeElement("div");
    applyViewModifiers(hex, { id: 2, type: "VStack" }, { tint: "#336699" }, { logger: makeLogger() });
    assert.equal(hex.style.getPropertyValue("--aui-tint"), "#336699");
});

test("a tint that refers to the tint itself keeps the inherited one, so no variable refers to itself", () => {
    for (const value of ["tint", "accentColor", "tint.opacity(0.5)", "link"]) {
        const node = makeElement("button");
        applyViewModifiers(node, { id: 1, type: "Button" }, { tint: value }, { logger: makeLogger() });
        for (const name of VARIABLES) assert.equal(node.style.getPropertyValue(name), "", `${value} ${name}`);
        assert.ok(!node.classList.contains("aui-tinted"), value);
    }
});

test("an unknown tint warns and sets nothing", () => {
    const logger = makeLogger();
    const node = makeElement("button");
    applyViewModifiers(node, { id: 1, type: "Button" }, { tint: "chartreuse" }, { logger });
    assert.ok(logger.warned("Unknown color"));
    assert.equal(node.style.getPropertyValue("--aui-color-accent"), "");
});

test("a tint named like an object method is unknown, not a crash", () => {
    for (const value of ["constructor", "toString"]) {
        const logger = makeLogger();
        const node = makeElement("button");
        applyViewModifiers(node, { id: 1, type: "Button" }, { tint: value }, { logger });
        assert.ok(logger.warned("Unknown color"), value);
        assert.ok(!node.classList.contains("aui-tinted"), value);
    }
});

test("setElementProperty changes and clears the tint", () => {
    const logger = makeLogger();
    const node = makeElement("button");
    assert.equal(applyElementProperty(node, "tint", "orange", logger), true);
    assert.equal(node.style.getPropertyValue("--aui-color-accent"), "var(--aui-color-orange)");
    assert.ok(node.classList.contains("aui-tinted"));
    applyElementProperty(node, "tint", null, logger);
    for (const name of VARIABLES) assert.equal(node.style.getPropertyValue(name), "", name);
    assert.ok(!node.classList.contains("aui-tinted"));
});

test("on a phone a tinted bordered capsule is the tint at 18%, a destructive or disabled one stays gray", () => {
    const start = css.indexOf("\n:where(.aui-size-compact) {\n    .aui-button:is(.aui-button-default, .aui-button-automatic, .aui-button-borderless, .aui-button-plain)");
    const rule = css.indexOf("    :is(.aui-tinted, .aui-tinted *).aui-button.aui-button-bordered:not(.aui-button-default, .aui-button-destructive, .aui-sharelink-default, :disabled, .aui-link-disabled) {\n        background: color-mix(in srgb, var(--aui-color-accent) 18%, transparent);\n    }");
    assert.ok(start > 0 && rule > start, "the rule is in the phone Button block");
    assert.ok(rule < css.indexOf("\n}\n", start), "and inside it");
});

test("on a phone a switch is green when on, or the tint under one", () => {
    assert.ok(css.includes("    .aui-toggle-switch input:checked ~ .aui-toggle-visual { background: var(--aui-color-green); }\n    :is(.aui-tinted, .aui-tinted *).aui-toggle-switch input:checked ~ .aui-toggle-visual { background: var(--aui-color-accent); }"));
});

test("a selected List or Table row on a desktop keeps the page accent under a tint, as macOS selects in the system accent", () => {
    const theme = css;
    // Taken at the root, so a tint that sets --aui-color-accent on a view around the List does not reach it.
    assert.match(theme, /:root \{[^}]*--aui-selection-accent: var\(--aui-color-accent\);/);
    assert.match(theme, /\.aui-list-row-selected \{ background: var\(--aui-selection-accent\);/);
    assert.match(theme, /\.aui-table-row-selected td \{ background: var\(--aui-selection-accent\);/);
    assert.match(theme, /\.aui-table-stackable \.aui-table-row-selected \{ background: var\(--aui-selection-accent\); \}/);
    assert.ok(!TINT_VARIABLES.includes("--aui-selection-accent"), "a tint does not set it");
});
