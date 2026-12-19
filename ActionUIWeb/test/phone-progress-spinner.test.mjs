// Tests for a ProgressView with no value on a phone: as on iOS 27.2 (the ProgressView demo in the test app), it is the
// activity indicator, its title below it; a value shows the bar. The desktop and the linear style keep the bar.

import { test, before, beforeEach, afterEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, setSizeClass;

before(async () => {
    installDom();
    ({ setSizeClass } = await import("../src/ActionUI.js")); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => { installDom(); setSizeClass(null); });
afterEach(() => setSizeClass(null));

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return { view: buildElementView(element, ctx), model };
}

const spinnerOf = (view) => view.children.find((child) => child.classList.contains("aui-progress-spinner"));

test("on a phone a titled ProgressView with no value is a spinner over its title", () => {
    setSizeClass("compact");
    const { view } = build({ type: "ProgressView", id: 1, properties: { title: "Loading" } });
    assert.ok(view.classList.contains("aui-progress"));
    assert.ok(view.classList.contains("aui-progress-spinning"));
    assert.ok(view.classList.contains("aui-progress-indeterminate"));
    const spinner = view.children[0];
    assert.ok(spinner.classList.contains("aui-progress-spinner"), "the spinner comes first");
    assert.equal(spinner.getAttribute("aria-hidden"), "true");
    assert.equal(spinner.children.length, 8);
    assert.equal(view.children[1].textContent, "Loading");
    assert.equal(view.children[2].tagName, "PROGRESS", "the bar stays for assistive technology");
});

test("on a phone a value set later shows the bar, and no value the spinner again", () => {
    setSizeClass("compact");
    const { view, model } = build({ type: "ProgressView", id: 1 });
    assert.ok(spinnerOf(view), "an untitled one is wrapped too");
    assert.ok(view.classList.contains("aui-progress-indeterminate"));
    model.setElementValue(1, 0, 0.5);
    assert.ok(!view.classList.contains("aui-progress-indeterminate"));
    model.setElementValue(1, 0, null);
    assert.ok(view.classList.contains("aui-progress-indeterminate"));
});

test("on a phone the circular style spins with a value too, as on iOS 27.2, and the bar keeps the value", () => {
    setSizeClass("compact");
    const { view, model } = build({ type: "ProgressView", id: 1, properties: { value: 0.5, progressViewStyle: "circular" } });
    assert.ok(spinnerOf(view));
    assert.ok(view.classList.contains("aui-progress-indeterminate"));
    model.setElementValue(1, 0, 0.8);
    assert.ok(view.classList.contains("aui-progress-indeterminate"), "a later value keeps it spinning");
    const bar = view.children.find((child) => child.tagName === "PROGRESS");
    assert.equal(bar.value, 0.8);
    // The automatic style still shows the bar for a value.
    const automatic = build({ type: "ProgressView", id: 2, properties: { value: 0.5 } }).view;
    assert.ok(!automatic.classList.contains("aui-progress-indeterminate"));
});

test("on a phone a hidden title names the bar under a spinner", () => {
    setSizeClass("compact");
    const { view } = build({ type: "ProgressView", id: 1, properties: { title: "Loading", labelsHidden: true } });
    const bar = view.tagName === "PROGRESS" ? view : view.children.find((child) => child.tagName === "PROGRESS");
    if (view.tagName !== "PROGRESS") {
        assert.ok(!view.children.some((child) => child.classList.contains("aui-progress-title")), "no title shown");
    }
    assert.equal(bar.getAttribute("aria-label"), "Loading");
});

test("the desktop and the linear style keep the bar with no spinner", () => {
    const desktop = build({ type: "ProgressView", id: 1, properties: { title: "Loading" } }).view;
    assert.ok(!spinnerOf(desktop));
    assert.equal(build({ type: "ProgressView", id: 2 }).view.tagName, "PROGRESS");
    setSizeClass("compact");
    const linear = build({ type: "ProgressView", id: 3, properties: { title: "Loading", progressViewStyle: "linear" } }).view;
    assert.ok(!spinnerOf(linear));
    assert.ok(!linear.classList.contains("aui-progress-spinning"));
});

test("the spinner is 20 points of 8 spokes turning a spoke at a time", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    assert.match(css, /\n\.aui-progress-spinner \{ display: none; \}\n/);
    // An untitled one given a value later fills the width, as the bare bar did (measured in WebKit: 0 wide without it).
    assert.match(css, /\n\.aui-progress-spinning:not\(\.aui-progress-indeterminate, :has\(> \.aui-progress-title\)\) \{ width: 100%; \}\n/);
    assert.match(css, /\n\.aui-progress-spinning\.aui-progress-indeterminate \{[^]*?width: 20px;\n\s+height: 20px;[^]*?animation: aui-progress-spin 1s steps\(8\) infinite;/);
    assert.match(css, /@keyframes aui-progress-spin \{ to \{ transform: rotate\(360deg\); \} \}/);
    assert.match(css, /--aui-spinner-ink: rgb\(60, 60, 67\);/);
    assert.match(css, /--aui-spinner-ink: rgb\(235, 235, 245\);/);
});

// A phone bar with a value is the iOS bar (iOS 27.2, the ProgressView demo): 4 tall, round ends, accent over systemFill.
test("on a phone a bar with a value is 4 tall with round ends, accent over the systemFill track", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    const at = css.indexOf(":where(.aui-size-compact) .aui-progress-bar:not(:indeterminate) {");
    assert.ok(at > 0);
    const block = css.slice(at, css.indexOf("\n}\n", at));
    assert.match(block, /appearance: none;\n\s+height: 4px;\n\s+border: none;\n\s+border-radius: 2px;\n\s+background: var\(--aui-fill\);/);
    assert.match(block, /&::-webkit-progress-bar \{ background: transparent; border-radius: 2px; \}/);
    assert.match(block, /&::-webkit-progress-value \{ background: var\(--aui-color-accent\); border-radius: 2px; \}/);
    assert.match(block, /&::-moz-progress-bar \{ background: var\(--aui-color-accent\); border-radius: 2px; \}/);
    assert.match(block, /\.aui-progress-title \+ & \{ margin-top: -1px; \}/);
});
