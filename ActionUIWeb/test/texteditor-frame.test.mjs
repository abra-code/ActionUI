// Tests for a TextEditor's frame on the web renderer (TextEditor.js, theme.css): a frame with a height sets the
// editor's height, as SwiftUI keeps the editor in its frame (measured on macOS: texteditor-fixed-height-fills-width);
// without one the editor keeps its default height and scrolls inside it.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeLogger } from "./dom-stub.mjs";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
let buildElementView, ActionUIModel, ActionUIElement;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => installDom());

function editorOf(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const root = buildElementView(element, ctx);
    return root.classList.contains("aui-texteditor") ? root : root.children[0];
}

test("a frame with a height sets the editor's height", () => {
    assert.ok(editorOf({ type: "TextEditor", id: 1, properties: { frame: { height: 100 } } }).classList.contains("aui-texteditor-framed"));
    assert.ok(!editorOf({ type: "TextEditor", id: 1, properties: { frame: { width: 100 } } }).classList.contains("aui-texteditor-framed"));
    assert.ok(!editorOf({ type: "TextEditor", id: 1 }).classList.contains("aui-texteditor-framed"));
    assert.match(css, /\.aui-texteditor\.aui-texteditor-framed \{ height: 100%; \}/);
});
