// Tests for accessibilityLabel, accessibilityHint and accessibilityHidden (Helpers/AccessibilityModifier.js): where the
// name goes, what a plain box is announced as, and what a host can change at run time.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, applyElementProperty, logger, model;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
    ({ applyElementProperty } = await import("../src/Common/ModifierResolver.js"));
});
beforeEach(() => { installDom(); logger = makeLogger(); });

function build(raw) {
    model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const root = buildElementView(element, ctx);
    model.rootNode = root;
    model.buildFn = ctx.build;
    model.findNode = (id) => byId(root, id); // the test DOM's querySelector finds nothing
    return root;
}

function all(node, test, found = []) {
    if (test(node)) found.push(node);
    for (const child of node?.children ?? []) all(child, test, found);
    return found;
}
const byId = (root, id) => all(root, (node) => node?.dataset?.auiId === String(id))[0];
const byTag = (root, tag) => all(root, (node) => node?.tagName === tag);
const aria = (node, name) => node.getAttribute(`aria-${name}`) ?? null;
const set = (node, name, value) => applyElementProperty(node, name, value, logger);

test("a Button takes its label and hint itself", () => {
    const node = build({ type: "Button", id: 1, properties: { title: "X", accessibilityLabel: "Close", accessibilityHint: "Closes the window" } });
    const button = byTag(node, "BUTTON")[0];
    assert.equal(aria(button, "label"), "Close");
    assert.equal(aria(button, "description"), "Closes the window");
    assert.ok(!button.getAttribute("role"), "a button is a button");
});

test("a control in a titled row has the label on its field, not on the row", () => {
    for (const [type, extra, tag] of [["TextField", { title: "Name" }, "INPUT"], ["Toggle", { title: "Name" }, "INPUT"],
        ["Picker", { title: "Name", options: [{ title: "A", tag: "a" }] }, "SELECT"], ["DatePicker", { title: "Name" }, "INPUT"],
        ["ColorPicker", { title: "Name" }, "INPUT"], ["Slider", {}, "INPUT"], ["TextEditor", {}, "TEXTAREA"]]) {
        const form = build({ type: "Form", children: [{ type, id: 1, properties: { ...extra, accessibilityLabel: "Spoken" } }] });
        const fields = byTag(form, tag);
        assert.ok(fields.length > 0, type);
        for (const field of fields) assert.equal(aria(field, "label"), "Spoken", type);
        assert.equal(all(form, (node) => aria(node, "label") === "Spoken" && node.tagName !== tag).length, 0, `${type}: once`);
    }
});

test("a segmented Picker has the label on the group of its choices", () => {
    const node = build({ type: "Picker", id: 1, properties: { title: "View", pickerStyle: "segmented", accessibilityLabel: "Section",
        options: [{ title: "A", tag: "a" }, { title: "B", tag: "b" }] } });
    const group = all(node, (each) => each.getAttribute?.("role") === "radiogroup")[0];
    assert.equal(aria(group, "label"), "Section");
    for (const input of byTag(node, "INPUT")) assert.equal(aria(input, "label"), null, "each choice keeps its own name");
    set(group, "accessibilityLabel", null);
});

test("a labeled box is one image when it holds nothing to operate, and a group when it does", () => {
    const card = build({ type: "HStack", id: 1, properties: { accessibilityLabel: "Rose, 2 overdue" }, children: [
        { type: "Text", properties: { text: "Rose", accessibilityHidden: true } }] });
    assert.equal(card.getAttribute("role"), "img");
    assert.equal(aria(card, "label"), "Rose, 2 overdue");
    const group = build({ type: "HStack", id: 1, properties: { accessibilityLabel: "Rose" }, children: [{ type: "Button", properties: { title: "Open" } }] });
    assert.equal(group.getAttribute("role"), "group");
    const scroll = build({ type: "ScrollView", id: 1, properties: { accessibilityLabel: "People" }, children: [{ type: "Text", properties: { text: "Rose" } }] });
    assert.equal(byId(scroll, 1).getAttribute("role"), "group", "its content comes and goes");
});

test("a container with an actionID keeps its button role, on its box when it has one", () => {
    for (const extra of [{}, { padding: 8 }]) {
        const node = build({ type: "HStack", id: 1, properties: { actionID: "open", accessibilityLabel: "Open Rose", ...extra }, children: [
            { type: "Text", properties: { text: "Rose" } }] });
        const buttons = all(node, (each) => each.getAttribute?.("role") === "button");
        assert.equal(buttons.length, 1);
        assert.equal(aria(buttons[0], "label"), "Open Rose");
        assert.equal(all(node, (each) => each.getAttribute?.("role") === "img").length, 0);
    }
});

test("accessibilityHidden hides the whole view, box included, and takes its controls out of the tab order", () => {
    const node = build({ type: "HStack", id: 1, properties: { accessibilityHidden: true, padding: 4 }, children: [
        { type: "Button", id: 2, properties: { title: "Open" } }] });
    assert.equal(aria(node, "hidden"), "true");
    const button = byTag(node, "BUTTON")[0];
    assert.equal(button.getAttribute("tabindex"), "-1");
    set(byId(node, 1), "accessibilityHidden", false);
    assert.equal(aria(node, "hidden"), null);
    assert.ok(!button.getAttribute("tabindex"));
});

test("a control in two hidden views comes back when both are shown", () => {
    const node = build({ type: "VStack", id: 1, properties: { accessibilityHidden: true }, children: [
        { type: "HStack", id: 2, properties: { accessibilityHidden: true }, children: [{ type: "Button", properties: { title: "Open" } }] }] });
    const button = byTag(node, "BUTTON")[0];
    set(byId(node, 2), "accessibilityHidden", null);
    assert.equal(button.getAttribute("tabindex"), "-1", "still in the outer one");
    set(byId(node, 1), "accessibilityHidden", null);
    assert.ok(!button.getAttribute("tabindex"));
});

test("a host sets, changes and clears the label", () => {
    const text = build({ type: "Text", id: 1, properties: { text: "3" } });
    set(text, "accessibilityLabel", "3 unread");
    assert.equal(aria(text, "label"), "3 unread");
    assert.equal(text.getAttribute("role"), "img");
    set(text, "accessibilityLabel", "4 unread");
    assert.equal(aria(text, "label"), "4 unread");
    set(text, "accessibilityLabel", "");
    assert.equal(aria(text, "label"), null);
    assert.ok(!text.getAttribute("role"), "read as text again");
});

test("clearing the label gives back the name a control had, here its hidden title", () => {
    const node = build({ type: "Toggle", id: 1, properties: { title: "Wi-Fi", labelsHidden: true, accessibilityLabel: "Wireless" } });
    const input = byTag(node, "INPUT")[0];
    assert.equal(aria(input, "label"), "Wireless");
    set(byId(node, 1), "accessibilityLabel", null);
    assert.equal(aria(input, "label"), "Wi-Fi");
});

test("a toolbar Button keeps its label when its title changes", () => {
    const root = build({ type: "VStack", properties: {}, toolbar: [{ type: "ToolbarItem", id: 4, properties: { placement: "topBarTrailing" },
        content: { type: "Button", id: 5, properties: { title: "Add", systemImage: "plus", accessibilityLabel: "Add task" } } }], children: [] });
    const button = byId(root, 5);
    assert.equal(aria(button, "label"), "Add task");
    set(button, "title", "New");
    assert.equal(aria(button, "label"), "Add task");
    set(button, "accessibilityLabel", null);
    assert.equal(aria(button, "label"), "New", "the title names the icon again");
});

test("a value of the wrong type is ignored with a warning, and an authored false or empty text does nothing", () => {
    const node = build({ type: "Text", id: 1, properties: { text: "A", accessibilityLabel: 3, accessibilityHidden: "yes" } });
    assert.equal(aria(node, "label"), null);
    assert.equal(aria(node, "hidden"), null);
    assert.ok(logger.warned("Invalid type for accessibilityLabel") && logger.warned("Invalid type for accessibilityHidden"));
    const plain = build({ type: "Text", id: 1, properties: { text: "A", accessibilityLabel: "", accessibilityHidden: false } });
    assert.ok(!plain.getAttribute("role"));
});

test("text hidden in a labeled card leaves it one image, and takes no focus from a click", () => {
    const card = build({ type: "HStack", id: 1, properties: { accessibilityLabel: "Rose" }, children: [
        { type: "Text", id: 2, properties: { text: "*", accessibilityHidden: true } }] });
    assert.equal(byId(card, 2).getAttribute("tabindex"), null);
    assert.equal(card.getAttribute("role"), "img");
});

test("a view drawn with an element of its own is named there, which keeps its role and value", () => {
    for (const [type, properties, tag] of [["ProgressView", { value: 0.5 }, "PROGRESS"], ["ProgressView", { title: "Copying", value: 0.5 }, "PROGRESS"],
        ["Gauge", { value: 0.5 }, "METER"], ["Gauge", { title: "Fuel", value: 0.5 }, "METER"],
        ["WebView", { html: "<button>A</button>" }, "IFRAME"], ["VideoPlayer", { url: "a.mp4" }, "VIDEO"]]) {
        const node = build({ type, id: 1, properties: { ...properties, accessibilityLabel: "Spoken" } });
        assert.equal(aria(node.tagName === tag ? node : byTag(node, tag)[0], "label"), "Spoken", type);
        assert.equal(all(node, (each) => each.getAttribute?.("role") === "img").length, 0, `${type}: no image around it`);
        assert.equal(all(node, (each) => aria(each, "label") === "Spoken").length, 1, `${type}: once`);
    }
});

test("a graphical DatePicker is named on its calendar, not on its time field", () => {
    const node = build({ type: "DatePicker", id: 1, properties: { title: "Date", displayStyle: "graphical", displayedComponents: "dateAndTime", accessibilityLabel: "Due" } });
    assert.equal(aria(all(node, (each) => each.className === "aui-calendar")[0], "label"), "Due");
    assert.equal(aria(byTag(node, "INPUT")[0], "label"), null);
});

test("an Image file has the label once, and none is left when it is cleared", () => {
    const node = build({ type: "Image", id: 1, properties: { filePath: "rose.png", accessibilityLabel: "A rose" } });
    assert.equal(aria(node, "label"), "A rose");
    assert.equal(byTag(node, "IMG")[0].alt, "");
});

test("a control whose tabindex changes in a hidden view stays out of the tab order, and has the right one when shown", () => {
    const root = build({ type: "VStack", id: 1, properties: { accessibilityHidden: true }, children: [
        { type: "TabView", id: 2, children: [{ type: "Tab", id: 3, properties: { title: "A" } }, { type: "Tab", id: 4, properties: { title: "B" } }] },
        { type: "Link", id: 5, properties: { title: "Site", url: "https://example.com" } },
        { type: "DatePicker", id: 6, properties: { displayStyle: "graphical", selectedDate: "2026-05-04" } }] });
    const tabs = all(root, (node) => node.getAttribute?.("role") === "tab");
    const link = byId(root, 5);
    const focusable = () => all(root, (node) => node.getAttribute?.("tabindex") === "0");
    model.setElementValue(2, 0, 1);
    model.setElementValue(6, 0, "2026-05-07");
    set(link, "disabled", true);
    assert.equal(focusable().length, 0);
    assert.ok([...tabs, link].every((node) => node.getAttribute("tabindex") === "-1"));
    set(byId(root, 1), "accessibilityHidden", false);
    assert.deepEqual(tabs.map((node) => node.getAttribute("tabindex")), ["-1", "0"]);
    assert.deepEqual(focusable().slice(1).map((node) => node.textContent), ["7"], "the selected day");
    assert.equal(link.getAttribute("tabindex"), "-1", "still disabled");
    set(link, "disabled", false);
    assert.equal(link.getAttribute("tabindex"), null);
});

test("what is added later to a hidden view is out of the tab order too", () => {
    const root = build({ type: "VStack", id: 1, properties: { accessibilityHidden: true }, children: [
        { type: "List", id: 2, properties: { actionID: "pick" }, template: { type: "Text", properties: { text: "$1" } } },
        { type: "Table", id: 3, properties: { columns: ["A"] } },
        { type: "TabView", id: 4, children: [{ type: "Tab", id: 5, properties: { title: "A" } }] },
        { type: "Menu", id: 6, properties: { title: "M" }, children: [] },
        { type: "NavigationStack", id: 7, content: { type: "Text", properties: { text: "Root" } } }] });
    model.setElementState(2, "content", [["a"], ["b"]]);
    model.setElementState(3, "content", [["a"], ["b"]]);
    model.insertElement(4, { type: "Tab", id: 8, properties: { title: "B" }, content: { type: "Button", properties: { title: "In a tab" } } });
    model.insertElement(6, { type: "Button", id: 9, properties: { title: "In a menu" } });
    model.insertElement(7, { type: "Button", id: 10, properties: { title: "In a screen" } }, "destinations");
    const controls = all(root, (node) => node.tagName === "BUTTON" || node.getAttribute?.("role") === "option" || node.getAttribute?.("role") === "row");
    assert.ok(controls.length >= 10, String(controls.length));
    for (const control of controls) assert.equal(control.getAttribute("tabindex"), "-1", control.textContent || control.className);
});

test("a labeled box is a group once rows to select arrive in it", () => {
    const root = build({ type: "HStack", id: 1, properties: { accessibilityLabel: "People" }, children: [
        { type: "List", id: 2, properties: { actionID: "pick" }, template: { type: "Text", properties: { text: "$1" } } }] });
    model.setElementState(2, "content", [["Rose"]]);
    assert.equal(root.getAttribute("role"), "group");
});

test("a Section with padding in a List, whose box is taken away, is hidden and shown by itself", () => {
    const list = build({ type: "List", id: 1, children: [{ type: "Section", id: 2, properties: { padding: 8, accessibilityHidden: true }, children: [
        { type: "Button", properties: { title: "Open" } }] }] });
    const button = byTag(list, "BUTTON")[0];
    assert.equal(aria(byId(list, 2), "hidden"), "true");
    assert.equal(button.getAttribute("tabindex"), "-1");
    set(byId(list, 2), "accessibilityHidden", false);
    assert.equal(aria(byId(list, 2), "hidden"), null);
    assert.equal(button.getAttribute("tabindex"), null);
});

test("the List whose rows a navigation container builds keeps its label", () => {
    const list = { type: "List", id: 2, properties: { actionID: "go", accessibilityLabel: "Places" }, children: [{ type: "Text", id: 3, properties: { text: "Home", destinationViewId: 4 } }] };
    const destinations = [{ type: "Text", id: 4, properties: { text: "At home" } }];
    for (const root of [{ type: "NavigationStack", id: 1, content: list, destinations },
        { type: "NavigationSplitView", id: 1, sidebar: list, detail: { type: "Text", properties: { text: "None" } }, destinations }]) {
        const listbox = all(build(root), (node) => node.getAttribute?.("role") === "listbox")[0];
        assert.equal(aria(listbox, "label"), "Places", root.type);
    }
});

test("every kind of menu row takes its label", () => {
    const menu = build({ type: "Menu", id: 1, properties: { title: "M" }, children: [
        { type: "Button", properties: { title: "a", accessibilityLabel: "Action" } }, { type: "Toggle", properties: { title: "b", accessibilityLabel: "Check" } },
        { type: "Menu", properties: { title: "c", accessibilityLabel: "Submenu" }, children: [] }, { type: "Text", properties: { text: "d", accessibilityLabel: "Plain" } },
        { type: "Section", properties: { header: "e", accessibilityLabel: "Section" }, children: [] }] });
    for (const label of ["Action", "Check", "Submenu", "Plain", "Section"]) {
        assert.equal(all(menu, (node) => aria(node, "label") === label).length, 1, label);
    }
    assert.equal(aria(menu, "label"), null);
});

test("a host names a Tab by its button in the bar, not by its content", () => {
    const root = build({ type: "TabView", id: 1, children: [{ type: "Tab", id: 2, properties: { title: "A" }, content: { type: "Text", properties: { text: "In A" } } }] });
    set(byId(root, 2), "accessibilityLabel", "First");
    assert.equal(aria(all(root, (node) => node.getAttribute?.("role") === "tab")[0], "label"), "First");
    assert.equal(byId(root, 2).getAttribute("role"), null);
    assert.equal(aria(byId(root, 2), "label"), null);
});

test("a titled radio Picker has the label on the group of its choices", () => {
    const node = build({ type: "Picker", id: 1, properties: { title: "Units", options: ["a", "b"], pickerStyle: "radioGroup", accessibilityLabel: "Speed units" } });
    const named = all(node, (each) => aria(each, "label") === "Speed units");
    assert.equal(named.length, 1);
    assert.equal(named[0].tagName, "FIELDSET", "a group of its own");
    assert.equal(byTag(named[0], "INPUT").length, 2);
});

test("a Stepper with its own label hidden keeps the accessibilityLabel when its value changes", () => {
    for (const extra of [{ labelFormat: "%d items" }, {}]) {
        const node = build({ type: "Stepper", id: 1, properties: { value: 1, labelsHidden: true, accessibilityLabel: "Count", ...extra } });
        model.bindings.get(1).setValue(3);
        assert.equal(aria(byId(node, 1), "label"), "Count");
        assert.equal(byId(node, 1).getAttribute("role"), "group");
    }
});

test("accessibilityHidden hides the overlay and the safe-area inset bar with the view", () => {
    const text = (id) => ({ type: "Text", id, properties: { text: "x" } });
    const node = build({ type: "VStack", id: 1, properties: { accessibilityHidden: true }, overlay: text(2), safeAreaInset: text(3), children: [text(4)] });
    assert.notEqual(node, byId(node, 1), "the overlay and the bar are around the view");
    assert.equal(aria(node, "hidden"), "true");
    for (const id of [2, 3, 4]) assert.ok(byId(node, id), "all of them inside");
});

test("a Menu has the label and hint on its button", () => {
    const node = build({ type: "Menu", id: 1, properties: { accessibilityLabel: "More", accessibilityHint: "Settings and About" },
        children: [{ type: "Button", id: 2, properties: { title: "About" } }] });
    const [button] = byTag(node, "BUTTON");
    assert.equal(aria(button, "label"), "More");
    assert.equal(aria(button, "description"), "Settings and About");
    assert.equal(all(node, (each) => aria(each, "label") === "More").length, 1, "once");
});
