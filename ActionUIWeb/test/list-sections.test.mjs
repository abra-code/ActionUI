// Tests for a Section among a List's children (List.js, Section.js): its children are the List's own rows, each
// selectable by its id, under its header, which is no row, as SwiftUI makes them (measured on iOS 27.2 and macOS 27)
// and as Android, Linux and Windows do. A Section inside one of those rows, or in a row's view, is laid out there.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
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

const classes = (node) => String(node?.className ?? "").split(/\s+/);
function all(node, cls, out = []) {
    if (classes(node).includes(cls)) out.push(node);
    for (const child of node?.children ?? []) all(child, cls, out);
    return out;
}
// The text of a node and of every node inside it (the test DOM's textContent is the node's own).
const text = (node) => (node.textContent ?? "") + [...(node.children ?? [])].map(text).join("");
function byId(node, id) {
    if (node?.dataset?.auiId === String(id)) return node;
    for (const child of node?.children ?? []) {
        const found = byId(child, id);
        if (found) return found;
    }
    return null;
}

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const fired = [];
    model.dispatchAction = (actionID, viewID, viewPartID, context) => fired.push([actionID, viewID, viewPartID, context]);
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    model.buildFn = (el, parentType, environment) =>
        buildElementView(el, parentType === undefined && environment === undefined ? ctx : { ...ctx, ...environment, parentType });
    const root = buildElementView(element, ctx);
    model.rootNode = root;
    model.findNode = (id) => byId(root, id); // the test DOM's querySelector finds nothing
    return { model, fired, root };
}

const txt = (id, t) => ({ type: "Text", id, properties: { text: t } });
const list = (properties = { actionID: "pick" }) => ({ type: "List", id: 1, properties, children: [
    { type: "Section", id: 3, properties: { header: "First" }, children: [txt(10, "Alpha"), txt(11, "Beta")] },
    { type: "Section", id: 4, children: [txt(12, "NoHeader")] },
    txt(14, "Loose"),
] });

test("a Section's children are the List's rows, and its header is no row", () => {
    const { root } = build(list());
    const rows = all(root, "aui-list-row");
    assert.deepEqual(rows.map(text), ["Alpha", "Beta", "NoHeader", "Loose"]);
    assert.deepEqual(rows.map((row) => row.dataset.auiRowId), ["10", "11", "12", "14"]);
    const sections = all(root, "aui-list-section");
    assert.equal(sections.length, 2);
    assert.equal(sections[0].dataset.auiId, "3", "the Section keeps its node and id");
    assert.equal(text(all(sections[0], "aui-section-header")[0]), "First");
    assert.equal(all(sections[1], "aui-section-header").length, 0, "no header, no header node");
    assert.equal(sections[0].getAttribute("role"), "group");
    assert.equal(sections[0].getAttribute("aria-label"), "First");
});

test("a row in a Section selects by its own id and fires the actionID with it", () => {
    const { model, fired, root } = build(list());
    const rows = all(root, "aui-list-row");
    rows[1].fire("click");
    assert.equal(model.getElementValue(1), "11");
    assert.deepEqual(fired, [["pick", 1, 0, 11]]);
    assert.ok(rows[1].classList.contains("aui-list-row-selected"));
    assert.ok(!rows[0].classList.contains("aui-list-row-selected"));
    model.setElementValue(1, 0, "14");
    assert.ok(rows[3].classList.contains("aui-list-row-selected") && !rows[1].classList.contains("aui-list-row-selected"));
});

test("the arrow keys move across the Sections' rows and the List's own", () => {
    const { model, root } = build(list());
    const rows = all(root, "aui-list-row");
    rows[1].fire("keydown", { key: "ArrowDown" });
    assert.equal(model.getElementValue(1), "12");
    rows[2].fire("keydown", { key: "ArrowDown" });
    assert.equal(model.getElementValue(1), "14");
    rows[3].fire("keydown", { key: "Home" });
    assert.equal(model.getElementValue(1), "10");
});

test("without an actionID a Section's rows are rows that do not select", () => {
    const { model, root } = build(list({}));
    const rows = all(root, "aui-list-row");
    assert.equal(rows.length, 4);
    rows[0].fire("click");
    assert.equal(model.getElementValue(1), "");
    assert.equal(rows[0].getAttribute("role"), null);
});

test("a child inserted in a Section, or a Section inserted in the List, makes rows that select", () => {
    const { model, fired, root } = build(list());
    model.insertElement(3, txt(20, "Inserted"));
    model.insertElement(1, { type: "Section", id: 5, properties: { header: "Later" }, children: [txt(21, "Late")] });
    const rows = all(root, "aui-list-row");
    assert.deepEqual(rows.map(text), ["Alpha", "Beta", "Inserted", "NoHeader", "Loose", "Late"]);
    rows[2].fire("click");
    rows[5].fire("click");
    assert.deepEqual(fired, [["pick", 1, 0, 20], ["pick", 1, 0, 21]]);
    rows[4].fire("keydown", { key: "ArrowDown" });
    assert.equal(model.getElementValue(1), "21");
});

test("a Section inside a row's view, or inside a Section, is laid out there, not as the List's rows", () => {
    const { root } = build({ type: "List", id: 1, properties: { actionID: "pick" }, children: [
        { type: "VStack", id: 2, children: [{ type: "Section", id: 3, properties: { header: "In" }, children: [txt(10, "A")] }] },
        { type: "Section", id: 4, children: [
            { type: "Section", id: 5, properties: { header: "Nested" }, children: [txt(11, "B"), txt(12, "C")] }] },
    ] });
    const rows = all(root, "aui-list-row");
    assert.deepEqual(rows.map((row) => row.dataset.auiRowId), ["2", "5"]);
    assert.equal(all(root, "aui-list-section").length, 1, "only the List's own Section");
});

test("a Section with padding, a frame or a background view still makes the List's rows, not a row holding them", () => {
    const section = (id, extra, rowId) => ({ type: "Section", id, properties: { header: "H" }, ...extra, children: [txt(rowId, `R${rowId}`)] });
    const { model, root } = build({ type: "List", id: 1, properties: { actionID: "pick" }, children: [
        section(3, { properties: { header: "H", padding: 8 } }, 10),
        section(4, { properties: { header: "H", frame: { width: 100 } } }, 11),
        section(5, { background: { type: "Color", properties: { color: "red" } } }, 12),
    ] });
    model.insertElement(1, section(6, { properties: { header: "H", padding: 4 } }, 13));
    const rows = all(root, "aui-list-row");
    assert.deepEqual(rows.map((row) => row.dataset.auiRowId), ["10", "11", "12", "13"]);
    assert.deepEqual([...root.children].map((child) => child.dataset.auiId), ["3", "4", "5", "6"], "the Sections are the List's children");
    model.setElementValue(1, 0, "13");
    assert.deepEqual(all(root, "aui-list-row-selected").map(text), ["R13"]);
    model.removeElement(6);
    assert.deepEqual(all(root, "aui-list-row").map(text), ["R10", "R11", "R12"]);
});

// A Group among a List's children gives the List its rows too, with nothing between them and the rows around it
// (iOS 27.2: List.groupSelect, a tap on a Group's row selects its id); a Section or a Group in it does the same.
test("a Group's children are the List's rows, each selecting by its id, and a Section in it too", () => {
    const { model, fired, root } = build({ type: "List", id: 1, properties: { actionID: "pick" }, children: [
        txt(9, "Before"),
        { type: "Group", id: 5, children: [
            txt(10, "GroupA"),
            { type: "Section", id: 3, properties: { header: "Inner" }, children: [txt(11, "Alpha")] },
            { type: "Group", id: 6, children: [txt(12, "Deep")] },
        ] },
        txt(14, "After"),
    ] });
    const rows = all(root, "aui-list-row");
    assert.deepEqual(rows.map((row) => row.dataset.auiRowId), ["9", "10", "11", "12", "14"]);
    assert.equal(all(root, "aui-list-group").length, 2);
    rows[3].fire("click");
    assert.deepEqual(fired, [["pick", 1, 0, 12]]);
    rows[0].fire("keydown", { key: "ArrowDown" });
    assert.equal(model.getElementValue(1), "10");
    model.insertElement(5, txt(20, "Inserted"));
    assert.deepEqual(all(root, "aui-list-row").map((row) => row.dataset.auiRowId), ["9", "10", "11", "12", "20", "14"]);
});

// The host's insertions are built as the authored children are (InsertionHelper passes the List's row wrapper on).
test("a Group inserted in a List's Section or Group, and a Section inserted in a Group, give the List rows", () => {
    const { model, root } = build({ type: "List", id: 1, properties: { actionID: "pick" }, children: [
        { type: "Section", id: 3, properties: { header: "S" }, children: [txt(10, "A")] },
        { type: "Group", id: 5, children: [txt(11, "B")] },
    ] });
    model.insertElement(3, { type: "Group", id: 6, children: [txt(20, "C"), txt(21, "D")] });
    model.insertElement(5, { type: "Group", id: 7, children: [txt(22, "E")] });
    model.insertElement(5, { type: "Section", id: 8, properties: { header: "T" }, children: [txt(23, "F")] });
    assert.deepEqual(all(root, "aui-list-row").map((row) => row.dataset.auiRowId), ["10", "20", "21", "11", "22", "23"]);
});

test("a Group in a List's Section gives rows; one in a row's view or a nested Section stays in its row", () => {
    const { root } = build({ type: "List", id: 1, properties: { actionID: "pick" }, children: [
        { type: "Section", id: 3, properties: { header: "S" }, children: [{ type: "Group", id: 5, children: [txt(10, "A"), txt(11, "B")] }] },
        { type: "VStack", id: 6, children: [{ type: "Group", id: 7, children: [txt(12, "C")] }] },
        { type: "Section", id: 8, children: [{ type: "Section", id: 9, children: [{ type: "Group", id: 13, children: [txt(14, "D")] }] }] },
    ] });
    assert.deepEqual(all(root, "aui-list-row").map((row) => row.dataset.auiRowId), ["10", "11", "6", "9"]);
});

// No CSS sibling rule sees across a Group's edges, so the List marks the row above a selected one itself.
test("the row above a selected row is marked across a Group's edges, and after an insertion", () => {
    const { model, root } = build({ type: "List", id: 1, properties: { actionID: "pick" }, children: [
        txt(9, "Before"),
        { type: "Group", id: 5, children: [txt(10, "GroupA"), txt(11, "GroupB")] },
        txt(14, "After"),
    ] });
    const above = () => all(root, "aui-list-row").filter((row) => row.classList.contains("aui-list-row-before-selected")).map((row) => row.dataset.auiRowId);
    model.setElementValue(1, 0, "10");
    assert.deepEqual(above(), ["9"]);
    model.setElementValue(1, 0, "14");
    assert.deepEqual(above(), ["11"]);
    model.insertElement(5, txt(20, "GroupC"));
    assert.deepEqual(above(), ["20"]);
});

// iOS 27.2 (Nav.selectSectionProbe): a selected row right under a Section header leaves the line under the row above
// the header, so that row is not marked; a Section with no header is no edge for this.
test("the row above a Section header is not marked when the row under the header is selected", () => {
    const { model, root } = build({ type: "List", id: 1, properties: { actionID: "pick", listStyle: "plain" }, children: [
        { type: "Section", id: 3, properties: { header: "First" }, children: [txt(10, "Alpha"), txt(11, "Beta")] },
        { type: "Section", id: 4, properties: { header: "Second" }, children: [txt(12, "Gamma"), txt(13, "Delta")] },
        { type: "Section", id: 5, children: [txt(14, "NoHeader")] },
    ] });
    const above = () => all(root, "aui-list-row").filter((row) => row.classList.contains("aui-list-row-before-selected")).map((row) => row.dataset.auiRowId);
    model.setElementValue(1, 0, "12");
    assert.deepEqual(above(), []);
    model.setElementValue(1, 0, "13");
    assert.deepEqual(above(), ["12"]);
    model.setElementValue(1, 0, "14");
    assert.deepEqual(above(), ["13"]);
});

// A Group's padding or frame goes on each child, as in a stack; in a List the row holds the child's box.
test("a framed Group's children are rows holding its boxes, which take its paint", () => {
    const { model, root } = build({ type: "List", id: 1, properties: { actionID: "pick" }, children: [
        { type: "Group", id: 5, properties: { padding: 4, background: "red" }, children: [txt(10, "A"), txt(11, "B")] },
    ] });
    const rows = all(root, "aui-list-row");
    assert.deepEqual(rows.map((row) => row.dataset.auiRowId), ["10", "11"]);
    const boxes = rows.map((row) => row.children.find((child) => child.classList.contains("aui-frame-box")));
    assert.ok(boxes.every(Boolean), "each row holds a frame box");
    model.setElementProperty(5, "opacity", 0.5);
    assert.deepEqual(boxes.map((box) => box.style.opacity), ["0.5", "0.5"]);
});

// theme.css draws the cards from these marks (markListRows): a Section's rows are a card, and so is each run of the
// List's rows between Sections; a Group goes on in the card it is in; an empty Section takes no place.
test("the List marks where its cards begin and end, after insertions and removals too", () => {
    const { model, root } = build({ type: "List", id: 1, properties: { actionID: "pick" }, children: [
        txt(9, "Before"),
        { type: "Group", id: 5, children: [txt(10, "GroupA")] },
        { type: "Section", id: 3, properties: { header: "S" }, children: [txt(11, "Alpha"), txt(12, "Beta")] },
        { type: "Section", id: 4, children: [] },
        txt(14, "After"),
        { type: "Section", id: 7, children: [txt(15, "NoHeader")] },
    ] });
    const marks = () => all(root, "aui-list-row").map((row) => ["card-first", "card-last", "headed", "end", "section-gap"]
        .filter((mark) => row.classList.contains(`aui-list-row-${mark}`)).join("+"));
    assert.deepEqual(marks(), ["card-first", "card-last", "card-first+headed", "card-last", "card-first+card-last", "card-first+card-last+end+section-gap"]);
    assert.ok(all(root, "aui-section-header")[0].classList.contains("aui-section-header-first") === false, "rows came before");
    model.removeElement(15);
    assert.deepEqual(marks(), ["card-first", "card-last", "card-first+headed", "card-last", "card-first+card-last+end"]);
    model.insertElement(5, txt(20, "GroupB"));
    assert.deepEqual(marks(), ["card-first", "", "card-last", "card-first+headed", "card-last", "card-first+card-last+end"]);
});

// iOS 27.2 (List.headerOnlyLastProbe): a header-only last Section is 27 below the card before it, as any header; the
// List's closing space goes under that header, not under the last row (it was both, 35 more above the header).
test("a header-only last Section ends the List in place of the last row, until it gets a row", () => {
    const { model, root } = build({ type: "List", id: 1, children: [
        { type: "Section", id: 3, properties: { header: "One" }, children: [txt(10, "A"), txt(11, "B")] },
        { type: "Section", id: 4, properties: { header: "Two" }, children: [] },
    ] });
    const ends = () => [...all(root, "aui-list-row").filter((row) => row.classList.contains("aui-list-row-end")).map((row) => row.dataset.auiId ?? text(row)),
        ...all(root, "aui-section-header").filter((header) => header.classList.contains("aui-section-header-end")).map(text)];
    assert.deepEqual(ends(), ["Two"]);
    assert.ok(all(root, "aui-list-row")[1].classList.contains("aui-list-row-card-last"), "the card still ends at B");
    model.insertElement(4, txt(12, "C"));
    assert.equal(ends().length, 1);
    assert.equal(all(root, "aui-section-header").some((header) => header.classList.contains("aui-section-header-end")), false, "a row after it ends the List again");
    model.removeElement(12);
    assert.deepEqual(ends(), ["Two"]);
    assert.match(css, /\.aui-section-header\.aui-section-header-first \{ margin-top: 9\.33px; \}\n(\s+\/\*[^*]*\*\/\n)?\s+:is\([^{]*\) > \.aui-section-header\.aui-section-header-end \{ margin-bottom: 35px; \}/, "on a phone, after the header rules");
    assert.equal(css.match(/> \.aui-section-header\.aui-section-header \{\n\s+display: block;\n\s+min-height: 0;\n\s+flex-shrink: 0;/g)?.length, 2,
        "a phone header (inset and plain) keeps its height in a List that scrolls");
});

test("an inserted Section takes no aria-selected, and the arrow keys pass over a hidden Section's rows", () => {
    const { model, root } = build(list());
    model.insertElement(1, { type: "Section", id: 5, properties: { header: "Later" }, children: [txt(21, "Late")] });
    assert.equal(all(root, "aui-list-section")[2].getAttribute("aria-selected"), null);
    const rows = all(root, "aui-list-row");
    rows[2].checkVisibility = () => false; // NoHeader, as WebKit reports a row of a hidden Section
    rows[1].fire("keydown", { key: "ArrowDown" });
    assert.equal(model.getElementValue(1), "14", "from Beta past NoHeader to Loose");
});

test("a Section in a template row is laid out in the row", () => {
    const { model, root } = build({ type: "List", id: 1, template: { type: "Section", properties: { header: "$1" }, children: [
        { type: "Text", properties: { text: "$2" } }] } });
    model.setElementState(1, "content", [["H", "a"]]);
    assert.equal(all(root, "aui-list-section").length, 0);
    assert.equal(all(root, "aui-list-row").length, 1);
});

// The look, as theme.css draws it (measured in a hidden WKWebView against iOS 27.2 and macOS 27): a Section's node
// draws nothing; its header is macOS's on a desktop, a Form's in a phone's inset List, and a line of its own in a
// phone's plain List.
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

test("a List's Section draws nothing itself, and its header is macOS's on a desktop", () => {
    assert.match(css, /\n\.aui-list-rows \{ display: contents; \}/);
    assert.match(css, /\n\.aui-list-rows > \.aui-section-header\.aui-section-header \{\n\s+padding: 27\.5px 10px 6\.5px;[^}]*border-bottom: 1px solid var\(--aui-control-border\);\n\s+font-weight: 700;\n\s+line-height: 13px;/);
    assert.match(css, /\n\.aui-list-rows > \.aui-section-header\.aui-section-header-first \{ padding-top: 8px; margin-bottom: 8\.5px; \}/);
    assert.match(css, /\n\.aui-list-row\.aui-list-row-section-gap \{ margin-top: 20px; \}/);
    assert.match(css, /\n\.aui-list > \.aui-list-row:last-child, \.aui-list-row\.aui-list-row-end \{ border-bottom: none; \}/);
});

test("on a phone an inset List's Sections are cards under a Form's headers, and a plain List's headers are lines", () => {
    const inset = String.raw`\.aui-list:not\(\.aui-list-style-plain, \.aui-list-style-sidebar\)`;
    const held = (list) => String.raw`:is\(${list} > \.aui-list-rows, ${list} > \.aui-list-rows > :where\(\.aui-list-rows\)\)`;
    const rows = (list) => String.raw`:is\(${list}, ${list} > \.aui-list-rows, ${list} > \.aui-list-rows > :where\(\.aui-list-rows\)\)`;
    assert.match(css, new RegExp(String.raw`${held(inset)} > \.aui-section-header\.aui-section-header \{[^}]*margin: 27px var\(--aui-list-margin-right, 16px\) 0 var\(--aui-list-margin-left, 16px\);\n\s+padding: 0 20px 9px;[^}]*font-size: 17px;\n\s+line-height: 22px;\n\s+font-weight: 600;`));
    assert.match(css, new RegExp(String.raw`${held(inset)} > \.aui-section-header\.aui-section-header-first \{ margin-top: 9\.33px; \}`));
    assert.match(css, new RegExp(String.raw`${rows(inset)} > \.aui-list-row\.aui-list-row-card-first \{ margin-top: 35px; border-start-start-radius: 26px; border-start-end-radius: 26px; \}`));
    assert.match(css, new RegExp(String.raw`${rows(inset)} > \.aui-list-row\.aui-list-row-headed \{ margin-top: 0; \}`));
    const plain = String.raw`\.aui-list-style-plain`;
    assert.match(css, new RegExp(String.raw`${held(plain)} > \.aui-section-header\.aui-section-header \{[^}]*margin: 21px 0 0;\n\s+padding: 10\.33px var\(--aui-list-margin-right, 16px\) 9px var\(--aui-list-margin-left, 16px\);`));
    assert.match(css, new RegExp(String.raw`${rows(plain)} > \.aui-list-row\.aui-list-row-section-gap \{ margin-top: 0; \}`));
});

test("a sidebar's Section header is a row-tall block with no line, 2 left of the rows' text", () => {
    assert.match(css, /\n:is\(\.aui-list-style-sidebar > \.aui-list-rows, \.aui-list-style-sidebar > \.aui-list-rows > :where\(\.aui-list-rows\)\) > \.aui-section-header\.aui-section-header \{\n\s+padding: 12\.5px 8px 6\.5px;\n\s+margin-bottom: 0;\n\s+border-bottom: none;\n\}/);
});

// macOS 27 draws a List Label's symbol icon in the accent color in the automatic, plain and inset styles; a selected
// row's icon is white with its text, and a foregroundStyle still wins.
test("a desktop List Label's icon is in the accent color, outside a sidebar and a selected row", () => {
    assert.match(css, /\n:where\(\.aui-size-regular\) :is\(:is\(\.aui-list:not\(\.aui-list-style-sidebar\), [^{]*\) > \.aui-list-row:not\(\.aui-list-row-selected\), [^{]*> \.aui-swipe-row > \.aui-swipe-content\) > \.aui-label\.aui-label-has-icon > \.aui-symbol:not\(\.aui-symbol-missing\) \{ color: var\(--aui-foreground-style, var\(--aui-color-accent\)\); \}/);
});

// macOS 27 draws the icon of a Label in a List DisclosureGroup's child rows in the accent color too, also with padding
// or an overlay, as the child or leading its HStack; a child's selection is its List row's on the desktop, so a
// selected row's children keep its white.
test("a desktop List DisclosureGroup child's Label icon is in the accent color", () => {
    const at = css.indexOf("A DisclosureGroup's child rows in such a List too");
    assert.ok(at > 0);
    const rule = css.slice(css.indexOf("\n", at + 1) + 1, css.indexOf("\n}\n", at) + 2);
    assert.match(rule, /:where\(\.aui-size-regular\) :is\(\.aui-list:not\(\.aui-list-style-sidebar\), [^{]*\) > \.aui-list-row:not\(\.aui-list-row-selected\) \.aui-form-disclosure > \.aui-disclosure-content \{\n/);
    assert.match(rule, /\n\s+& > \.aui-label\.aui-label-has-icon, & > \.aui-swipe-row > \.aui-swipe-content > \.aui-label\.aui-label-has-icon,\n\s+& > \.aui-hstack > \.aui-label\.aui-label-has-icon:first-child,\n\s+& > :is\(\.aui-frame-box, \.aui-decorated\) > \.aui-label\.aui-label-has-icon, & > \.aui-decorated > \.aui-frame-box > \.aui-label\.aui-label-has-icon,\n\s+& > \.aui-hstack > :is\(\.aui-frame-box, \.aui-decorated\):first-child > \.aui-label\.aui-label-has-icon,\n\s+& > \.aui-hstack > \.aui-decorated:first-child > \.aui-frame-box > \.aui-label\.aui-label-has-icon \{\n\s+& > \.aui-symbol:not\(\.aui-symbol-missing\) \{ color: var\(--aui-foreground-style, var\(--aui-color-accent\)\); \}/);
});

// A desktop List row's content sits at its leading edge, as on macOS 27: a padded Label or Text was as wide as the row
// and centered in it. A box that fills, has a width cap or a set width keeps its width, as does a box around a Divider,
// a titled Picker or a LabeledContent, which fill the row on macOS (and the box, as they fill a row without one), and
// a ProgressView with no value, which fills its row on the web. The same for the wrapper of a view with an overlay or a
// background view, unless the frame box in it sets its width.
test("a desktop List row's padded content sits at its leading edge", () => {
    const fills = /:is\(\.aui-divider, \.aui-labeled-field, \.aui-labeled-content, \.aui-progress, \.aui-progress-bar\)/.source;
    assert.match(css, new RegExp(`\\n\\.aui-list-row > :is\\(\\.aui-frame-box, \\.aui-decorated\\):not\\(\\.aui-expands-w, \\.aui-fill-width, \\.aui-cap-width, :has\\(> ${fills}, > \\.aui-frame-box:not\\(\\[style\\^="width"\\], \\[style\\*=" width"\\]\\) > ${fills}\\)\\) \\{ width: fit-content; \\}`));
    assert.match(css, /\n\.aui-list-row > \.aui-frame-box > :is\(\.aui-labeled-field, \.aui-labeled-content, \.aui-progress\),\n\.aui-list-row > \.aui-decorated > \.aui-frame-box > :is\(\.aui-labeled-field, \.aui-labeled-content, \.aui-progress\) \{ justify-self: stretch; \}/);
});

// A titled menu Picker, DatePicker or ColorPicker as a List row's content has its title at the leading edge and the
// control at the trailing edge, at both sizes (iOS 27.2: List.controlRowsProbe; macOS 27 the same); a phone Picker is
// drawn as in a Form row, and a desktop LabeledContent's value goes to the trailing edge in the secondary color.
test("a titled control in a List row puts its control at the trailing edge", () => {
    const at = css.indexOf("List.controlRowsProbe");
    assert.ok(at > 0);
    const block = css.slice(at, css.indexOf("/* radioGroup pickerStyle", at));
    const holder = /:is\(:is\(\.aui-list, \.aui-list > \.aui-list-rows, \.aui-list > \.aui-list-rows > :where\(\.aui-list-rows\)\) > \.aui-list-row, [^{]*> \.aui-swipe-row > \.aui-swipe-content\)/.source;
    const controls = /:is\(select\.aui-picker, \.aui-picker-segmented, \.aui-datepicker, \.aui-colorpicker\)/.source;
    // The titled field as the row's content or in its frame box (padding).
    const field = `:is\\(${holder}, ${holder} > \\.aui-frame-box\\)`;
    assert.match(block, new RegExp(`\\n${field} > \\.aui-labeled-field:has\\(> ${controls}\\) \\{ align-self: stretch; \\}`));
    assert.match(block, new RegExp(`\\n${field} > \\.aui-labeled-field > ${controls} \\{ flex: 0 1 auto; margin-inline-start: auto; \\}`));
    // A long title wraps beside the control (macOS 27: the control keeps its width), and a selected row's value stays white.
    assert.match(block, new RegExp(`\\n${field} > \\.aui-labeled-field:has\\(> ${controls}\\) > \\.aui-field-label \\{ flex: 1 1 0; white-space: normal; \\}`));
    assert.match(block, /\n\s+:is\(\.aui-list-row-selected, \.aui-list-row-selected > \.aui-swipe-row > \.aui-swipe-content\) > & \{\n\s+& > \.aui-text, [^\n]*\{ color: inherit; \}/);
    assert.match(block, new RegExp(`\\n:where\\(\\.aui-size-compact\\) ${field} > \\.aui-labeled-field > select\\.aui-picker \\{[^}]*border: none;[^}]*color: var\\(--aui-picker-value, var\\(--aui-foreground-secondary\\)\\);`));
    assert.match(block, new RegExp(`\\n:where\\(\\.aui-size-regular\\) ${holder} > \\.aui-labeled-content \\{\\n\\s+& > \\.aui-labeled-content-title \\+ \\*, [^\\n]*\\{ margin-inline-start: auto; \\}\\n\\s+& > \\.aui-text, [^\\n]*\\{ color: var\\(--aui-foreground-secondary\\); \\}`));
    // A padded one's box spans a phone row; a phone segmented Picker drops its title and fills the row, in equal shares.
    assert.match(block, new RegExp(`\\n:where\\(\\.aui-size-compact\\) ${holder} > \\.aui-frame-box:has\\(> \\.aui-labeled-field > ${controls}\\) \\{ align-self: stretch; \\}`));
    assert.match(block, new RegExp(`\\n:where\\(\\.aui-size-compact\\) ${field} > \\.aui-labeled-field:has\\(> \\.aui-picker-segmented\\) \\{\\n\\s+& > \\.aui-field-label \\{ display: none; \\}\\n\\s+& > \\.aui-picker-segmented \\{ flex: 1 1 auto; margin-inline-start: 0; \\}\\n\\s+& > \\.aui-picker-segmented \\.aui-segment \\{ flex: 1 1 0; min-width: 0; \\}`));
    assert.match(block, /\n\s+& > \.aui-picker-segmented \.aui-segment > span \{ min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; \}/, "many options truncate in their shares");
});

// An untitled segmented Picker as a List row's content fills a phone row in equal shares and sits at the trailing edge
// of a desktop row at its own width (iOS 27.2 and macOS 27: List.segUntitledProbe).
test("an untitled segmented Picker fills a phone List row and trails a desktop one", () => {
    const at = css.indexOf("List.segUntitledProbe");
    assert.ok(at > 0);
    const block = css.slice(at, css.indexOf("/* radioGroup pickerStyle", at));
    const holder = /:is\(:is\(\.aui-list, \.aui-list > \.aui-list-rows, \.aui-list > \.aui-list-rows > :where\(\.aui-list-rows\)\) > \.aui-list-row, [^{]*> \.aui-swipe-row > \.aui-swipe-content\)/.source;
    assert.match(block, new RegExp(`\\n:where\\(\\.aui-size-compact\\) ${holder} > \\.aui-picker-segmented \\{\\n(?:\\s+\\/\\*[^*]*\\*\\/\\n)?\\s+display: flex;\\n\\s+align-self: stretch;\\n\\s+\\.aui-swipe-content > & \\{ flex: 1 1 auto; min-width: 0; \\}\\n\\s+& \\.aui-segment \\{ flex: 1 1 0; min-width: 0; \\}\\n\\s+& \\.aui-segment > span \\{[^}]*text-overflow: ellipsis;`));
    assert.match(block, new RegExp(`\\n:where\\(\\.aui-size-regular\\) ${holder} > \\.aui-picker-segmented \\{ display: flex; width: fit-content; max-width: 100%; margin-inline-start: auto; \\}`));
});

// A segmented Picker in a frame box fills the width it is offered on a phone (a fill-width frame's, or a List row's inside
// its padding) and keeps its own width on the desktop, at a List row's trailing edge (iOS 27.2 and macOS 27:
// List.segFillProbe).
test("a segmented Picker in a frame box fills a phone's offered width and trails a desktop List row", () => {
    const at = css.indexOf("List.segFillProbe");
    assert.ok(at > 0);
    const block = css.slice(at, css.indexOf("/* radioGroup pickerStyle", at));
    const holder = /:is\(:is\(\.aui-list, \.aui-list > \.aui-list-rows, \.aui-list > \.aui-list-rows > :where\(\.aui-list-rows\)\) > \.aui-list-row, [^{]*> \.aui-swipe-row > \.aui-swipe-content\)/.source;
    assert.match(block, new RegExp(`\\n:where\\(\\.aui-size-compact\\) \\.aui-fill-width > \\.aui-picker-segmented,\\n:where\\(\\.aui-size-compact\\) ${holder} > \\.aui-frame-box > \\.aui-picker-segmented \\{\\n\\s+display: flex;\\n\\s+justify-self: stretch;\\n\\s+& \\.aui-segment \\{ flex: 1 1 0; min-width: 0; \\}\\n\\s+& \\.aui-segment > span \\{[^}]*text-overflow: ellipsis;`));
    // A swipe content is a flex row, where the box grows unless it sets its width.
    const swipe = /\.aui-swipe-content > &:not\(\[style\^="width"\], \[style\*=" width"\]\) \{ flex: 1 1 auto; min-width: 0; \}/.source;
    assert.match(block, new RegExp(`\\n:where\\(\\.aui-size-compact\\) ${holder} > \\.aui-frame-box:has\\(> \\.aui-picker-segmented\\) \\{\\n\\s+align-self: stretch;\\n\\s+width: auto;\\n(?:\\s+\\/\\*[^*]*\\*\\/\\n)?\\s+${swipe}`));
    // The desktop box spans the row (a set width keeps it at the leading edge), the bar at its end, cut at the trailing
    // edge when wider than the row.
    assert.match(block, new RegExp(`\\n:where\\(\\.aui-size-regular\\) ${holder} > \\.aui-frame-box:has\\(> \\.aui-picker-segmented\\) \\{\\n(?:\\s+\\/\\*[^*]*\\*\\/\\n)?\\s+width: auto;\\n\\s+${swipe}\\n\\s+& > \\.aui-picker-segmented \\{ justify-self: end; max-width: 100%; \\}`));
});

// A view that fills its width fills a List row, with or without swipe actions (iOS 27.2: List.capFieldProbe; macOS 27
// the same): the swipe content grows it, a capped frame is as wide as the row up to its cap, and a TextField fills a
// desktop row.
test("a view that fills its width fills a List row, with or without swipe actions", () => {
    assert.match(css, /\n\.aui-swipe-content > :is\(\.aui-fill-width, \.aui-expands-w, \.aui-cap-width\) \{ flex: 1 1 auto; min-width: 0; \}/);
    assert.match(css, /\n\.aui-list-row > \.aui-cap-width, \.aui-list-row > :is\(\.aui-textfield, \.aui-securefield\) \{ width: 100%; \}/);
    assert.match(css, /\n\.aui-swipe-content > :is\(\.aui-labeled-field:has\(> :is\(select\.aui-picker, \.aui-picker-segmented, \.aui-datepicker, \.aui-colorpicker\)\), \.aui-labeled-content\) \{ flex: 1 1 auto; min-width: 0; \}/, "a titled control spans a swipe row");
});

// A desktop List with a DisclosureGroup draws an outline, as macOS 27 does: every row's content 9 further in, the
// chevron 11 before a group's title, children 13 further in at each depth at their leading edge, each a row with the
// List's line under it, and no line under the List row's last row.
test("a desktop List with a DisclosureGroup draws an outline", () => {
    const at = css.indexOf("A desktop List with a DisclosureGroup draws an outline");
    assert.ok(at > 0);
    const block = css.slice(at, css.indexOf("\n}\n", at) + 2);
    assert.match(block, /\n:where\(\.aui-size-regular\) \{\n/);
    assert.match(block, /\.aui-list:not\(\.aui-list-style-sidebar\):has\(> \.aui-list-row > \.aui-form-disclosure, [^{]*\{\n\s+&, & > \.aui-list-rows, & > \.aui-list-rows > :where\(\.aui-list-rows\) \{ & > \.aui-list-row \{ padding-inline-start: 19px; \} \}/);
    assert.match(block, /& > \.aui-disclosure-title::-webkit-details-marker \{ display: none; \}/);
    assert.match(block, /& > \.aui-disclosure-title::after \{[^}]*inset-inline-start: -10px;[^}]*border-right: 1\.5px solid var\(--aui-color-secondary\);[^}]*rotate\(-45deg\);/);
    assert.match(block, /&\[open\] > \.aui-disclosure-title::after \{ transform: translateY\(-75%\) rotate\(45deg\); \}/);
    assert.match(block, /& > \.aui-disclosure-content \{ align-items: flex-start; gap: 0; padding-inline-start: 13px; \}/);
    assert.match(block, /& > \.aui-disclosure-content > :not\(\.aui-form-disclosure\) \{ position: relative; margin-block: 6px 7px; \}/);
    assert.match(block, /& > \.aui-disclosure-content > \.aui-swipe-row \{ align-self: stretch; overflow: clip visible; \}/);
    assert.match(block, /background: var\(--aui-list-separator, var\(--aui-control-border\)\);/);
    assert.match(block, /\.aui-list-row-selected & > \.aui-disclosure-title::after \{ border-color: currentColor; \}/);
    assert.match(block, /:is\(\.aui-list-row-no-separator, \.aui-list-style-inset\) & > \.aui-disclosure-content > :not\(\.aui-form-disclosure\)::after \{ content: none; \}/);
    assert.match(block, /& > \.aui-disclosure-content > :last-child:not\(\.aui-form-disclosure > \.aui-disclosure-content > :not\(:last-child\) \*\) \{\n\s+margin-block-end: 0;/);
});

// A Divider that is a List row's content, in a swipe row too: a line across the row on a desktop, the row as tall as a
// row of text (macOS 27), and on a phone a vertical line one text line tall at the leading edge (iOS 27.2:
// List.divSwipeProbe); it was 0 tall in a row and 0 wide in a swipe row.
test("a Divider that is a List row's content draws a line, vertical on a phone", () => {
    assert.match(css, /\n\.aui-list-row > \.aui-divider, \.aui-swipe-content > \.aui-divider \{ height: 1px; margin-block: 7px; align-self: center; \}\n\.aui-swipe-content > \.aui-divider \{ flex: 1 1 auto; \}\n/);
    assert.match(css, /\n {4}:is\(\.aui-list-row, :where\(\.aui-list-row > \.aui-decorated\), :where\(\.aui-list-row > \.aui-swipe-row\) > \.aui-swipe-content, :where\(\.aui-list-row > \.aui-swipe-row > \.aui-swipe-content > \.aui-decorated\)\) > \.aui-divider \{ flex: none; align-self: auto; width: 1px; height: 22px; margin-block: 0; \}\n/, "a List row's own swipe row only, not a Form row's or a DisclosureGroup child's");
    assert.ok(css.indexOf(".aui-swipe-content > .aui-divider { flex: 1 1 auto; }") < css.indexOf(":is(.aui-list-row, :where(.aui-list-row > .aui-decorated), :where(.aui-list-row > .aui-swipe-row) > .aui-swipe-content, :where(.aui-list-row > .aui-swipe-row > .aui-swipe-content > .aui-decorated)) > .aui-divider { flex: none;"),
        "the phone rule comes after the general one, which it overrides at the same specificity");
});

// A Divider in a frame box or padding in a List row (List.frameDivProbe) drew nothing: on a desktop a line across the
// box, the box a text line tall (macOS 27); on a phone a vertical line in the box, as tall as its text line and never
// shorter than 10 (iOS 27.2). The box's height floor gives way to a frame's height, the line follows the frame's
// alignment, and a box inside an overlay or background view's wrapper is reached too.
test("a framed or padded Divider in a List row draws its line, vertical on a phone", () => {
    const box = String.raw`:is\(\.aui-list-row, \.aui-list-row > \.aui-decorated, :where\(\.aui-list-row > \.aui-swipe-row\) > \.aui-swipe-content\) > \.aui-frame-box`;
    const floor = String.raw`${box}:not\(\[style\*="height"\]\):has\(> \.aui-divider\)`;
    assert.match(css, new RegExp(String.raw`\n${floor} \{ min-height: 15px; \}\n${box} > \.aui-divider \{ justify-self: stretch; align-self: var\(--aui-frame-block\); height: 1px; \}\n`));
    assert.match(css, new RegExp(String.raw`\n {4}${floor} \{ min-height: 22px; \}\n {4}${box} > \.aui-divider \{ justify-self: var\(--aui-frame-inline\); align-self: stretch; width: 1px; height: auto; min-height: 10px; \}\n`));
});

// A framed or padded Divider in a swipe row draws as in a plain row, as on iOS 27.2 (List.swipeFrameDivProbe): its box
// grows across the swipe row's content on a desktop when it sets no width, and hugs its line on a phone unless it fills.
test("a framed or padded Divider in a List row's swipe row draws as in a plain row", () => {
    const swipe = String.raw`:where\(\.aui-list-row > \.aui-swipe-row\) > \.aui-swipe-content > \.aui-frame-box`;
    assert.match(css, new RegExp(String.raw`\n${swipe}:not\(\[style\^="width"\], \[style\*=" width"\]\):has\(> \.aui-divider\) \{ flex: 1 1 auto; \}\n`));
    assert.match(css, new RegExp(String.raw`\n {4}${swipe}:not\(\[style\^="width"\], \[style\*=" width"\], \.aui-fill-width, \.aui-expands-w, \.aui-cap-width\):has\(> \.aui-divider\) \{ flex: none; \}\n`));
});

// A Divider among a phone List DisclosureGroup's children is drawn as a List row's Divider at the children's indent, as
// iOS 27.2 draws it (List.dgDivProbe): a vertical line 22 tall in a 52 row, and padded a 10 line in a 56 row, with the
// row's line 15 under it; a Form's children keep their horizontal line.
test("a Divider among a phone List DisclosureGroup's children is a vertical line, as a List row's", () => {
    const g = String.raw`:where\(\.aui-size-compact\) :is\(\.aui-list:not\(\.aui-list-style-sidebar\), \.aui-form\) \.aui-form-disclosure > \.aui-disclosure-content`;
    assert.match(css, new RegExp(String.raw`\n${g} > \.aui-divider\.aui-divider(?:, [^{\n]*)? \{ align-self: auto; width: 1px; height: 22px; margin-block: 15px; \}\n`));
    assert.match(css, new RegExp(String.raw`\n${g} > \.aui-divider\.aui-divider::after(?:, [^{\n]*)? \{ bottom: -15px; \}`));
    assert.match(css, new RegExp(String.raw`\n${g} > \.aui-divider\.aui-divider\.aui-list-subrow-selected(?:, [^{\n]*)? \{ clip-path: inset\(-15px -100vmax\); \}`));
    assert.match(css, new RegExp(String.raw`\n${g} > \.aui-frame-box:has\(> \.aui-divider\), ${g} > \.aui-decorated > \.aui-frame-box:has\(> \.aui-divider\)(?:, [^{\n]*)? \{ box-sizing: border-box; min-height: 22px; \}\n`));
    assert.match(css, new RegExp(String.raw`\n${g} > \.aui-frame-box:not\(\.aui-fill-width\):has\(> \.aui-divider\), ${g} > \.aui-decorated > \.aui-frame-box:not\(\.aui-fill-width\):has\(> \.aui-divider\)(?:, [^{\n]*)? \{ align-self: auto; \}`));
    assert.match(css, new RegExp(String.raw`\n${g} > \.aui-frame-box > \.aui-divider, ${g} > \.aui-decorated > \.aui-frame-box > \.aui-divider(?:, [^{\n]*)? \{ justify-self: var\(--aui-frame-inline\); align-self: stretch; width: 1px; height: auto; min-height: 10px; \}\n`));
});

// A Divider with an overlay or background view in a List row (List.decoDivProbe) drew nothing, its wrapper out of reach
// of the bare Divider rules: the view now covers the line's own frame, across the row on a desktop (macOS 27), 1 wide and
// 22 tall on a phone (iOS 27.2), the wrapper taking the row's space; in a swipe row as in a plain row, and as wide as the
// line in a phone sidebar's row (a block, where the wrapper spanned the row).
test("a Divider with an overlay or background view in a List row draws its line under the view", () => {
    const swipe = String.raw`:where\(\.aui-list-row > \.aui-swipe-row\) > \.aui-swipe-content`;
    assert.match(css, /\n:where\(\.aui-list-row > \.aui-decorated, \.aui-list-row > \.aui-swipe-row > \.aui-swipe-content > \.aui-decorated\) > \.aui-divider \{ height: 1px; margin-block: 0; align-self: center; \}\n/);
    assert.match(css, new RegExp(String.raw`\n:is\(\.aui-list-row, ${swipe}\) > \.aui-decorated:has\(> \.aui-divider\) \{ margin-block: 7px; \}\n${swipe} > \.aui-decorated:has\(> \.aui-divider\) \{ flex: 1 1 auto; \}\n`), "growing across a swipe row, as the bare Divider does");
    assert.match(css, /\n {4}:is\(\.aui-list-row, :where\(\.aui-list-row > \.aui-decorated\), :where\(\.aui-list-row > \.aui-swipe-row\) > \.aui-swipe-content, :where\(\.aui-list-row > \.aui-swipe-row > \.aui-swipe-content > \.aui-decorated\)\) > \.aui-divider \{ flex: none;/);
    assert.match(css, new RegExp(String.raw`\n {4}:is\(\.aui-list-row, ${swipe}\) > \.aui-decorated:has\(> \.aui-divider\) \{ flex: none; width: fit-content; margin-block: 0; \}\n`), "as wide as the line in a phone sidebar's row too");
});

// A Divider with an overlay or background view among a phone List DisclosureGroup's children is drawn as a bare one, the
// wrapper being the row and hugging the line (iOS 27.2: List.dgDecoProbe, 1 by 22 at 56; padded 16.33 by 26).
test("a decorated Divider among a phone List DisclosureGroup's children is a vertical line too", () => {
    const g = String.raw`:where\(\.aui-size-compact\) :is\(\.aui-list:not\(\.aui-list-style-sidebar\), \.aui-form\) \.aui-form-disclosure > \.aui-disclosure-content`;
    assert.match(css, new RegExp(String.raw`\n${g} > \.aui-decorated:not\(\.aui-fill-width\):has\(> \.aui-divider, > \.aui-frame-box > \.aui-divider\)(?:, [^{\n]*)? \{ align-self: auto; \} /\* [^\n]*\*/\n${g} > \.aui-decorated > \.aui-divider(?:, [^{\n]*)? \{ width: 1px; height: 22px; \}\n`));
});

// A phone List DisclosureGroup's child row with no text (a Divider or a Color, also framed or decorated) has its line from
// the List row's content edge up to three groups deep, as iOS draws it (iOS 27.2: List.dgSepProbe, from 36 one or two groups deep).
test("a phone List group's child row with no text has its line from the List row's content edge", () => {
    const p = String.raw`:where\(\.aui-size-compact\) \.aui-list:not\(\.aui-list-style-sidebar\) \.aui-list-row > \.aui-form-disclosure > \.aui-disclosure-content`;
    const level = String.raw` > \.aui-form-disclosure > \.aui-disclosure-content`;
    const textless = String.raw` > :is\(\.aui-divider, \.aui-shape, \.aui-frame-box:has\(> :is\(\.aui-divider, \.aui-shape\)\), \.aui-decorated:has\(> :is\(\.aui-divider, \.aui-shape\)\), \.aui-decorated:has\(> \.aui-frame-box > :is\(\.aui-divider, \.aui-shape\)\)\)::after`;
    [20, 40, 60].forEach((inset, depth) => assert.match(css, new RegExp(String.raw`\n${p}${level.repeat(depth)}${textless}(?:, [^{\n]*)? \{ inset-inline-start: -${inset}px; width: calc\(100cqw \+ ${inset}px\); \}\n`)));
});

// The rule that hides a group's bottom lines finds the List row above a selected row or title by its class (List.js
// marks it), with no :has() on the row: a :has() there made WebKit (macOS 27.2) skip the :not() exception for the rows
// that follow a nested group when it resolved the style afresh, so the line under the nested group's last child was
// hidden (iOS 27.2 draws it: List.dgSepProbe, from 76 two levels deep).
test("the rule hiding a List group's bottom lines puts no :has() on the List row", () => {
    const at = css.indexOf("title, and of a nested group above a selected child or title.");
    assert.ok(at > 0);
    const rule = css.slice(at, css.indexOf("{ display: none; }", at));
    const rows = String.raw`:is\(\.aui-list, \.aui-list > \.aui-list-rows, \.aui-list > \.aui-list-rows > :where\(\.aui-list-rows\)\) > \.aui-list-row`;
    for (const tail of [String.raw` > \.aui-form-disclosure :is\(\.aui-form-disclosure > \.aui-disclosure-content\) > :last-child:not\(\.aui-form, \.aui-disclosure-content > :not\(:last-child\) \*\)::after,`,
        String.raw` > \.aui-form-disclosure \.aui-form-disclosure:last-child:not\(\[open\]:has\(> \.aui-disclosure-content > \*\), \.aui-disclosure-content > :not\(:last-child\) \*\) > \.aui-disclosure-title::before,`]) {
        assert.match(rule, new RegExp(String.raw`\n *${rows}:is\([^\n]*\.aui-list-row-before-selected:not\(\.aui-list-row-own-background\)\)${tail}\n`));
    }
    const rowLines = rule.split("\n").filter((l) => l.includes(" > .aui-list-row"));
    assert.equal(rowLines.length, 2);
    for (const line of rowLines) assert.ok(!line.slice(0, line.indexOf(" > .aui-form-disclosure")).includes(":has("), line);
});

// A Divider with swipe actions among a phone List DisclosureGroup's children is a vertical line as a bare one is (iOS 27.2:
// List.dgSwipeSepProbe, 1 by 22 at 56 in a 52 row), not the horizontal line of a swipe row's Divider elsewhere.
test("a Divider with swipe actions among a phone List DisclosureGroup's children is a vertical line too", () => {
    const g = String.raw`:where\(\.aui-size-compact\) :is\(\.aui-list:not\(\.aui-list-style-sidebar\), \.aui-form\) \.aui-form-disclosure > \.aui-disclosure-content`;
    assert.match(css, new RegExp(String.raw`\n${g} > \.aui-swipe-row > \.aui-swipe-content > \.aui-divider(?:, [^{\n]*)? \{ flex: none; align-self: auto; width: 1px; height: 22px; margin-block: 0; \}`));
});

// Decorated, padded or framed, it is the line a group child without swipe actions draws (iOS 27.2: List.dgSwipeDecoProbe,
// 1 by 22 at 56 with a background, padded 8 a 10-tall line at 64 in a 56 row, in a 100 by 40 frame 40 tall at 106 in a 70
// row), not a line of no width in the swipe row's flex row.
test("a decorated, padded or framed Divider with swipe actions among a phone List DisclosureGroup's children is a vertical line too", () => {
    const s = String.raw`:where\(\.aui-size-compact\) :is\(\.aui-list:not\(\.aui-list-style-sidebar\), \.aui-form\) \.aui-form-disclosure > \.aui-disclosure-content > \.aui-swipe-row > \.aui-swipe-content`;
    assert.match(css, new RegExp(String.raw`\n${s} > \.aui-decorated > \.aui-divider(?:, [^{\n]*)? \{ width: 1px; height: 22px; \}`));
    assert.match(css, new RegExp(String.raw`\n${s} > \.aui-frame-box:has\(> \.aui-divider\), ${s} > \.aui-decorated > \.aui-frame-box:has\(> \.aui-divider\)(?:, [^{\n]*)? \{ box-sizing: border-box; min-height: 22px; \}`));
    assert.match(css, new RegExp(String.raw`\n${s} > \.aui-frame-box\[style\*="height"\]:has\(> \.aui-divider\), ${s} > \.aui-decorated > \.aui-frame-box\[style\*="height"\]:has\(> \.aui-divider\)(?:, [^{\n]*)? \{ min-height: 0; \}`));
    assert.match(css, new RegExp(String.raw`\n${s} > \.aui-frame-box > \.aui-divider, ${s} > \.aui-decorated > \.aui-frame-box > \.aui-divider(?:, [^{\n]*)? \{ justify-self: var\(--aui-frame-inline\); align-self: stretch; width: 1px; height: auto; min-height: 10px; \}`));
});

// A phone Form row with swipe actions is as tall as a List group child's (iOS 27.2: Form.swProbe, 52 for a line of text, 56
// with a padded Divider) and spans the row, its Divider a vertical line as without swipe actions: the group's swipe row
// rules have a Form item, and the Form's grid stretches the swipe row across.
test("a phone Form row with swipe actions takes the group's swipe row rules", () => {
    const g = ":where(.aui-size-compact) :is(.aui-list:not(.aui-list-style-sidebar), .aui-form) .aui-form-disclosure > .aui-disclosure-content > ";
    const f = ":where(.aui-size-compact) :is(.aui-form, .aui-form .aui-form-contents) > ";
    const rules = css.split("\n").filter((line) => line.startsWith(g + ".aui-swipe-row"));
    assert.ok(rules.length >= 6, String(rules.length));
    for (const rule of rules) {
        const selectors = rule.split(" {")[0];
        for (const item of selectors.split(", ").filter((s) => s.startsWith(g))) assert.ok(selectors.includes(f + item.slice(g.length)), `${item} has no Form item`);
    }
    assert.ok(css.includes(`, ${f}.aui-swipe-row > .aui-swipe-content { box-sizing: border-box; padding-block: 3px; }`));
    assert.ok(css.includes(`\n${f}.aui-swipe-row { justify-self: stretch; }`));
});

// A Divider among a phone Form's own rows is drawn as one among a List DisclosureGroup's children (iOS 27.2: Form.divProbe,
// a vertical line 1 by 22 at 36 in a 52 row; padded 10 tall at 44 in a 56 row), also in a Group or a nested Section (aui-form-contents):
// every group Divider rule has a Form item.
test("a phone Form's Divider rows take the group Divider rules", () => {
    const g = ":where(.aui-size-compact) :is(.aui-list:not(.aui-list-style-sidebar), .aui-form) .aui-form-disclosure > .aui-disclosure-content > ";
    const f = ":where(.aui-size-compact) :is(.aui-form, .aui-form .aui-form-contents) > ";
    const rules = css.split("\n").filter((line) => line.startsWith(g) && /aui-divider/.test(line.split(" {")[0]) && !line.includes(".aui-swipe-row"));
    assert.ok(rules.length >= 9, String(rules.length));
    for (const rule of rules) {
        const selectors = rule.split(" {")[0];
        for (const item of selectors.split(`, ${g}`).slice(1).concat(selectors.slice(g.length).split(`, ${g}`)[0])) {
            const own = item.split(`, ${f}`)[0];
            assert.ok(selectors.includes(`${f}${own}`), `${own} has no Form item`);
        }
    }
    assert.match(css, /\n:where\(\.aui-size-compact\) :is\(\.aui-list:not\(\.aui-list-style-sidebar\), \.aui-form\) \.aui-form-disclosure > \.aui-disclosure-content > \.aui-divider\.aui-divider, :where\(\.aui-size-compact\) :is\(\.aui-form, \.aui-form \.aui-form-contents\) > \.aui-divider\.aui-divider \{ align-self: auto; width: 1px; height: 22px; margin-block: 15px; \}\n/);
});

// A phone Form DisclosureGroup's children are drawn as a List group's (iOS 27.2: Form.dgSwProbe, every row 52 tall with
// swipe actions too, a Divider a vertical line at the children's indent, the line under a textless row from 36): every
// phone rule for a List group's children names a Form's too, at the same weight, and the textless line rules have a
// Form item.
test("a phone Form DisclosureGroup's children take the List group's rules", () => {
    const compact = css.split("\n").filter((line) => line.startsWith(":where(.aui-size-compact)"));
    assert.ok(!compact.some((line) => line.includes(" .aui-list:not(.aui-list-style-sidebar) .aui-form-disclosure > .aui-disclosure-content")), "no List-only group rule");
    assert.ok(compact.filter((line) => line.includes(":is(.aui-list:not(.aui-list-style-sidebar), .aui-form) .aui-form-disclosure > .aui-disclosure-content")).length >= 20);
    const form = ":where(.aui-size-compact) :is(.aui-form, .aui-form .aui-form-contents) > .aui-form-disclosure > .aui-disclosure-content";
    const textless = compact.filter((line) => line.includes(".aui-list-row > .aui-form-disclosure > .aui-disclosure-content") && line.includes("::after { inset-inline-start: -"));
    assert.equal(textless.length, 3);
    for (const line of textless) assert.ok(line.includes(`, ${form}`), line.slice(0, 120));
});
