// Tests for when a List's rows are selectable (List.js): data rows (template and itemType) whether or not the List
// has an actionID, children only with one, as on Apple, Linux and Windows. A selection by the user fires the
// actionID, when there is one, with viewPartID 0: a data row with no context, a child row with its id.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, setSizeClass;

before(async () => {
    installDom();
    await import("../src/ActionUI.js");
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
    ({ setSizeClass } = await import("../src/Helpers/Modality.js"));
});
beforeEach(() => { installDom(); setSizeClass(null); });

function rowsOf(node, out = []) {
    if (String(node?.className ?? "").split(/\s+/).includes("aui-list-row")) out.push(node);
    for (const child of node?.children ?? []) rowsOf(child, out);
    return out;
}

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const fired = [];
    model.dispatchAction = (actionID, viewID, viewPartID, context) => fired.push([actionID, viewID, viewPartID, context]);
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return { model, fired, root: buildElementView(element, ctx) };
}

const selected = (row) => row.classList.contains("aui-list-row-selected");

test("itemType rows without an actionID select on a click and fire nothing", () => {
    const { model, fired, root } = build({ type: "List", id: 1, properties: {} });
    model.setElementState(1, "content", [["Milk"], ["Bread"]]);
    const rows = rowsOf(root);
    rows[1].fire("click");
    assert.ok(selected(rows[1]) && !selected(rows[0]));
    assert.equal(model.getElementValue(1), "Bread");
    assert.deepEqual(fired, []);
});

test("template rows without an actionID select on a click", () => {
    const { model, root } = build({ type: "List", id: 2, template: { type: "Text", properties: { text: "$1" } } });
    model.setElementState(2, "content", [["a"], ["b"]]);
    const rows = rowsOf(root);
    rows[0].fire("click");
    assert.ok(selected(rows[0]));
});

test("with an actionID a selection fires it with viewPartID 0 and no context", () => {
    const { model, fired, root } = build({ type: "List", id: 3, properties: { actionID: "pick" } });
    model.setElementState(3, "content", [["Milk"], ["Bread"]]);
    rowsOf(root)[0].fire("click");
    assert.deepEqual(fired, [["pick", 3, 0, null]]);
});

test("children rows without an actionID are not selectable", () => {
    const { root } = build({ type: "List", id: 4, children: [
        { type: "Text", id: 90, properties: { text: "A" } },
        { type: "Text", id: 91, properties: { text: "B" } },
    ] });
    const rows = rowsOf(root);
    rows[0].fire("click");
    assert.ok(!selected(rows[0]));
});

test("a key on a DisclosureGroup title in a data row is the title's own, not the row's", () => {
    const { model, root } = build({ type: "List", id: 5, template: { type: "DisclosureGroup", properties: { title: "$1" },
        children: [{ type: "Text", properties: { text: "x" } }] } });
    model.setElementState(5, "content", [["A"], ["B"]]);
    const summaries = [];
    (function walk(node) { if (node?.tagName === "SUMMARY") summaries.push(node); for (const c of node?.children ?? []) walk(c); })(root);
    for (const key of [" ", "Enter"]) {
        const event = summaries[0].fire("keydown", { key });
        assert.equal(event.defaultPrevented, false, `${JSON.stringify(key)} still toggles the disclosure`);
    }
    assert.equal(model.getElementValue(5), "");
});

test("with an actionID a child row selection fires it with viewPartID 0 and the child's id", () => {
    const { model, fired, root } = build({ type: "List", id: 5, properties: { actionID: "pick" }, children: [
        { type: "Text", id: 90, properties: { text: "A" } },
        { type: "Text", id: 91, properties: { text: "B" } },
    ] });
    const rows = rowsOf(root);
    rows[1].fire("click");
    assert.ok(selected(rows[1]));
    assert.equal(model.getElementValue(5), "91");
    assert.deepEqual(fired, [["pick", 5, 0, 91]]);
});

// On a phone, as measured on the iOS 27 simulator: in a selectable List, a DisclosureGroup child's title row selects the
// group by its id without expanding or collapsing it, its chevron alone does that and selects nothing, and each row it
// shows selects by its own id. Only that row is highlighted.
function disclosureList(properties = {}) {
    const built = build({ type: "List", id: 6, properties: { actionID: "pick", ...properties }, children: [
        { type: "Text", id: 10, properties: { text: "Alpha" } },
        { type: "DisclosureGroup", id: 20, properties: { title: "Group", isExpanded: true }, children: [
            { type: "Text", id: 21, properties: { text: "InnerA" } },
            { type: "Text", properties: { text: "NoID" } },
        ] },
    ] });
    const row = rowsOf(built.root)[1];
    const group = row.children[0];
    const summary = group.children.find((child) => child.tagName === "SUMMARY");
    const content = group.children.find((child) => child.classList.contains("aui-disclosure-content"));
    return { ...built, row, group, summary, content };
}
const subSelected = (node) => node.classList.contains("aui-list-subrow-selected");

test("on a phone a DisclosureGroup child's rows select by their own ids, and only that row is highlighted", () => {
    setSizeClass("compact");
    const { model, fired, row, summary, content } = disclosureList();
    content.children[0].fire("click");
    assert.equal(model.getElementValue(6), "21");
    assert.ok(subSelected(content.children[0]) && !subSelected(summary) && !selected(row));
    const title = summary.fire("click");
    assert.equal(title.defaultPrevented, true, "the title does not expand or collapse the group");
    assert.equal(model.getElementValue(6), "20");
    assert.ok(subSelected(summary) && !subSelected(content.children[0]) && !selected(row));
    content.children[1].fire("click");
    const generated = Number(model.getElementValue(6));
    assert.ok(generated < 0, `a child without an id selects by its generated one: ${generated}`);
    assert.deepEqual(fired, [["pick", 6, 0, 21], ["pick", 6, 0, 20], ["pick", 6, 0, generated]]);
});

test("a phone sidebar selects the rows of a DisclosureGroup child as a List does; the desktop selects the group", () => {
    setSizeClass("compact");
    let list = disclosureList({ listStyle: "sidebar" });
    list.content.children[0].fire("click");
    assert.equal(list.model.getElementValue(6), "21");
    assert.ok(subSelected(list.content.children[0]) && !selected(list.row));
    setSizeClass("regular");
    list = disclosureList({ listStyle: "sidebar" });
    list.content.children[0].fire("click");
    assert.equal(list.model.getElementValue(6), "20", "the List row selects, by the group id");
    assert.ok(!subSelected(list.content.children[0]) && selected(list.row));
});

test("on a phone a DisclosureGroup child's chevron toggles it and selects nothing", () => {
    setSizeClass("compact");
    const { model, fired, summary } = disclosureList();
    summary.getBoundingClientRect = () => ({ left: 0, right: 300, top: 0, bottom: 52 });
    const chevron = summary.fire("click", { clientX: 290 });
    assert.equal(chevron.defaultPrevented, false, "the details element toggles");
    assert.equal(model.getElementValue(6), "");
    assert.deepEqual(fired, []);
    const title = summary.fire("click", { clientX: 100 });
    assert.equal(title.defaultPrevented, true);
    assert.equal(model.getElementValue(6), "20");
});

test("on a desktop a DisclosureGroup child is one row, selected by the group's id", () => {
    setSizeClass("regular");
    const { model, row, summary, content } = disclosureList();
    content.children[0].fire("click");
    assert.equal(model.getElementValue(6), "20");
    assert.ok(selected(row) && !subSelected(content.children[0]));
    assert.equal(summary.fire("click").defaultPrevented, false, "the title still toggles the group");
});

test("a change of the size class moves the highlight between the List's row and the row inside it", () => {
    setSizeClass("compact");
    const { root, row, summary } = disclosureList();
    // The stub document finds no nodes: it is given the List the listener looks for.
    document.querySelectorAll = (selector) => (selector === ".aui-list" ? [root] : []);
    summary.fire("click");
    assert.ok(subSelected(summary) && !selected(row));
    setSizeClass("regular");
    assert.ok(selected(row) && !subSelected(summary));
});

test("on a phone a wrapped row inside a DisclosureGroup child selects by its own id, not a decoration's", () => {
    setSizeClass("compact");
    const { model, root } = build({ type: "List", id: 6, properties: { actionID: "pick" }, children: [
        { type: "DisclosureGroup", id: 20, properties: { title: "Group", isExpanded: true }, children: [
            { type: "Text", id: 21, properties: { text: "Backed" },
                background: { type: "Color", id: 31, properties: { color: "green" } } },
            { type: "Text", id: 22, properties: { text: "Swiped" },
                swipeActions: [{ type: "Button", id: 32, properties: { title: "Delete", actionID: "row.delete" } }] },
        ] },
    ] });
    const content = rowsOf(root)[0].children[0].children.find((child) => child.classList.contains("aui-disclosure-content"));
    content.children[0].fire("click");
    assert.equal(model.getElementValue(6), "21");
    assert.ok(subSelected(content.children[0]));
    content.children[1].fire("click");
    assert.equal(model.getElementValue(6), "22");
    assert.ok(subSelected(content.children[1]) && !subSelected(content.children[0]));
});

// Lays out the disclosureList rows: the title 0-52, InnerA 67-89 and NoID 119-141 (15 margins), each 60 wide.
function placeRows({ summary, content }) {
    summary.getBoundingClientRect = () => ({ left: 0, right: 300, top: 0, bottom: 52, width: 300, height: 52 });
    content.getBoundingClientRect = () => ({ left: 0, right: 300, top: 52, bottom: 156, width: 300, height: 104 });
    content.children[0].getBoundingClientRect = () => ({ left: 20, right: 80, top: 67, bottom: 89, width: 60, height: 22 });
    content.children[1].getBoundingClientRect = () => ({ left: 20, right: 80, top: 119, bottom: 141, width: 60, height: 22 });
    globalThis.getComputedStyle = () => ({ marginTop: "15px", marginBottom: "15px", direction: "ltr" });
}

test("on a phone a click beside a narrow row inside a group, or in its margins, selects that row", (t) => {
    setSizeClass("compact");
    const list = disclosureList();
    const { model, fired, row, summary, content } = list;
    placeRows(list);
    t.after(() => { delete globalThis.getComputedStyle; });
    content.fire("click", { clientX: 250, clientY: 75 });
    assert.equal(model.getElementValue(6), "21", "beside InnerA");
    content.fire("click", { clientX: 250, clientY: 105 });
    assert.ok(Number(model.getElementValue(6)) < 0, "in NoID's top margin");
    row.fire("click", { clientX: 5, clientY: 80 });
    assert.equal(model.getElementValue(6), "21", "in the List row's padding beside InnerA");
    row.fire("click", { clientX: 5, clientY: 20 });
    assert.equal(model.getElementValue(6), "20", "in the List row's padding beside the title");
    assert.ok(subSelected(summary) && !selected(row));
    assert.equal(fired.length, 4);
});

test("on a phone a click in the List row's padding beside the chevron toggles the group and selects nothing", (t) => {
    setSizeClass("compact");
    const list = disclosureList();
    const { model, fired, row, group } = list;
    placeRows(list);
    t.after(() => { delete globalThis.getComputedStyle; });
    row.fire("click", { clientX: 310, clientY: 20 });
    assert.equal(group.open, false);
    assert.equal(model.getElementValue(6), "");
    assert.deepEqual(fired, []);
});

test("a List's selection leaves the rows of a List inside one of its rows alone", () => {
    setSizeClass("regular");
    const { model, root } = build({ type: "List", id: 6, properties: { actionID: "pick" }, children: [
        { type: "Text", id: 10, properties: { text: "Alpha" } },
        { type: "List", id: 40, properties: { actionID: "inner" }, children: [{ type: "Text", id: 41, properties: { text: "Inner" } }] },
    ] });
    const [, outerSecond, innerRow] = rowsOf(root);
    innerRow.fire("click");
    assert.equal(model.getElementValue(40), "41");
    assert.ok(selected(innerRow));
    model.setElementValue(6, 0, "10");
    assert.ok(selected(innerRow), "the inner List keeps its highlight");
    assert.ok(!selected(outerSecond));
});

test("on a phone a row inserted with the selected row inside it is highlighted", () => {
    setSizeClass("compact");
    const { model, root } = build({ type: "List", id: 6, properties: { actionID: "pick" }, children: [
        { type: "Text", id: 10, properties: { text: "Alpha" } },
    ] });
    const ctx = { model, windowUUID: "", logger: makeLogger() };
    ctx.build = (child) => buildElementView(child, ctx);
    model.setRenderContext(root, (element) => buildElementView(element, ctx), 6);
    model.setElementValue(6, 0, "21");
    model.insertElement(6, { type: "DisclosureGroup", id: 20, properties: { title: "Group", isExpanded: true }, children: [
        { type: "Text", id: 21, properties: { text: "InnerA" } },
    ] });
    const row = rowsOf(root)[1];
    const content = row.children[0].children.find((child) => child.classList.contains("aui-disclosure-content"));
    assert.ok(subSelected(content.children[0]));
});

test("Enter and Space on a control or a DisclosureGroup title in a child row are its own, arrows only in a field", () => {
    const { model, fired, root } = build({ type: "List", id: 7, properties: { actionID: "pick" }, children: [
        { type: "TextField", id: 70, properties: { title: "Name" } },
        { type: "DisclosureGroup", id: 71, properties: { title: "Group" }, children: [{ type: "Text", properties: { text: "x" } }] },
    ] });
    const find = (node, tag) => node?.tagName === tag ? node
        : [...(node?.children ?? [])].map((child) => find(child, tag)).find(Boolean);
    const rows = rowsOf(root);
    for (const [row, tag] of [[rows[0], "INPUT"], [rows[1], "SUMMARY"]]) {
        for (const key of [" ", "Enter"]) {
            const event = find(row, tag).fire("keydown", { key });
            assert.equal(event.defaultPrevented, false, `${JSON.stringify(key)} on ${tag} is the control's`);
        }
    }
    const arrowInField = find(rows[0], "INPUT").fire("keydown", { key: "ArrowDown" });
    assert.equal(arrowInField.defaultPrevented, false, "an arrow key in a text field moves its caret");
    assert.equal(model.getElementValue(7), "");
    assert.deepEqual(fired, []);
    const arrowOnTitle = find(rows[1], "SUMMARY").fire("keydown", { key: "ArrowUp" });
    assert.equal(arrowOnTitle.defaultPrevented, true, "an arrow key on a title still moves between rows");
    assert.equal(model.getElementValue(7), "70");
    const event = rows[1].fire("keydown", { key: "Enter" });
    assert.equal(event.defaultPrevented, true, "a key on the row itself still selects it");
    assert.equal(model.getElementValue(7), "71");
});

// The swipe content is opaque, so the actions hide when the row is closed: it draws a selected row's highlight itself
// (theme.css; seen in WebKit, where a selected swipe row was a white box with its white title on it). The nearest row
// decides, through an inherited property, so a List inside a selected row keeps its own.
test("a selected row's swipe content takes the highlight from the nearest row", () => {
    const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
    assert.match(css, /\n\.aui-list-row-selected, \.aui-list-subrow-selected \{ --aui-swipe-fill: var\(--aui-color-accent\); \}\n/);
    assert.match(css, /\n\.aui-list-row:not\(\.aui-list-row-selected\) \{ --aui-swipe-fill: initial; \}\n/);
    const content = css.slice(css.indexOf("\n.aui-swipe-content {"));
    assert.match(content.slice(0, content.indexOf("}")), /background: var\(--aui-swipe-fill, var\(--aui-swipe-rest, var\(--aui-control-background\)\)\);/);
});

// A selectable List inside a row of another: a click or a key on one of its rows is that List's, and bubbling on, it
// does not also select the outer row.
test("a click or a key on a row of a List inside a row selects only that List's row", () => {
    const { model, fired, root } = build({ type: "List", id: 8, properties: { actionID: "outer" }, children: [
        { type: "Text", id: 80, properties: { text: "A" } },
        { type: "List", id: 81, properties: { actionID: "inner" }, children: [
            { type: "Text", id: 82, properties: { text: "x" } },
            { type: "Text", id: 83, properties: { text: "y" } },
        ] },
    ] });
    const [, outerRow, innerX, innerY] = rowsOf(root);
    innerY.fire("click");
    assert.equal(model.getElementValue(81), "83");
    assert.equal(model.getElementValue(8), "", "the outer row is not selected");
    const enter = innerX.fire("keydown", { key: "Enter" });
    assert.equal(enter.defaultPrevented, true);
    assert.equal(model.getElementValue(81), "82");
    assert.equal(model.getElementValue(8), "");
    assert.deepEqual(fired.map(([actionID]) => actionID), ["inner", "inner"]);
    outerRow.fire("click");
    assert.equal(model.getElementValue(8), "81", "a click on the outer row's own content still selects it");
});

// An arrow key on a focused row of the inner List moves only its selection; a row of a non-selectable List inside that
// List is the inner List's row's, so the outer row is not selected either.
test("an arrow key on a row of a List inside a row moves only that List's selection", () => {
    const { model, fired, root } = build({ type: "List", id: 9, properties: { actionID: "outer" }, children: [
        { type: "Text", id: 90, properties: { text: "A" } },
        { type: "List", id: 91, properties: { actionID: "inner" }, children: [
            { type: "Text", id: 92, properties: { text: "x" } },
            { type: "List", id: 93, properties: {}, children: [{ type: "Text", id: 94, properties: { text: "z" } }] },
        ] },
    ] });
    const rows = rowsOf(root);
    const [, , innerX] = rows;
    innerX.fire("keydown", { key: "ArrowDown" });
    assert.equal(model.getElementValue(91), "93");
    assert.equal(model.getElementValue(9), "");
    rows[rows.length - 1].fire("click"); // the non-selectable List's row
    assert.equal(model.getElementValue(91), "93");
    assert.equal(model.getElementValue(9), "", "the outer row is not selected");
    assert.deepEqual(fired.map(([actionID]) => actionID), ["inner"]);
});

// A template row holding a List: a click or a double click on that List's row is that List's, even in the selected
// template row, whose double click would otherwise fire.
test("a click or a double click on a row of a List in a template row is that List's", () => {
    const { model, fired, root } = build({ type: "List", id: 10, properties: { actionID: "outer", doubleClickActionID: "outerOpen" },
        template: { type: "List", properties: { actionID: "inner" }, children: [
            { type: "Text", id: 111, properties: { text: "x" } },
            { type: "Text", id: 112, properties: { text: "y" } },
        ] } });
    model.setElementState(10, "content", [["a"], ["b"]]);
    const outer = rowsOf(root).filter((row) => rowsOf(row).length > 1);
    const inner = rowsOf(outer[0]).slice(1);
    assert.equal(inner.length, 2, "the template's List has its rows");
    outer[0].fire("click"); // the template row's own content
    assert.equal(model.getElementValue(10), "a");
    inner[1].fire("click");
    inner[1].fire("dblclick");
    assert.equal(model.getElementValue(10), "a");
    assert.deepEqual(fired.map(([actionID]) => actionID), ["outer", "inner"]);
});

// A click from the keyboard has detail 0 and clientX 0: in right-to-left text that point is on the chevron's side,
// but the click is on the title, as in left-to-right text.
test("on a phone a keyboard click on a right-to-left title selects the group, as a mouse click on its title does", (t) => {
    setSizeClass("compact");
    const { model, fired, summary } = disclosureList();
    summary.getBoundingClientRect = () => ({ left: 0, right: 300, top: 0, bottom: 52 });
    globalThis.getComputedStyle = () => ({ direction: "rtl" });
    t.after(() => { delete globalThis.getComputedStyle; });
    const chevron = summary.fire("click", { clientX: 10, detail: 1 });
    assert.equal(chevron.defaultPrevented, false, "a mouse click on the chevron's side toggles");
    assert.deepEqual(fired, []);
    const keyboard = summary.fire("click", { clientX: 0, detail: 0 });
    assert.equal(keyboard.defaultPrevented, true, "the title selects and leaves the group as it is");
    assert.equal(model.getElementValue(6), "20");
});

// A click from assistive technology on the List's row has no point either: clientY 0 is not a height in the row. With the
// group's title scrolled above the window, 0 is InnerA's height, but the click is on the row: it selects the group.
test("on a phone a click with no point on the List's row selects the group, not the row at height 0", (t) => {
    setSizeClass("compact");
    const list = disclosureList();
    const { model, row, summary, content } = list;
    placeRows(list);
    t.after(() => { delete globalThis.getComputedStyle; });
    summary.getBoundingClientRect = () => ({ left: 0, right: 300, top: -70, bottom: -18, width: 300, height: 52 });
    content.children[0].getBoundingClientRect = () => ({ left: 20, right: 80, top: -3, bottom: 19, width: 60, height: 22 });
    row.fire("click", { clientX: 0, clientY: 0, detail: 0 });
    assert.equal(model.getElementValue(6), "20");
    assert.ok(subSelected(summary) && !subSelected(content.children[0]));
});

// On a phone a selected List row is as on an iPhone (iOS 27.2, as a phone Table's): gray, its text keeping its color, the
// separators beside it gone; so are a DisclosureGroup's selected rows and a selected swipe row. A sidebar keeps the accent.
test("on a phone a selected List row is gray, keeps its text color and hides the separators beside it", () => {
    const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
    const start = css.indexOf(":where(.aui-size-compact) {\n    .aui-list.aui-list:not(");
    const block = css.slice(start, css.indexOf("\n}\n", start));
    // The rows of a Section in the List too (list-sections.test.mjs).
    assert.match(block, /:is\(\.aui-list:not\(\.aui-list-style-sidebar\), \.aui-list:not\(\.aui-list-style-sidebar\) > \.aui-list-rows, \.aui-list:not\(\.aui-list-style-sidebar\) > \.aui-list-rows > :where\(\.aui-list-rows\)\) > \.aui-list-row\.aui-list-row-selected \{\n\s+color: inherit;\n\s+background: var\(--aui-phone-row-selected\);\n\s+--aui-swipe-fill: var\(--aui-phone-row-selected\);\n\s+\}/);
    // The row above a selected row in a Group, across its edge, is marked (List.js applySelectionStyles).
    assert.match(block, /:is\(\.aui-list:not\(\.aui-list-style-sidebar\), \.aui-list:not\(\.aui-list-style-sidebar\) > \.aui-list-rows, \.aui-list:not\(\.aui-list-style-sidebar\) > \.aui-list-rows > :where\(\.aui-list-rows\)\) > \.aui-list-row:not\(\.aui-list-row-own-background\):is\(\.aui-list-row-selected, \.aui-list-row-before-selected, :has\(\+ \.aui-list-row-selected\)\)::after \{ display: none; \}/);
    assert.match(block, /\.aui-list-subrow-selected\.aui-list-subrow-selected \{\n\s+background: var\(--aui-phone-row-selected\);\n\s+box-shadow: 0 0 0 100vmax var\(--aui-phone-row-selected\);/);
    assert.doesNotMatch(block, /background: var\(--aui-color-accent\)|#ffffff/, "no accent background or white text");
});

// The Right and Left arrows open and close a DisclosureGroup in a row, as in a macOS outline: on a phone a click on its
// title selects it and leaves it as it is, so they are the keyboard's way to open it. The selection stays.
test("the Right and Left arrows open and close a DisclosureGroup in a row, on its title or on the row", () => {
    setSizeClass("compact");
    const group = (id) => ({ type: "DisclosureGroup", id, properties: { title: "Group" }, children: [
        { type: "Text", id: id + 1, properties: { text: "Inner" } }] });
    const { model, fired, root } = build({ type: "List", id: 6, properties: { actionID: "pick" }, children: [group(20), group(30)] });
    const rows = rowsOf(root);
    const details = (row) => row.children.find((child) => child.tagName === "DETAILS");
    const summary = (row) => details(row).children.find((child) => child.tagName === "SUMMARY");
    const right = summary(rows[0]).fire("keydown", { key: "ArrowRight" });
    assert.equal(details(rows[0]).open, true);
    assert.equal(right.defaultPrevented, true);
    summary(rows[0]).fire("keydown", { key: "ArrowLeft" });
    assert.equal(details(rows[0]).open, false);
    const back = summary(rows[1]).fire("keydown", { key: "ArrowLeft", metaKey: true });
    assert.equal(back.defaultPrevented, false, "Command-Left stays the browser's");
    rows[1].fire("keydown", { key: "ArrowRight" });
    assert.equal(details(rows[1]).open, true, "on the row: its own group");
    assert.deepEqual(fired, [], "nothing is selected");
    assert.equal(model.getElementValue(6), "");
});

test("the Right and Left arrows open and close a DisclosureGroup in a data row too", () => {
    const { model, root } = build({ type: "List", id: 7, template: { type: "DisclosureGroup", properties: { title: "$1" }, children: [
        { type: "Text", properties: { text: "$2" } }] } });
    model.setElementState(7, "content", [["a", "b"]]);
    const row = rowsOf(root)[0];
    const details = row.children.find((child) => child.tagName === "DETAILS");
    row.fire("keydown", { key: "ArrowRight" });
    assert.equal(details.open, true);
});

// On a phone the row above a selected DisclosureGroup child, or above the group whose title is selected, is marked for
// theme.css, which hides the lines between them by that class: a :has(+ ...) rule there made WebKit hide lines it keeps.
test("on a phone the row above a selected group child or title is marked, and unmarked when the selection moves", () => {
    setSizeClass("compact");
    const { root } = build({ type: "List", id: 6, properties: { actionID: "pick" }, children: [
        { type: "DisclosureGroup", id: 20, properties: { title: "Group", isExpanded: true }, children: [
            { type: "Text", id: 21, properties: { text: "First" } },
            { type: "DisclosureGroup", id: 30, properties: { title: "Inner", isExpanded: true }, children: [
                { type: "Text", id: 31, properties: { text: "Deep" } },
            ] },
            { type: "Text", id: 22, properties: { text: "Last" } },
        ] },
    ] });
    const content = rowsOf(root)[0].children[0].children.find((child) => child.classList.contains("aui-disclosure-content"));
    const [first, inner, last] = content.children;
    const innerTitle = inner.children.find((child) => child.tagName === "SUMMARY");
    const marked = (node) => node.classList.contains("aui-list-subrow-before-selected");
    last.fire("click");
    assert.ok(marked(inner) && !marked(first), "the nested group above the selected child");
    innerTitle.fire("click");
    assert.ok(marked(first) && !marked(inner), "the row above the group whose title is selected");
    first.fire("click");
    assert.ok(!marked(first) && !marked(inner) && !marked(last), "nothing above the first child");
    const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
    assert.ok(!css.includes(".aui-form-disclosure:has(+ .aui-list-subrow-selected"), "no :has(+ ...) on a nested group");
    assert.equal(css.split(".aui-form-disclosure.aui-list-subrow-before-selected").length - 1, 4, "the hiding rule's nested group items");
});

// iOS 27.2 (Nav.selectBgProbe): in a List with a row color (listRowBackground), a selected row keeps its color and the
// separators beside it, with or without swipe actions; without a row color it turns gray.
test("on a phone a selected List row with its own color keeps the color and its separators", () => {
    const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
    const start = css.indexOf(":where(.aui-size-compact) {\n    .aui-list.aui-list:not(");
    const block = css.slice(start, css.indexOf("\n}\n", start));
    assert.match(block, /> \.aui-list-row:not\(\.aui-list-row-own-background\):is\(\.aui-list-row-selected, \.aui-list-row-before-selected, :has\(\+ \.aui-list-row-selected\)\)::after \{ display: none; \}/);
    assert.match(block, /\n {4}\.aui-list-row-own-background\.aui-list-row-selected > \.aui-swipe-row:not\(\.aui-swipe-open, \.aui-swipe-dragging, \.aui-swipe-closing\) > \.aui-swipe-content \{ --aui-swipe-fill: transparent; \}/);
});
