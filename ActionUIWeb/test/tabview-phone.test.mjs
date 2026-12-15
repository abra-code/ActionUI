// On a phone a TabView's bar is iOS 27's floating capsule at the bottom (measured, iPhone 18 Pro, iOS 27.2, TabView):
// 63 tall, tabs about 89 wide, 20.33 above the TabView's bottom and 15.67 below its content; the selected tab on a gray
// capsule 4.67 inside the bar, in the accent color; a sidebarAdaptable TabView takes the same bar.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
const start = css.indexOf("/* On a phone a TabView's bar floats at the bottom");
const block = css.slice(start, css.indexOf("\n}\n", start));

test("on a phone the bar is a capsule at the bottom, 63 tall and as wide as its tabs, any TabView style", () => {
    assert.ok(start > 0);
    // A page TabView, a pager with page dots on iOS, keeps the strip.
    const tv = String.raw`\.aui-tabview\.aui-tabview:not\(\[data-aui-tab-style="page"\], \[data-aui-tab-style="verticalPage"\]\)`;
    assert.match(block, new RegExp(String.raw`\n    ${tv} \{ flex-direction: column-reverse; align-items: stretch; \}`));
    assert.equal((block.match(/\.aui-tabview\.aui-tabview(?!:not\(\[data-aui-tab-style="page"\])/g) ?? []).length, 0, "every rule leaves a page TabView out");
    assert.match(block, /\.aui-tabview\.aui-tabview:not\([^)]*\) > \.aui-tabbar \{[^}]*align-self: center;[^}]*height: 63px;[^}]*margin: 15\.67px 0 20\.33px;\n\s+padding: 3\.67px;[^}]*border: 1px solid[^}]*border-radius: 999px;/);
    // A width, not a flex basis: a flex basis does not count in the bar's own width, which shrank the tabs to their text.
    assert.match(block, /> \.aui-tab \{[^}]*flex: 0 1 auto;\n\s+width: 89px;/);
    assert.doesNotMatch(block, /aui-tabview-sidebar/, "the same bar for every style");
});

test("on a phone the selected tab is on a gray capsule in the accent color, the title at the bottom with or without an icon", () => {
    assert.match(block, /> \.aui-tab-selected \{\n\s+color: var\(--aui-color-accent\);\n\s+background: color-mix\(in srgb, var\(--aui-color-primary\) 8%, var\(--aui-background\)\);/);
    assert.match(block, /> \.aui-tab > \.aui-tab-title \{ max-width: 100%; margin-top: auto;/);
    assert.match(block, /> \.aui-tab > \.aui-tab-badge \{\n\s+position: absolute;\n\s+top: 0;\n\s+inset-inline-start: calc\(50% \+ 6px\);[^}]*white-space: nowrap;/);
});
