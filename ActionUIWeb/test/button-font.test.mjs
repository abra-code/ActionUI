// Tests for the font of a Button: a "font" property (a font class such as aui-font-headline) sets it. The Button rule
// resets the browser's own button font with no weight of its own, so the font class, earlier in theme.css, still wins.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");

test("the Button font reset has no specificity, so a font class sets a Button font", () => {
    assert.match(css, /\n:where\(\.aui-button\) \{ font: inherit; \}\n/);
    const at = css.indexOf("\n.aui-button {\n");
    assert.ok(at > 0);
    const block = css.slice(at, css.indexOf("\n}\n", at));
    assert.doesNotMatch(block, /\bfont:/);
    // The font classes come earlier in the file than the Button rule, at the same specificity as a class rule.
    assert.ok(css.indexOf("\n.aui-font-headline ") < at);
});

test("on a phone a Button title with a font class other than body keeps its own line, as a Text does", () => {
    assert.match(css, /\n    \.aui-button\[class\*=" aui-font-"\]:not\(\.aui-font-body\) > \.aui-button-title \{ line-height: normal; margin-block: 0; \}\n/);
});
