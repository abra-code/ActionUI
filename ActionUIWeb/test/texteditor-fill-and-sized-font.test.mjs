// A TextEditor in a frame box that takes the height of its stack fills it, and draws no border or rounding of its own,
// as macOS 27 and iOS 27.2 draw it; the object form of `font` ({ name, size, weight, design }, FontSpec.swift) sets a
// fixed size, weight and family.
import { test, before } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement;
before(async () => {
    installDom();
    await import("../src/ActionUI.js");
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return { node: buildElementView(ActionUIElement.fromObject(raw, logger), ctx), logger };
}
function find(node, predicate) {
    if (predicate(node)) return node;
    for (const child of node?.children ?? []) {
        const hit = find(child, predicate);
        if (hit) return hit;
    }
    return null;
}
const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");

test("a font object sets the size through the sized class, the weight and the named family with its design", () => {
    const { node } = build({ type: "Text", id: 1, properties: { text: "x", font: { name: "Monaco", size: 12, weight: "bold", design: "monospaced" } } });
    const text = find(node, (n) => n.classList?.contains("aui-font-sized"));
    assert.ok(text, "the sized class");
    assert.equal(text.style.getPropertyValue("--aui-font-size-fixed"), "12px");
    assert.equal(text.style.fontWeight, "700");
    assert.match(text.style.fontFamily, /^"Monaco", ui-monospace/);
});

test("a font object with only a design uses the system font in that design", () => {
    const { node } = build({ type: "Text", id: 1, properties: { text: "x", font: { size: 20, design: "serif" } } });
    const text = find(node, (n) => n.classList?.contains("aui-font-sized"));
    assert.match(text.style.fontFamily, /^ui-serif/);
    assert.equal(text.style.fontWeight ?? "", "");
});

test("a font object with no size is the body text style, with a warning", () => {
    const { node, logger } = build({ type: "Text", id: 1, properties: { text: "x", font: { name: "Monaco" } } });
    assert.equal(find(node, (n) => n.classList?.contains("aui-font-sized")), null);
    assert.ok(logger.messages.some((m) => /requires 'size'/.test(m.message ?? m)));
});

test("a weight or design that names a prototype member is unknown, and the font name stays", () => {
    const { node, logger } = build({ type: "Text", id: 1, properties: { text: "x", font: { name: "Menlo", size: 14, weight: "constructor", design: "toString" } } });
    const text = find(node, (n) => n.classList?.contains("aui-font-sized"));
    assert.equal(text.style.fontWeight ?? "", "");
    assert.equal(text.style.fontFamily, '"Menlo", system-ui, sans-serif');
    assert.ok(logger.messages.some((m) => /Unknown font weight 'constructor'/.test(m.message ?? m)));
    assert.ok(logger.messages.some((m) => /Unknown font design 'toString'/.test(m.message ?? m)));
});

test("the sized class records its size for the field rule of a touch screen, and an editor fills an expanding frame box", () => {
    assert.match(css, /\n\.aui-font-sized\s+\{ font-size: var\(--aui-font-size-fixed\); --aui-styled-font-size: var\(--aui-font-size-fixed\); font-weight: 400; \}/);
    assert.match(css, /\n\.aui-frame-box\.aui-expands-h > \.aui-texteditor\.aui-expands-h \{ height: auto; min-height: 140px; \}/);
    assert.match(css, /\n\.aui-textfield\.aui-texteditor \{ border: none; border-radius: 0; \}/);
});
