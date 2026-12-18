// Tests for toolbar placement bucketing (resolveToolbar) plus the chrome wrap
// (wrapWithToolbar): the secondaryAction overflow menu and the navigation-title
// size modes (toolbarTitleDisplayMode). src/Helpers/ToolbarHelper.js.

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { installDom, makeElement, makeLogger } from "./dom-stub.mjs";
import { ActionUIElement } from "../src/Common/ActionUIElement.js";
import { resolveToolbar, wrapWithToolbar, buildPersistentToolbar, persistentToolbarItems } from "../src/Helpers/ToolbarHelper.js";

before(() => { installDom(); }); // wrapWithToolbar builds DOM via document.createElement

function withToolbar(items, properties = {}) {
    return ActionUIElement.fromObject({ type: "VStack", toolbar: items, properties }, makeLogger());
}
const item = (placement, title) => ({
    type: "ToolbarItem", properties: { placement }, content: { type: "Button", properties: { title } },
});

// Depth-first search of the stub element tree for the first node carrying a class.
// The renderer sets classes both ways (`.className =` assignment and
// classList.add), so check both.
function hasClass(node, cls) {
    const cn = node?.className;
    if (typeof cn === "string" && cn.split(/\s+/).includes(cls)) return true;
    return !!node?.classList?.contains?.(cls);
}
function findByClass(node, cls) {
    if (hasClass(node, cls)) return node;
    for (const child of node?.children ?? []) {
        const hit = findByClass(child, cls);
        if (hit) return hit;
    }
    return null;
}
// A ctx for wrapWithToolbar: a no-op model + a build that returns a fresh node.
const makeCtx = (logger) => ({ logger, model: { dispatchAction() {} }, build: () => makeElement("div") });

test("placements map to leading / principal / trailing / overflow / bottom buckets", () => {
    const el = withToolbar([
        item("navigation", "Back"),
        item("principal", "Title"),
        item("primaryAction", "Add"),
        item("secondaryAction", "Archive"),
        item("bottomBar", "Status"),
    ]);
    const b = resolveToolbar(el, makeLogger());
    assert.equal(b.leading.length, 1, "navigation -> leading");
    assert.equal(b.principal.length, 1, "principal -> principal");
    assert.equal(b.trailing.length, 1, "primaryAction -> trailing (default)");
    assert.equal(b.overflow.length, 1, "secondaryAction -> overflow");
    assert.equal(b.bottom.length, 1, "bottomBar -> bottom");
});

// The chrome half of the `hidden` parity work:
// in a bar - and ONLY in a bar - `hidden` collapses the action instead of reserving its
// space, matching Android's role-gating contract. The Button case is the one that was
// broken: renderChromeItem builds a toolbar Button's node directly, bypassing
// applyViewModifiers, so `hidden` on it used to do nothing at all on the web.
//
// The item is BUILT and then collapsed rather than filtered out of the buckets, which is
// what keeps its id addressable so a host can reveal it at runtime (see the applier test
// in property-mutation.test.mjs). These assertions pin that pair: collapsed, but present.
const hiddenItem = (placement, title) => ({
    type: "ToolbarItem",
    properties: { placement },
    content: { type: "Button", properties: { title, hidden: true } },
});

test("hidden chrome is built but collapsed, not dropped", () => {
    const logger = makeLogger();
    const el = withToolbar([item("navigation", "Back"), hiddenItem("primaryAction", "Admin")]);
    const host = wrapWithToolbar(makeElement("div"), el, el.properties, makeCtx(logger));

    const leading = findByClass(host, "aui-toolbar-leading");
    assert.equal(leading.children.length, 1);
    assert.equal(hasClass(leading.children[0], "aui-chrome-hidden"), false, "a visible item is untouched");
    assert.ok(hasClass(leading.children[0], "aui-chrome-item"), "every chrome node is marked for the runtime applier");

    const trailing = findByClass(host, "aui-toolbar-trailing");
    assert.equal(trailing.children.length, 1, "the hidden Button is still built (its id stays addressable)");
    assert.ok(hasClass(trailing.children[0], "aui-chrome-hidden"), "but it is collapsed, so it takes no room in the bar");
    assert.equal(logger.warningCount(), 0, "hiding chrome is not a warning");

    // Buckets are NOT filtered - the collapse is a render concern.
    const b = resolveToolbar(el, makeLogger());
    assert.equal(b.trailing.length, 1);
});

test("an all-hidden overflow still builds its trigger, its items and the bar", () => {
    const logger = makeLogger();
    const el = withToolbar([hiddenItem("secondaryAction", "Purge")]);
    const host = wrapWithToolbar(makeElement("div"), el, el.properties, makeCtx(logger));

    // Nothing is filtered anywhere: the bar renders (Android counts overflow items
    // unfiltered for that same decision), the trigger is there, and the hidden entry is
    // built - so its id is registered and setElementProperty can still reveal it. Android
    // does drop the trigger itself, which it can afford because it recomposes; on the web
    // an unbuilt item can never be revealed, so the dead ellipsis is the accepted cost.
    assert.ok(findByClass(host, "aui-toolbar-top"), "the bar renders");
    const overflow = findByClass(host, "aui-toolbar-overflow");
    assert.ok(overflow, "the trigger is built");
    const items = findByClass(overflow, "aui-toolbar-overflow-items");
    assert.equal(items.children.length, 1, "the hidden entry is built inside the panel");
    assert.ok(hasClass(items.children[0], "aui-chrome-hidden"), "and collapsed");
});

test("a chrome item marks its wrapper and flags its addressable node separately", () => {
    const logger = makeLogger();
    // A registry-built item (a Picker: a Toggle or Menu is built with a flagged context instead of ctx.build) whose
    // buildElementView returns a WRAPPER around the element
    // node - what a decoration subview produces. The collapse class must land on the
    // wrapper (it is what takes up room in the bar) and the data-aui-chrome flag on the
    // inner node (it is what the property bridge resolves the id to).
    const ctx = {
        logger,
        model: { dispatchAction() {} },
        build: (element) => {
            const wrapper = makeElement("div");
            const inner = makeElement("div");
            inner.dataset.auiId = String(element.id);
            wrapper.appendChild(inner);
            return wrapper;
        },
    };
    const el = withToolbar([{
        type: "ToolbarItem",
        properties: { placement: "primaryAction" },
        content: { type: "Picker", id: 900, properties: { hidden: true } },
    }]);
    const host = wrapWithToolbar(makeElement("div"), el, el.properties, ctx);
    const trailing = findByClass(host, "aui-toolbar-trailing");
    const wrapper = trailing.children[0];
    assert.ok(hasClass(wrapper, "aui-chrome-item"), "the wrapper carries the marker");
    assert.ok(hasClass(wrapper, "aui-chrome-hidden"), "and starts collapsed");
    assert.equal(wrapper.dataset.auiChrome, undefined, "the wrapper is not the addressable node");
    assert.equal(wrapper.children[0].dataset.auiChrome, "1", "the id node is flagged instead");
});

test("a hidden principal item falls through to the navigationTitle", () => {
    const logger = makeLogger();
    const el = withToolbar([hiddenItem("principal", "Switcher")], { navigationTitle: "Library" });
    const host = wrapWithToolbar(makeElement("div"), el, el.properties, makeCtx(logger));
    const title = findByClass(host, "aui-toolbar-title");
    assert.ok(title, "nothing visible claims the principal slot, so the title takes it");
    assert.equal(title.textContent, "Library");

    // A VISIBLE principal item still wins over the title, as before.
    const shown = withToolbar([item("principal", "Switcher")], { navigationTitle: "Library" });
    const shownHost = wrapWithToolbar(makeElement("div"), shown, shown.properties, makeCtx(logger));
    assert.equal(findByClass(shownHost, "aui-toolbar-title"), null);
});

test("a hidden persistent item is collapsed in its group, not filtered out", () => {
    const logger = makeLogger();
    const carrier = ActionUIElement.fromObject({
        type: "NavigationStack",
        persistentToolbar: [item("primaryAction", "Sync"), hiddenItem("primaryAction", "Admin")],
        properties: {},
    }, logger);
    const groups = buildPersistentToolbar(persistentToolbarItems(carrier), makeCtx(logger));
    assert.ok(groups?.trailing, "the group is built");
    assert.equal(groups.trailing.children.length, 2, "both items are built - the hidden one keeps its id");
    assert.equal(hasClass(groups.trailing.children[0], "aui-chrome-hidden"), false);
    assert.ok(hasClass(groups.trailing.children[1], "aui-chrome-hidden"), "the hidden one is collapsed");
});

test("a bar whose every item is hidden still renders, blank (Android parity)", () => {
    const logger = makeLogger();
    const el = withToolbar([hiddenItem("primaryAction", "Admin")]);
    const host = wrapWithToolbar(makeElement("div"), el, el.properties, makeCtx(logger));
    // Android computes "is there a top bar" from the unfiltered items and collapses each
    // one at render, so it shows an empty strip; the web now agrees rather than dropping
    // the bar entirely. Apple shows a bar too (its slots are merely blank).
    assert.ok(findByClass(host, "aui-toolbar-top"), "the bar itself is still there");
});

test("an unsupported placement (keyboard) is dropped with a warning", () => {
    const logger = makeLogger();
    const b = resolveToolbar(withToolbar([item("keyboard", "X")]), logger);
    assert.equal(b.leading.length + b.principal.length + b.trailing.length + b.overflow.length + b.bottom.length, 0);
    assert.ok(logger.warned("not supported on the web"));
});

test("ToolbarItemGroup contributes all its children to one slot", () => {
    const group = {
        type: "ToolbarItemGroup",
        properties: { placement: "primaryAction" },
        children: [{ type: "Button", properties: { title: "A" } }, { type: "Button", properties: { title: "B" } }],
    };
    const b = resolveToolbar(withToolbar([group]), makeLogger());
    assert.equal(b.trailing.length, 2, "both group children land in trailing");
});

test("secondaryAction items render as an overflow ('...') menu in the trailing slot", () => {
    const logger = makeLogger();
    const el = withToolbar([item("secondaryAction", "Archive"), item("secondaryAction", "Move")]);
    const host = wrapWithToolbar(makeElement("div"), el, el.properties, makeCtx(logger));
    const trailing = findByClass(host, "aui-toolbar-trailing");
    const overflow = findByClass(trailing, "aui-toolbar-overflow");
    assert.ok(overflow, "an overflow menu is appended to the trailing slot");
    const trigger = findByClass(overflow, "aui-toolbar-overflow-trigger");
    assert.ok(trigger, "the overflow has a '...' trigger");
    const items = findByClass(overflow, "aui-toolbar-overflow-items");
    assert.equal(items.children.length, 2, "both secondary actions are items in the panel");
});

test("a large title mode renders the title on its own large row, not inline", () => {
    const logger = makeLogger();
    const el = withToolbar([], { navigationTitle: "Library", toolbarTitleDisplayMode: "large" });
    const host = wrapWithToolbar(makeElement("div"), el, el.properties, makeCtx(logger));
    assert.equal(host.dataset.auiTitleMode, "large");
    assert.ok(findByClass(host, "aui-toolbar-largetitle"), "a large-title row is rendered");
    assert.equal(findByClass(host, "aui-toolbar-title"), null, "no compact inline title in the bar");
});

test("an inline/automatic title stays compact in the principal slot", () => {
    const logger = makeLogger();
    const el = withToolbar([], { navigationTitle: "Documents", toolbarTitleDisplayMode: "inline" });
    const host = wrapWithToolbar(makeElement("div"), el, el.properties, makeCtx(logger));
    assert.equal(host.dataset.auiTitleMode, "inline");
    assert.ok(findByClass(host, "aui-toolbar-title"), "the compact inline title is rendered");
    assert.equal(findByClass(host, "aui-toolbar-largetitle"), null, "no large-title row");
});

test("an invalid toolbarTitleDisplayMode warns and falls back to automatic", () => {
    const logger = makeLogger();
    const el = withToolbar([], { navigationTitle: "X", toolbarTitleDisplayMode: "huge" });
    const host = wrapWithToolbar(makeElement("div"), el, el.properties, makeCtx(logger));
    assert.equal(host.dataset.auiTitleMode, "automatic");
    assert.ok(logger.warned("Invalid toolbarTitleDisplayMode"));
});

// A toolbar Button is built past the view modifiers, so its own `disabled` was dropped: it stayed live and clickable.
// It is now a disabled button (no click, no focus), marked as any disabled view is.
test("a disabled toolbar Button is a disabled button, marked as a disabled view", () => {
    const logger = makeLogger();
    const el = withToolbar([
        { type: "ToolbarItem", properties: { placement: "topBarLeading" }, content: { type: "Button", properties: { title: "Edit", actionID: "edit", disabled: true } } },
        { type: "ToolbarItem", properties: { placement: "topBarTrailing" }, content: { type: "Button", properties: { title: "Add", actionID: "add" } } },
    ]);
    const ctx = makeCtx(logger);
    const host = wrapWithToolbar(makeElement("div"), el, el.properties, ctx);
    const edit = findByClass(findByClass(host, "aui-toolbar-leading"), "aui-toolbar-button");
    const add = findByClass(findByClass(host, "aui-toolbar-trailing"), "aui-toolbar-button");
    assert.equal(edit.disabled, true);
    assert.ok(hasClass(edit, "aui-disabled"));
    assert.notEqual(add.disabled, true);
    assert.equal(hasClass(add, "aui-disabled"), false);
    // Drawn dimmed: on the desktop as any disabled control; on a phone the label grays inside a whole capsule (iOS 27.2).
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    assert.match(css, /\n\.aui-toolbar-button:disabled \{ opacity: 0\.4; cursor: default; \}\n/);
    assert.match(css, /\n {4}\.aui-toolbar-host > \.aui-toolbar-bar \.aui-toolbar-button:disabled \{ opacity: 1; color: color-mix\(in srgb, var\(--aui-color-primary\) 34%, var\(--aui-background\)\); \}\n/);
});

// iOS 27.2 draws a Button in the title slot as its title alone, as it draws a Menu there; the web drew the capsule of a
// bar Button.
test("a Button in the title slot of a phone bar has no capsule", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    const button = String.raw`\.aui-toolbar-host > \.aui-toolbar-top > \.aui-toolbar-principal > \.aui-toolbar-button`;
    assert.match(css, new RegExp(String.raw`\n {4}` + button + String.raw` \{ min-width: 0; padding: 0; border: none; background: none; \}\n`));
    assert.match(css, new RegExp(String.raw`\n {4}` + button + String.raw`:where\(:not\(:focus-visible\)\) \{ box-shadow: none; \}\n`));
});

// iOS 27.2 draws a symbol in a navigation bar or bottom bar about 1.65 times the ink of the Material glyph at the
// default size; a phone bar draws its symbols at 1.94em (33 on a 17 label) to match. Not the rows of the "..." menu.
test("a symbol in a phone bar is drawn at the iOS size", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    const at = css.indexOf("/* Phone navigation bars, measured on iOS 27.2");
    const block = css.slice(at, css.indexOf("\n}\n", at));
    assert.match(block, /\n {4}\.aui-toolbar-host > \.aui-toolbar-bar \.aui-symbol:where\(:not\(\.aui-toolbar-overflow-items \*\)\) \{ font-size: 1\.94em; \}\n/);
});

// iOS 27.2 puts two or more bottom bar items in one capsule, 48 tall and as wide as its items, as it does for two items
// on one side of the top bar; the items drop their own capsules (Nav.botTextProbe, Nav.barIconsProbe).
test("two or more phone bottom bar items share one capsule", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    const at = css.indexOf("/* Phone navigation bars, measured on iOS 27.2");
    const block = css.slice(at, css.indexOf("\n}\n", at));
    const start = block.indexOf("    .aui-toolbar-host > .aui-toolbar-bottom:has(> :nth-child(2 of :not(.aui-chrome-hidden)), > :nth-last-child(2 of :not(.aui-chrome-hidden)), > .aui-toolbar-persistent-mount > .aui-toolbar-persistent > :nth-last-child(2 of :not(.aui-chrome-hidden))):not(:has(> .aui-toolbar-button-prominent:not(.aui-chrome-hidden, :disabled), > .aui-toolbar-persistent-mount > .aui-toolbar-persistent > .aui-toolbar-button-prominent:not(.aui-chrome-hidden, :disabled))) {\n");
    assert.ok(start > 0, "the bottom capsule rule is in the phone block");
    const rule = block.slice(start, block.indexOf("\n    }\n", start));
    assert.match(rule, /\n {8}height: 48px;\n {8}margin: 0 auto 28\.67px;\n {8}padding: 0;/);
    assert.match(rule, /\n {8}border-radius: 999px;\n {8}background: var\(--aui-background\);/);
    assert.match(rule, /\n {8}& \.aui-toolbar-button:where\(:not\(\.aui-toolbar-overflow-item\)\) \{[^}]*height: 46px;[^}]*padding: 0 15px;[^}]*border: none;[^}]*background: none;/);
    assert.match(rule, /\n {8}& \.aui-toolbar-button\.aui-toolbar-button-has-icon:where\(:not\(\.aui-toolbar-overflow-item\)\) \{ padding: 0 11px; \}/);
    // The mount of a persistent toolbar is a span around its items: no margin of its own.
    assert.match(rule, /\n {8}& > :not\(\.aui-toolbar-button, \.aui-menu, \.aui-toggle, \.aui-toolbar-persistent-mount\) \{ margin-inline: 15px; \}/);
});

// The persistent items of a NavigationStack sat inside two inline spans, so they lined up on the text baseline: an
// icon item about 10 above a text item, and one pushed down and one up in the bar. The spans add no box now.
test("the spans that hold persistent toolbar items add no box", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    assert.match(css, /\n\.aui-toolbar-persistent-mount, \.aui-toolbar-persistent \{ display: contents; \}\n/);
});

test("a toolbar Button with its own borderedProminent style is marked prominent, one with a style around it is not", () => {
    const logger = makeLogger();
    const el = withToolbar([
        { type: "ToolbarItem", properties: { placement: "primaryAction" }, content: { type: "Button", properties: { title: "Done", buttonStyle: "borderedProminent" } } },
        { type: "ToolbarItem", properties: { placement: "navigation" }, content: { type: "Button", properties: { title: "Edit", buttonStyle: "bordered" } } },
        item("bottomBar", "Compose"),
    ], { buttonStyle: "borderedProminent" });
    const host = wrapWithToolbar(makeElement("div"), el, el.properties, makeCtx(logger));
    const buttons = [];
    const walk = (node) => { if (hasClass(node, "aui-toolbar-button")) buttons.push(node); for (const child of node?.children ?? []) walk(child); };
    walk(host);
    const prominent = buttons.filter((node) => hasClass(node, "aui-toolbar-button-prominent")).map((node) => node.children[0]?.textContent);
    assert.deepEqual(prominent, ["Done"]);
});

test("on a phone a prominent bar Button is an accent capsule, and a bar that holds one shares no capsule", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    const at = css.indexOf("/* Phone navigation bars, measured on iOS 27.2");
    const block = css.slice(at, css.indexOf("\n}\n", at));
    assert.match(block, /\n {4}\.aui-toolbar-host > \.aui-toolbar-bar \.aui-toolbar-button\.aui-toolbar-button-prominent:where\(:not\(\.aui-toolbar-overflow-item, :disabled\)\) \{\n {8}border-color: var\(--aui-color-accent\);\n {8}background: var\(--aui-color-accent\);\n {8}color: #ffffff;\n {8}font-weight: 600;\n {4}\}/);
    assert.ok(block.includes("    .aui-toolbar-host > .aui-toolbar-bottom:has(> .aui-toolbar-button-prominent:not(.aui-chrome-hidden, :disabled)) { gap: 11px; }"));
    const shared = "> .aui-toolbar-persistent-mount > .aui-toolbar-persistent > :nth-last-child(2 of :not(.aui-chrome-hidden)))";
    const count = (text) => block.split(text).length - 1;
    assert.equal(count(shared), 6, "the shared capsule selectors");
    assert.equal(count(shared + ":not(:has(> .aui-toolbar-button-prominent:not(.aui-chrome-hidden, :disabled), "), 6, "each leaves out a bar with a prominent item");
});
