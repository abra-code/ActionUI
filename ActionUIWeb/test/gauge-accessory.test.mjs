// Tests for the accessory Gauge styles (Gauge.js, theme.css), drawn as SwiftUI draws them on macOS 27 and iOS 27.2
// (measured: Gauge.accessoryProbe on the iPhone 18 Pro simulator and in the macOS preview).

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => installDom());

const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return { view: buildElementView(element, ctx), model };
}

// Every descendant whose class attribute (SVG) or className (HTML) names [name].
function find(node, name) {
    const out = [];
    const walk = (n) => {
        for (const child of n.children ?? []) {
            const classes = String(child.getAttribute?.("class") || child.className || "").split(/\s+/);
            if (classes.includes(name)) out.push(child);
            walk(child);
        }
    };
    walk(node);
    return out;
}

test("accessoryCircular is an open arc of three quarters with a knob at the value and the title in the gap", () => {
    const { view, model } = build({ type: "Gauge", id: 1, properties: { style: "accessoryCircular", value: 0.5, title: "50%" } });
    assert.ok(view.classList.contains("aui-gauge-circular") && view.classList.contains("aui-gauge-accessory"));
    assert.equal(view.getAttribute("role"), "meter");
    const [arc] = find(view, "aui-gauge-arc");
    // From the bottom left to the bottom right through the top, radius 26.25 around 29, 29.
    assert.equal(arc.getAttribute("d"), "M 10.438 47.562 A 26.25 26.25 0 1 1 47.562 47.562");
    const knobs = [...find(view, "aui-gauge-knob"), ...find(view, "aui-gauge-knob-cut")];
    assert.equal(knobs.length, 3, "the desktop knob, the phone knob and the cut around it");
    for (const knob of knobs) assert.deepEqual([knob.getAttribute("cx"), knob.getAttribute("cy")], ["29.000", "2.750"], "at the top");
    const [text] = find(view, "aui-gauge-ring-title");
    assert.equal(text.textContent, "50%");
    assert.deepEqual([text.getAttribute("x"), text.getAttribute("y")], ["29", "51.75"]);
    model.bindings.get(1).setValue(0);
    assert.deepEqual([knobs[0].getAttribute("cx"), knobs[0].getAttribute("cy")], ["10.438", "47.562"], "at the start");
    assert.equal(view.style.getPropertyValue("--aui-gauge-fill"), "0");
});

test("accessoryCircularCapacity fills a ring clockwise from the top and draws no fill when empty", () => {
    const { view, model } = build({ type: "Gauge", id: 1, properties: { style: "accessoryCircularCapacity", value: 0.75, title: "3/4" } });
    const [fill] = find(view, "aui-gauge-fill");
    assert.equal(fill.getAttribute("transform"), "rotate(-90 29 29)");
    assert.equal(fill.getAttribute("stroke-dasharray"), "75.000 100");
    assert.equal(find(view, "aui-gauge-track").length, 1);
    assert.equal(find(view, "aui-gauge-capacity-title")[0].children[0].textContent, "3/4");
    model.bindings.get(1).setValue(0);
    assert.equal(fill.style.visibility, "hidden");
    model.bindings.get(1).setValue(2);
    assert.equal(fill.getAttribute("stroke-dasharray"), "100.000 100", "clamped to the range");
    assert.equal(fill.style.visibility, "");
});

test("accessoryLinear is a bar and a knob, its title hidden", () => {
    const { view } = build({ type: "Gauge", id: 1, properties: { style: "accessoryLinear", value: 0.3, title: "Level" } });
    assert.ok(view.classList.contains("aui-gauge-linear"));
    assert.deepEqual(view.children.map((child) => child.className), ["aui-gauge-linear-bar", "aui-gauge-linear-knob"]);
    assert.equal(view.style.getPropertyValue("--aui-gauge-fill"), "0.3");
    assert.equal(view.getAttribute("aria-label"), "Level");
});

test("accessoryLinearCapacity shows its title over a bar", () => {
    const { view } = build({ type: "Gauge", id: 1, properties: { style: "accessoryLinearCapacity", value: 0.5, title: "Battery" } });
    assert.deepEqual(view.children.map((child) => child.className), ["aui-gauge-title", "aui-gauge-capacity-bar"]);
    assert.equal(view.children[0].textContent, "Battery");
    const bare = build({ type: "Gauge", id: 2, properties: { style: "accessoryLinearCapacity", value: 0.5 } }).view;
    assert.deepEqual(bare.children.map((child) => child.className), ["aui-gauge-capacity-bar"]);
});

test("the accessory styles draw in the primary color, or the tint, never the foregroundStyle", () => {
    assert.ok(css.includes(".aui-gauge-accessory { --aui-gauge-color: var(--aui-color-primary); }"));
    assert.ok(css.includes(":is(.aui-tinted, .aui-tinted *).aui-gauge-accessory { --aui-gauge-color: var(--aui-color-accent); }"));
    assert.ok(css.includes(".aui-gauge-ring-title { font-size: 11px; font-weight: 500; fill: var(--aui-color-primary); }"));
    assert.ok(!/\.aui-gauge-(arc|fill|track|knob)[^{]*\{[^}]*currentColor/.test(css));
});

test("on a phone the knob is as wide as the stroke with a gap cut around it; on a desktop it is larger and outlined", () => {
    assert.ok(css.includes(".aui-gauge-knob-desktop { stroke: #000000; stroke-width: 1.5px; }"));
    assert.ok(css.includes(".aui-gauge-knob-phone, .aui-gauge-knob-cut { display: none; }"));
    const phone = css.slice(css.indexOf(":where(.aui-size-compact) {\n    .aui-gauge-track"));
    assert.match(phone, /^:where\(\.aui-size-compact\) \{\n {4}\.aui-gauge-track \{ stroke: color-mix\(in srgb, var\(--aui-gauge-color\) 39%, transparent\); \}\n {4}\.aui-gauge-knob-desktop \{ display: none; \}\n {4}\.aui-gauge-knob-phone, \.aui-gauge-knob-cut \{ display: inline; \}/);
    assert.match(phone, /mask: radial-gradient\(circle at var\(--aui-gauge-knob-x\) 50%, transparent 7\.75px, #000000 8\.25px\);/);
});

test("the circular root sets no color, so the capacity title takes a foregroundStyle set on a view around the Gauge", () => {
    const block = css.slice(css.indexOf("\n.aui-gauge-circular {"), css.indexOf("\n.aui-gauge-ring {"));
    assert.ok(block.length > 0);
    assert.doesNotMatch(block, /^\s*color:/m);
});

test("in a right-to-left layout the accessoryLinear knob runs from the right, as the capacity bar fills", () => {
    assert.ok(css.includes("&:dir(rtl) { --aui-gauge-knob-x: calc(100% - 4px - var(--aui-gauge-fill, 0) * (100% - 8px)); }"));
});
