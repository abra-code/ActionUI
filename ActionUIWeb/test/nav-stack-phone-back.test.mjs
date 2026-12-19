// On a phone a pushed screen has its back button in the bar: a round button with a chevron, level with the bar items,
// as on iOS 27.2 (Nav.pushedAutomatic). The desktop keeps its back row with the chevron and the title.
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

function findByClass(node, cls) {
    if (node?.classList?.contains?.(cls)) return node;
    for (const child of node?.children ?? []) {
        const hit = findByClass(child, cls);
        if (hit) return hit;
    }
    return null;
}

// The rules of the phone layout: the nested block opened by ":where(.aui-size-compact) {".
const phone = css.slice(css.indexOf("\n:where(.aui-size-compact) {"));

test("the back button has a chevron for the eye and a title for screen readers", () => {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const element = ActionUIElement.fromObject({ type: "NavigationStack", id: 1,
        content: { type: "NavigationLink", id: 2, properties: { title: "Go", destinationViewId: 10 } },
        destinations: [{ type: "Text", id: 10, properties: { text: "There" } }] }, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const root = buildElementView(element, ctx);
    const back = findByClass(root, "aui-nav-stack-back");
    assert.equal(back.children.length, 2);
    const [chevron, title] = back.children;
    assert.ok(chevron.classList.contains("aui-nav-stack-back-chevron"));
    assert.equal(chevron.getAttribute("aria-hidden"), "true");
    assert.ok(title.classList.contains("aui-nav-stack-back-title"));
    assert.equal(title.textContent, "Back");
    // The phone rules tell a pushed pane from the root one by its back row.
    const rootPane = findByClass(root, "aui-nav-stack-pane");
    assert.notEqual(rootPane, back.parentNode.parentNode, "the first pane is the root pane");
    assert.ok(!Array.from(rootPane.children).some((child) => child.classList.contains("aui-nav-stack-bar")), "the root pane has no back row");
});

test("on a phone the back row is a round button over the bar, 16 from the leading edge", () => {
    assert.match(phone, /\n    \.aui-nav-stack-pane > \.aui-nav-stack-bar \{ position: absolute; top: 0; inset-inline-start: 16px; z-index: 1; margin: 0; padding: 0; border: none; \}/);
    assert.match(phone, /\n    \.aui-nav-stack-pane > \.aui-nav-stack-bar > \.aui-nav-stack-back \{[^}]*width: 44px;\n\s+height: 44px;[^}]*border-radius: 999px;/);
    assert.match(phone, /\n    \.aui-nav-stack-back > \.aui-nav-stack-back-title \{\n\s+position: absolute;/, "the title is hidden but read");
    assert.doesNotMatch(css.slice(0, css.indexOf("\n:where(.aui-size-compact) {")), /\.aui-nav-stack-back-title \{/, "the desktop shows the title");
});

test("on a phone the leading bar items start after the back button, and a screen with no bar keeps room for it", () => {
    // Only in a pane with a back row: the root pane has the same class and no back button.
    assert.match(phone, /\n    \.aui-nav-stack-pane > \.aui-nav-stack-bar \+ \.aui-nav-stack-body > \.aui-toolbar-host > \.aui-toolbar-top > \.aui-toolbar-leading \{ margin-inline-start: 52px; \}/);
    assert.doesNotMatch(phone, /\n    \.aui-nav-stack-pane > \.aui-nav-stack-body/, "no rule reaches the body of the root pane");
    assert.match(phone, /\n    \.aui-nav-stack-pane > \.aui-nav-stack-bar \+ \.aui-nav-stack-body:not\(:has\(> \.aui-toolbar-host > :is\(\.aui-toolbar-top, \.aui-toolbar-largetitle:first-child\)\)\) \{ padding-top: 54px; \}/);
});
