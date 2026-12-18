// Tests for a bordered Button on a phone (theme.css), as iOS 27.2 draws one (measured on the iPhone 18 Pro simulator):
// a gray capsule, the iOS secondary fill, with the title in the accent color, or red for a destructive one; disabled,
// the capsule stays and only the title turns gray. The desktop keeps its own look.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

test("on a phone a bordered Button is a gray capsule, a destructive one too", () => {
    assert.ok(css.includes("    .aui-button.aui-button-bordered:not(.aui-button-default, .aui-sharelink-default) { background: var(--aui-fill-secondary); }"));
    assert.ok(css.includes("    .aui-button.aui-button-bordered:not(.aui-button-default, .aui-button-destructive, .aui-sharelink-default) { color: var(--aui-color-accent); }"));
    assert.ok(!/aui-button-bordered[^{]*\{[^}]*color-mix\(in srgb, var\(--aui-color-(accent|red)\) 15%/.test(css), "no tinted capsule left");
});

test("on a phone a disabled bordered Button keeps its capsule and grays its title", () => {
    assert.ok(css.includes("    .aui-button.aui-button-bordered:not(.aui-button-default, .aui-sharelink-default):is(:disabled, .aui-link-disabled) { opacity: 1; color: var(--aui-bordered-disabled-title); }"));
    assert.match(css, /\n:where\(\.aui-size-compact\) \{ --aui-bordered-disabled-title: #c2c2c5;/);
    assert.match(css, /@media \(prefers-color-scheme: dark\) \{\n {4}:where\(\.aui-size-compact\) \{ --aui-bordered-disabled-title: #525257;/);
});

test("on a phone a disabled borderedProminent Button is drawn as a disabled bordered one", () => {
    assert.match(css, /\.aui-button\.aui-button-borderedProminent:not\(\.aui-button-default, \.aui-sharelink-default\):is\(:disabled, \.aui-link-disabled\) \{\n\s+opacity: 1;\n\s+border-color: transparent;\n\s+background: var\(--aui-fill-secondary\);\n\s+color: var\(--aui-bordered-disabled-title\);/);
});

test("the phone bordered rules are in the compact block", () => {
    const start = css.indexOf("/* Phone: Buttons as iOS draws them");
    const rule = css.indexOf("{ background: var(--aui-fill-secondary); }");
    assert.ok(start > 0 && rule > start);
    assert.ok(css.lastIndexOf(":where(.aui-size-compact) {", rule) > start, "inside the compact block after its comment");
});
