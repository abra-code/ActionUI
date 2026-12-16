// Tests for a DisclosureGroup on a phone (ModifierResolver.placePhoneFormRows, theme.css), as iOS 26 lays it out
// (measured: disclosure-vstack-children, disclosure-form-children, disclosure-form-spacer): a 28-tall title row with a
// trailing chevron, and in a Form the title and each child a row of its own, at least 52 tall, the children 20 in.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => { installDom(); });

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx);
}

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

test("in a Form, each child of a DisclosureGroup gets the margins of a 52-tall row", () => {
    const form = build({ type: "Form", id: 1, children: [{ type: "DisclosureGroup", id: 2, properties: { title: "Group", isExpanded: true }, children: [
        { type: "Color", id: 3, properties: { color: "red", frame: { width: 50, height: 20 } } },
        { type: "Spacer", id: 4 },
        { type: "Text", id: 5, properties: { text: "Detail" } }] }] });
    const group = form.children[0];
    const content = [...group.children].find((child) => child.classList.contains("aui-disclosure-content"));
    const pad = (node) => node.style.getPropertyValue("--aui-form-row-pad");
    assert.equal(pad(content.children[0]), "16px", "(52 - 20) / 2");
    assert.equal(pad(content.children[1]), "", "a Spacer has a minimum height instead");
    assert.equal(pad(content.children[2]), "");
});

test("a nested DisclosureGroup is rows too, one in a row's stack is not", () => {
    const form = build({ type: "Form", id: 1, children: [
        { type: "DisclosureGroup", id: 2, properties: { title: "Outer", isExpanded: true }, children: [
            { type: "DisclosureGroup", id: 3, properties: { title: "Inner", isExpanded: true }, children: [
                { type: "Color", id: 4, properties: { color: "red", frame: { width: 50, height: 20 } } }] }] },
        { type: "VStack", id: 5, children: [
            { type: "Text", id: 6, properties: { text: "Head" } },
            { type: "DisclosureGroup", id: 7, properties: { title: "Stacked", isExpanded: true }, children: [
                { type: "Color", id: 8, properties: { color: "red", frame: { width: 50, height: 20 } } }] }] }] });
    const content = (group) => [...group.children].find((child) => child.classList.contains("aui-disclosure-content"));
    const outer = form.children[0];
    const inner = content(outer).children[0];
    assert.ok(outer.classList.contains("aui-form-disclosure"));
    assert.ok(inner.classList.contains("aui-form-disclosure"));
    assert.equal(content(inner).children[0].style.getPropertyValue("--aui-form-row-pad"), "16px", "a row of its own, 52 tall");
    const stacked = form.children[1].children[1];
    assert.ok(stacked.classList.contains("aui-disclosure"));
    assert.ok(!stacked.classList.contains("aui-form-disclosure"));
    assert.equal(content(stacked).children[0].style.getPropertyValue("--aui-form-row-pad"), "");
});

test("the phone rules: a 28-tall title row with a trailing chevron; in a Form, rows of their own 20 in", () => {
    const start = css.indexOf("/* On a phone the title row is 28 tall");
    assert.ok(start > 0);
    const title = css.slice(start, css.indexOf("\n}\n", start));
    assert.match(title, /min-height: 28\.33px;\n        line-height: 28\.33px;/);
    assert.match(title, /\.aui-disclosure-title::-webkit-details-marker \{ display: none; \}/);
    assert.match(title, /\.aui-disclosure\[open\] > \.aui-disclosure-title::after \{ transform: rotate\(45deg\); \}/);
    assert.match(css, /:is\(\.aui-form, \.aui-list\) \.aui-form-disclosure > \.aui-disclosure-title\.aui-disclosure-title \{ min-height: 0; line-height: 20px; padding-block: 16px; \}/);
    assert.match(css, /:is\(\.aui-form, \.aui-list\) \.aui-form-disclosure > \.aui-disclosure-content\.aui-disclosure-content \{ gap: 0; align-items: flex-start; padding-inline-start: 20px; \}/);
    assert.match(css, /:is\(\.aui-form, \.aui-list\) \.aui-form-disclosure > \.aui-disclosure-content > \* \{ margin-block: var\(--aui-form-row-pad, 15px\); \}/);
});

// Outside a List or a Form iOS 27.2 draws the title in the accent color and a smaller chevron in the label color (the
// DisclosureGroup demo); in a List or a Form both stay the label color.
test("on a phone outside a List or a Form the title is accent and the chevron is the label color", () => {
    const start = css.indexOf("/* On a phone the title row is 28 tall");
    const title = css.slice(start, css.indexOf("\n}\n", start));
    assert.match(title, /border-right: 2px solid var\(--aui-color-primary\);\n\s+border-bottom: 2px solid var\(--aui-color-primary\);/);
    assert.match(title, /\.aui-disclosure:not\(\.aui-form \*, \.aui-list \*\) > \.aui-disclosure-title \{\n\s+color: var\(--aui-color-accent\);\n\s+&::after \{ width: 6\.5px; height: 6\.5px; margin-inline-end: 2px; \}\n\s+\}/);
    assert.match(title, /\.aui-disclosure\[open\]:not\(\.aui-form \*, \.aui-list \*\) > \.aui-disclosure-title::after \{ transform: translateY\(-1\.5px\) rotate\(45deg\); \}/);
    assert.match(title, /:is\(\.aui-form, \.aui-list\) \.aui-form-disclosure > \.aui-disclosure-title::after \{ border-color: currentColor; \}/);
});
