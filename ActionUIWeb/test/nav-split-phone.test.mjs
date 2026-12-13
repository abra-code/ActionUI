// On a phone a collapsed NavigationSplitView shows its sidebar alone until a row is picked, and one with no selection
// shows only its sidebar, whatever its columnVisibility (iOS 27.2, iPhone 18 Pro, measured with each columnVisibility).
// A narrow desktop split keeps its stacked panes, as macOS never collapses one.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

test("on a phone a collapsed split shows its sidebar alone, on the window's background, until a row is picked", () => {
    assert.match(css, /\n:where\(\.aui-size-compact\) \.aui-nav-split\[data-compact="true"\]:not\(\[data-compact-pane="detail"\]\) \.aui-nav-split-sidebar \{ display: flex; flex: 1 1 auto; background: none; \}/);
    assert.match(css, /\n:where\(\.aui-size-compact\) \.aui-nav-split\[data-compact="true"\]:not\(\[data-compact-pane="detail"\]\) \.aui-nav-split-sidebar\[role="listbox"\] \{ display: block; \}/,
        "a flex column like every pane, so a List fills it; a selection-driven split's rows stay a block");
});

test("on a phone a split with no selection hides its content and detail columns; on a desktop they stay stacked", () => {
    assert.match(css, /\n:where\(\.aui-size-compact\) \.aui-nav-split\[data-compact="true"\]:not\(\[data-compact-pane\]\) :is\(\.aui-nav-split-content, \.aui-nav-split-detail\) \{ display: none; \}/);
    assert.doesNotMatch(css, /\n\.aui-nav-split\[data-compact="true"\]:not\(\[data-compact-pane\]\)/, "not outside the phone size class");
});

// The sidebar's own bar for the persistent items (a static split's on a phone, a selection-driven split's with nothing
// selected) sits above the sidebar's content and does not take the free height a List below it takes.
test("the sidebar's bar for the persistent items does not grow", () => {
    assert.match(css, /\n\.aui-nav-split-sidebar > \.aui-toolbar-host\.aui-nav-split-sidebar-bar \{ flex: 0 0 auto; \}/);
});
