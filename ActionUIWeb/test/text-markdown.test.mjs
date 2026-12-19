// Tests for markdown in a Text (Text.js, Helpers/Markdown/MarkdownText.js): drawn as Text in SwiftUI draws it, inline
// styles and links with the blocks run together, from the RichText parser (copied by Scripts/sync-richtext-markdown.sh).

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, markdownRuns;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
    ({ markdownRuns } = await import("../src/Helpers/Markdown/MarkdownText.js"));
});
beforeEach(() => installDom());

const always = () => true;
const text = (runs) => runs.map((run) => run.text).join("");

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx);
}

test("the blocks run together as in the AttributedString of Apple: soft breaks are spaces, a hard break a new line", () => {
    assert.equal(text(markdownRuns("# Head\n\nPara one\nsoft line.\n\n- item\n- two", always)), "HeadPara one soft line.itemtwo");
    assert.equal(text(markdownRuns("one  \ntwo", always)), "one\ntwo");
    assert.equal(text(markdownRuns("```\ncode\n```\nafter", always)), "code\nafter");
    assert.equal(text(markdownRuns("a\n\n---\n\nb", always)), "a" + String.fromCodePoint(0x2E3B) + "b");
    assert.equal(text(markdownRuns("![the alt](pic.png)", always)), "the alt");
});

test("inline styles nest, and the runs of one link share its URL", () => {
    const runs = markdownRuns("x **b _bi_** `c` ~~s~~ **o [l](https://example.com)**", always);
    const find = (value) => runs.find((run) => run.text === value);
    assert.deepEqual(find("bi").style, { bold: true, italic: true, strikethrough: false, code: false });
    assert.ok(find("c").style.code);
    assert.ok(find("s").style.strikethrough);
    assert.equal(find("x ").url, null);
    // A style around a link stays on it.
    assert.equal(find("l").url, "https://example.com");
    assert.ok(find("l").style.bold);
});

test("the text of a link has no styles of its own, as in the AttributedString of Apple", () => {
    const plain = { bold: false, italic: false, strikethrough: false, code: false };
    for (const source of ["[x **b** y](https://example.com)", "[x _b_ y](https://example.com)", "[x `b` y](https://example.com)",
                          "[x ~~b~~ y](https://example.com)", "[x **b** y](bad)"]) {
        const runs = markdownRuns(source, (url) => url !== "bad");
        assert.equal(text(runs), "x b y", source);
        for (const run of runs) assert.deepEqual(run.style, plain, source);
    }
});

test("a link URL that makes no link leaves its text plain", () => {
    const runs = markdownRuns("[text](bad)", (url) => url !== "bad");
    assert.equal(runs[0].url, null);
});

test("a Text with markdown draws styled runs and links that open as a Link does", () => {
    const node = build({ type: "Text", id: 1, properties: { markdown: "Some **bold** and [a **link**](https://example.com)" } });
    assert.deepEqual(node.children.map((child) => child.tagName.toUpperCase()), ["#TEXT", "B", "#TEXT", "A"]);
    const link = node.children[3];
    assert.ok(link.classList.contains("aui-link"));
    assert.equal(link.href, "https://example.com");
    assert.equal(link.target, "_blank");
    assert.deepEqual(link.children.map((child) => child.tagName.toUpperCase()), ["#TEXT", "#TEXT"]);
    const plain = build({ type: "Text", id: 2, properties: { text: "**not markdown**" } });
    assert.equal(plain.textContent, "**not markdown**");
});

test("a markdown link in a disabled view is marked disabled and opens nothing", () => {
    const stack = build({ type: "VStack", properties: { disabled: true }, children: [
        { type: "Text", properties: { markdown: "See [docs](https://example.com)" } },
    ] });
    const link = stack.children[0].children[1];
    assert.equal(link.tagName.toUpperCase(), "A");
    assert.equal(link.getAttribute("aria-disabled"), "true");
    assert.ok(link.classList.contains("aui-link-disabled"));
    assert.ok(link.classList.contains("aui-text-link"));
});

test("a markdown link to a script URL gets no href", () => {
    let anchors = 0;
    for (const markdown of ["[x](javascript:alert(1))", "<javascript:alert(1)>", "[x](data:text/html,hi)"]) {
        const node = build({ type: "Text", properties: { markdown } });
        for (const child of node.children) {
            if (child.tagName.toUpperCase() !== "A") continue;
            assert.ok(!child.href, markdown);
            assert.equal(child.getAttribute("role"), "link", markdown);
            anchors += 1;
        }
    }
    assert.equal(anchors, 3);
});

test("a built markdown Text seeds the string it shows, parsed once for both; initialValue alone parses it too", async () => {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const raw = { type: "Text", id: 3, properties: { markdown: "A **bold** [link](https://example.com)\n\nnext" } };
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    buildElementView(element, ctx);
    assert.equal(model.values.get(3), "A bold linknext", "the seeded value");
    const { getConstruction } = await import("../src/Common/ActionUIRegistry.js");
    // Without a build there is nothing left behind, so it parses.
    assert.equal(getConstruction("Text").initialValue(ActionUIElement.fromObject(raw, logger), raw.properties), "A bold linknext");
});
