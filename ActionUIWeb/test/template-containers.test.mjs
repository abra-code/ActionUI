// The data-driven `template` mode of the containers that also take children (Helpers/TemplateHelper.js): HStack, ZStack,
// Group, GroupBox, Section and DisclosureGroup show one instance per row, as VStack and the lazy containers do.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeElement, makeLogger } from "./dom-stub.mjs";

let Window, Application;
let win, logger, fired;

before(async () => {
    installDom();
    ({ Window, Application } = await import("../src/ActionUI.js"));
});
beforeEach(() => { installDom(); logger = makeLogger(); fired = []; });

const allNodes = (node) => [node, ...(node?.children ?? []).flatMap(allNodes)];
const node = (id) => allNodes(win.rootNode).find((one) => one?.dataset?.auiId === String(id));
const labels = () => allNodes(win.rootNode).filter((one) => one?.dataset?.auiType === "Text").map((one) => one.textContent);

function load(json) {
    const app = new Application({ name: "T" });
    win = Window.fromJSON(json, undefined, logger);
    app.action("tapped", ({ viewID, viewPartID }) => fired.push([viewID, viewPartID]));
    app.presentWindow(win, makeElement());
}

const row = { type: "Text", properties: { text: "$1" } };

for (const type of ["HStack", "ZStack", "Group", "GroupBox", "Section", "DisclosureGroup"]) {
    test(`${type} shows a view for each row`, () => {
        load({ type: "Form", children: [{ type, id: 2, properties: { title: "Title", header: "Header" }, template: row }] });
        assert.deepEqual(labels(), []);
        win.setElementRows(2, [["a"], ["b"]]);
        assert.deepEqual(labels(), ["a", "b"]);
        const [first] = allNodes(win.rootNode).filter((one) => one?.dataset?.auiType === "Text");
        win.appendElementRows(2, [["c"]]);
        assert.deepEqual(labels(), ["a", "b", "c"]);
        assert.equal(allNodes(win.rootNode).includes(first), true, "an unchanged row keeps its view");
        assert.deepEqual(win.getElementRows(2), [["a"], ["b"], ["c"]]);
        win.setElementRows(2, [["a"], ["d"]]);
        assert.deepEqual(labels(), ["a", "d"]);
        win.clearElementRows(2);
        assert.deepEqual(labels(), []);
        assert.deepEqual(logger.messages.filter((one) => one.level === "error"), []);
    });

    test(`a Button in a row of ${type} fires as the container, and a Toggle there writes its row`, () => {
        load({ type: "VStack", id: 1, children: [{ type, id: 2, template: { type: "HStack", children: [
            { type: "Button", properties: { title: "$1", actionID: "tapped" } },
            { type: "Toggle", properties: { isOn: "$2" } },
        ] } }] });
        win.setElementRows(2, [["a", "false"], ["b", "false"]]);
        const buttons = allNodes(win.rootNode).filter((one) => one?.dataset?.auiType === "Button");
        buttons[1].fire("click", { stopPropagation() {}, target: buttons[1] });
        assert.deepEqual(fired, [[2, 1]]);
        assert.equal(win.model.writeRowCell(2, 1, 1, "true"), true);
        assert.deepEqual(win.getElementRows(2)[1], ["b", "true"]);
    });
}

test("a template goes before children", () => {
    load({ type: "HStack", id: 2, template: row, children: [{ type: "Text", properties: { text: "child" } }] });
    win.setElementRows(2, [["a"]]);
    assert.deepEqual(labels(), ["a"]);
});

test("the rows follow a Section's header and a GroupBox's title", () => {
    load({ type: "VStack", id: 1, children: [
        { type: "Section", id: 2, properties: { header: "Header" }, template: row },
        { type: "GroupBox", id: 3, properties: { title: "Title" }, template: row },
    ] });
    win.setElementRows(2, [["a"]]);
    win.setElementRows(3, [["b"]]);
    assert.deepEqual(node(2).children.map((one) => one.textContent), ["Header", "a"]);
    assert.equal(node(3).children[0].textContent, "Title");
    assert.deepEqual(node(3).children[1].children.map((one) => one.textContent), ["b"]);
});

test("a DisclosureGroup keeps its isExpanded state beside its rows", () => {
    load({ type: "DisclosureGroup", id: 2, properties: { title: "Title" }, template: row });
    win.setElementRows(2, [["a"]]);
    assert.equal(win.getState(2, "isExpanded"), false);
    win.setState(2, "isExpanded", true);
    assert.equal(win.getState(2, "isExpanded"), true);
    assert.deepEqual(win.getElementRows(2), [["a"]]);
});

test("a Group's frame and padding go on each row's view", () => {
    load({ type: "VStack", id: 1, children: [{ type: "Group", id: 2, properties: { padding: 10 }, template: row }] });
    win.setElementRows(2, [["a"], ["b"]]);
    assert.equal(node(2).children.length, 2);
    for (const box of node(2).children) assert.equal(box.auiBoxOfGroup, node(2));
});

test("in a List, a Section's rows are the List's rows, with nothing to select them by", () => {
    load({ type: "List", id: 1, properties: { actionID: "tapped" }, children: [
        { type: "Text", id: 5, properties: { text: "first" } },
        { type: "Section", id: 2, properties: { header: "Header" }, template: row },
    ] });
    win.setElementRows(2, [["a"], ["b"]]);
    const rows = node(2).children.slice(1);
    assert.deepEqual(rows.map((one) => one.classList.contains("aui-list-row")), [true, true]);
    assert.deepEqual(rows.map((one) => one.dataset.auiRowId), [undefined, undefined]);
    for (const one of rows) one.fire("click", { target: one });
    assert.deepEqual(fired, []);
    win.setValue(1, "5");
    assert.deepEqual(rows.map((one) => one.getAttribute("aria-selected") ?? null), [null, null]);
});

// The rows a template row's view gives the List (a Group's or a Section's children) have no id either: every element of a
// template's is id 0, which would select all of them at once.
for (const [outer, inner] of [["Section", "Group"], ["Group", "Group"], ["Group", "Section"]]) {
    test(`in a List, the rows a ${inner} gives in a row of a ${outer}'s template have nothing to select them by`, () => {
        load({ type: "List", id: 1, properties: { actionID: "tapped" }, children: [
            { type: "Text", id: 5, properties: { text: "first" } },
            { type: outer, id: 2, template: { type: inner, children: [row, { type: "Text", properties: { text: "$1!" } }] } },
        ] });
        win.setElementRows(2, [["a"], ["b"]]);
        const rows = allNodes(node(2)).filter((one) => one?.classList?.contains("aui-list-row"));
        assert.equal(rows.length, 4);
        assert.deepEqual(rows.map((one) => one.dataset.auiRowId), [undefined, undefined, undefined, undefined]);
        for (const one of rows) one.fire("click", { target: one });
        assert.deepEqual(fired, []);
    });
}

test("on a phone, a row of a DisclosureGroup's template in a List selects nothing", async () => {
    const { setSizeClass } = await import("../src/Helpers/Modality.js");
    setSizeClass("compact");
    try {
        load({ type: "List", id: 1, properties: { actionID: "tapped" }, children: [
            { type: "Text", id: 5, properties: { text: "first" } },
            { type: "DisclosureGroup", id: 2, properties: { title: "Title", isExpanded: true }, template: row },
        ] });
        win.setElementRows(2, [["a"], ["b"]]);
        const [first] = allNodes(node(2)).filter((one) => one?.dataset?.auiType === "Text");
        first.fire("click", { target: first });
        assert.deepEqual(fired, []);
        assert.equal(win.getValue(1), "");
    } finally {
        setSizeClass(null);
    }
});

test("a row's Toggle writes its row when the container also presents a sheet", () => {
    load({ type: "VStack", id: 1, children: [{ type: "HStack", id: 2, sheet: { type: "Text", properties: { text: "sheet" } },
        template: { type: "Toggle", properties: { isOn: "$1", actionID: "tapped" } } }] });
    win.setElementRows(2, [["false"], ["false"]]);
    assert.equal(win.model.writeRowCell(2, 1, 0, "true"), true);
    assert.deepEqual(win.getElementRows(2), [["false"], ["true"]]);
    assert.equal(win.getState(2, "sheetVisible"), false, "the sheet keeps its state beside the rows");
});
