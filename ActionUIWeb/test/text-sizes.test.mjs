// Text sizes: SwiftUI's named text styles take macOS's sizes on a desktop width and iOS's standard Dynamic Type sizes
// in the compact size class (theme.css, the --aui-font-size-* variables).

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");

function block(selector) {
    const start = css.indexOf(`\n${selector} {\n`);
    assert.ok(start >= 0, `no ${selector} block`);
    return css.slice(start, css.indexOf("\n}\n", start));
}
function value(body, name) {
    return body.match(new RegExp(`${name}: ([^;]+);`))?.[1];
}

const STYLES = { "large-title": [26, 34], title: [22, 28], title2: [17, 22], title3: [15, 20], headline: [13, 17],
    subheadline: [11, 15], body: [13, 17], callout: [12, 16], footnote: [10, 13], caption: [10, 12], caption2: [10, 11] };

test("each text style is macOS's size by default and iOS's in the compact size class", () => {
    const root = block(":root");
    const compact = block(".aui-size-compact");
    for (const [style, [mac, ios]] of Object.entries(STYLES)) {
        assert.equal(value(root, `--aui-font-size-${style}`), `${mac}px`, `${style} on macOS`);
        assert.equal(value(compact, `--aui-font-size-${style}`), `${ios}px`, `${style} on iOS`);
    }
    assert.equal(value(root, "--aui-font-weight-headline"), "700", "macOS's headline is bold");
    assert.equal(value(compact, "--aui-font-weight-headline"), "600", "iOS's is semibold");
});

test("the font classes and the window's own text use the variables", () => {
    for (const [cls, style] of [["largeTitle", "large-title"], ["title", "title"], ["title2", "title2"], ["title3", "title3"],
        ["headline", "headline"], ["subheadline", "subheadline"], ["body", "body"], ["callout", "callout"],
        ["footnote", "footnote"], ["caption", "caption"], ["caption2", "caption2"]]) {
        assert.match(css, new RegExp(`\\.aui-font-${cls} +\\{ font-size: var\\(--aui-font-size-${style}\\); --aui-styled-font-size: var\\(--aui-font-size-${style}\\);`), cls);
    }
    assert.match(block(".aui-window"), /font-size: var\(--aui-font-size-body\);/);
    assert.match(block(".aui-window-overlays"), /font-size: var\(--aui-font-size-body\);/);
});

test("on a touch screen a field is at least 16px, the text's size where larger, and its own style's size when it has one", () => {
    const touch = css.slice(css.indexOf("---- Mobile text-input hygiene"));
    assert.match(touch, /\.aui-datepicker \{\n[^}]*font-size: max\(16px, 1em\);/);
    assert.match(touch, /:is\(\.aui-textfield, \.aui-securefield, \.aui-search-field, \.aui-texteditor, \.aui-picker, \.aui-datepicker\):is\(\[class\^="aui-font-"\], \[class\*=" aui-font-"\]\) \{\n        font-size: max\(16px, var\(--aui-styled-font-size, 1em\)\);/);
});

test("on a phone body-size text has its lines 22 apart, the first 20.3 tall (22n - 1.7 for n lines)", () => {
    const start = css.indexOf("/* Phone: iOS sets a wrapped Text's lines 22 apart");
    assert.ok(start > 0);
    const phone = css.slice(start, css.indexOf("\n}\n", start));
    assert.match(phone, /:where\(\.aui-size-compact\) \{/);
    // Default or explicit body text; not text in or under another font class (a font is inherited).
    assert.ok(phone.includes(':is(.aui-text.aui-text, .aui-labeled-content-title.aui-labeled-content-title):where(:not([class*="aui-font-"]:not(.aui-font-body), [class*="aui-font-"]:not(.aui-font-body) *)) { line-height: 22px; margin-block: -0.85px; }'));
});

test("on a phone a TextField or SecureField is plain: 22 tall, no border, background or padding", () => {
    const start = css.indexOf("/* Phone: iOS's default field style is plain");
    assert.ok(start > 0);
    const phone = css.slice(start, css.indexOf("\n}\n", start));
    assert.match(phone, /:where\(\.aui-size-compact\) \{/);
    // At least 22 tall, taller for a larger font (font: title would clip in 22); a TextEditor keeps its box.
    assert.match(phone, /\.aui-textfield\.aui-textfield:not\(\.aui-texteditor\), \.aui-securefield\.aui-securefield \{\n        height: max\(22px, 1\.2em\);\n        padding: 0;\n        border: none;/);
    assert.match(phone, /background: transparent;/);
});
