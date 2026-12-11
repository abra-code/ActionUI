// Sheets, alerts, popovers and menus follow the system's dark mode as the window does: they used colors defined
// nowhere (a sheet stayed white behind the dark mode's light text) or the browser's popover text color (black on a
// dark panel). Measured in WebKit with a dark appearance; light mode is unchanged.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
const rule = (selector) => {
    const start = css.indexOf(`\n${selector} {`);
    assert.ok(start >= 0, `${selector} has a rule`);
    return css.slice(start, css.indexOf("\n}", start));
};

test("every color variable the theme uses is defined", () => {
    const defined = new Set([...css.matchAll(/(--aui-[a-z0-9-]+)\s*:/g)].map((m) => m[1]));
    const used = new Set([...css.matchAll(/var\((--aui-color-[a-z0-9-]+)/g)].map((m) => m[1]));
    const missing = [...used].filter((name) => !defined.has(name));
    assert.deepEqual(missing, []);
});

test("sheets and alerts take the theme's background, and panels the window's text color", () => {
    assert.match(rule(".aui-modal"), /background: var\(--aui-background\);/);
    assert.match(rule(".aui-dialog"), /background: var\(--aui-background\);/);
    assert.match(rule(".aui-popover-panel"), /color: var\(--aui-color-primary\);/);
    assert.match(rule(".aui-menu-items"), /color: var\(--aui-color-primary\);/);
});

test("the window, its overlay layer and the app shell, not the host page, follow the system's color scheme", () => {
    assert.match(rule(".aui-window"), /color-scheme: light dark;/);
    assert.match(rule(".aui-window-overlays"), /color-scheme: light dark;/);
    assert.match(rule(".aui-app-shell"), /color-scheme: light dark;/);
    assert.equal((css.match(/\n\s*color-scheme:/g) ?? []).length, 3, "nowhere else (not :root, html or body)");
});
