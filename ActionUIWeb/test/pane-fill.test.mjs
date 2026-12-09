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

test("only a pane holding a shown filling view, bare or in a toolbar host or under a search field, becomes a column", () => {
    // A column stretches a Button or a Text across the pane, so a pane without a filling view stays a block; the
    // gate is under :where so the split view's compact rules still hide a pane.
    const gate = new RegExp(`${escape(PANES)}:where\\(:has\\(([^{]*)\\)\\) \\{ display: flex; flex-direction: column; \\}`);
    const match = css.match(gate);
    assert.ok(match, "the gated column rule is present");
    const has = match[1].replace(/\s+/g, " ");
    assert.match(has, /> \.aui-expands-h:not\(\[style\*="display: none"\]\)/);
    assert.match(has, /> \.aui-searchable:not\(\[style\*="display: none"\]\) > \.aui-expands-h/);
    assert.match(has, /> \.aui-toolbar-host:not\(\[style\*="display: none"\]\) > \.aui-toolbar-body > \.aui-expands-h/);
    assert.match(has, /> \.aui-toolbar-host:not\(\[style\*="display: none"\]\) > \.aui-toolbar-body > \.aui-searchable > \.aui-expands-h/);
});

test("a view that fills its height fits a page or a tab, and fills at least a split view's scrolling pane", () => {
    assert.match(css, /:is\(\.aui-nav-stack-body, \.aui-tab-panel\) > :is\(\.aui-expands-h, \.aui-searchable, \.aui-toolbar-host\) \{ flex: 1 1 auto; min-height: 0; \}/);
    assert.match(css, /:is\(\.aui-nav-split-sidebar, \.aui-nav-split-content, \.aui-nav-split-detail\) > :is\(\.aui-expands-h,[^{]*\.aui-toolbar-host:has\([^{]*\) \{ flex: 1 0 auto; \}/);
});

test("a toolbar host and a search field pass the pane's height on to the filling view", () => {
    assert.match(css, new RegExp(`${escape(PANES)} > \\.aui-toolbar-host\\s+> \\.aui-toolbar-body:has\\(> \\.aui-expands-h, > \\.aui-searchable > \\.aui-expands-h\\) \\{ flex: 1 1 auto; min-height: 0; display: flex; flex-direction: column; \\}`));
    assert.match(css, new RegExp(`${escape(PANES)} > \\.aui-searchable > \\.aui-expands-h,\\n`));
    assert.match(css, new RegExp(`${escape(PANES)} > \\.aui-toolbar-host > \\.aui-toolbar-body > \\.aui-searchable > \\.aui-expands-h \\{ flex: 1 1 auto; min-height: 0; \\}`));
});
