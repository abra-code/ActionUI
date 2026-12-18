// Tests for a disabled Button drawn as its title on a phone (theme.css): iOS 27.2 grays its title instead of fading it,
// in a stack and as a List or Form row alike, and draws a plain one at half (Button.disabledDefaultProbe).

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");

function phoneBlockAt(index) {
    const start = css.lastIndexOf("\n:where(.aui-size-compact) {\n", index);
    assert.ok(start >= 0, "inside a phone block");
    const end = css.indexOf("\n}\n", start);
    assert.ok(index < end, "inside the same phone block");
}

test("on a phone a disabled Button drawn as its title has a gray title, at full opacity", () => {
    const rule = "    .aui-button:is(.aui-button-default, .aui-button-automatic, .aui-button-borderless):is(:disabled, .aui-link-disabled) { opacity: 1; color: var(--aui-bordered-disabled-title); }";
    const at = css.indexOf(rule);
    assert.ok(at > 0);
    phoneBlockAt(at);
});

test("on a phone a disabled plain Button is its title at half", () => {
    const at = css.indexOf("    .aui-button.aui-button-plain:is(:disabled, .aui-link-disabled) { opacity: 0.5; }");
    assert.ok(at > 0);
    phoneBlockAt(at);
});
