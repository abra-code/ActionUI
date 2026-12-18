// Tests for a disabled Link (ModifierResolver.js, Link.js, theme.css): an anchor has no disabled state, so a disabled
// Link is marked (aria-disabled and a class), taken out of the tab order and ignores a click; theme.css draws it as
// macOS 27 and iOS 27.2 do (Button.disabledLinkProbe): faded on a desktop, gray on a phone, and as a disabled Button
// when it has a buttonStyle.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, syncDisabledControls;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
    ({ syncDisabledControls } = await import("../src/Common/ModifierResolver.js"));
});
beforeEach(() => installDom());

const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");

function buildLink(properties) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject({ type: "Link", id: 1, properties: { title: "Link", url: "https://example.com", ...properties } }, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx);
}

test("a disabled Link is marked, out of the tab order, and enabled again gets its tab order back", () => {
    const link = buildLink({ disabled: true });
    assert.equal(link.getAttribute("aria-disabled"), "true");
    assert.ok(link.classList.contains("aui-link-disabled"));
    assert.equal(link.getAttribute("tabindex"), "-1");
    // Enabled again as the disabled applier does it: the class off, then the controls.
    link.classList.remove("aui-disabled");
    syncDisabledControls(link, false);
    assert.ok(!link.getAttribute("aria-disabled"), "no longer marked");
    assert.ok(!link.classList.contains("aui-link-disabled"));
    assert.ok(!link.getAttribute("tabindex"), "the link had no tab index of its own");
    const enabled = buildLink({});
    assert.ok(!enabled.classList.contains("aui-link-disabled") && !enabled.getAttribute("aria-disabled"));
});

test("a click on a disabled Link opens nothing, and on an enabled one goes on", () => {
    const link = buildLink({ disabled: true });
    let prevented = false;
    let stopped = false;
    link.fire("click", { preventDefault: () => { prevented = true; }, stopImmediatePropagation: () => { stopped = true; } });
    assert.ok(prevented && stopped, "the click is dropped");
    link.classList.remove("aui-disabled");
    syncDisabledControls(link, false);
    prevented = false;
    link.fire("click", { preventDefault: () => { prevented = true; } });
    assert.ok(!prevented, "an enabled link opens its url");
});

test("the theme draws a disabled Link faded on a desktop, gray on a phone, and a styled one as a disabled Button", () => {
    assert.ok(css.includes(".aui-link.aui-link-disabled:where(:not(.aui-button)) { opacity: 0.5; cursor: default; text-decoration: none; }"));
    assert.ok(css.includes(":where(.aui-size-compact) .aui-link.aui-link-disabled:where(:not(.aui-button)) { opacity: 1; color: var(--aui-bordered-disabled-title); }"));
    assert.ok(css.includes(".aui-button:is(:disabled, .aui-link-disabled) { opacity: 0.4; cursor: default; }"));
    assert.ok(css.includes(".aui-button.aui-button-bordered:not(.aui-button-default, .aui-sharelink-default):is(:disabled, .aui-link-disabled) { opacity: 1;"));
    assert.ok(css.includes(".aui-button.aui-button-borderedProminent:not(.aui-button-default, .aui-sharelink-default):is(:disabled, .aui-link-disabled) {"));
});
