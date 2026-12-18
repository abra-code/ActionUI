// On a phone the search field of a view inside a screen of a navigation stack is a capsule at the bottom of the screen
// (iOS 27.2: Searchable, a List below two Texts in a VStack), while the field of the screen root stays under the bar
// (Nav.searchProbe). SearchableModifier.js marks the nested one; theme.css places it on a phone only.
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
    return buildElementView(ActionUIElement.fromObject(raw, logger), ctx);
}
function find(node, cls) {
    if (node.classList?.contains(cls)) return node;
    for (const child of node.children ?? []) {
        const hit = find(child, cls);
        if (hit) return hit;
    }
    return null;
}
const list = (id) => ({ type: "List", id, properties: { searchable: { prompt: "Find", actionID: "s" } }, children: [{ type: "Text", id: id + 1, properties: { text: "Ada" } }] });

test("a searchable view inside a stack screen is marked for the bottom field", () => {
    const root = build({ type: "NavigationStack", id: 1, content: { type: "VStack", id: 2, children: [{ type: "Text", id: 3, properties: { text: "Intro" } }, list(10)] } });
    assert.ok(find(root, "aui-searchable").classList.contains("aui-searchable-bottom"));
});

test("a searchable screen root and a searchable view outside a stack keep the field above the view", () => {
    const rootList = build({ type: "NavigationStack", id: 1, content: list(10) });
    assert.ok(!find(rootList, "aui-searchable").classList.contains("aui-searchable-bottom"));
    const alone = build({ type: "VStack", id: 2, children: [list(20)] });
    assert.ok(!find(alone, "aui-searchable").classList.contains("aui-searchable-bottom"));
});

test("on a phone the bottom field is a capsule 48 tall, 27.33 in from each side and 28.67 above the bottom", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    const compact = css.slice(css.indexOf(".aui-nav-stack-pane:has(.aui-searchable-bottom)"));
    assert.ok(css.indexOf(".aui-nav-stack-pane:has(.aui-searchable-bottom) { contain: layout; }") > css.indexOf(":where(.aui-size-compact) {"));
    // The room is kept in the pane the field is placed in, not in a pane holding its stack as well.
    assert.ok(compact.includes(".aui-nav-stack-pane:has(.aui-searchable-bottom):not(:has(.aui-nav-stack-pane .aui-searchable-bottom)) { padding-bottom: 86px; }"));
    const rule = compact.match(/\.aui-searchable\.aui-searchable-bottom > \.aui-search-bar \{([^}]*)\}/);
    assert.ok(rule);
    // Fixed, with the pane containing its layout: an overlay or background wrapper between them (position: relative)
    // does not take it.
    for (const decl of ["position: fixed;", "inset-inline: 27.33px;", "bottom: 28.67px;", "height: 48px;"]) assert.ok(rule[1].includes(decl), decl);
    // The shadow gives way to the focus ring, a box-shadow too.
    assert.ok(!rule[1].includes("box-shadow"));
    assert.ok(compact.includes(".aui-searchable.aui-searchable-bottom > .aui-search-bar:where(:not(:focus-within)) { box-shadow:"));
});

// iOS 27.2 starts the first card at the top of the List under a bottom field as well (Searchable: both at 286), so the
// rules that take the top inset off the card match a bottom field too.
test("the first card of a List under a bottom field starts at the top of the List, as under a top field", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    const rule = css.slice(0, css.indexOf("{ margin-top: 0; }", css.indexOf(".aui-search-bar + .aui-list:not(")));
    const selectors = rule.slice(rule.lastIndexOf("}") + 1).split(",\n").map((s) => s.trim());
    assert.equal(selectors.length, 9);
    for (const selector of selectors) assert.ok(selector.startsWith(".aui-searchable > .aui-search-bar + "), selector);
});
