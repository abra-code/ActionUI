// Tests for a Stepper on a phone (theme.css), as iOS 27.2 draws one (measured on the iPhone 18 Pro simulator): a gray
// capsule 94 x 32 split into two halves 47 wide by a line 1 wide and 24 tall, with a minus and a plus 12.67 across and
// 1.33 thick in the text color. The desktop keeps its small joined buttons.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

function phoneRules() {
    const start = css.indexOf("/* Phone: the iOS stepper");
    assert.ok(start > 0, "the phone Stepper rules");
    return css.slice(start, css.indexOf("\n}\n", start));
}

test("on a phone a Stepper is a gray capsule of two halves 47 x 32 with a line between them", () => {
    const rules = phoneRules();
    assert.match(rules, /\.aui-stepper-controls \{ position: relative; border-radius: 16px; background: var\(--aui-stepper-fill\); \}/);
    assert.match(rules, /\.aui-stepper-controls::after \{[^}]*top: 4px;\n\s+bottom: 4px;\n\s+left: calc\(50% - 0\.5px\);\n\s+width: 1px;\n\s+background: var\(--aui-stepper-divider\);/);
    assert.match(rules, /\.aui-stepper-button \{[^}]*width: 47px;\n\s+height: 32px;\n\s+border: none;/);
    assert.match(rules, /:is\(\.aui-form, \.aui-list-row\) \.aui-stepper-controls \{ margin-block: -5px; \}/, "a row stays 52 tall");
});

test("on a phone the Stepper glyphs are bars in the text color and the button text is hidden", () => {
    const rules = phoneRules();
    assert.match(rules, /--aui-stepper-bar: linear-gradient\(var\(--aui-color-primary\), var\(--aui-color-primary\)\);/);
    assert.match(rules, /color: transparent;\n\s+background: var\(--aui-stepper-bar\) center \/ 12\.67px 1\.33px no-repeat;/);
    assert.match(rules, /\.aui-stepper-increment \{[^}]*background: var\(--aui-stepper-bar\) center \/ 12\.67px 1\.33px no-repeat, var\(--aui-stepper-bar\) center \/ 1\.33px 12\.67px no-repeat;/);
});

test("on a phone the glyph of a Stepper half at its bound takes the color of the line", () => {
    assert.match(phoneRules(), /\.aui-stepper-button:disabled \{\n\s+--aui-stepper-bar: linear-gradient\(var\(--aui-stepper-divider\), var\(--aui-stepper-divider\)\);\n\s+opacity: 1;/);
});

test("the phone Stepper rules follow the desktop rules and the colors are measured in both modes", () => {
    assert.ok(css.indexOf(".aui-stepper-button:disabled { opacity: 0.4; cursor: default; }") < css.indexOf("/* Phone: the iOS stepper"));
    assert.match(css, /--aui-stepper-fill: #eeeeef; --aui-stepper-divider: #b9b9bc;/);
    assert.match(css, /--aui-stepper-fill: #121213; --aui-stepper-divider: #535356;/);
});

test("in forced colors each phone Stepper half has the button edge, and the plus half has no start edge", () => {
    const block = css.match(/@media \(forced-colors: active\) \{\n {4}:where\(\.aui-size-compact\) \.aui-stepper-button \{[^}]*\}\n[^}]*\}\n\}/)?.[0];
    assert.ok(block, "a forced-colors block for the phone Stepper");
    assert.match(block, /\.aui-stepper-button \{ border: 1px solid ButtonBorder; \}/);
    assert.match(block, /\.aui-stepper-increment \{ border-inline-start: none; \}/);
});
