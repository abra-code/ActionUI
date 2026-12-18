// The search ContentUnavailableView writes the query in its title in curly quotes, as SwiftUI .search(text:) does on
// macOS 27 and iOS 27.2 (and the Linux, Windows and Android renderers): "No Results for <query>" over "Check the
// spelling or try a new search.". On a phone the title is a bold title3 in the primary color over a title3 description.
import { test, before } from "node:test";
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

function texts(properties) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const node = buildElementView(ActionUIElement.fromObject({ type: "ContentUnavailableView", id: 1, properties }, logger), ctx);
    const find = (n, cls) => n.classList?.contains(cls) ? n : [...(n.children ?? [])].map((c) => find(c, cls)).find(Boolean);
    return [find(node, "aui-content-unavailable-title").textContent, find(node, "aui-content-unavailable-description").textContent];
}

test("a search with a query puts it in the title, in curly quotes", () => {
    assert.deepEqual(texts({ search: true, query: "planets" }), ["No Results for \u201cplanets\u201d", "Check the spelling or try a new search."]);
});

test("a search with no query says No Results", () => {
    assert.deepEqual(texts({ search: true }), ["No Results", "Check the spelling or try a new search."]);
});

test("on a phone the title is a bold title3 in the primary color, over a title3 description", () => {
    assert.match(css, /\n:where\(\.aui-size-compact\) \.aui-content-unavailable-title \{ color: var\(--aui-color-primary\); font-size: 20px; font-weight: 700; line-height: 25px; \}/);
    assert.match(css, /\n:where\(\.aui-size-compact\) \.aui-content-unavailable-description \{ font-size: 20px; line-height: 25px; \}/);
});
