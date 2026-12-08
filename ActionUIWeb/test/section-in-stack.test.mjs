// Tests for where a Section lays out its children on the web renderer: in a stack, one with no header lays them
// out as the stack's own, as a Group does (SwiftUI, measured on macOS and iOS: section-hstack-children); in a Form
// or a List, or with a header, it is a column of rows. A Group between them passes the stack on.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeElement, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, Window, Application;

before(async () => {
    installDom();
    ({ Window, Application } = await import("../src/ActionUI.js")); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => { installDom(); });

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx);
}

function findByDataId(node, id) {
    if (node?.dataset?.auiId === String(id)) return node;
    for (const child of node?.children ?? []) {
        const found = findByDataId(child, id);
        if (found) return found;
    }
    return null;
}

const section = (properties) => ({ type: "Section", id: 3, properties, children: [
    { type: "Color", id: 4, properties: { color: "red" } },
    { type: "Spacer", id: 5 },
] });

// The class names as the view set them (the test DOM's classList does not see className).
const classes = (node) => node.className.split(/\s+/);
const isGroup = (node) => classes(node).includes("aui-group") && !classes(node).includes("aui-section");
const isColumn = (node) => classes(node).includes("aui-section") && classes(node).includes("aui-vstack");

test("in each stack, a Section with no header is a Group", () => {
    for (const stack of ["HStack", "VStack", "ZStack", "LazyHStack", "LazyVStack"]) {
        const root = build({ type: stack, id: 1, children: [section()] });
        const node = findByDataId(root, 3);
        assert.ok(isGroup(node), `${stack}: a Group`);
        assert.equal(node.dataset.auiType, "Section");
        assert.deepEqual([...node.children].map((child) => child.dataset.auiId), ["4", "5"]);
    }
});

test("a Section with a header, or in a Form or a List, is a column", () => {
    assert.ok(isColumn(findByDataId(build({ type: "HStack", id: 1, children: [section({ header: "Title" })] }), 3)));
    assert.ok(isColumn(findByDataId(build({ type: "Form", id: 1, children: [section()] }), 3)));
    assert.ok(isColumn(findByDataId(build({ type: "List", id: 1, children: [section()] }), 3)));
});

test("a Group passes its parent on", () => {
    const inStack = build({ type: "HStack", id: 1, children: [{ type: "Group", id: 2, children: [section()] }] });
    assert.ok(isGroup(findByDataId(inStack, 3)));
    const inForm = build({ type: "Form", id: 1, children: [{ type: "Group", id: 2, children: [section()] }] });
    assert.ok(isColumn(findByDataId(inForm, 3)));
});

test("a Section the host inserts in a stack is a Group, in a Form a column", () => {
    // Each container is its window's root: the test DOM's querySelector finds no deeper element to insert in.
    const inserted = (container) => {
        const win = Window.fromJSON({ type: container, id: 1, children: [] }, undefined, makeLogger());
        const mount = makeElement();
        new Application({ name: "T" }).presentWindow(win, mount);
        win.insertElement(1, section());
        return findByDataId(mount, 3);
    };
    assert.ok(isGroup(inserted("HStack")));
    assert.ok(isColumn(inserted("Form")));
});

test("a headerless Section passes its stack on, as a Group does", () => {
    const nested = { type: "Section", id: 2, children: [{ type: "Group", id: 6, children: [section()] }] };
    const root = build({ type: "HStack", id: 1, children: [nested] });
    assert.ok(isGroup(findByDataId(root, 2)));
    assert.ok(isGroup(findByDataId(root, 3)));
});

test("a Section a modifier builds is a column wherever its carrier sits", () => {
    for (const key of ["overlay", "background", "safeAreaInset"]) {
        const carrier = { type: "Color", id: 2, properties: { color: "blue" }, [key]: section() };
        const root = build({ type: "HStack", id: 1, children: [carrier] });
        assert.ok(isColumn(findByDataId(root, 3)), key);
    }
});
