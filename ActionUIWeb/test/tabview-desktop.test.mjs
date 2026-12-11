// On desktop a TabView is macOS's segmented control of tab titles on the top edge of a gray box (measured on macOS 27:
// the control 24 tall from 1.5 above the TabView, segments of title plus 18 on each side, the box from 10 down, the
// tab's content 27 from the top and 3 from the sides and bottom). Compact width keeps the strip. The parity fixtures
// tabview-* check the frames; this checks the rules that draw the control and the box.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
const desktop = (() => {
    const start = css.indexOf("/* On desktop a TabView is macOS's");
    assert.ok(start >= 0, "the desktop TabView block");
    const media = css.indexOf("@media not (max-width: 480px) {", start);
    const end = css.indexOf("\n}\n", media);
    return css.slice(media, end);
})();
const rule = (selector) => {
    const at = desktop.indexOf(`${selector} {`);
    assert.ok(at >= 0, selector);
    return desktop.slice(at, desktop.indexOf("}", at));
};
const strip = ".aui-tabview:not(.aui-tabview-sidebar)";

test("the tab strip is a 24-tall segmented capsule centered on the box's top edge", () => {
    const bar = rule(`${strip} > .aui-tabbar`);
    // In the flow, so the TabView is at least as wide as the control; the margins put it 1.5 above the TabView's top and
    // the box 10 below it (24 - 1.5 - 12.5).
    for (const decl of ["align-self: center;", "margin: -1.5px 0 -12.5px;", "height: 24px;", "padding: 2px;", "border-bottom: none;"]) {
        assert.ok(bar.includes(decl), decl);
    }
});

test("segments are titles only, 18 to each side, the selected one in the segment color", () => {
    const tab = rule(`${strip} > .aui-tabbar > .aui-tab`);
    assert.match(tab, /height: 20px;/);
    assert.match(tab, /padding: 0 18px;/);
    assert.match(tab, /color: var\(--aui-color-primary\);/);
    assert.match(rule(`${strip} > .aui-tabbar > .aui-tab > .aui-tab-icon`), /display: none;/);
    assert.match(rule(`${strip} > .aui-tabbar > .aui-tab-selected`), /background: var\(--aui-segment-selected\);/);
});

test("a segment stays in the capsule on a coarse pointer, keeps its badge whole and shows the keyboard focus ring", () => {
    assert.match(rule(`${strip} > .aui-tabbar > .aui-tab`), /min-height: 0;/);
    assert.match(rule(`${strip} > .aui-tabbar > .aui-tab > .aui-tab-badge`), /flex-shrink: 0;/);
    assert.match(rule(`${strip} > .aui-tabbar > .aui-tab:focus-visible`), /box-shadow: var\(--aui-focus-ring\);/);
});

test("the box puts the tab's content 27 from the top and 3 from the sides and bottom", () => {
    const box = rule(`${strip} > .aui-tabview-content`);
    assert.match(box, /padding: 16px 2px 2px;/);
    assert.match(box, /border: 1px solid /);
});

test("the selected segment's color is white in light mode and lighter than the capsule in dark mode", () => {
    assert.match(css, /\n    --aui-segment-selected: #ffffff;/);
    assert.match(css, /\n        --aui-segment-selected: #636366;/);
});
