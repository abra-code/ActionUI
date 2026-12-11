// A Label's icon and title are 8 points apart whatever the font, as in SwiftUI (measured on macOS 27: "Save" beside a
// symbol 15, 17 or 22 wide, at body and title size), and so are a Button's (a bordered or borderless "Save" with a star
// is 55 wide inside, as the Label is).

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

test("a Label and a Button put 8 points between icon and title", () => {
    assert.match(rule(".aui-label"), /\n\s*gap: 8px;/);
    assert.match(rule(".aui-button"), /\n\s*gap: 8px;/);
});
