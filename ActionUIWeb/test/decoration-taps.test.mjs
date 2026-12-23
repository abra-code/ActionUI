// The layer of a view-valued overlay covers its element, but takes no taps where it has no visible content: a hidden
// overlay (an empty state over a list) blocked every tap on the element. Checked in Chrome; this pins the rules.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

test("decoration layers pass taps through, their content takes them, a disabled view keeps them out", () => {
    const layer = css.indexOf(".aui-deco { pointer-events: none; }");
    const content = css.indexOf(":where(.aui-deco > *) { pointer-events: auto; }");
    const disabled = css.indexOf(":where(.aui-disabled, .aui-disabled-inherited) :where(.aui-deco > *) { pointer-events: none; }");
    assert.ok(layer > 0 && content > layer && disabled > content, "the disabled rule comes last, with the same specificity");
});
