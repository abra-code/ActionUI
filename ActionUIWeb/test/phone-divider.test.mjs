// Tests for a Divider on a phone: as on iOS 27.2 (the Divider demo in the test app), a line in a stack is one device pixel
// thick in the translucent separator color, drawn over any background color the Divider has.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");

test("on a phone a Divider is drawn as an image in the separator color", () => {
    assert.match(css, /\n:where\(\.aui-size-compact\) \.aui-divider \{ background: linear-gradient\(var\(--aui-separator\), var\(--aui-separator\)\); \}\n/);
});

test("on a phone a stack Divider is one device pixel thick; elsewhere it stays 1 thick", () => {
    assert.match(css, /\n:where\(\.aui-size-compact\) \{ --aui-divider-thickness: 1px; \}\n/);
    assert.match(css, /\n@media \(min-resolution: 2dppx\) \{ :where\(\.aui-size-compact\) \{ --aui-divider-thickness: 0\.5px; \} \}\n/);
    assert.match(css, /\n@media \(min-resolution: 3dppx\) \{ :where\(\.aui-size-compact\) \{ --aui-divider-thickness: 0\.34px; \} \}\n/);
    assert.match(css, /\n\.aui-vstack > \.aui-divider, \.aui-vstack > \.aui-group > \.aui-divider \{ height: var\(--aui-divider-thickness, 1px\); \}\n/);
    assert.match(css, /\n\.aui-hstack > \.aui-divider, \.aui-hstack > \.aui-group > \.aui-divider \{ width: var\(--aui-divider-thickness, 1px\); \}\n/);
    // The variable is set only for a phone, so the desktop line keeps its 1.
    assert.doesNotMatch(css.replace(/:where\(\.aui-size-compact\) \{ --aui-divider-thickness[^}]*\}/g, ""), /--aui-divider-thickness:/);
});
