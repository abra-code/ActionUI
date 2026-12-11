// Tests for how a NavigationStack page, a tab and a split view's panes let a view that fills its height fill the pane
// (theme.css), as SwiftUI gives their content the whole pane (measured on macOS: a VStack of a Color, a List and a
// Color in a 300-tall NavigationStack, Tab or sidebar puts the last Color at 280).

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
const PANES = ":is(.aui-nav-stack-body, .aui-tab-panel, .aui-nav-split-sidebar, .aui-nav-split-content, .aui-nav-split-detail)";
const escape = (text) => text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");

test("a NavigationStack page and a tab fill their host, as blocks", () => {
    assert.match(css, /\.aui-nav-stack-pane \{[^}]*flex: 1 1 auto;/);
    assert.match(css, /\.aui-nav-stack-body \{ min-height: 0; flex: 1 1 auto; \}/);
    assert.match(css, /\.aui-tabview-content \{[^}]*flex: 1 1 auto; min-height: 0; display: flex; flex-direction: column;/);
    assert.match(css, /\.aui-tab-panel \{ flex: 1 1 auto; min-height: 0; \}/);
});

test("every pane is a column; a hidden pane keeps its inline display: none", () => {
    assert.match(css, new RegExp(`${escape(PANES)} \\{ display: flex; flex-direction: column; \\}`));
});

test("a view that fills its height fits a page or a tab, and fills at least a split view's scrolling pane", () => {
    // A frame with an infinite maximum height (aui-fill-height) fills as a view marked aui-expands-h does, and so does a
    // bare shape or Color (aui-shape), which fills any proposal.
    assert.match(css, /:is\(\.aui-nav-stack-body, \.aui-tab-panel\) > :is\(\.aui-expands-h, \.aui-fill-height, \.aui-searchable, \.aui-toolbar-host, \.aui-shape\) \{ flex: 1 1 auto; min-height: 0; \}/);
    assert.match(css, /:is\(\.aui-nav-split-sidebar, \.aui-nav-split-content, \.aui-nav-split-detail\) > :is\(\.aui-expands-h, \.aui-fill-height, \.aui-searchable, \.aui-toolbar-host, \.aui-shape\) \{ flex: 1 0 auto; \}/);
});

test("a toolbar host and a search field always fill the pane and pass its height on to the filling view", () => {
    const fills = ":is(.aui-expands-h, .aui-fill-height, .aui-shape)";
    assert.match(css, new RegExp(`${escape(PANES)} > \\.aui-toolbar-host\\s+> \\.aui-toolbar-body \\{ flex: 1 1 auto; min-height: 0; display: flex; flex-direction: column; \\}`));
    assert.match(css, new RegExp(`${escape(`${PANES} > .aui-searchable > ${fills},`)}\\n`));
    assert.match(css, new RegExp(escape(`${PANES} > .aui-toolbar-host > .aui-toolbar-body > .aui-searchable > ${fills} { flex: 1 1 auto; min-height: 0; }`)));
});

// SwiftUI centers a view that does not fill in a NavigationStack page, a tab and a split view's panes (macOS 27
// renderings: a Text, a VStack, a Form); auto margins center it and still let a taller view start at the top. A view
// fills a way when it is marked aui-expands-*, is a frame with an infinite maximum (aui-fill-*), or is a LoadableView
// holding such a view; the split view's back button is never centered.
test("a view that does not fill is centered in a pane, bare, in a toolbar host or under a search field", () => {
    for (const [axis, fill, margin] of [["h", "height", "margin-block"], ["w", "width", "margin-inline"]]) {
        const fills = `.aui-expands-${axis}, .aui-fill-${fill}, .aui-shape, .aui-loadable:has(> .aui-expands-${axis}, > .aui-fill-${fill})`;
        assert.match(css, new RegExp(`${escape(`${PANES} > :not(.aui-toolbar-host, .aui-searchable, .aui-nav-split-back):not(${fills}),`)}\\n`));
        assert.match(css, new RegExp(`${escape(`${PANES} > .aui-toolbar-host > .aui-toolbar-body > :not(.aui-searchable):not(${fills}),`)}\\n`));
        assert.match(css, new RegExp(escape(`${PANES} > :is(.aui-searchable, .aui-toolbar-host > .aui-toolbar-body > .aui-searchable) > :not(.aui-search-bar, ${fills}) { ${margin}: auto; }`)));
    }
});

test("a selection-driven split's sidebar of rows stays a block, so its rows stack from the top at full width", () => {
    // The column rule is one class; the attribute rule outranks it and still loses to the compact and
    // columnVisibility rules that hide the sidebar.
    assert.match(css, /\n\.aui-nav-split-sidebar\[role="listbox"\] \{ display: block; \}/);
});

test("a frame with a finite maximum grows up to it in a pane, bare, in a toolbar host or under a search field", () => {
    for (const [axis, rule] of [["width", "width: 100%;"], ["height", "flex-grow: 1;"]]) {
        assert.match(css, new RegExp(`${escape(`${PANES} > .aui-cap-${axis},`)}\\n`));
        assert.match(css, new RegExp(`${escape(`${PANES} > .aui-toolbar-host > .aui-toolbar-body > .aui-cap-${axis},`)}\\n`));
        assert.match(css, new RegExp(escape(`${PANES} > :is(.aui-searchable, .aui-toolbar-host > .aui-toolbar-body > .aui-searchable) > .aui-cap-${axis} { ${rule} }`)));
    }
});
