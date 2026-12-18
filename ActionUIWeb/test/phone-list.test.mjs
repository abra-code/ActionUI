// Tests for a List on a phone (List.js, theme.css): iOS's default List is the inset-grouped one, as a phone Form
// (measured on iOS 26: disclosure-list-children, list-in-vstack-shares): rows on a rounded card 16 in and 35 from the
// top, at least 52 tall with their content 20 in; a DisclosureGroup row's children rows of their own.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => { installDom(); });

function build(raw, rows = null) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const node = buildElementView(element, ctx);
    if (rows) model.setElementState(raw.id, "content", rows);
    return node;
}

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

test("a DisclosureGroup row of a List is marked for the phone rows, its children padded as a Form's", () => {
    const list = build({ type: "List", id: 1, children: [
        { type: "Text", id: 2, properties: { text: "Inbox" } },
        { type: "DisclosureGroup", id: 3, properties: { title: "Folders", isExpanded: true }, children: [
            { type: "Color", id: 4, properties: { color: "red", frame: { width: 50, height: 20 } } }] }] });
    const group = list.children[1].children[0];
    assert.ok(group.classList.contains("aui-form-disclosure"));
    const content = [...group.children].find((child) => child.classList.contains("aui-disclosure-content"));
    assert.equal(content.children[0].style.getPropertyValue("--aui-form-row-pad"), "16px");
});

test("a template DisclosureGroup row is marked as one in children mode, and so is a sidebar one", () => {
    const template = { type: "DisclosureGroup", properties: { title: "$1", isExpanded: true }, children: [
        { type: "Color", properties: { color: "red", frame: { width: 50, height: 20 } } }] };
    const list = build({ type: "List", id: 1, template }, [["A"], ["B"]]);
    assert.equal(list.children.length, 2);
    for (const row of list.children) assert.ok(row.children[0].classList.contains("aui-form-disclosure"));
    const sidebar = build({ type: "List", id: 1, properties: { listStyle: "sidebar" }, children: [
        { type: "DisclosureGroup", id: 3, properties: { title: "Folders" }, children: [{ type: "Text", id: 4, properties: { text: "A" } }] }] });
    // On a phone a sidebar is an inset grouped List, its group children rows of their own (measured on iOS 27.2).
    assert.ok(sidebar.children[0].children[0].classList.contains("aui-form-disclosure"));
});

test("a row's separator color reaches the phone separator", () => {
    const list = build({ type: "List", id: 1, properties: { listRowSeparatorTint: "red" }, children: [{ type: "Text", id: 2, properties: { text: "A" } }] });
    const row = list.children[0];
    assert.ok(row.style.borderBottomColor, "the desktop separator");
    assert.equal(row.style.getPropertyValue("--aui-list-separator"), row.style.borderBottomColor);
});

test("the phone rules: the inset-grouped look by default, insets as row margins, rows that keep their height", () => {
    const start = css.indexOf("/* Phone: iOS's default List is the inset-grouped one");
    assert.ok(start > 0);
    const phone = css.slice(start, css.indexOf("\n}\n", start));
    assert.match(phone, /\.aui-list\.aui-list:not\(\.aui-list-style-plain, \.aui-list-style-sidebar\) \{\n        gap: 0;\n        padding: 0;/);
    assert.match(phone, /flex-shrink: 0;\n        justify-content: center;\n        align-items: flex-start;\n        min-height: 52px;\n        margin-left: var\(--aui-list-margin-left, 16px\);\n        margin-right: var\(--aui-list-margin-right, 16px\);\n        padding: 15px 20px;/);
    assert.match(phone, /> \.aui-list-row\.aui-list-row:first-child,\n[^{]*\.aui-list-row-card-first \{ margin-top: 35px;/);
    assert.match(phone, /> \.aui-list-row\.aui-list-row:last-child,\n[^{]*\.aui-list-row-end \{ margin-bottom: 35px;/);
    assert.match(phone, /inset: auto var\(--aui-list-separator-right, var\(--aui-list-separator-inset, 20px\)\) 0 var\(--aui-list-separator-left, var\(--aui-list-separator-inset, 20px\)\);\n        height: 1px;\n        background: var\(--aui-list-separator, var\(--aui-phone-row-separator\)\);/);
    // Not content-visibility auto (the desktop row's): WebKit left the content without a layout after a switch back.
    assert.equal((phone.match(/position: relative;\n        content-visibility: visible;\n        display: flex;/g) ?? []).length, 2);
    assert.match(phone, /padding: 15px 20px;\n        border: none;\n        border-radius: 0;/, "no inset-style corners on the middle rows");
    assert.match(phone, /, \.aui-swipe-row\) \{ align-self: stretch; \}/, "a swipe row spans its row");
    assert.match(css, /:is\(\.aui-form, \.aui-list\) \.aui-form-disclosure > \.aui-disclosure-title\.aui-disclosure-title/);
});

test("the phone window is iOS's systemBackground, white or black, and a plain List draws on it", () => {
    assert.match(css, /:where\(\.aui-size-compact\) \{ --aui-window-background: #ffffff; \}\n@media \(prefers-color-scheme: dark\) \{\n    :where\(\.aui-size-compact\) \{ --aui-window-background: #000000; \}\n\}/);
    assert.match(css, /\.aui-list\.aui-list\.aui-list-style-plain \{ border: none; border-radius: 0; overflow-y: auto; background: var\(--aui-window-background\); --aui-swipe-rest: var\(--aui-window-background\); \}/);
});

// iOS 27.2 (List.disclosureProbe): a DisclosureGroup row's title and children are separated as the List's rows, each line
// from the row's own leading edge (a child's, 20 further in) to the row's trailing content edge; the last child's line is
// the List row's; the lines beside a selected title or child are gone; the chevron is the label color.
test("on a phone a DisclosureGroup's rows in a List are separated as iOS 27 separates them", () => {
    const start = css.indexOf("/* Phone: iOS's default List is the inset-grouped one");
    const phone = css.slice(start, css.indexOf("\n}\n", start));
    // In the inset and the plain List and a Form (iOS 27.2: List.plainProbe); a sidebar keeps its own rows.
    const insetList = String.raw`\.aui-list:not\(\.aui-list-style-sidebar\)`;
    const inset = String.raw`:is\(\.aui-form, ${insetList}\)`;
    assert.match(phone, new RegExp(String.raw`\n    ${inset} \.aui-form-disclosure:is\(\[open\]:has\(> \.aui-disclosure-content > \*\), \.aui-disclosure-content > \*\) > \.aui-disclosure-title::before,`));
    assert.match(phone, new RegExp(String.raw`\n    ${inset} \.aui-form-disclosure > \.aui-disclosure-title::before \{ inset: auto 0 0; \}`));
    assert.match(phone, new RegExp(String.raw`\n    ${inset} \.aui-form-disclosure > \.aui-disclosure-content \{ container-type: inline-size; \}`));
    assert.match(phone, /> :not\(\.aui-form-disclosure, \.aui-form\)::after \{\n\s+inset-inline-start: 0;\n\s+bottom: calc\(-1 \* var\(--aui-form-row-pad, 15px\)\);\n\s+width: 100cqw;\n\s+\}/);
    assert.match(phone, new RegExp(String.raw`\n    :is\(${insetList}, ${insetList} > \.aui-list-rows, ${insetList} > \.aui-list-rows > :where\(\.aui-list-rows\)\) > \.aui-list-row:has\(> \.aui-form-disclosure\[open\] > \.aui-disclosure-content > \*\)::after,\n    \.aui-form \.aui-form-disclosure\.aui-form-row\[open\]:has\(> \.aui-disclosure-content > \*\)::after \{ display: none; \}`));
    assert.doesNotMatch(phone, /\n    \.aui-list \.aui-form-disclosure > \.aui-disclosure-content \{ container-type/, "not in a sidebar");
    // Beside a selection: the line above a selected nested title too, and the lines at the bottom of a group at any depth
    // (its last child's, or a closed last nested group's title line), for the last row and above a selection.
    assert.match(phone, /> :is\(\.aui-list-subrow-selected, :has\(\+ \.aui-list-subrow-selected, \+ \.aui-form-disclosure > \.aui-disclosure-title\.aui-list-subrow-selected\)\)::after,/);
    assert.match(phone, /> :last-child:not\(\.aui-form, \.aui-disclosure-content > :not\(:last-child\) \*\)::after,/);
    assert.match(phone, /\.aui-form-disclosure:last-child:not\(\[open\]:has\(> \.aui-disclosure-content > \*\), \.aui-disclosure-content > :not\(:last-child\) \*\) > \.aui-disclosure-title::before,/);
    assert.match(css, /:is\(\.aui-form, \.aui-list\) \.aui-form-disclosure > \.aui-disclosure-title::after \{ border-color: currentColor; \}/);
});

// iOS 27.2, iPhone 18 Pro (List.plainProbe): a plain List's rows are 52 tall, the content 16 in, and every row has a
// separator 16 from both edges, the last row included; so does the bottom of a DisclosureGroup that is the last row.
test("on a phone a plain List's rows are drawn as on iOS 27", () => {
    const start = css.indexOf("/* Phone: iOS's default List is the inset-grouped one");
    const phone = css.slice(start, css.indexOf("\n}\n", start));
    assert.match(phone, /:is\(\.aui-list-style-plain, \.aui-list-style-plain > \.aui-list-rows, \.aui-list-style-plain > \.aui-list-rows > :where\(\.aui-list-rows\)\) > \.aui-list-row\.aui-list-row \{[^}]*min-height: 52px;\n\s+padding: 15px var\(--aui-list-margin-right, 16px\) 15px var\(--aui-list-margin-left, 16px\);/);
    assert.match(phone, /:is\(\.aui-list-style-plain, \.aui-list-style-plain > \.aui-list-rows, \.aui-list-style-plain > \.aui-list-rows > :where\(\.aui-list-rows\), \.aui-list-style-inset, \.aui-list-style-inset > \.aui-list-rows, \.aui-list-style-inset > \.aui-list-rows > :where\(\.aui-list-rows\)\) > \.aui-list-row:not\(\.aui-list-row-no-separator\)::after \{[^}]*inset: auto var\(--aui-list-margin-right, 16px\) 0 var\(--aui-list-margin-left, 16px\);\n\s+height: 1px;\n\s+background: var\(--aui-list-separator, var\(--aui-phone-row-separator\)\);/);
    // The last row of a card (List.js markListRows), or of a List of data rows; not in a plain or an inset List.
    assert.match(phone, /:is\(\.aui-list, \.aui-list > \.aui-list-rows, \.aui-list > \.aui-list-rows > :where\(\.aui-list-rows\)\) > \.aui-list-row:is\(:is\(\.aui-list > :last-child, \.aui-list-row-card-last\):not\(:is\(\.aui-list-style-plain, \.aui-list-style-plain > \.aui-list-rows, \.aui-list-style-plain > \.aui-list-rows > :where\(\.aui-list-rows\), \.aui-list-style-inset, \.aui-list-style-inset > \.aui-list-rows, \.aui-list-style-inset > \.aui-list-rows > :where\(\.aui-list-rows\)\) > \*\), \.aui-list-row-no-separator, \.aui-list-row-before-swiped, \.aui-list-row-before-selected:not\(\.aui-list-row-own-background\)[,)]/);
});

test("on a phone an inset List's card has iOS 27's 26-point corners, so a one-row List is a capsule", () => {
    // The rules for a data List's rows double the class: they must outweigh the phone row rule's square corners
    // (a data List, or a NavigationStack's List of destinations, lost its rounded card once).
    // A card's first and last rows: a data List's, or as List.js marks them (markListRows): the List's, a run's between
    // Sections, or a Section's, with a Group's rows in the card around them (iOS 27.2: List.section_insetGrouped).
    assert.match(css, /\.aui-list:not\(\.aui-list-style-plain, \.aui-list-style-sidebar\) > \.aui-list-row\.aui-list-row:first-child,\n\s+:is\(\.aui-list:not\(\.aui-list-style-plain, \.aui-list-style-sidebar\), \.aui-list:not\(\.aui-list-style-plain, \.aui-list-style-sidebar\) > \.aui-list-rows, \.aui-list:not\(\.aui-list-style-plain, \.aui-list-style-sidebar\) > \.aui-list-rows > :where\(\.aui-list-rows\)\) > \.aui-list-row\.aui-list-row-card-first \{ margin-top: 35px; border-start-start-radius: 26px; border-start-end-radius: 26px; \}/);
    assert.match(css, /\.aui-list:not\(\.aui-list-style-plain, \.aui-list-style-sidebar\) > \.aui-list-row\.aui-list-row:last-child,\n\s+:is\(\.aui-list:not\(\.aui-list-style-plain, \.aui-list-style-sidebar\), \.aui-list:not\(\.aui-list-style-plain, \.aui-list-style-sidebar\) > \.aui-list-rows, \.aui-list:not\(\.aui-list-style-plain, \.aui-list-style-sidebar\) > \.aui-list-rows > :where\(\.aui-list-rows\)\) > \.aui-list-row\.aui-list-row-card-last \{ border-end-start-radius: 26px; border-end-end-radius: 26px; \}/);
    // A separator under every row but a card's last; in a Group, its last row's too.
    assert.match(css, /\.aui-list:not\(\.aui-list-style-plain, \.aui-list-style-sidebar\) > \.aui-list-row:not\(:last-child, \.aui-list-row-card-last, \.aui-list-row-no-separator\)::after,\n\s+:is\(\.aui-list:not\(\.aui-list-style-plain, \.aui-list-style-sidebar\) > \.aui-list-rows, \.aui-list:not\(\.aui-list-style-plain, \.aui-list-style-sidebar\) > \.aui-list-rows > :where\(\.aui-list-rows\)\) > \.aui-list-row:not\(\.aui-list-row-card-last, \.aui-list-row-no-separator\)::after \{/);
});

// A Label that is a phone row's content (iOS 27.2, iPhone 18 Pro: List.labelProbe): its icon centered in a column 24
// wide, its title 40 in, the row's separator from the title; in the inset and the plain List's rows, a List
// DisclosureGroup's child rows and a selection-driven split's rows.
test("a phone row's Label lines its title up 40 in, the icon centered in a 24 column, the separator from the title", () => {
    const at = css.indexOf("List.labelProbe");
    assert.ok(at > 0);
    const block = css.slice(at, css.indexOf("/* Back affordance", at));
    const both = /:where\(\.aui-size-compact\) :is\(:is\(\.aui-list:not\(\.aui-list-style-plain, \.aui-list-style-sidebar\)[^{]*\.aui-nav-split-sidebar\[role="listbox"\] > \.aui-nav-split-row\)/.source;
    // The Label rules' holders: an inset or plain List row, a List DisclosureGroup's child stack, the swipe content in
    // either, and a split's row.
    const holders = /:where\(\.aui-size-compact\) :is\(:is\(:is\(\.aui-list:not\(\.aui-list-style-sidebar\)[^{]*?\) > \.aui-list-row, :is\(\.aui-list:not\(\.aui-list-style-sidebar\), \.aui-form\) \.aui-form-disclosure > \.aui-disclosure-content\), [^{]*\.aui-nav-split-sidebar\[role="listbox"\] > \.aui-nav-split-row(?:, [^{]*?)?\)/.source;
    assert.match(block, new RegExp(`${holders} > \\.aui-label\\.aui-label-has-icon \\{ gap: 16px; \\}`));
    assert.match(block, new RegExp(`${holders} > \\.aui-label\\.aui-label-has-icon > :not\\(\\.aui-label-title\\) \\{\\n\\s+flex: none;\\n\\s+display: inline-flex;\\n\\s+justify-content: center;\\n\\s+width: 24px;`));
    assert.match(block, new RegExp(`${both}:has\\(> \\.aui-label\\.aui-label-has-icon, > \\.aui-swipe-row > \\.aui-swipe-content > \\.aui-label\\.aui-label-has-icon, > \\.aui-hstack > \\.aui-label\\.aui-label-has-icon:first-child, > \\.aui-swipe-row > \\.aui-swipe-content > \\.aui-hstack > \\.aui-label\\.aui-label-has-icon:first-child, > \\.aui-decorated > \\.aui-label\\.aui-label-has-icon, > \\.aui-swipe-row > \\.aui-swipe-content > \\.aui-decorated > \\.aui-label\\.aui-label-has-icon, > \\.aui-hstack > \\.aui-decorated:first-child > \\.aui-label\\.aui-label-has-icon, > \\.aui-swipe-row > \\.aui-swipe-content > \\.aui-hstack > \\.aui-decorated:first-child > \\.aui-label\\.aui-label-has-icon\\)::after \\{ inset-inline-start: 60px; \\}`));
    // A symbol icon in the accent color, unless a foregroundStyle on the Label or above it colors it (not a background color).
    assert.match(block, new RegExp(`${holders} > \\.aui-label\\.aui-label-has-icon > \\.aui-symbol:not\\(\\.aui-symbol-missing\\) \\{ color: var\\(--aui-foreground-style, var\\(--aui-color-accent\\)\\); \\}`));
});

// A List scrolls its rows when they are taller than it, as on macOS (and on a phone, whose rule sets overflow-y auto);
// a desktop List clipped them before, out of reach of the wheel.
test("a desktop List scrolls its rows and clips them across", () => {
    assert.match(css, /\n\.aui-list \{[^}]*\n\s+overflow: hidden auto;\n\}/);
});

// A NavigationLink as a phone List row's content (iOS 27.2: NavigationStack): no inset of its own, and iOS's chevron,
// 7 by 12 in the tertiary label color, 2.67 before the content's trailing edge; the desktop keeps the text chevron.
test("a NavigationLink in a phone List row or a phone Form row has no inset of its own and the gray chevron of iOS", () => {
    const link = String.raw`:is\(\.aui-list-row > \.aui-nav-link, \.aui-form \.aui-nav-link\.aui-form-row\)`;
    assert.match(css, new RegExp(String.raw`\n:where\(\.aui-size-compact\) ${link} \{ min-height: 0; padding: 0; border-bottom: none; \}`));
    assert.match(css, new RegExp(String.raw`\n:where\(\.aui-size-compact\) ${link} > \.aui-nav-link-chevron:dir\(rtl\)`));
    assert.match(css, /\n:where\(\.aui-size-compact\) :is\(\.aui-list-row > \.aui-nav-link, \.aui-form \.aui-nav-link\.aui-form-row\) > \.aui-nav-link-chevron \{[^}]*width: 7px;\n\s+height: 12px;\n\s+margin-inline-end: 2\.67px;\n\s+font-size: 0;\n\s+background: var\(--aui-tertiary\);[^}]*\n\s+mask: url\("data:image\/svg\+xml,[^"]*"\) center \/ contain no-repeat;/);
    assert.match(css, /\.aui-nav-link-chevron:dir\(rtl\) \{ transform: scaleX\(-1\); \}/, "it points the other way right to left");
    assert.match(css, /\n\.aui-nav-link-chevron \{ color: var\(--aui-color-secondary\); \}/, "the desktop chevron is unchanged");
});

test("a disabled NavigationLink on a phone is drawn at half opacity", () => {
    assert.match(css, /\n:where\(\.aui-size-compact\) \.aui-nav-link:not\(\.aui-button\):is\(\.aui-disabled, \.aui-disabled-inherited\) \{ opacity: 0\.5; \}/);
});

// A phone List's rows are positioned and opaque, so a focused row sits above its neighbors, or the next row would cover
// the bottom of its focus ring.
test("a focused phone List row is drawn above the rows around it", () => {
    assert.match(css, /\n    :is\(\.aui-list:not\(\.aui-list-style-plain, \.aui-list-style-sidebar\), [^{]*\) > \.aui-list-row:focus-visible \{ z-index: 1; \}/);
});

// A foregroundStyle on a Section, a List or anything around them colors the Section headers and a phone List Label's
// icons, as SwiftUI's environment does (iOS 27.2 and macOS 27); without one they keep the secondary gray and the accent.
test("a foregroundStyle above a Section header or a phone Label icon colors it", () => {
    assert.match(css, /\n:is\(\[style\^="color:"\], \[style\*=" color:"\]\) \{ --aui-foreground-style: currentColor; \}\n\.aui-section-header \{\n\s+color: var\(--aui-foreground-style, var\(--aui-color-secondary\)\);/);
    assert.equal(css.match(/color: var\(--aui-foreground-style, var\(--aui-secondary\)\);/g)?.length, 3, "the phone Form, inset List and plain List headers");
    assert.doesNotMatch(css, /\.aui-section-header[^{}]*\{[^}]*color: var\(--aui-(color-)?secondary\);/, "no Section header keeps a fixed gray");
    // An inline color on the host page above the window is none of the window's, and weighs less than a root view's own.
    assert.match(css, /\n:where\(\.aui-window, \.aui-window-overlays\) \{ --aui-foreground-style: initial; \}/);
});

// A row with swipeActions on a phone (iOS 27.2: List.swipeLabelProbe) is 52 tall like the others, and its Label lines up
// as in a plain row; the swipe content keeps the 28 its action pill needs, 3 of it inside the row's padding.
test("a phone swipe row is as tall as a plain row, and its Label lines up", () => {
    const holder = /:is\(:is\(\.aui-list:not\(\.aui-list-style-sidebar\), [^{]*?\) > \.aui-list-row, :is\(\.aui-list:not\(\.aui-list-style-sidebar\), \.aui-form\) \.aui-form-disclosure > \.aui-disclosure-content\)/.source;
    for (const rule of [/ \{ gap: 16px; \}/.source, / > :not\(\.aui-label-title\) \{[^}]*width: 24px;/.source, / > \.aui-symbol:not\(\.aui-symbol-missing\) \{ color: var\(--aui-foreground-style, var\(--aui-color-accent\)\); \}/.source]) {
        assert.match(css, new RegExp(`:where\\(\\.aui-size-compact\\) :is\\(${holder}, ${holder} > \\.aui-swipe-row > \\.aui-swipe-content, \\.aui-nav-split[^{]*\\) > \\.aui-label\\.aui-label-has-icon${rule}`));
    }
    assert.match(css, /\n:where\(\.aui-size-compact\) :is\(\.aui-list:not\(\.aui-list-style-sidebar\), [^{]*?\) > \.aui-list-row > \.aui-swipe-row \{ margin-block: -3px; \}/, "a List row's, inset or plain");
    assert.match(css, /\n:where\(\.aui-size-compact\) :is\(\.aui-list:not\(\.aui-list-style-sidebar\), \.aui-form\) \.aui-form-disclosure > \.aui-disclosure-content > \.aui-swipe-row(?:, [^{\n]*)? \{ --aui-form-row-pad: 12px; align-self: stretch; overflow: clip visible; \}/, "a DisclosureGroup child's, through its row pad, clipped only across");
    assert.match(css, new RegExp(`\\n:where\\(\\.aui-size-compact\\) ${holder} > \\.aui-swipe-row > \\.aui-swipe-content(?:, [^{\\n]*)? \\{ box-sizing: border-box; padding-block: 3px; \\}`));
    assert.match(css, /\.aui-swipe-content \{[^}]*min-height: 28px;/, "the pill's floor is unchanged");
});

// A List row with swipe actions on a phone is its swipe row (iOS 27.2: Nav.swipeOpenProbe): the row padding moves into
// the swipe content, so a drag anywhere on the row moves it. A row with its own insets (listRowInsets) moves those
// (Nav.swipeBgProbe: the same card, the title at the inset).
test("a phone List row with swipe actions takes its padding, or its own insets, into the swipe content", () => {
    const row = /\n:where\(\.aui-size-compact\) :is\(\.aui-list:not\(\.aui-list-style-sidebar\), [^{]*?\) > \.aui-list-row/.source;
    const own = /\.aui-list-row:has\(> \.aui-swipe-row\)/.source;
    assert.match(css, new RegExp(`${row}${own} \\{ padding: 0 !important; \\}`));
    assert.match(css, new RegExp(`${row}${own} > \\.aui-swipe-row \\{ flex: 1 0 auto; margin-block: 0; border-radius: inherit; \\}`));
    assert.match(css, new RegExp(`${row}${own} > \\.aui-swipe-row > \\.aui-swipe-content \\{ min-height: 52px; padding: var\\(--aui-row-padding, 15px 20px\\); \\}`));
    assert.match(css, new RegExp(`\\n:where\\(\\.aui-size-compact\\) :is\\(\\.aui-list-style-plain, [^{]*?\\) > \\.aui-list-row${own} > \\.aui-swipe-row > \\.aui-swipe-content\\.aui-swipe-content \\{ padding: var\\(--aui-row-padding, 15px var\\(--aui-list-margin-right, 16px\\) 15px var\\(--aui-list-margin-left, 16px\\)\\); \\}`), "at the margins in a plain or an inset List");
});

// iOS 27.2 (List.plainLabelProbe, List.disclosureLabelProbe, List.hstackOverlayLabelProbe): the separator under a Label
// (also one with an overlay, as a row's content or leading its HStack) starts at its title in a plain
// List's row (16 + 40) and in a DisclosureGroup's child row (40 from the child's edge).
test("a phone plain List row's and a DisclosureGroup child's Label separator starts at the title", () => {
    assert.match(css, /\n:where\(\.aui-size-compact\) :is\(\.aui-list-style-plain, [^{]*\) > \.aui-list-row:has\(> \.aui-label\.aui-label-has-icon, > \.aui-swipe-row > \.aui-swipe-content > \.aui-label\.aui-label-has-icon, > \.aui-hstack > \.aui-label\.aui-label-has-icon:first-child, > \.aui-swipe-row > \.aui-swipe-content > \.aui-hstack > \.aui-label\.aui-label-has-icon:first-child, > \.aui-decorated > \.aui-label\.aui-label-has-icon, > \.aui-swipe-row > \.aui-swipe-content > \.aui-decorated > \.aui-label\.aui-label-has-icon, > \.aui-hstack > \.aui-decorated:first-child > \.aui-label\.aui-label-has-icon, > \.aui-swipe-row > \.aui-swipe-content > \.aui-hstack > \.aui-decorated:first-child > \.aui-label\.aui-label-has-icon\)::after \{ inset-inline-start: 56px; \}/);
    assert.match(css, /\n:where\(\.aui-size-compact\) :is\(\.aui-list:not\(\.aui-list-style-sidebar\), \.aui-form\) \.aui-form-disclosure > \.aui-disclosure-content > :is\(\.aui-label\.aui-label-has-icon, \.aui-decorated:has\(> \.aui-label\.aui-label-has-icon\), \.aui-hstack:has\(> \.aui-label\.aui-label-has-icon:first-child, > \.aui-decorated:first-child > \.aui-label\.aui-label-has-icon\), \.aui-swipe-row:has\(> \.aui-swipe-content > \.aui-label\.aui-label-has-icon, > \.aui-swipe-content > \.aui-hstack > \.aui-label\.aui-label-has-icon:first-child, > \.aui-swipe-content > \.aui-decorated > \.aui-label\.aui-label-has-icon, > \.aui-swipe-content > \.aui-hstack > \.aui-decorated:first-child > \.aui-label\.aui-label-has-icon\)\)::after \{ inset-inline-start: 40px; width: calc\(100cqw - 40px\); \}/);
});

// A closed swipe row's content is opaque, to hide its actions, in the color of the surface its row is on: a phone
// inset List's card, a phone plain List's window, the control color elsewhere (it was the control color everywhere,
// one step off the card in dark mode and a band on a dark plain List).
test("a closed phone swipe row is the color of its List's rows, also in dark mode", () => {
    assert.match(css, /\.aui-swipe-content \{[^}]*background: var\(--aui-swipe-fill, var\(--aui-swipe-rest, var\(--aui-control-background\)\)\);/);
    assert.match(css, /\.aui-list\.aui-list:not\(\.aui-list-style-plain, \.aui-list-style-sidebar\) \{[^}]*--aui-swipe-rest: var\(--aui-grouped-card\);/);
    assert.match(css, /\.aui-list\.aui-list\.aui-list-style-plain \{[^}]*--aui-swipe-rest: var\(--aui-window-background\); \}/);
});

// A Label that leads a row's HStack, as in a row with a value at its end, lines up as the row's own Label does (iOS 27.2:
// List.nestedLabelProbe; macOS 27 draws its icon in the accent color too), and the separator starts at its title (above).
test("a Label that leads a List row's HStack lines up and takes the accent, as a row's own Label", () => {
    const at = css.indexOf("List.nestedLabelProbe");
    assert.ok(at > 0);
    const rule = css.slice(css.lastIndexOf("\n", css.indexOf(":where(.aui-size-compact)", at)) + 1, css.indexOf("\n}\n", at) + 2);
    assert.match(rule, /^:where\(\.aui-size-compact\) :is\(:is\(:is\(\.aui-list:not\(\.aui-list-style-sidebar\)[^{]*\.aui-nav-split-row(?:, [^{]*?)?\) > \.aui-hstack > \.aui-label\.aui-label-has-icon:first-child \{\n\s+gap: 16px;\n/);
    assert.match(rule, /\n\s+& > :not\(\.aui-label-title\) \{ flex: none; display: inline-flex; justify-content: center; width: 24px; \}\n/);
    assert.match(rule, /\n\s+& > \.aui-symbol:not\(\.aui-symbol-missing\) \{ color: var\(--aui-foreground-style, var\(--aui-color-accent\)\); \}\n\}$/);
    assert.match(css, /\n:where\(\.aui-size-regular\) :is\([^{]*\) > \.aui-hstack > \.aui-label\.aui-label-has-icon:first-child > \.aui-symbol:not\(\.aui-symbol-missing\) \{ color: var\(--aui-foreground-style, var\(--aui-color-accent\)\); \}/, "the desktop's accent");
});

// A Label with padding or an overlay (a frame box or an overlay wrapper between it and the row) lines up as a row's own
// Label on a phone, its padding added (iOS 27.2: List.nestedLabelProbe), and takes the accent at both sizes (macOS 27),
// also when it leads the row's HStack.
test("a List row's Label with padding or an overlay keeps the row Label's column and accent", () => {
    // Also leading the row's HStack (iOS 27.2: List.hstackPaddedLabelProbe; macOS 27 the same).
    const wrapped = /& > :is\(\.aui-frame-box, \.aui-decorated\) > \.aui-label\.aui-label-has-icon, & > \.aui-decorated > \.aui-frame-box > \.aui-label\.aui-label-has-icon,\n\s+& > \.aui-hstack > :is\(\.aui-frame-box, \.aui-decorated\):first-child > \.aui-label\.aui-label-has-icon,\n\s+& > \.aui-hstack > \.aui-decorated:first-child > \.aui-frame-box > \.aui-label\.aui-label-has-icon \{/.source;
    assert.match(css, new RegExp(`\\n:where\\(\\.aui-size-compact\\) :is\\(:is\\(:is\\(\\.aui-list:not\\(\\.aui-list-style-sidebar\\)[^{]*\\.aui-nav-split-row(?:, [^{]*?)?\\) \\{\\n\\s+${wrapped}\\n\\s+gap: 16px;\\n\\s+& > :not\\(\\.aui-label-title\\) \\{ flex: none; display: inline-flex; justify-content: center; width: 24px; \\}\\n\\s+& > \\.aui-symbol:not\\(\\.aui-symbol-missing\\) \\{ color: var\\(--aui-foreground-style, var\\(--aui-color-accent\\)\\); \\}`));
    assert.match(css, new RegExp(`\\n:where\\(\\.aui-size-regular\\) :is\\(:is\\([^{]*\\) > \\.aui-list-row:not\\(\\.aui-list-row-selected\\), [^{]*> \\.aui-swipe-row > \\.aui-swipe-content\\) \\{\\n\\s+${wrapped}\\n\\s+& > \\.aui-symbol:not\\(\\.aui-symbol-missing\\) \\{ color: var\\(--aui-foreground-style, var\\(--aui-color-accent\\)\\); \\}`), "the desktop's accent");
});

// A Label in a frame that keeps it at the leading edge (no padding; no width, or a leading alignment) starts the phone
// separator at its title, as a row's own Label does: 60 in an inset row, 56 in a plain one, 40 in a DisclosureGroup's
// child row (iOS 27.2: List.frameLabelProbe).
test("a List row's Label in a leading frame starts the phone separator at its title", () => {
    const at = css.indexOf("List.frameLabelProbe");
    assert.ok(at > 0);
    const fb = /\.aui-frame-box:is\(:not\(\.aui-fill-width, \.aui-cap-width, \[style\*="width"\]\), \[style\*="--aui-frame-inline: start"\]\):not\(\[style\*="padding"\]\)/.source;
    const label = /\.aui-label\.aui-label-has-icon/.source;
    const forms = `> ${fb} > ${label}, > \\.aui-swipe-row > \\.aui-swipe-content > ${fb} > ${label}`;
    assert.match(css, new RegExp(`\\n:where\\(\\.aui-size-compact\\) :is\\(:is\\(\\.aui-list:not\\(\\.aui-list-style-plain, \\.aui-list-style-sidebar\\)[^{]*\\.aui-nav-split-row\\):has\\(${forms}\\)::after \\{ inset-inline-start: 60px; \\}`));
    assert.match(css, new RegExp(`\\n:where\\(\\.aui-size-compact\\) :is\\(\\.aui-list-style-plain[^{]*> \\.aui-list-row:has\\(${forms}\\)::after \\{ inset-inline-start: 56px; \\}`));
    assert.match(css, new RegExp(`\\n:where\\(\\.aui-size-compact\\) :is\\(\\.aui-list:not\\(\\.aui-list-style-sidebar\\), \\.aui-form\\) \\.aui-form-disclosure > \\.aui-disclosure-content > :is\\(${fb}:has\\(> ${label}\\), \\.aui-swipe-row:has\\(> \\.aui-swipe-content > ${fb} > ${label}\\)\\)::after \\{ inset-inline-start: 40px; width: calc\\(100cqw - 40px\\); \\}`));
});

// A phone Form row's Label is drawn as a List row's (iOS 27.2: Form.labelRowProbe): the Label rules name a Form's rows
// and their swipe content too, and the row's line starts at the title, 40 into the content column.
test("a phone Form row's Label lines up as a List row's, its line from the title", () => {
    const form = ":is(.aui-form, .aui-form .aui-form-contents), :is(.aui-form, .aui-form .aui-form-contents) > .aui-swipe-row > .aui-swipe-content)";
    const holders = css.split("\n").filter((line) => line.startsWith(":where(.aui-size-compact) :is(:is(:is(.aui-list:not(.aui-list-style-sidebar)") && line.includes(`.aui-nav-split-row, ${form}`));
    assert.equal(holders.length, 5);
    assert.ok(holders.some((line) => line.endsWith(") > .aui-label.aui-label-has-icon { gap: 16px; }")));
    assert.match(css, /\n:where\(\.aui-size-compact\) \.aui-form \.aui-form-row\.aui-form-row:is\(\.aui-label\.aui-label-has-icon, [^{]*\)::after \{ inset-inline-start: 40px; width: calc\(100cqw - 80px\); \}\n/);
});

// iOS 27.2 (Nav.swipeOpenProbe): an open 52 row is a systemGray5 card with round corners beside a 44 square action with
// corners of 16, 10 from the card and from the row edge; the row shows the List background there and has no separator.
test("a swiped phone List row is a gray card of its own beside a 44 square action", () => {
    const row = /\n:where\(\.aui-size-compact\) :is\(\.aui-list:not\(\.aui-list-style-sidebar\), [^{]*?\) > \.aui-list-row\.aui-list-row/.source;
    const swiped = /:has\(> \.aui-swipe-row:is\(\.aui-swipe-open, \.aui-swipe-dragging, \.aui-swipe-closing\)\)/.source;
    assert.match(css, new RegExp(`${row}${swiped} \\{ background: transparent !important; \\}`), "also over a row color, inline");
    assert.match(css, new RegExp(`${row}${swiped}::after \\{ display: none; \\}`));
    assert.match(css, new RegExp(`${row}${swiped} > \\.aui-swipe-row > \\.aui-swipe-content \\{ border-radius: 26px; --aui-swipe-fill: var\\(--aui-phone-swipe-open\\); \\}`));
    const inline = /:has\(> \.aui-swipe-row\) > \.aui-swipe-row > \.aui-swipe-actions:not\(\.aui-swipe-stacked\)/.source;
    assert.match(css, new RegExp(`${row}${inline} \\{ align-items: stretch; padding: 4px 10px; gap: 10px; \\}`));
    assert.match(css, new RegExp(`${row}${inline} > \\.aui-swipe-action \\{ min-width: 44px; padding: 0 10px; border-radius: 16px; font-size: 14px; \\}`));
    assert.match(css, new RegExp(`${row}${inline} > \\.aui-swipe-action > \\.aui-swipe-action-glyph:empty \\{ display: none; \\}`));
    assert.match(css, /\n {4}--aui-phone-swipe-open: #e5e5ea;/);
    assert.match(css, /\n {8}--aui-phone-swipe-open: #2c2c2e;/);
});

// iOS 27.2 (Nav.swipeBgProbe): a List with listRowBackground keeps its row color as a row opens, a card from 16 to 322
// with a square end where it moved in. On the web the swipe content is opaque, so it takes the row color, at rest too.
test("a List row with its own background or insets hands them to its swipe content", () => {
    const list = build({ type: "List", id: 1, properties: { listRowBackground: "#FFE066", listRowInsets: { top: 4, leading: 40, bottom: 4, trailing: 8 } },
        children: [{ type: "Text", id: 2, properties: { text: "A" } }] });
    const row = [...list.querySelectorAll(".aui-list-row")][0];
    assert.equal(row.style.getPropertyValue("--aui-swipe-rest"), "#FFE066");
    assert.ok(row.classList.contains("aui-list-row-own-background"));
    assert.equal(row.style.getPropertyValue("--aui-row-padding"), row.style.padding);
    assert.ok(row.style.padding);
    const own = /\n:where\(\.aui-size-compact\) :is\(\.aui-list:not\(\.aui-list-style-sidebar\), [^{]*?\) > \.aui-list-row\.aui-list-row\.aui-list-row-own-background:has\(> \.aui-swipe-row:is\(\.aui-swipe-open, \.aui-swipe-dragging, \.aui-swipe-closing\)\) > \.aui-swipe-row > \.aui-swipe-content \{ border-radius: 0; --aui-swipe-fill: var\(--aui-swipe-rest\); \}/;
    assert.match(css, own);
    assert.ok(css.search(own) > css.indexOf("{ border-radius: 26px; --aui-swipe-fill: var(--aui-phone-swipe-open); }"), "after the gray card");
    assert.match(css, /\n\.aui-list-row-own-background:not\(\.aui-list-row-selected\) > \.aui-swipe-row:not\(\.aui-swipe-open, \.aui-swipe-dragging, \.aui-swipe-closing\) > \.aui-swipe-content \{ --aui-swipe-fill: transparent; \}/, "clear at rest, so a translucent row color is laid on once");
    // A clear or translucent row color makes the content so too: the actions are out of sight at rest on their own.
    assert.match(css, /\n\.aui-swipe-row:not\(\.aui-swipe-open, \.aui-swipe-dragging, \.aui-swipe-closing\) > \.aui-swipe-actions \{ opacity: 0; \}\n/);
    // A List inside the row does not take its insets for its own rows.
    assert.match(css, /\n\.aui-list \{ --aui-row-padding: initial; \}\n/);
});

// iOS 27.2 (Nav.swipeBgProbe, listRowInsets 4, 40, 4, 8): the separator under a row runs from its leading inset (56) to
// where it ends in any row (366), in a row from 16 to 386.
test("a phone List row with its own insets has its separator start at the leading inset", () => {
    for (const [insets, start] of [[{ top: 4, leading: 40, bottom: 4, trailing: 8 }, "40px"], [12, "12px"]]) {
        const list = build({ type: "List", id: 1, properties: { listRowInsets: insets },
            children: [{ type: "Text", id: 2, properties: { text: "A" } }] });
        const row = [...list.querySelectorAll(".aui-list-row")][0];
        assert.ok(row.classList.contains("aui-list-row-insets"));
        assert.equal(row.style.getPropertyValue("--aui-row-inset-start"), start);
    }
    const plain = build({ type: "List", id: 3, children: [{ type: "Text", id: 4, properties: { text: "A" } }] });
    assert.ok(![...plain.querySelectorAll(".aui-list-row")][0].classList.contains("aui-list-row-insets"));
    const rule = "\n    .aui-list:not(.aui-list-style-sidebar) .aui-list-row.aui-list-row-insets::after { inset-inline-start: var(--aui-row-inset-start); }";
    assert.ok(css.includes(rule));
    assert.ok(css.indexOf(rule) > css.indexOf("inset: auto var(--aui-list-margin-right, 16px) 0 var(--aui-list-margin-left, 16px);"), "after the separators it moves");
    assert.ok(css.lastIndexOf(":where(.aui-size-compact) {", css.indexOf(rule)) > css.lastIndexOf("\n}", css.indexOf(rule)), "phone only");
});

// iOS 27.2 (Nav.swipeMoreProbe): while a row is open, the separator of the row above it is gone too. That row is marked
// (SwipeActionsModifier.js), also across a Group edge, and its line hides as above a selected row.
test("a swiped phone List row hides the separator of the row above it", () => {
    assert.match(css, /> \.aui-list-row:is\(\.aui-list-row-before-selected, \.aui-list-row-before-swiped, :has\([^\n]*\)\)::after,\n/);
    assert.doesNotMatch(css, /:has\(\+ \.aui-list-row > \.aui-swipe-row:is\(\.aui-swipe-open/);
});

// iOS 27.2 (Nav.swipeHeightProbe): a stacked side in a phone List row has a shape that fills the row less 28 (4 above and
// below and the label line) up to a 50 circle, 60 wide while it is shorter, over a 13 label.
test("a stacked side of a phone List row sizes its shape by the row height", () => {
    const row = /\n:where\(\.aui-size-compact\) :is\(\.aui-list:not\(\.aui-list-style-sidebar\), [^{]*?\) > \.aui-list-row\.aui-list-row:has\(> \.aui-swipe-row\) > \.aui-swipe-row > \.aui-swipe-actions\.aui-swipe-stacked/.source;
    assert.match(css, new RegExp(`${row} \\{ --aui-swipe-shape: min\\(50px, var\\(--aui-swipe-row-height, 78px\\) - 28px\\); padding-block: 4px; \\}`));
    assert.match(css, new RegExp(`${row} > \\.aui-swipe-action > \\.aui-swipe-action-glyph \\{ height: var\\(--aui-swipe-shape\\); min-width: clamp\\(50px, \\(50px - var\\(--aui-swipe-shape\\)\\) \\* 1000 \\+ 50px, 60px\\); border-radius: 999px; \\}`));
    assert.match(css, new RegExp(`${row} > \\.aui-swipe-action > \\.aui-swipe-action-title \\{ font-size: 13px; line-height: 16px; \\}`));
});

// An inset List on a phone is not a card (iOS 27.2, the List.styling demo): rows across the List on the window
// background, the content and the separators at the margins of the List (8 in the demo, padded 16).
test("a phone inset List has no card: full-width rows, content and separators at the margins of the List", () => {
    const start = css.indexOf("/* An inset List is not a card on a phone");
    assert.ok(start > 0);
    const block = css.slice(start, css.indexOf("\n    }\n", start) + 6);
    assert.match(block, /\.aui-list\.aui-list\.aui-list-style-inset \{ background: var\(--aui-window-background\); --aui-grouped-card: var\(--aui-window-background\); --aui-swipe-rest: var\(--aui-window-background\); --aui-list-separator-left: var\(--aui-list-margin-left, 16px\); --aui-list-separator-right: var\(--aui-list-margin-right, 16px\); \}/);
    // The rows take their color from the card color, so the selected-row rule still draws a selected row gray.
    assert.doesNotMatch(block, /\n        background:/);
    assert.match(block, /> \.aui-list-row\.aui-list-row\.aui-list-row\.aui-list-row\.aui-list-row \{\n        margin: 0;\n        padding-left: var\(--aui-list-margin-left, 16px\);\n        padding-right: var\(--aui-list-margin-right, 16px\);\n        border-radius: 0;\n    \}/);
    // It comes after the card rules it overrides, inside the phone block.
    assert.ok(start > css.indexOf("/* Phone: iOS's default List is the inset-grouped one"));
});

// An inset List lays out its Sections as a plain List does (iOS 27.2: List.insetSectionProbe): a separator under every
// row, the last of a Section and of the List included, and each header 21 below the row before, its text at the margins.
test("a phone inset List draws a separator under every row and the headers of a plain List", () => {
    const start = css.indexOf("/* A Section header in an inset List is the header of a plain List");
    assert.ok(start > 0);
    const rule = css.slice(start, css.indexOf("\n    }\n", start));
    assert.match(rule, /\.aui-section-header\.aui-section-header\.aui-section-header\.aui-section-header \{\n        margin: 21px 0 0;\n        padding: 10\.33px var\(--aui-list-margin-right, 16px\) 9px var\(--aui-list-margin-left, 16px\);$/);
    assert.match(css, /\/\* A plain or an inset List draws a separator under every row, the last row of a Section and of the List included\n[^*]*\*\/\n    :is\(\.aui-list-style-plain, [^{]*\.aui-list-style-inset > \.aui-list-rows > :where\(\.aui-list-rows\)\) > \.aui-list-row:not\(\.aui-list-row-no-separator\)::after \{/);
});
