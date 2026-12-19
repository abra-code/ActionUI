// Tests for a Slider on a phone (Slider.js, theme.css), as iOS 27.2 draws one (measured on the iPhone 18 Pro
// simulator): 31 tall, a track 6 thick in the accent color up to the knob and gray after it, a white capsule knob
// 37 x 24, and all of it at half when disabled. Slider.js keeps the position as a fraction for the filled part.

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeElement, makeLogger } from "./dom-stub.mjs";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
let Window, Application;

before(async () => {
    installDom();
    ({ Window, Application } = await import("../src/ActionUI.js"));
});

function present(properties) {
    const app = new Application({ name: "T" });
    const win = Window.fromJSON({ type: "VStack", children: [{ type: "Slider", id: 3, properties }] }, undefined, makeLogger());
    const container = makeElement();
    app.presentWindow(win, container);
    const input = container.querySelectorAll(".aui-slider")[0];
    assert.ok(input, "the slider input");
    return { win, input };
}

test("a Slider keeps its position as a fraction of its range", () => {
    const { win, input } = present({ value: 2.5, range: { min: 0, max: 10 } });
    assert.equal(input.style.getPropertyValue("--aui-slider-fraction"), "0.25", "when built");
    win.setDouble(3, 0, 7.5);
    assert.equal(input.style.getPropertyValue("--aui-slider-fraction"), "0.75", "when the host sets the value");
    input.value = "10";
    input.fire("input", {});
    assert.equal(input.style.getPropertyValue("--aui-slider-fraction"), "1", "when the user drags");
});

test("a Slider with an empty range shows no filled part", () => {
    const { input } = present({ value: 3, range: { min: 3, max: 3 } });
    assert.equal(input.style.getPropertyValue("--aui-slider-fraction"), "0");
});

test("on a phone a Slider is 31 tall with a 6-point track and a 37 x 24 capsule knob", () => {
    const start = css.indexOf("/* Phone: the iOS slider");
    assert.ok(start > 0);
    const block = css.slice(css.indexOf(":where(.aui-size-compact) {\n    .aui-slider {", start), css.indexOf("\n}\n", css.indexOf(":where(.aui-size-compact) {\n    .aui-slider {", start)));
    assert.match(block, /--aui-slider-to: calc\(18\.5px \+ var\(--aui-slider-fraction, 0\) \* \(100% - 37px\)\);/, "the fill ends at the knob center");
    assert.match(block, /appearance: none;\n\s+height: 31px;/);
    assert.match(block, /\.aui-slider:disabled \{ opacity: 0\.5; \}/);
    assert.match(block, /:is\(\.aui-form, \.aui-list-row\) \.aui-slider \{ margin-block: -4\.5px; \}/, "a row stays 52 tall");
    assert.match(block, /::-webkit-slider-runnable-track \{\n\s+height: 6px;\n\s+border-radius: 3px;/);
    assert.match(block, /:dir\(rtl\)::-webkit-slider-runnable-track \{\n\s+background: linear-gradient\(to left,/);
    assert.match(block, /::-webkit-slider-thumb \{[^}]*width: 37px;\n\s+height: 24px;\n\s+margin-top: -9px;\n\s+border-radius: 12px;\n\s+background: #ffffff;/);
    assert.match(css, /:where\(\.aui-size-compact\) \{ --aui-slider-track: #e6e6e6; \}/);
    assert.match(css, /:where\(\.aui-size-compact\) \{ --aui-slider-track: #191919; \}/);
});

test("on a phone the keyboard focus ring goes around the knob, not the whole row", () => {
    const start = css.indexOf(":where(.aui-size-compact) {\n    .aui-slider {");
    const block = css.slice(start, css.indexOf("\n}\n", start));
    assert.match(block, /\.aui-slider:focus-visible \{ box-shadow: none; \}/);
    assert.match(block, /\.aui-slider:focus-visible::-webkit-slider-thumb \{ box-shadow: [^}]*var\(--aui-focus-ring\); \}/);
    assert.match(block, /\.aui-slider:focus-visible::-moz-range-thumb \{ box-shadow: [^}]*var\(--aui-focus-ring\); \}/);
    assert.match(css, /\n\.aui-slider:focus-visible \{ outline: none; box-shadow: var\(--aui-focus-ring\); border-radius: 4px; \}/, "the desktop ring stays");
});
