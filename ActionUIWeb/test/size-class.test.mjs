// The size class (Helpers/Modality.js): compact (as on an iPhone) at most 480px wide or on a touch screen at most
// 480px tall, regular (as on a Mac) otherwise, or what the host chose with setSizeClass. A presented window's container
// carries it as aui-size-compact or aui-size-regular, which the theme's phone and desktop rules key on.

import { test, before, beforeEach, afterEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { installDom, makeElement, makeLogger } from "./dom-stub.mjs";

let dom, Window, Application, setSizeClass, isCompactWidth, onCompactWidthChange, markSizeClass, unmarkSizeClass;

before(async () => {
    dom = installDom();
    ({ Window, Application, setSizeClass } = await import("../src/ActionUI.js"));
    ({ isCompactWidth, onCompactWidthChange, markSizeClass, unmarkSizeClass } = await import("../src/Helpers/Modality.js"));
});
// A fresh stub DOM fires no media change event, so the class the listeners last ran for is brought back to its screen.
beforeEach(() => { dom = installDom(); setSizeClass(null); });
afterEach(() => setSizeClass(null));

const has = (node, name) => node.className.split(/\s+/).includes(name);

test("a touch screen at most 480 tall is compact, as a phone on its side is on iOS; a short mouse window is not", () => {
    dom.setViewportWidth(844);
    dom.setViewportHeight(390);
    assert.equal(isCompactWidth(), false, "a mouse window 390 tall stays regular");
    dom.setCoarsePointer(true);
    assert.equal(isCompactWidth(), true, "a phone on its side");
    dom.setViewportHeight(820);
    assert.equal(isCompactWidth(), false, "a tablet");
    dom.setViewportWidth(390);
    assert.equal(isCompactWidth(), true, "a phone held upright");
});

test("setSizeClass chooses the class whatever the screen, and null follows the screen again", () => {
    setSizeClass("compact");
    assert.equal(isCompactWidth(), true);
    dom.setViewportWidth(390);
    setSizeClass("regular");
    assert.equal(isCompactWidth(), false);
    setSizeClass(null);
    assert.equal(isCompactWidth(), true);
    setSizeClass("tablet"); // not a class: follows the screen
    assert.equal(isCompactWidth(), true);
});

test("a marked node carries the class and follows a change; unmarked, it carries neither", () => {
    const node = makeElement("div");
    markSizeClass(node);
    assert.ok(has(node, "aui-size-regular") && !has(node, "aui-size-compact"));
    setSizeClass("compact");
    assert.ok(has(node, "aui-size-compact") && !has(node, "aui-size-regular"));
    assert.ok(has(node, "rt-size-compact") && !has(node, "rt-size-regular"), "and that of RichText, for its documents");
    unmarkSizeClass(node);
    for (const name of ["aui-size-compact", "aui-size-regular", "rt-size-compact", "rt-size-regular"]) assert.ok(!has(node, name), name);
    setSizeClass("regular");
    assert.ok(!has(node, "aui-size-regular"), "an unmarked node is left alone");
});

test("a listener runs when the class changes, not when it is chosen again", () => {
    markSizeClass(makeElement("div"));
    let calls = 0;
    onCompactWidthChange(() => { calls += 1; });
    setSizeClass("regular");
    assert.equal(calls, 0, "already regular");
    setSizeClass("compact");
    assert.equal(calls, 1);
    setSizeClass("compact");
    assert.equal(calls, 1);
    setSizeClass(null);
    assert.equal(calls, 2, "back to the wide screen");
});

test("a presented window's container carries the class, and a dismissed one carries none", () => {
    const container = makeElement("div");
    const win = Window.fromJSON({ type: "Text", id: 1, properties: { text: "hi" } }, undefined, makeLogger());
    win.present(container);
    assert.ok(has(container, "aui-size-regular"));
    setSizeClass("compact");
    assert.ok(has(container, "aui-size-compact"));
    win.dismiss();
    assert.ok(!has(container, "aui-size-compact") && !has(container, "aui-size-regular"));
});

test("a window presented again leaves the class on no container it was in before", () => {
    const first = makeElement("div");
    const second = makeElement("div");
    const win = Window.fromJSON({ type: "Text", id: 1, properties: { text: "hi" } }, undefined, makeLogger());
    win.present(first);
    win.present(second);
    assert.ok(!has(first, "aui-size-regular"));
    assert.ok(has(second, "aui-size-regular"));
    win.dismiss();
});

test("a window presented into the container of one closed after it keeps the class there", () => {
    const container = makeElement("div");
    const first = Window.fromJSON({ type: "Text", id: 1, properties: { text: "first" } }, undefined, makeLogger());
    const second = Window.fromJSON({ type: "Text", id: 1, properties: { text: "second" } }, undefined, makeLogger());
    first.present(container);
    second.present(container);
    first.dismiss();
    assert.ok(has(container, "aui-size-regular"), "the second window still lays out for its class");
    second.dismiss();
    assert.ok(!has(container, "aui-size-regular"));
});

test("with a menu bar, the app shell carries the class too", () => {
    const app = new Application("Demo");
    app.setMenuBar(JSON.stringify([{ title: "File", children: [{ title: "Open", actionID: "open" }] }]), makeLogger());
    const container = makeElement("div");
    const win = Window.fromJSON({ type: "Text", id: 1, properties: { text: "hi" } }, undefined, makeLogger());
    app.presentWindow(win, container);
    const shell = container.children[0];
    assert.ok(has(shell, "aui-app-shell") && has(shell, "aui-size-regular"));
    app.closeWindow(win);
    assert.ok(!has(shell, "aui-size-regular"));
});

test("a Form fills the width when the class turns compact and hugs its rows again when it turns back", () => {
    const container = makeElement("div");
    const win = Window.fromJSON({ type: "Form", id: 1, children: [{ type: "Text", id: 2, properties: { text: "Row" } }] },
        undefined, makeLogger());
    win.present(container);
    dom.document.querySelectorAll = (selector) => container.querySelectorAll(selector);
    const form = container.children[0];
    assert.ok(has(form, "aui-form") && !has(form, "aui-expands-w"), "a desktop Form hugs its rows");
    setSizeClass("compact");
    assert.ok(has(form, "aui-expands-w"), "a phone Form fills the width");
    setSizeClass("regular");
    assert.ok(!has(form, "aui-expands-w"));
    win.dismiss();
});

// A segmented Picker fills the width it is offered on a phone, as iOS draws it, and keeps its own width on a desktop, as
// macOS does (iOS 27.2: List.segBareProbe): its outer element, its labeled field when titled, expands on a phone only.
test("a segmented Picker expands when the class turns compact and keeps its width when it turns back", () => {
    const container = makeElement("div");
    const win = Window.fromJSON({ type: "VStack", id: 1, children: [
        { type: "Picker", id: 2, properties: { options: ["One", "Two"], pickerStyle: "segmented" } },
        { type: "Picker", id: 3, properties: { title: "Mode", options: ["One", "Two"], pickerStyle: "segmented" } },
        { type: "Picker", id: 4, properties: { options: ["One", "Two"] } }] }, undefined, makeLogger());
    win.present(container);
    dom.document.querySelectorAll = (selector) => container.querySelectorAll(selector);
    const [bare, titled, menu] = container.children[0].children;
    assert.ok(has(bare, "aui-picker-segmented") && has(titled, "aui-labeled-field"));
    assert.ok(!has(bare, "aui-expands-w") && !has(titled, "aui-expands-w"), "a desktop segmented Picker keeps its width");
    setSizeClass("compact");
    assert.ok(has(bare, "aui-expands-w") && has(titled, "aui-expands-w"), "a phone segmented Picker fills the width");
    assert.ok(!has(titled.children[1], "aui-expands-w"), "a titled one's field expands, not its bar");
    assert.ok(!has(menu, "aui-expands-w"), "a menu Picker is not changed");
    setSizeClass("regular");
    assert.ok(!has(bare, "aui-expands-w") && !has(titled, "aui-expands-w"));
    win.dismiss();
});

test("the theme's phone and desktop rules key on the class, not on the viewport", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    assert.doesNotMatch(css, /@media[^{]*(max-width: 480px|min-width: 481px)/);
    assert.equal((css.match(/^:where\(\.aui-size-compact\) \{$/gm) ?? []).length, 27);
    assert.equal((css.match(/^:where\(\.aui-size-regular\) \{$/gm) ?? []).length, 10);
});

// A phone navigation bar matches iOS 27.2 (iPhone 18 Pro): glass capsules 44 tall 16 from the edges, a
// Button with an icon a 44 circle with the icon alone, a centered 17 semibold title, a 34 bold large title, a 48 tall
// bottom capsule, no rules between the bars and the content, and the grouped background behind an inset List or Form.
test("a phone navigation bar matches iOS 27", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    const at = css.indexOf("/* Phone navigation bars, measured on iOS 27.2");
    assert.ok(at > 0);
    const block = css.slice(at, css.indexOf("\n}\n", at));
    assert.match(block, /\.aui-toolbar-host > \.aui-toolbar-top \{[^}]*height: 44px;[^}]*padding: 0 16px 10\.33px;[^}]*border: none;/);
    assert.match(block, /\.aui-toolbar-host > \.aui-toolbar-top \{[^}]*grid-template-columns: minmax\(max-content, 1fr\) minmax\(0, max-content\) minmax\(max-content, 1fr\);/);
    assert.match(block, /\.aui-toolbar-host > \.aui-toolbar-top > \.aui-toolbar-principal \{ justify-content: center; \}/);
    assert.match(block, /\.aui-toolbar-title \{[^}]*text-overflow: ellipsis;[^}]*font-size: 17px;[^}]*font-weight: 600;/);
    assert.match(block, /\.aui-toolbar-host > \.aui-toolbar-largetitle \{[^}]*font-size: 34px;[^}]*font-weight: 700;/);
    assert.match(block, /\.aui-toolbar-host > \.aui-toolbar-largetitle \{[^}]*margin: 2\.33px 0 8\.33px;/, "content starts 8.33 under a large title, 106 from the top of the bar");
    assert.match(block, /\.aui-toolbar-host > \.aui-toolbar-largetitle:first-child \{ margin-top: 56\.66px; \}/);
    assert.match(block, /\.aui-toolbar-host > \.aui-toolbar-bar \.aui-toolbar-button:where\(:not\(\.aui-toolbar-overflow-item\)\) \{[^}]*height: 44px;[^}]*border-radius: 999px;[^}]*color: var\(--aui-color-primary\);/);
    assert.match(block, /\.aui-toolbar-button-has-icon:where\(:not\(\.aui-toolbar-overflow-item\)\) > :not\(:first-child\) \{ display: none; \}/);
    assert.match(block, /:is\(\.aui-toolbar-button-has-icon, \.aui-toolbar-overflow-trigger\):where\(:not\(\.aui-toolbar-overflow-item\)\) \{ width: 44px; padding: 0; \}/);
    assert.match(block, /:where\(:not\(\.aui-toolbar-overflow-item\)\):focus-visible \{ box-shadow: var\(--aui-focus-ring\); \}/);
    assert.match(block, /\.aui-toolbar-host > \.aui-toolbar-bottom \.aui-toolbar-button \{ height: 48px;/);
    assert.match(block, /\.aui-toolbar-host:has\(> \.aui-toolbar-body > :is\(\.aui-list:not\(\.aui-list-style-plain, \.aui-list-style-sidebar\), \.aui-form\)(?:, [^{]*?)?\) \{ background: var\(--aui-grouped-background\); \}/);
});

// On a phone a search field is iOS 27's (iPhone 18 Pro, iOS 27.2): a gray capsule 44 tall, 16 in from each side, right
// under the bar or 8.33 under a large title, with the List's content and its first card 10 below; on the grouped gray
// of an inset List, in the bar too.
test("a phone search field matches iOS 27", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    const at = css.indexOf("/* Phone navigation bars, measured on iOS 27.2");
    const block = css.slice(at, css.indexOf("\n}\n", at));
    const inset = String.raw`\.aui-list:not\(\.aui-list-style-plain, \.aui-list-style-sidebar\)`;
    assert.match(block, /\.aui-searchable\.aui-searchable \{ gap: 10px; \}/);
    assert.match(block, /\.aui-searchable > \.aui-search-bar \{[^}]*flex-shrink: 0;[^}]*height: 44px;[^}]*margin: 0 16px;[^}]*border: none;[^}]*border-radius: 999px;[^}]*background: var\(--aui-fill-tertiary\);[^}]*font-size: 17px;/);
    assert.match(block, /\.aui-search-field::placeholder \{ color: var\(--aui-secondary\); \}/);
    assert.match(block, /\.aui-toolbar-host:has\(> \.aui-toolbar-body > \.aui-searchable\) > \.aui-toolbar-largetitle \{ margin-bottom: 8\.33px; \}/);
    assert.match(block, new RegExp(String.raw`\.aui-searchable:has\(> ${inset}[,)][^{]*\{ background: var\(--aui-grouped-background\); \}`));
    assert.match(block, new RegExp(String.raw`\.aui-toolbar-host:has\([^{]*> \.aui-toolbar-body > \.aui-searchable > ${inset}\) \{ background: var\(--aui-grouped-background\); \}`));
    for (const rows of ["", String.raw` > \.aui-list-rows:first-child`, String.raw` > \.aui-list-rows:first-child > \.aui-list-rows:first-child`]) {
        assert.match(block, new RegExp(String.raw`\.aui-searchable > \.aui-search-bar \+ ${inset}${rows} > \.aui-list-row:first-child[,{ ]`));
    }
    assert.match(block, /> \.aui-list-row:first-child \{ margin-top: 0; \}/);
});

// A grouped List in a wrapper (pull to refresh, an overlay or background, a loaded view) still gives the phone bar the
// grouped background, the large title spacing and, under a search field, the gray and the first row margin.
test("a wrapped grouped List under a phone bar draws as an unwrapped one", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    const at = css.indexOf("/* Phone navigation bars, measured on iOS 27.2");
    const block = css.slice(at, css.indexOf("\n}\n", at));
    const list = String.raw`\.aui-list:not\(\.aui-list-style-plain, \.aui-list-style-sidebar\)`;
    const wrap = String.raw`:is\(\.aui-refresh, \.aui-decorated, \.aui-loadable\)`;
    const body = String.raw`> \.aui-toolbar-body > `;
    const listOrForm = String.raw`:is\(` + list + String.raw`, \.aui-form\)`;
    assert.match(block, new RegExp(String.raw`\.aui-toolbar-host:has\(` + body + wrap + " > " + listOrForm + ", " + body + wrap + " > " + wrap + " > " + listOrForm + String.raw`,\n {8}`
        + body + String.raw`\.aui-searchable > ` + wrap + " > " + list + ", " + body + String.raw`\.aui-searchable > ` + wrap + " > " + wrap + " > " + list + String.raw`\) \{ background: var\(--aui-grouped-background\); \}`));
    assert.match(block, new RegExp(String.raw`\.aui-toolbar-host:has\(` + body + wrap + " > " + listOrForm + ", " + body + wrap + " > " + wrap + " > " + listOrForm + String.raw`\) > \.aui-toolbar-largetitle \{ margin-bottom: -26\.33px; \}`));
    assert.match(block, new RegExp(String.raw`\.aui-searchable:has\(> ` + list + ", > " + wrap + " > " + list + ", > " + wrap + " > " + wrap + " > " + list + String.raw`\) \{ background: var\(--aui-grouped-background\); \}`));
    assert.match(block, new RegExp(String.raw`\.aui-searchable > \.aui-search-bar \+ ` + wrap + " > " + list + String.raw` > \.aui-list-rows:first-child > \.aui-list-rows:first-child > \.aui-list-row:first-child[,{ ]`));
    // Two wrappers: a List with pull to refresh and an overlay, or a loaded List with pull to refresh.
    assert.match(block, new RegExp(String.raw`> \.aui-toolbar-body > ` + wrap + " > " + wrap + String.raw` > :is\(` + list + String.raw`, \.aui-form\)\) > \.aui-toolbar-largetitle`));
    assert.match(block, new RegExp(String.raw`\.aui-searchable > \.aui-search-bar \+ ` + wrap + " > " + wrap + " > " + list + String.raw` > \.aui-list-row:first-child,`));
});

// On a phone two or more items on one side of the navigation bar share one capsule, each item its content with 14 on
// either side and no gap (iOS 27.2: Nav.rvManyProbe); one item alone keeps its own capsule or circle, and each side
// hugs its items at its edge. Two items of a persistent toolbar (one span) count as two, and the count is written so
// that WebKit restyles the side when a mount is inserted at its front.
test("phone bar items on the same side share one capsule", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    const visible = String.raw`\(2 of :not\(\.aui-chrome-hidden\)\)`;
    const group = String.raw`\.aui-toolbar-host > \.aui-toolbar-top > :is\(\.aui-toolbar-leading, \.aui-toolbar-trailing\)`
        + String.raw`:has\(> :nth-child${visible}, > :nth-last-child${visible}, > \.aui-toolbar-persistent-mount > \.aui-toolbar-persistent > :nth-last-child${visible}\)`
        + String.raw`:not\(:has\(> \.aui-toolbar-button-prominent:not\(\.aui-chrome-hidden, :disabled\), > \.aui-toolbar-persistent-mount > \.aui-toolbar-persistent > \.aui-toolbar-button-prominent:not\(\.aui-chrome-hidden, :disabled\)\)\)`;
    const at = css.search(new RegExp(`\\n {4}${group} \\{\\n`));
    assert.ok(at > 0, "the shared capsule rule");
    const rule = css.slice(at, css.indexOf("\n    }\n", at));
    assert.match(rule, /\{\n {8}box-sizing: border-box;\n {8}height: 44px;\n {8}gap: 0;\n[^}]*border-radius: 999px;[^}]*box-shadow: var\(--aui-glass-shadow\)/);
    assert.match(rule, /\n {8}& \.aui-toolbar-button:where\(:not\(\.aui-toolbar-overflow-item\)\) \{[^}]*width: auto;[^}]*padding: 0 14px;[^}]*border: none;[^}]*background: none;/);
    assert.match(rule, /\n {8}& \.aui-toolbar-button:where\(:not\(\.aui-toolbar-overflow-item, :focus-visible\)\) \{ box-shadow: none; \}/);
    assert.match(rule, /\n {8}& > :not\(\.aui-toolbar-button, \.aui-toolbar-overflow, \.aui-toolbar-persistent-mount\) \{ margin-inline: 14px; \}/);
    assert.match(css, /\n {4}\.aui-toolbar-host > \.aui-toolbar-top > \.aui-toolbar-leading \{ justify-self: start; \}\n {4}\.aui-toolbar-host > \.aui-toolbar-top > \.aui-toolbar-trailing \{ justify-self: end; \}\n/);
});

// iOS 27.2 draws a Menu in a navigation bar as a Button: a capsule 44 tall in the label color, or its title alone in a
// shared capsule with 12 on either side (probes Nav.menuProbe and Nav.menuGroupProbe). A Menu in the "..." panel is not
// a bar item.
test("a Menu in a phone bar looks like a bar Button", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    const trigger = String.raw`\.aui-toolbar-host > \.aui-toolbar-bar \.aui-menu\.aui-chrome-item:where\(:not\(\.aui-toolbar-overflow-items \*\)\) > \.aui-menu-trigger`;
    assert.match(css, new RegExp(trigger + String.raw` \{[^}]*height: 44px;[^}]*padding: 0 15\.5px;[^}]*border-radius: 999px;[^}]*color: var\(--aui-color-primary\);[^}]*font-weight: 500;`));
    assert.match(css, new RegExp(trigger + String.raw`:focus-visible \{ box-shadow: var\(--aui-focus-ring\); \}`));
    assert.match(css, /\.aui-toolbar-host > \.aui-toolbar-bottom \.aui-menu\.aui-chrome-item > \.aui-menu-trigger \{ height: 48px; padding: 0 11\.25px; \}/);
    // In a shared capsule, also a persistent toolbar Menu inside its span; not a Menu in the "..." panel.
    const shared = String.raw`& \.aui-menu\.aui-chrome-item:where\(:not\(\.aui-toolbar-overflow-item\)\)`;
    assert.match(css, new RegExp(shared + String.raw` \{ margin-inline: 12px; \}`));
    assert.match(css, new RegExp(shared + String.raw` > \.aui-menu-trigger \{[^}]*width: auto;[^}]*height: 42px;[^}]*padding: 0;[^}]*border: none;[^}]*background: none;`));
    // In the title slot a Menu is its title alone (Nav.rvEdgeMenuProbe).
    assert.match(css, /\.aui-toolbar-principal > \.aui-menu\.aui-chrome-item > \.aui-menu-trigger \{ min-width: 0; padding: 0; border: none; background: none; \}/);
});

// iOS 27.2 draws a Toggle in a navigation bar as a button with its title, in a capsule as a Button is; when on, the
// title sits in an accent pill 36 tall, inset 5 from the sides of the capsule (probes Nav.toggleProbe and
// Nav.toggleTopProbe). A Toggle with a style of its own, or one in the "..." panel, is not a bar item.
test("a Toggle in a phone bar is a capsule button with an accent pill when on", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    const toggle = String.raw`\.aui-toolbar-host > \.aui-toolbar-bar \.aui-toggle\.aui-toggle-default\.aui-chrome-item:where\(:not\(\.aui-toolbar-overflow-items \*\)\)`;
    assert.match(css, new RegExp(toggle + String.raw` \{[^}]*flex: none;[^}]*height: 44px;[^}]*padding: 0 5px;[^}]*border-radius: 999px;[^}]*color: var\(--aui-color-primary\);`));
    assert.match(css, /\.aui-toolbar-host > \.aui-toolbar-bottom \.aui-toggle\.aui-toggle-default\.aui-chrome-item \{ height: 48px; \}/);
    assert.match(css, new RegExp(toggle + String.raw` > \.aui-toggle-visual \{ display: none; \}`));
    assert.match(css, new RegExp(toggle + String.raw` > \.aui-toggle-title \{[^}]*height: 36px;[^}]*padding: 0 10\.5px;[^}]*border-radius: 999px;`));
    assert.match(css, new RegExp(toggle + String.raw` > input:checked ~ \.aui-toggle-title \{ background: var\(--aui-color-accent\); color: #fff; \}`));
    assert.match(css, new RegExp(toggle + String.raw`:has\(> input:focus-visible\) \{ box-shadow: var\(--aui-focus-ring\); \}`));
    assert.match(css, new RegExp(toggle + String.raw`:has\(> input:disabled\) \{ opacity: 1; \}`));
    assert.match(css, new RegExp(toggle + String.raw` > input:disabled:checked ~ \.aui-toggle-title \{ background: color-mix\(in srgb, var\(--aui-color-primary\) 30%, var\(--aui-background\)\);`));
    assert.match(css, /& \.aui-toggle\.aui-toggle-default\.aui-chrome-item:where\(:not\(\.aui-toolbar-overflow-items \*\)\) > \.aui-toggle-title \{ padding: 0 7px; \}/);
    assert.match(css, /& \.aui-toggle\.aui-toggle-default\.aui-chrome-item:where\(:not\(\.aui-toolbar-overflow-items \*\)\) \{[^}]*margin-inline: 4px;[^}]*border: none;[^}]*background: none;/);
});

// A disabled Menu was drawn at full strength everywhere. It now dims as a disabled Button does, and in a phone bar it
// grays its label inside a whole capsule, as a disabled bar Button does (iOS 27.2: Nav.rvEdgeMenuProbe).
test("a disabled Menu dims, and in a phone bar grays its label", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    assert.match(css, /\n\.aui-menu-trigger:disabled \{ opacity: 0\.4; cursor: default; \}\n/);
    assert.match(css, /\n\.aui-menu-trigger:where\(:not\(:disabled\)\):hover \{/);
    assert.match(css, /\n {4}\.aui-toolbar-host > \.aui-toolbar-bar \.aui-menu\.aui-chrome-item > \.aui-menu-trigger:disabled \{ opacity: 1; color: color-mix\(in srgb, var\(--aui-color-primary\) 34%, var\(--aui-background\)\); \}\n/);
});

// iOS 27.2 draws a Menu in a bar whose label is a Label with an icon as the icon alone, in a 44 circle (48 in the bottom
// bar), as for an Image label (Nav.menuLabelProbe). The title stays readable by screen readers.
test("a Menu with a Label in a phone bar shows the icon alone", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    const trigger = String.raw`\.aui-toolbar-host > \.aui-toolbar-bar \.aui-menu\.aui-chrome-item:where\(:not\(\.aui-toolbar-overflow-items \*\)\) > \.aui-menu-trigger`;
    assert.match(css, new RegExp(trigger + String.raw`:has\(> :is\(\.aui-image, \.aui-label-has-icon\)\) \{ justify-content: center; width: 44px; padding: 0; \}`));
    assert.match(css, /\.aui-toolbar-bottom \.aui-menu\.aui-chrome-item > \.aui-menu-trigger:has\(> :is\(\.aui-image, \.aui-label-has-icon\)\) \{ width: 48px; \}/);
    assert.match(css, new RegExp(trigger + String.raw` > \.aui-label-has-icon > \.aui-label-title \{[^}]*position: absolute;[^}]*clip-path: inset\(50%\);`));
});

// On a phone a window root view shorter than the screen sits in the middle of it, as iOS 27.2 places one (owner
// 2026-12-16: center it as iOS does); one taller starts at the top (auto margins never go below zero), and a root view
// that fills the screen on iOS grows to the container. All with no specificity, so a host page rule wins.
test("on a phone a short window root view is centered and a filling one grows", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    assert.match(css, /\n:where\(\.aui-size-compact\):where\(:has\(> \.aui-window\)\) \{ display: flex; flex-direction: column; \}\n/);
    assert.match(css, /\n:where\(\.aui-size-compact\) > :where\(\.aui-window\) \{ margin-block: auto; \}\n/);
    assert.match(css, /\n:where\(\.aui-size-compact\) > :where\(\.aui-window\.aui-expands-h\) \{\n\s+flex: 1 0 auto;\n\s+margin-block: 0;\n\}/);
    // A view that scrolls itself takes exactly the container's height and scrolls inside it, as on iOS.
    assert.match(css, /\n:where\(\.aui-size-compact\) > :where\(\.aui-window:is\(\.aui-nav-stack, \.aui-nav-split, \.aui-tabview, \.aui-list, \.aui-form, \.aui-scroll, \.aui-table-scroll\)\) \{\n\s+flex: 1 1 auto;\n\s+min-height: 0;\n\s+margin-block: 0;\n\}/);
    // In the app shell the stage keeps a tall window reachable from its top and the window centered across.
    assert.match(css, /\n:where\(\.aui-size-compact\)\.aui-app-stage \{ justify-content: flex-start; align-items: center; \}\n/);
    assert.doesNotMatch(css, /:where\(\.aui-size-regular\)[^{]*> :where\(\.aui-window\) \{ margin-block: auto; \}/);
});

// A field placeholder on a phone is in the iOS placeholderText color (197, 197, 199 over white on iOS 27.2); the
// desktop keeps the secondary text color.
test("on a phone a field placeholder is in the iOS placeholder color", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    assert.match(css, /--aui-placeholder: rgba\(60, 60, 67, 0\.30\);/);
    const at = css.indexOf("/* Phone: iOS's default field style is plain");
    const block = css.slice(at, css.indexOf("/* searchable: an inline search field", at));
    assert.match(block, /\n:where\(\.aui-size-compact\) \{/);
    assert.match(block, /\n    :is\(\.aui-textfield, \.aui-securefield\)::placeholder \{ color: var\(--aui-placeholder\); \}\n/);
    assert.match(css, /\n\.aui-textfield::placeholder, \.aui-securefield::placeholder \{ color: var\(--aui-color-secondary\); \}\n/);
});

// iOS collapses a NavigationSplitView in the compact size class whatever its width (iOS 27.2:
// NavigationSplitView.template, framed 760 wide, shows one column); the web collapsed one only below 640.
test("on a phone a split view is collapsed whatever its frame, and it expands again on a wide screen", () => {
    const split = { type: "NavigationSplitView", id: 1, properties: { frame: { minWidth: 800 } },
        sidebar: { type: "Text", id: 2, properties: { text: "Side" } },
        detail: { type: "Text", id: 3, properties: { text: "Detail" } } };
    const find = (node) => node.className?.split?.(/\s+/).includes("aui-nav-split") ? node : [...(node.children ?? [])].map(find).find(Boolean);
    setSizeClass("compact");
    const container = makeElement("div");
    const win = Window.fromJSON(split, undefined, makeLogger());
    win.present(container);
    const node = find(container);
    assert.equal(node.dataset.compact, "true");
    setSizeClass("regular");
    assert.equal(node.dataset.compact, undefined, "a desktop split this wide has two columns");
    setSizeClass("compact");
    assert.equal(node.dataset.compact, "true");
});

// On a phone the primary and secondary colors are the iOS label and secondaryLabel (iOS 27.2, measured in
// List.insertElement: a headline (0, 0, 0), a secondary subheadline (138, 138, 142)); the desktop keeps the macOS ones.
test("on a phone the primary and secondary colors are the iOS label colors", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    assert.match(css, /\n:where\(\.aui-size-compact\) \{\n    --aui-color-primary: #000000;\n    --aui-primary: #000000;\n    --aui-color-secondary: var\(--aui-secondary\);\n\}/);
    assert.match(css, /\n    :where\(\.aui-size-compact\) \{\n        --aui-color-primary: #ffffff;\n        --aui-primary: #ffffff;\n    \}/, "white in dark mode");
    assert.match(css, /\n    --aui-color-primary: #1d1d1f;\n    --aui-color-secondary: #6e6e73;/, "the desktop keeps its colors");
});

test("on a phone a shown placeholder too long for its field ends in an ellipsis, as on iOS", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    assert.match(css, /\n:where\(\.aui-size-compact\) :is\(input\.aui-textfield, input\.aui-securefield\):placeholder-shown \{ text-overflow: ellipsis; \}/);
});

// Phone chrome glass (bar items, the back button, the tab bar, a phone menu, the bottom search field) has the iOS rim and
// faint shadow (iOS 27.2, the Toolbar demo over the grouped gray: the rim 200 to 215 at the top and bottom, the shadow 1 to 3 darker).
test("on a phone chrome glass has a darker rim and a faint shadow, as on iOS", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    assert.match(css, /\n:where\(\.aui-size-compact\) \{\n    --aui-glass-rim: color-mix\(in srgb, var\(--aui-color-primary\) 14%, var\(--aui-background\)\);\n    --aui-glass-shadow: 0 2px 12px rgba\(0, 0, 0, 0\.03\);\n\}/);
    assert.equal((css.match(/border: 1px solid var\(--aui-glass-rim\);/g) ?? []).length, 9, "every glass surface takes the rim");
    assert.equal((css.match(/box-shadow: var\(--aui-glass-shadow\);/g) ?? []).length, 8, "and the shadow");
    assert.doesNotMatch(css, /0 4px 16px rgba\(0, 0, 0, 0\.08\)/, "no glass keeps the old heavy shadow");
});
