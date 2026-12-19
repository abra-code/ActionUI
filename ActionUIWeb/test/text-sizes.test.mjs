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

// The leading of each text style comes from the Dynamic Type table at the standard size (measured on iOS: body 22,
// footnote 18, caption 16); the first line keeps the natural height of the font (1.1935 of its size), so half the
// difference is taken off above and below. A font of its own size keeps the normal line height.
test("on a phone a Text has its lines apart by the leading of its text style, the first line at the natural height", () => {
    const start = css.indexOf("/* Phone: iOS sets the lines of a wrapped Text apart by the leading of its text style");
    assert.ok(start > 0);
    const phone = css.slice(start, css.indexOf("\n}\n", start));
    assert.ok(phone.includes(".aui-size-compact { --aui-text-leading: 22px; --aui-text-trim: -0.85px; }"), "body by default");
    const leading = { largeTitle: [41, 34], title: [34, 28], title2: [28, 22], title3: [25, 20], subheadline: [20, 15], callout: [21, 16], footnote: [18, 13], caption: [16, 12] };
    for (const [style, [lead, size]] of Object.entries(leading)) {
        const rule = phone.match(new RegExp(String.raw`\.aui-font-${style} \{ --aui-text-leading: (\d+)px; --aui-text-trim: (-?[\d.]+)px; \}`));
        assert.ok(rule, style);
        assert.equal(Number(rule[1]), lead, style);
        assert.ok(Math.abs(Number(rule[2]) - (1.1935 * size - lead) / 2) < 0.01, style + " trim");
    }
    assert.ok(phone.includes(":is(.aui-font-headline, .aui-font-body) { --aui-text-leading: 22px; --aui-text-trim: -0.85px; }"));
    assert.ok(phone.includes(".aui-font-sized { --aui-text-leading: normal; --aui-text-trim: 0px; }"));
    assert.ok(phone.includes(":is(.aui-text.aui-text, .aui-labeled-content-title.aui-labeled-content-title) { line-height: var(--aui-text-leading); margin-block: var(--aui-text-trim); }"));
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
