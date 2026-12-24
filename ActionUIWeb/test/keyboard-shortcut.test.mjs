// The keyboardShortcut base modifier (Helpers/KeyboardShortcut.js): which key and modifiers a shortcut is, and when the
// focused control keeps the key. What a key press does in a page needs a browser.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeElement, makeLogger } from "./dom-stub.mjs";

let parseShortcut, matchesShortcut, focusUsesKey, wrapWithToolbar, applyElementProperty, ActionUIModel, ActionUIElement;

before(async () => {
    installDom();
    await import("../src/ActionUI.js");
    ({ parseShortcut, matchesShortcut, focusUsesKey } = await import("../src/Helpers/KeyboardShortcut.js"));
    ({ wrapWithToolbar } = await import("../src/Helpers/ToolbarHelper.js"));
    ({ applyElementProperty } = await import("../src/Common/ModifierResolver.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => { installDom(); });

const press = (key, more = {}) => ({ key, code: "", ctrlKey: false, metaKey: false, altKey: false, shiftKey: false, ...more });
const answers = (shortcut, event, mac = true) => matchesShortcut(event, parseShortcut(shortcut, makeLogger()), mac);

test("without modifiers it is the command key, Ctrl off a Mac; an empty list is the bare key", () => {
    assert.ok(answers({ key: "s" }, press("s", { metaKey: true })));
    assert.ok(answers({ key: "s" }, press("s", { ctrlKey: true }), false));
    assert.ok(!answers({ key: "s" }, press("s")));
    assert.ok(answers({ key: "rightArrow", modifiers: [] }, press("ArrowRight")));
    assert.ok(!answers({ key: "rightArrow", modifiers: [] }, press("ArrowRight", { metaKey: true })), "Command-Right is the browser's");
    assert.ok(answers({ key: "space", modifiers: [] }, press(" ")));
    assert.ok(answers({ key: "return", modifiers: [] }, press("Enter")));
});

test("Shift counts for a letter and a special key, and not for a sign typed with it", () => {
    assert.ok(!answers({ key: "s", modifiers: ["command"] }, press("S", { metaKey: true, shiftKey: true })));
    assert.ok(answers({ key: "s", modifiers: ["command", "shift"] }, press("S", { metaKey: true, shiftKey: true })));
    assert.ok(!answers({ key: "leftArrow", modifiers: [] }, press("ArrowLeft", { shiftKey: true })));
    assert.ok(answers({ key: "+", modifiers: ["command"] }, press("+", { metaKey: true, shiftKey: true })));
    assert.ok(answers({ key: "1", modifiers: ["command", "shift"] }, press("!", { metaKey: true, shiftKey: true, code: "Digit1" })));
});

test("Option types another character on a Mac; the key is told by its place", () => {
    assert.ok(answers({ key: "p", modifiers: ["option"] }, press("\u03c0", { altKey: true, code: "KeyP" })));
    assert.ok(!answers({ key: "p", modifiers: ["option"] }, press("\u00f8", { altKey: true, code: "KeyO" })));
});

test("a shortcut with no key or an unknown one is ignored with a warning, and unknown modifiers fall back to command", () => {
    for (const shortcut of [{}, { key: "" }, { key: "F99" }, { key: "constructor" }, "s"]) {
        const logger = makeLogger();
        assert.equal(parseShortcut(shortcut, logger), null);
        assert.ok(logger.warned("keyboardShortcut"), JSON.stringify(shortcut));
    }
    assert.equal(parseShortcut(undefined, makeLogger()), null);
    const logger = makeLogger();
    assert.ok(parseShortcut({ key: "s", modifiers: ["hyper"] }, logger).command);
    assert.ok(logger.warned("Unknown modifiers"));
});

// A focused element, and which of the views around it use the navigation keys.
const focused = (tagName, { type = "", editable = false, inList = false, shown = false } = {}) =>
    ({ tagName, type, isContentEditable: editable, closest: () => (inList ? {} : null), matches: () => shown });

test("a text field keeps what is typed in it, and leaves Return, Escape and the command combinations to the window", () => {
    const field = focused("INPUT", { type: "text" });
    for (const key of [" ", "a", "ArrowLeft", "Backspace"]) assert.ok(focusUsesKey(press(key), field), key);
    for (const key of ["Enter", "Escape"]) assert.ok(!focusUsesKey(press(key), field), key);
    assert.ok(!focusUsesKey(press("s", { metaKey: true }), field));
    assert.ok(focusUsesKey(press("ArrowLeft", { metaKey: true }), field), "to the start of the line");
    assert.ok(focusUsesKey(press("Enter"), focused("TEXTAREA")), "a new line");
    assert.ok(focusUsesKey(press(" "), focused("DIV", { editable: true })));
});

test("a button keeps the space only when it shows the focus, and the arrows never, except in a list", () => {
    assert.ok(focusUsesKey(press(" "), focused("BUTTON", { shown: true })));
    assert.ok(!focusUsesKey(press(" "), focused("BUTTON")), "a click left the focus there");
    assert.ok(!focusUsesKey(press("ArrowRight"), focused("BUTTON", { shown: true })));
    assert.ok(focusUsesKey(press("ArrowRight"), focused("BUTTON", { inList: true })));
});

const allNodes = (node) => [node, ...(node?.children ?? []).flatMap(allNodes)];

test("a toolbar Button takes its shortcut too, and the host changes its symbol and its shortcut at run time", () => {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const element = ActionUIElement.fromObject({ type: "VStack", toolbar: [{ type: "ToolbarItem", properties: { placement: "primaryAction" }, content:
        { type: "Button", id: 15, properties: { title: "Slideshow", systemImage: "play.fill", keyboardShortcut: { key: "space", modifiers: [] } } } }] }, logger);
    const host = wrapWithToolbar(makeElement("div"), element, element.properties, { model, logger });
    const node = allNodes(host).find((n) => n.dataset?.auiId === "15");
    assert.equal(node.auiShortcut.key, " ");
    applyElementProperty(node, "keyboardShortcut", { key: "p", modifiers: [] }, logger);
    assert.equal(node.auiShortcut.key, "p");
    const before = node.children[0];
    applyElementProperty(node, "systemImage", "pause.fill", logger);
    assert.equal(node.children.length, 2, "one symbol and the title");
    assert.notEqual(node.children[0], before, "a new symbol, before the title");
    applyElementProperty(node, "systemImage", "", logger);
    assert.equal(node.children.length, 1, "the title alone");
    assert.ok(!node.classList.contains("aui-toolbar-button-has-icon"));
});
