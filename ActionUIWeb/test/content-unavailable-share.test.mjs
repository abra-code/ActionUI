// Tests for ContentUnavailableView's side inset on the web renderer (theme.css): it is a margin on the view's parts,
// not padding on the block, so the block shares an HStack evenly, as SwiftUI does (measured on macOS:
// contentunavailable-width-600, 300 and 300 of 600).

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

test("the side inset is not padding on the block", () => {
    const block = css.match(/\.aui-content-unavailable \{[^}]*\}/)[0];
    assert.match(block, /padding: 24px 0;/);
    assert.match(css, /\.aui-content-unavailable > \* \{ margin-inline: 16px; max-width: calc\(100% - 32px\); \}/);
});
