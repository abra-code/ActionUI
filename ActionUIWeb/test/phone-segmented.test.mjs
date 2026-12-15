// Tests for a segmented Picker on a phone (theme.css), as iOS 27.2 draws one (measured on the iPhone 18 Pro simulator):
// a gray capsule 32 tall, the selected segment a white capsule 2 inside it, the titles 13 in the text color. The
// desktop keeps its joined bar with the selected segment in the accent color.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

function phoneRules() {
    const start = css.indexOf(":where(.aui-size-compact) .aui-picker-segmented {");
    assert.ok(start > 0, "the phone segmented rules");
    return css.slice(start, css.indexOf("\n}\n", start));
}

test("on a phone a segmented Picker is a gray capsule 32 tall with 13-point titles", () => {
    const rules = phoneRules();
    // Border-box, so the padding stays inside the 32 also where the parent is content-box (the top bar).
    assert.match(rules, /\{\n {4}box-sizing: border-box;/);
    assert.match(rules, /min-height: 32px;\n {4}margin-bottom: -1px;\n {4}padding: 2px;\n {4}border: none;\n {4}border-radius: 16px;\n {4}background: var\(--aui-fill-tertiary\);\n {4}font-size: 13px;/);
});

test("on a phone the selected segment is a capsule 2 inside the track, its title in the text color", () => {
    const rules = phoneRules();
    assert.match(rules, /& \.aui-segment \{\n {8}min-height: 28px;\n {8}padding: 0 12px;\n {8}border-left: none;\n {8}border-radius: 14px;/);
    assert.match(rules, /& \.aui-segment:has\(> input:checked\) \{ background: var\(--aui-segment-selected\); color: var\(--aui-color-primary\); \}/);
    // The token the macOS TabView uses too: white in light mode, gray in dark mode, a darker gray on a phone (iOS 27.2: 90).
    assert.deepEqual(css.match(/--aui-segment-selected: [^;]*;/g), ["--aui-segment-selected: #ffffff;", "--aui-segment-selected: #636366;", "--aui-segment-selected: #5a5a5f;"]);
    assert.ok(css.includes("@media (prefers-color-scheme: dark) {\n    :where(.aui-size-compact) { --aui-segment-selected: #5a5a5f; }\n}"), "the phone value, in dark mode");
});

test("on a phone a disabled segmented Picker is drawn at half", () => {
    assert.match(phoneRules(), /&:is\(\.aui-disabled, \.aui-disabled-inherited, :has\(input:disabled\)\) \{ opacity: 0\.5; \}/);
});

test("the phone rules come after the desktop rules they replace, so they win at the same specificity", () => {
    const desktop = css.indexOf(".aui-picker-segmented .aui-segment:has(> input:checked) { background: var(--aui-color-accent); color: #fff; }");
    assert.ok(desktop > 0 && desktop < css.indexOf(":where(.aui-size-compact) .aui-picker-segmented {"));
});
