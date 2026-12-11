// Tests for WrapWidth.fitTexts: a Text that wraps is held to its longest line, as SwiftUI sizes it (measured on
// macOS 27), counting the space a line wraps at. The browser's layout is faked: each Text has its box, its line
// rects, and what its height becomes at a given max-width.

import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";

const SPACE = 3.58; // 13 points of SF
let fitTexts;

// A fake Text: `lines` are [left, right] per line, 16 tall each; `heightAt(maxWidth)` its height once held.
function fakeText({ text = "a b", width, lines, padding = 0, maxWidth = "", heightAt }) {
    const node = {
        textContent: text,
        style: { maxWidth, width: "" },
        lines,
        padding,
        getBoundingClientRect() {
            const held = parseFloat(this.style.maxWidth);
            const height = Number.isNaN(held) ? 16 * lines.length : (heightAt?.(held) ?? 16 * lines.length);
            return { width: Number.isNaN(held) ? width : Math.min(width, held), height };
        },
    };
    return node;
}

function install(texts) {
    globalThis.document = {
        createRange: () => ({
            node: null,
            selectNodeContents(node) { this.node = node; },
            getClientRects() {
                return this.node.lines.map(([left, right], i) => ({ left, right, top: 16 * i, bottom: 16 * (i + 1), width: right - left, height: 16 }));
            },
        }),
        createElement: () => ({ getContext: () => ({ font: "", measureText: () => ({ width: SPACE }) }) }),
    };
    globalThis.getComputedStyle = (node) => ({
        font: "13px system-ui", paddingLeft: `${node.padding}px`, paddingRight: `${node.padding}px`,
        borderLeftWidth: "0px", borderRightWidth: "0px", wordSpacing: "0px", letterSpacing: "normal",
    });
    return { querySelectorAll: () => texts };
}

beforeEach(async () => {
    ({ fitTexts } = await import("../src/Helpers/WrapWidth.js"));
});

test("a wrapped Text is held to its longest line plus the space it wraps at", () => {
    const text = fakeText({ width: 146, lines: [[0, 133.2], [0, 122.6], [0, 139.5], [0, 47.7]] });
    fitTexts(install([text]));
    assert.equal(text.style.maxWidth, "144px", "139.5 + 3.58 rounded up (macOS 27: 144)");
});

test("the last line takes no space, padding counts, and a Text without spaces takes none", () => {
    const last = fakeText({ width: 200, lines: [[0, 100], [0, 150]], padding: 8 });
    const cjk = fakeText({ text: "abcdef", width: 200, lines: [[0, 150], [0, 100]] });
    fitTexts(install([last, cjk]));
    assert.equal(last.style.maxWidth, "166px", "the longest is the last line: 150 + 16 of padding");
    assert.equal(cjk.style.maxWidth, "150px");
});

test("one line, a frame's own width, or no room to give back leaves a Text alone", () => {
    const single = fakeText({ width: 100, lines: [[0, 60]] });
    const framed = fakeText({ width: 120, lines: [[0, 100], [0, 90]], maxWidth: "120px" });
    const full = fakeText({ width: 103, lines: [[0, 100], [0, 90]] });
    fitTexts(install([single, framed, full]));
    assert.equal(single.style.maxWidth, "");
    assert.equal(framed.style.maxWidth, "120px", "the frame's max-width is kept");
    assert.equal(full.style.maxWidth, "", "100 + 3.58 rounds up to its 104: nothing to give");
});

test("a Text the browser does not lay out (an offscreen lazy row) keeps its width and is not measured", () => {
    const text = fakeText({ width: 200, lines: [[0, 120], [0, 90]] });
    const root = install([text]);
    fitTexts(root);
    assert.equal(text.style.maxWidth, "124px");
    text.checkVisibility = (options) => options?.contentVisibilityAuto !== true;
    text.getBoundingClientRect = () => { throw new Error("measured a skipped Text"); };
    fitTexts(root);
    assert.equal(text.style.maxWidth, "124px", "fitted again when its row comes on screen");
});

test("a width that changes the Text's height is taken off again, and each pass starts from none", () => {
    const rewraps = fakeText({ width: 200, lines: [[0, 120], [0, 90]], heightAt: () => 48 });
    fitTexts(install([rewraps]));
    assert.equal(rewraps.style.maxWidth, "", "its lines broke differently");
    const text = fakeText({ width: 200, lines: [[0, 120], [0, 90]] });
    const root = install([text]);
    fitTexts(root);
    assert.equal(text.style.maxWidth, "124px");
    text.lines = [[0, 60]]; // more room: one line now
    fitTexts(root);
    assert.equal(text.style.maxWidth, "", "its own width is taken off before it measures");
});

// A borderless or plain Button's title wraps as a Text does (macOS 27: a long one in a column 150 wide is 140 wide); a
// bordered Button's stays on one line on desktop (theme.css), so it is not measured.
test("a borderless or plain Button's title is measured too, a bordered one's is not", () => {
    let selector = "";
    install([]);
    fitTexts({ querySelectorAll: (s) => { selector = s; return []; } });
    assert.match(selector, /:is\(\.aui-button-borderless, \.aui-button-plain\) > \.aui-button-title/);
    assert.doesNotMatch(selector.replace(/:is\([^)]*\) > \.aui-button-title/, ""), /aui-button/);
});
