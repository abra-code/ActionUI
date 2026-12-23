// Tests for a Menu opened on a phone (Menu.js, PopoverPlacement.js, theme.css): as iOS 27.2 opens one (measured on the
// iPhone 18 Pro simulator), the menu opens over its button, not as a sheet from the bottom: its left edge at the left of
// the button, or its right edge at the right of the button in the right half of the screen; its top at the top of the
// button, or its bottom at the bottom of the button when it would run past the screen, its items then listed from the
// bottom. The titles of the items without an icon line up with the others only when more than half of the items have
// one. On a desktop the menu opens below its button, as before. The toolbar overflow ("...") menu opens the same way,
// and a context menu opens as iOS opens one: centered on the screen, 16 below its view, over a light dim.

import { test, before, beforeEach, afterEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, setSizeClass, placeFloatingPanel, wrapWithToolbar, applyContextMenu;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
    ({ setSizeClass } = await import("../src/Helpers/Modality.js"));
    ({ placeFloatingPanel } = await import("../src/Helpers/PopoverPlacement.js"));
    ({ wrapWithToolbar } = await import("../src/Helpers/ToolbarHelper.js"));
    ({ applyContextMenu } = await import("../src/Helpers/ContextMenuModifier.js"));
});

// A 402 x 812 screen, and a layout box for every new node: the button of a Menu at x 20...80, y 20...40, its panel
// 250 x 104.
let dom;
beforeEach(() => {
    dom = installDom();
    Object.defineProperty(globalThis.document, "documentElement", {
        value: { clientWidth: 402, clientHeight: 812 }, configurable: true,
    });
    const create = globalThis.document.createElement;
    globalThis.document.createElement = (tag) => {
        const el = create(tag);
        el.getBoundingClientRect ??= () => ({ top: 20, left: 20, right: 80, bottom: 40, width: 60, height: 20 });
        el.offsetWidth ??= 250;
        el.offsetHeight ??= 104;
        return el;
    };
});
const savedGetComputedStyle = globalThis.getComputedStyle;
afterEach(() => { setSizeClass(null); globalThis.getComputedStyle = savedGetComputedStyle; });

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx);
}

function find(node, cls) {
    if (node?.classList?.contains(cls)) return node;
    for (const child of node?.children ?? []) {
        const hit = find(child, cls);
        if (hit) return hit;
    }
    return null;
}

const item = (id, title, systemImage) => ({ type: "Button", id, properties: { title, actionID: "a", ...(systemImage ? { systemImage } : {}) } });

// Opens a Menu with these items and returns its panel.
function open(items) {
    const menu = build({ type: "Menu", id: 1, properties: { title: "Sort" }, children: items });
    find(menu, "aui-menu-trigger").fire("click");
    return find(menu, "aui-menu-items");
}

test("on a phone a Menu opens as the iOS menu, not as a sheet", () => {
    setSizeClass("compact");
    const panel = open([item(2, "Name"), item(3, "Date", "calendar")]);
    assert.ok(panel.classList.contains("aui-menu-phone"));
    assert.ok(!panel.classList.contains("aui-menu-sheet"));
    assert.equal(panel.style.top, "20px", "over its button: at the top of the button");
});

test("on a phone the titles line up only when more than half of the items have an icon", () => {
    setSizeClass("compact");
    const aligned = (items) => open(items).classList.contains("aui-menu-titles-aligned");
    assert.equal(aligned([item(2, "All"), item(3, "Unread", "envelope.badge"), item(4, "Flagged", "flag")]), true, "2 of 3");
    assert.equal(aligned([item(2, "Name"), item(3, "Date", "calendar")]), false, "1 of 2");
    assert.equal(aligned([item(2, "All"), item(3, "Unread", "envelope"), item(4, "Flagged", "flag"), item(5, "Plain")]), false, "2 of 4");
});

test("on a desktop a Menu opens below its button, as before", () => {
    setSizeClass("regular");
    const panel = open([item(2, "Name"), item(3, "Date", "calendar")]);
    assert.ok(!panel.classList.contains("aui-menu-phone"));
    assert.equal(panel.style.top, "44px", "below: 40 + 4");
});

// Places a 250 x 104 panel over an anchor on the 402 x 812 screen.
function over(anchorRect) {
    const panel = document.createElement("div");
    Object.defineProperty(panel, "offsetWidth", { value: 250 });
    Object.defineProperty(panel, "offsetHeight", { value: 104 });
    placeFloatingPanel(panel, { getBoundingClientRect: () => anchorRect }, "over");
    return { left: parseFloat(panel.style.left), top: parseFloat(panel.style.top), upward: panel.classList.contains("aui-panel-upward") };
}

test("a panel over its anchor opens as an iOS menu does", () => {
    assert.deepEqual(over({ left: 20, right: 52, top: 20, bottom: 40, width: 32, height: 20 }), { left: 20, top: 20, upward: false },
        "left half: from the top left of the anchor");
    assert.deepEqual(over({ left: 322, right: 382, top: 772, bottom: 792, width: 60, height: 20 }), { left: 132, top: 688, upward: true },
        "right half, near the bottom: its right edge and bottom at those of the anchor, the items listed from the bottom");
    assert.deepEqual(over({ left: 16, right: 88, top: 0, bottom: 44, width: 72, height: 44 }), { left: 16, top: 0, upward: false },
        "a bar item at the top edge: the panel too");
});

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

test("the phone menu has the iOS metrics", () => {
    const start = css.indexOf("    .aui-menu-items.aui-menu-phone {");
    assert.ok(start > 0, "the rules are in the phone block");
    const rules = css.slice(start, css.indexOf("\n}\n", start));
    assert.match(rules, /min-width: 250px;/);
    assert.match(rules, /border-radius: 26px;/);
    assert.match(rules, /\.aui-menu-items\.aui-menu-phone :is\(\.aui-menu-item, \.aui-toolbar-overflow-item\) \{[^}]*min-height: 42px;[^}]*padding-inline: 27px 20px;/);
    assert.match(rules, /\.aui-toolbar-overflow-item\):has\(> \.aui-symbol\),\n {4}\.aui-menu-items\.aui-menu-phone\.aui-menu-titles-aligned > \.aui-toolbar-overflow-item,\n {4}\.aui-menu-items\.aui-menu-phone\.aui-menu-titles-aligned:not\(\.aui-toolbar-overflow-items\) > \.aui-menu-item,\n {4}\.aui-menu-items\.aui-menu-phone\.aui-menu-titles-aligned:not\(\.aui-toolbar-overflow-items\) > \.aui-menu-section > \.aui-menu-item \{\n {8}padding-inline-start: 63px;/);
    assert.match(rules, /\.aui-menu-items\.aui-menu-phone\.aui-panel-upward \{ flex-direction: column-reverse; \}/);
    assert.doesNotMatch(css, /aui-menu-sheet/, "no menu sheet is left");
});

test("a Section in a menu is one group holding its header and its items", () => {
    const menu = build({ type: "Menu", id: 1, properties: { title: "Sort" }, children: [
        { type: "Section", id: 2, properties: { header: "Sort by" }, children: [item(3, "Name"), item(4, "Date")] },
        { type: "Divider", id: 5 },
        item(6, "Flagged"),
    ] });
    const panel = find(menu, "aui-menu-items");
    const [group, divider, flagged] = panel.children;
    assert.ok(group.classList.contains("aui-menu-section"));
    assert.equal(group.getAttribute("role"), "group");
    assert.equal(group.getAttribute("aria-label"), "Sort by");
    const text = (n) => n.textContent || [...n.children].map(text).join("");
    assert.deepEqual([...group.children].map(text), ["Sort by", "Name", "Date"]);
    assert.ok(divider.classList.contains("aui-menu-divider"));
    assert.ok(flagged.classList.contains("aui-menu-item"));
});

test("a menu section adds no box, except on a phone, where it has the iOS header, lines and upward order", () => {
    assert.match(css, /\n\.aui-menu-section \{ display: contents; \}/);
    const start = css.indexOf("    .aui-menu-items.aui-menu-phone {\n        .aui-menu-section {");
    assert.ok(start > 0, "the section rules are in the phone block");
    const rules = css.slice(start, css.indexOf("\n    }\n", start));
    assert.match(rules, /\.aui-menu-section-header \{\n {12}padding-block: 2px 11px;\n {12}padding-inline: 27px 20px;\n {12}font-size: 13px;\n {12}line-height: 16px;/);
    assert.match(rules, /\.aui-menu-divider,\n {8}\.aui-menu-section:not\(:nth-child\(1 of :not\(\.aui-collapsed\)\)\):not\(\.aui-menu-divider:not\(\.aui-collapsed\) \+ \*\)::before,\n {8}\.aui-menu-section:has\(\+ \.aui-menu-item:not\(\.aui-collapsed\), \+ \.aui-collapsed \+ \.aui-menu-item:not\(\.aui-collapsed\)\)::after \{[^}]*margin: 10px 24px;/);
    // A submenu in a menu that opens upward opens downward itself: its sections keep their order.
    assert.match(rules, /&\.aui-panel-upward \.aui-menu-section:not\(\.aui-menu-submenu \.aui-menu-section\) \{ flex-direction: column-reverse; \}/);
    assert.match(rules, /&\.aui-panel-upward \.aui-menu-section-header:not\(\.aui-menu-submenu \.aui-menu-section-header\) \{ order: 1; \}/);
    assert.match(rules, /&\.aui-panel-upward \.aui-menu-section:not\(\.aui-menu-submenu \.aui-menu-section\)::after \{ order: 2; \}/);
});

// Opens the overflow ("...") menu of a toolbar with these secondaryAction Buttons and returns its panel.
function openOverflow(buttons) {
    const logger = makeLogger();
    const toolbar = buttons.map(([title, systemImage]) => ({
        type: "ToolbarItem", properties: { placement: "secondaryAction" },
        content: { type: "Button", properties: { title, actionID: "a", ...(systemImage ? { systemImage } : {}) } },
    }));
    const element = ActionUIElement.fromObject({ type: "VStack", toolbar }, logger);
    const ctx = { logger, model: { dispatchAction() {} }, build: () => document.createElement("div") };
    const host = wrapWithToolbar(document.createElement("div"), element, element.properties, ctx);
    find(host, "aui-toolbar-overflow-trigger").fire("click");
    return find(host, "aui-toolbar-overflow-items");
}

test("on a phone the toolbar overflow menu opens as the iOS menu, over its button", () => {
    setSizeClass("compact");
    const panel = openOverflow([["Duplicate", "plus.square.on.square"], ["Rename", "pencil"], ["Archive"]]);
    assert.ok(panel.classList.contains("aui-menu-phone"));
    assert.ok(panel.classList.contains("aui-menu-titles-aligned"), "2 of 3 rows have an icon");
    assert.equal(panel.style.top, "20px", "over its button: at the top of the button");
    assert.ok(!openOverflow([["Duplicate", "plus.square.on.square"], ["Rename"], ["Archive"]]).classList.contains("aui-menu-titles-aligned"),
        "1 of 3");
});

test("on a desktop the toolbar overflow menu opens below its button, as before", () => {
    setSizeClass("regular");
    const panel = openOverflow([["Duplicate", "plus.square.on.square"], ["Archive"]]);
    assert.ok(!panel.classList.contains("aui-menu-phone"));
    assert.equal(panel.style.top, "44px", "below: 40 + 4");
});

test("the rows of a phone overflow menu take the metrics of the phone menu rows", () => {
    for (const rule of [
        ".aui-menu-items.aui-menu-phone :is(.aui-menu-item, .aui-toolbar-overflow-item) {",
        ".aui-menu-items.aui-menu-phone :is(.aui-menu-item, .aui-toolbar-overflow-item):has(> .aui-symbol),",
        ".aui-menu-items.aui-menu-phone.aui-menu-titles-aligned > .aui-toolbar-overflow-item,",
        ".aui-menu-items.aui-menu-phone :is(.aui-menu-item, .aui-toolbar-overflow-item) > .aui-symbol {",
        ".aui-menu-items.aui-menu-phone :is(.aui-menu-item, .aui-toolbar-overflow-item):hover {",
    ]) assert.ok(css.includes(rule), rule);
});

// Opens the context menu of a view at x 20...80, y 20...40 and returns its panel.
function openContextMenu() {
    const logger = makeLogger();
    const element = ActionUIElement.fromObject({ type: "Text", id: 7, properties: { text: "Hold me" }, contextMenu: [
        { type: "Button", id: 10, properties: { title: "Copy", systemImage: "doc.on.doc", actionID: "a" } },
        { type: "Button", id: 11, properties: { title: "Share", systemImage: "square.and.arrow.up", actionID: "b" } },
        { type: "Button", id: 12, properties: { title: "Rename", actionID: "c" } },
    ] }, logger);
    const node = document.createElement("div");
    const rootNode = document.createElement("div");
    const ctx = { logger, model: { rootNode, dispatchAction() {} }, build: () => document.createElement("div") };
    applyContextMenu(node, element, element.properties, ctx);
    node.fire("contextmenu");
    return node.auiContextMenu.panel;
}

test("on a phone a context menu opens as the iOS menu, centered below its view", () => {
    setSizeClass("compact");
    const panel = openContextMenu();
    assert.ok(panel.classList.contains("aui-menu-phone"));
    assert.ok(panel.classList.contains("aui-menu-titles-aligned"), "2 of 3 rows have an icon");
    assert.equal(panel.style.left, "76px", "centered: (402 - 250) / 2");
    assert.equal(panel.style.top, "56px", "16 below the view: 40 + 16");
});

test("on a desktop a context menu opens below its view, as before", () => {
    setSizeClass("regular");
    const panel = openContextMenu();
    assert.ok(!panel.classList.contains("aui-menu-phone"));
    assert.equal(panel.style.left, "20px");
    assert.equal(panel.style.top, "44px", "below: 40 + 4");
});

test("a context menu with no room below its view opens above it, its items listed from the bottom", () => {
    const panel = document.createElement("div");
    Object.defineProperty(panel, "offsetWidth", { value: 250 });
    Object.defineProperty(panel, "offsetHeight", { value: 146 });
    placeFloatingPanel(panel, { getBoundingClientRect: () => ({ left: 20, right: 80, top: 700, bottom: 740, width: 60, height: 40 }) }, "centered-below");
    assert.equal(panel.style.left, "76px");
    assert.equal(panel.style.top, "538px", "above: 700 - 16 - 146");
    assert.ok(panel.classList.contains("aui-panel-upward"));
    // Opened again with room below, it lists its items from the top.
    placeFloatingPanel(panel, { getBoundingClientRect: () => ({ left: 20, right: 80, top: 20, bottom: 40, width: 60, height: 40 }) }, "centered-below");
    assert.equal(panel.style.top, "56px");
    assert.ok(!panel.classList.contains("aui-panel-upward"));
});

test("a phone context menu dims the screen behind it", () => {
    assert.ok(css.includes(".aui-context-menu.aui-menu-phone::backdrop { background: rgba(0, 0, 0, 0.2); }"));
    assert.ok(css.includes(".aui-context-menu.aui-menu-phone.aui-panel-upward > .aui-context-menu-preview { order: 1; }"), "the preview stays above the items");
});

// A toolbar whose overflow holds a Button and a Menu, built with the real views; returns the overflow panel and the
// Menu row, with the overflow open.
function openOverflowWithMenu(extraItems = []) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const secondary = (content) => ({ type: "ToolbarItem", properties: { placement: "secondaryAction" }, content });
    const element = ActionUIElement.fromObject({ type: "VStack", toolbar: [
        secondary({ type: "Button", id: 30, properties: { title: "Archive", actionID: "a" } }),
        secondary({ type: "Menu", id: 31, properties: { title: "Sort" }, children: [item(32, "Name"), ...extraItems] }),
    ] }, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const host = wrapWithToolbar(document.createElement("div"), element, element.properties, ctx);
    find(host, "aui-toolbar-overflow-trigger").fire("click");
    const panel = find(host, "aui-toolbar-overflow-items");
    return { panel, menuRow: [...panel.children].find((n) => n.classList.contains("aui-menu")) };
}

test("a Menu in the overflow opens from its row and leaves the overflow open; one of its items closes both", () => {
    for (const size of ["compact", "regular"]) {
        setSizeClass(size);
        const { panel, menuRow } = openOverflowWithMenu();
        assert.ok(panel.classList.contains("is-open"), `${size}: the overflow is open`);
        find(menuRow, "aui-menu-trigger").fire("click");
        const menuPanel = find(menuRow, "aui-menu-items");
        assert.ok(panel.classList.contains("is-open"), `${size}: the overflow stays open`);
        assert.ok(menuPanel.classList.contains("is-open"), `${size}: the Menu panel opens`);
        find(menuPanel, "aui-menu-item").fire("click");
        assert.ok(!panel.classList.contains("is-open"), `${size}: an item closes the overflow`);
        assert.ok(!menuPanel.classList.contains("is-open"), `${size}: and the Menu panel`);
    }
});

test("on a phone a Menu in the overflow is a row with a chevron at its end, its button filling the row", () => {
    const start = css.indexOf("    .aui-menu-items.aui-menu-phone > .aui-toolbar-overflow-item.aui-menu {");
    assert.ok(start > 0);
    const rules = css.slice(start, css.indexOf("\n    }\n", start));
    assert.match(rules, /align-items: stretch;\n {8}padding: 0;/);
    assert.match(rules, /& > \.aui-menu-trigger \{\n {12}flex: 1;\n {12}min-height: 42px;\n {12}padding-inline: 27px 20px;/);
    assert.match(rules, /& > \.aui-menu-trigger > \.aui-menu-caret \{[^}]*display: block;[^}]*border-width: 2px 2px 0 0;[^}]*transform: rotate\(45deg\);/);
    assert.ok(css.includes(".aui-menu-items.aui-menu-phone.aui-menu-titles-aligned > .aui-toolbar-overflow-item.aui-menu > .aui-menu-trigger {\n        padding-inline-start: 63px;"));
});

test("a click inside the panel of a Menu in the overflow that is not on an item leaves both panels open", () => {
    for (const size of ["compact", "regular"]) {
        setSizeClass(size);
        const { panel, menuRow } = openOverflowWithMenu([{ type: "Section", id: 33, properties: { header: "Order" }, children: [item(34, "Date")] }]);
        find(menuRow, "aui-menu-trigger").fire("click");
        const menuPanel = find(menuRow, "aui-menu-items");
        find(menuPanel, "aui-menu-section-header").fire("click");
        menuPanel.fire("click");
        assert.ok(panel.classList.contains("is-open"), `${size}: the overflow stays open`);
        assert.ok(menuPanel.classList.contains("is-open"), `${size}: the Menu panel stays open`);
    }
});

test("a submenu row in a Menu in the overflow opens the submenu and leaves the overflow and the Menu open", () => {
    globalThis.getComputedStyle = () => ({ direction: "ltr", paddingTop: "4px" });
    for (const size of ["compact", "regular"]) {
        setSizeClass(size);
        const { panel, menuRow } = openOverflowWithMenu([{ type: "Menu", id: 35, properties: { title: "More" }, children: [item(36, "Size")] }]);
        find(menuRow, "aui-menu-trigger").fire("click");
        const menuPanel = find(menuRow, "aui-menu-items");
        find(menuPanel, "aui-menu-item-submenu").fire("click");
        assert.ok(find(menuPanel, "aui-menu-submenu").classList.contains("is-open"), `${size}: the submenu opens`);
        assert.ok(panel.classList.contains("is-open"), `${size}: the overflow stays open`);
        assert.ok(menuPanel.classList.contains("is-open"), `${size}: the Menu panel stays open`);
    }
});

test("Escape closes only the Menu panel opened from the overflow, and a second Escape the overflow", () => {
    setSizeClass("regular");
    const { panel, menuRow } = openOverflowWithMenu();
    find(menuRow, "aui-menu-trigger").fire("click");
    const menuPanel = find(menuRow, "aui-menu-items");
    dom.fireDocument("keydown", { key: "Escape", preventDefault() {} });
    assert.ok(!menuPanel.classList.contains("is-open"), "the Menu panel closes");
    assert.ok(panel.classList.contains("is-open"), "the overflow stays open");
    dom.fireDocument("keydown", { key: "Escape", preventDefault() {} });
    assert.ok(!panel.classList.contains("is-open"), "then the overflow closes");
});

test("Escape skips a panel taken out of the page while open, and is canceled for the dialog under the panel", () => {
    setSizeClass("regular");
    const { panel, menuRow } = openOverflowWithMenu();
    find(menuRow, "aui-menu-trigger").fire("click");
    const menuPanel = find(menuRow, "aui-menu-items");
    Object.defineProperty(menuPanel, "isConnected", { value: false }); // its view was rebuilt
    const event = { key: "Escape", defaultPrevented: false, preventDefault() { event.defaultPrevented = true; } };
    dom.fireDocument("keydown", event);
    assert.ok(!panel.classList.contains("is-open"), "the overflow closes");
    assert.ok(event.defaultPrevented, "a dialog under the panel does not also close");
});

// A Menu whose last item is a "Sort" submenu of two items; returns the menu panel, the submenu row and its panel, with the
// menu open. The rows of the menu are at y 20...40 (the stub box), so the submenu row is too.
function openWithSubmenu(items = [item(2, "Copy", "doc.on.doc"), item(3, "Share", "square.and.arrow.up"), item(4, "Archive")]) {
    globalThis.getComputedStyle = () => ({ direction: "ltr", paddingTop: "4px" });
    const panel = open([...items, { type: "Menu", id: 5, properties: { title: "Sort" }, children: [item(6, "Name"), item(7, "Date")] }]);
    const row = find(panel, "aui-menu-item-submenu");
    return { panel, row, sub: find(panel, "aui-menu-submenu") };
}

test("a Menu inside a Menu is a submenu row with a chevron, its items in a panel of their own", () => {
    setSizeClass("regular");
    const { panel, row, sub } = openWithSubmenu();
    assert.equal(row.getAttribute("aria-haspopup"), "menu");
    assert.ok(row.children.some((n) => n.classList.contains("aui-menu-chevron")));
    assert.equal(sub.parentNode, panel, "the submenu panel follows its row inside the menu panel");
    assert.equal(sub.children.filter((n) => n.classList.contains("aui-menu-item")).length, 2);
    assert.ok(!sub.classList.contains("is-open"), "closed until the row is chosen");
});

test("on a desktop a submenu opens beside the menu, level with its row, and stays open on a second click", () => {
    setSizeClass("regular");
    const { panel, row, sub } = openWithSubmenu();
    row.fire("click");
    assert.ok(sub.classList.contains("is-open"));
    assert.equal(row.getAttribute("aria-expanded"), "true");
    assert.ok(panel.classList.contains("aui-menu-submenu-shown"));
    assert.equal(sub.style.left, "85px", "beside: the row ends at 80, then 5");
    assert.equal(sub.style.top, "16px", "its first item level with the row: 20 less the 4 of padding");
    row.fire("click");
    assert.ok(sub.classList.contains("is-open"), "a click on the open row keeps it open, as on macOS");
});

test("on a desktop the pointer resting on the row opens the submenu, and on another row closes it after a delay", async () => {
    setSizeClass("regular");
    const { panel, row, sub } = openWithSubmenu();
    row.fire("pointerenter", { pointerType: "mouse", bubbles: false });
    assert.ok(sub.classList.contains("is-open"));
    find(panel, "aui-menu-item").fire("pointerover");
    assert.ok(sub.classList.contains("is-open"), "not at once: the pointer may be on its way to the submenu");
    await new Promise((resolve) => setTimeout(resolve, 300));
    assert.ok(!sub.classList.contains("is-open"));
    assert.ok(!panel.classList.contains("aui-menu-submenu-shown"));
    assert.equal(row.getAttribute("aria-expanded"), "false");
});

test("on a phone a submenu opens over its row, 14 above it, with the phone menu look; a second tap closes it", () => {
    setSizeClass("compact");
    // 3 of the 5 rows of the menu have an icon; with the 2 rows of the submenu counted it would be 3 of 7.
    const { panel, row, sub } = openWithSubmenu([item(2, "Copy", "doc.on.doc"), item(3, "Share", "square.and.arrow.up"),
        item(8, "Pin", "pin"), item(4, "Archive")]);
    row.fire("click");
    assert.ok(sub.classList.contains("is-open"));
    assert.ok(sub.classList.contains("aui-menu-phone"));
    assert.ok(!sub.classList.contains("aui-menu-titles-aligned"), "no item of the submenu has an icon");
    assert.ok(panel.classList.contains("aui-menu-titles-aligned"), "the rows of the submenu do not count for the menu");
    assert.equal(sub.style.left, "20px");
    assert.equal(sub.style.top, "6px", "20 - 14");
    row.fire("click");
    assert.ok(!sub.classList.contains("is-open"));
});

test("an item of a submenu closes the submenu and the menu", () => {
    for (const size of ["compact", "regular"]) {
        setSizeClass(size);
        const { panel, row, sub } = openWithSubmenu();
        row.fire("click");
        find(sub, "aui-menu-item").fire("click");
        assert.ok(!sub.classList.contains("is-open"), `${size}: the submenu closes`);
        assert.ok(!panel.classList.contains("is-open"), `${size}: and the menu`);
        assert.ok(!panel.classList.contains("aui-menu-submenu-shown"), `${size}: the menu rows no longer fade`);
    }
});

test("Escape closes only the submenu; the header row of a phone submenu closes it too", () => {
    setSizeClass("compact");
    const { panel, row, sub } = openWithSubmenu();
    row.fire("click");
    dom.fireDocument("keydown", { key: "Escape", preventDefault() {} });
    assert.ok(!sub.classList.contains("is-open"));
    assert.ok(panel.classList.contains("is-open"));
    assert.ok(!panel.classList.contains("aui-menu-submenu-shown"));
    row.fire("click");
    find(sub, "aui-menu-submenu-header").fire("click");
    assert.ok(!sub.classList.contains("is-open"));
    assert.ok(panel.classList.contains("is-open"));
});

test("the phone submenu rules: a bold header row with a down chevron, a line under it, the menu rows faded", () => {
    const start = css.indexOf("    .aui-menu-items.aui-menu-phone > .aui-menu-submenu-header {");
    assert.ok(start > 0);
    const rules = css.slice(start, css.indexOf("        opacity: 0.5;", start));
    assert.match(rules, /min-height: 40px;\n {8}padding: 0 18px 0 27px;\n {8}font: inherit;\n {8}font-weight: 600;/);
    assert.match(rules, /\.aui-menu-submenu-header \+ \.aui-menu-item \{\n {8}margin-top: 21px;/);
    assert.match(rules, /top: -11px;\n {8}inset-inline: 24px;/);
    assert.match(rules, /\.aui-menu-submenu-header > \.aui-menu-chevron \{ transform: rotate\(135deg\); \}/);
    assert.ok(css.includes(".aui-menu-submenu-header { display: none; }"), "no header row on a desktop");
});

test("on a desktop the pointer reaching the submenu after crossing another row keeps it open", async () => {
    setSizeClass("regular");
    const { panel, row, sub } = openWithSubmenu();
    row.fire("pointerenter", { pointerType: "mouse", bubbles: false });
    find(panel, "aui-menu-item").fire("pointerover");
    find(sub, "aui-menu-item").fire("pointerover");
    await new Promise((resolve) => setTimeout(resolve, 300));
    assert.ok(sub.classList.contains("is-open"));
});

test("on a phone the faded rows of the menu take no taps while a submenu is open", () => {
    assert.match(css, /> \.aui-menu-section > :not\(\.aui-menu-submenu\) \{\n {8}opacity: 0\.5;\n {8}pointer-events: none;/);
});
// A Menu with a Toggle that is on, one that is off and a Button, built with a model that records its dispatches.
function openWithChecks() {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const dispatched = [];
    model.dispatchAction = (...args) => dispatched.push(args);
    const element = ActionUIElement.fromObject({ type: "Menu", id: 1, properties: { title: "Filter" }, children: [
        { type: "Toggle", id: 3, properties: { title: "Show Hidden", isOn: true, actionID: "hidden", valueChangeActionID: "changed" } },
        { type: "Toggle", id: 4, properties: { title: "Group by Kind" } },
        item(5, "Refresh"),
    ] }, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const menu = buildElementView(element, ctx);
    find(menu, "aui-menu-trigger").fire("click");
    const panel = find(menu, "aui-menu-items");
    return { model, dispatched, panel, rows: panel.children };
}

test("a Toggle in a menu is a check item, its mark shown while it is on", () => {
    const { rows } = openWithChecks();
    assert.equal(rows[0].getAttribute("role"), "menuitemcheckbox");
    assert.equal(rows[0].getAttribute("aria-checked"), "true");
    assert.equal(rows[1].getAttribute("aria-checked"), "false", "isOn defaults to off");
    assert.ok(rows[0].children[0].classList.contains("aui-menu-check"));
    assert.ok(!rows[2].classList.contains("aui-menu-item-check"), "a Button stays an action item");
});

test("choosing a check item closes the menu, flips it and fires its actions with isOn", () => {
    const { model, dispatched, panel, rows } = openWithChecks();
    rows[0].fire("click");
    assert.ok(!panel.classList.contains("is-open"));
    assert.equal(rows[0].getAttribute("aria-checked"), "false");
    assert.equal(model.getElementValue(3), false);
    assert.deepEqual(dispatched.map((d) => [d[0], d[1], d[3]]), [["changed", 3, null], ["hidden", 3, { isOn: false }]]);
});

test("a host sets and reads the value of a check item by its id", () => {
    const { model, dispatched, rows } = openWithChecks();
    model.setElementValue(4, 0, true);
    assert.equal(rows[1].getAttribute("aria-checked"), "true");
    assert.equal(model.getElementValue(4), true);
    model.setElementValue(3, 0, false);
    assert.equal(rows[0].getAttribute("aria-checked"), "false");
    assert.deepEqual(dispatched.map((d) => d[0]), ["changed"], "a set value fires valueChangeActionID only");
    // The row carries its id, so removing the menu finds it and drops the binding.
    assert.equal(rows[0].dataset.auiId, "3");
});

test("a menu with a check item makes room for the mark in every row: 16 more on a phone, as iOS", () => {
    assert.ok(css.includes(".aui-menu-items:has(> .aui-menu-item-check:not(.aui-collapsed)) > .aui-menu-item,"));
    assert.ok(css.includes('.aui-menu-item-check[aria-checked="true"] > .aui-menu-check { visibility: visible; }'));
    const start = css.indexOf("    .aui-menu-items.aui-menu-phone:is(:has(> .aui-menu-item-check:not(.aui-collapsed)), :has(> .aui-menu-section > .aui-menu-item-check:not(.aui-collapsed))) {");
    assert.ok(start > 0);
    const rules = css.slice(start, css.indexOf("\n    }\n", start));
    assert.match(rules, /& > \.aui-menu-section > \.aui-menu-item,\n {8}& > \.aui-menu-section > \.aui-menu-section-header \{ padding-inline-start: 43px; \}/);
    assert.match(rules, /&\.aui-menu-titles-aligned > \.aui-menu-section > \.aui-menu-item \{ padding-inline-start: 79px; \}/);
    assert.match(rules, /> \.aui-symbol \{ inset-inline-start: 38px; \}/);
    assert.match(rules, /& > \.aui-menu-section > \.aui-menu-item > \.aui-menu-check \{ inset-inline-start: 22px; \}/);
});

test("in a right-to-left phone menu the icons are placed from the right edge, as the symbol keeps a left-to-right direction", () => {
    assert.ok(css.includes(".aui-menu-items.aui-menu-phone :is(.aui-menu-item, .aui-toolbar-overflow-item):dir(rtl) > .aui-symbol { left: auto; right: 23px; }"));
    assert.ok(css.includes("& > .aui-menu-section > .aui-menu-item:dir(rtl) > .aui-symbol { left: auto; right: 38px; }"));
    assert.match(css, /\.aui-symbol \{[^}]*direction: ltr;/, "the reason for the rules above");
});

test("removing a view drops the bindings of check items in its context menu, which lives outside its subtree", () => {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const element = ActionUIElement.fromObject({ type: "Text", id: 7, properties: { text: "Hold me" }, contextMenu: [
        { type: "Toggle", id: 20, properties: { title: "Pinned", isOn: true } },
    ] }, logger);
    const parent = document.createElement("div");
    const node = document.createElement("div");
    parent.appendChild(node);
    applyContextMenu(node, element, element.properties, { logger, model, build: () => document.createElement("div") });
    assert.equal(model.getElementValue(20), true, "bound while the view is there");
    assert.ok(model.collectMountedIds(1, parent).includes(20), "a host inside the removed subtree");
    assert.ok(model.collectMountedIds(7, node).includes(20), "the owner itself removed");
});


test("removing a view drops the bindings of its context menu when a frame box or the boxes of a Group open the menu", () => {
    const menu = [{ type: "Toggle", id: 20, properties: { title: "Pinned", isOn: true } }];
    const group = { type: "Group", id: 3, properties: { padding: 8 }, contextMenu: menu, children: [
        { type: "Text", id: 7, properties: { text: "a" } }, { type: "Text", id: 8, properties: { text: "b" } },
    ] };
    const padded = { type: "Text", id: 7, properties: { text: "a", padding: 8 }, contextMenu: menu };
    for (const child of [padded, group]) {
        const logger = makeLogger();
        const model = new ActionUIModel("", logger);
        model.dispatchAction = () => {};
        const element = ActionUIElement.fromObject({ type: "VStack", id: 1, children: [child] }, logger);
        const ctx = { model, windowUUID: "", logger, build: (sub) => buildElementView(sub, ctx) };
        const root = buildElementView(element, ctx);
        assert.ok(model.collectMountedIds(1, root).includes(20), `${child.type}: the menu leaves with an ancestor`);
    }
});
