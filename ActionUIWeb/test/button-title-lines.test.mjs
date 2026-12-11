// A Button's title on desktop, as on macOS 27: a bordered (or automatic, or prominent) Button keeps its title on one
// line and truncates it (a long title in a column 150 wide is one line 24 tall; two squeezed into a row 200 wide are
// 103 and 88 wide), and a borderless or plain one is its label alone ("OK" is 19 x 16), whose title wraps. Compact
// width follows iOS, whose buttons wrap.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

test("a bordered Button keeps its title on one line on desktop, and may shrink to truncate it", () => {
    const desktop = css.slice(css.indexOf("@media not (max-width: 480px) {\n    .aui-button:is("));
    assert.ok(desktop.length < css.length, "the rules are inside the desktop media query");
    assert.match(desktop, /^@media not \(max-width: 480px\) \{\n    \.aui-button:is\(\.aui-button-automatic, \.aui-button-bordered, \.aui-button-borderedProminent\) \{ min-width: 0; max-width: 100%; \}/);
    assert.match(desktop, /\.aui-button:is\(\.aui-button-automatic, \.aui-button-bordered, \.aui-button-borderedProminent\) > \.aui-button-title \{\s*white-space: nowrap;\s*overflow: hidden;\s*text-overflow: ellipsis;\s*\}/);
    // In a stack that is at least its content's width, a Button in a decoration's or frame's grid keeps its whole
    // title (SwiftUI's VStack of a Button "OK" and a Color capped at 20 is 43 wide; padded by 5, 53): such a grid takes
    // min-width 0 as its own minimum.
    assert.match(desktop, /\.aui-cap-content-w > :is\(\.aui-decorated, \.aui-frame-box\) > :is\(\.aui-menu, \.aui-button:is\([^)]*\)\),\n\s*\.aui-cap-content-w > \.aui-group > :is\(\.aui-decorated, \.aui-frame-box\) > :is\(\.aui-menu, \.aui-button/);
    assert.match(desktop, /\.aui-cap-content-w > \.aui-group > :is\(\.aui-decorated, \.aui-frame-box\) > :is\(\.aui-decorated, \.aui-frame-box\) > :is\(\.aui-menu, \.aui-button:is\([^)]*\)\) \{ min-width: min-content; \}/);
});

test("a borderless or plain Button has no padding or border", () => {
    assert.match(css, /\.aui-button-borderless, \.aui-button-plain \{[^}]*padding: 0;\s*border-width: 0;\s*\}/);
});

// A stack holding a bordered Button is no wider than its room, so the Button truncates instead of the row
// overflowing (macOS 27: two long Buttons in an HStack 200 wide are 103 and 88); only such a stack, since a rigid frame
// wider than the room overflows its stack in SwiftUI too; not in a horizontal ScrollView, which offers its content
// all the width it wants; with no specificity, so a stack's own max-width (a Text's share, max-content) still wins.
test("a stack holding a bordered Button is capped at its room on desktop", () => {
    const desktop = css.slice(css.indexOf("@media not (max-width: 480px) {\n    .aui-button:is("));
    assert.match(desktop, /:where\(\.aui-stack:has\([^{]*\.aui-button:is\(\.aui-button-automatic, \.aui-button-bordered, \.aui-button-borderedProminent\)\):not\(\.aui-scroll:not\(\.aui-scroll-vertical\) \*\)\) \{ max-width: 100%; \}/);
});
