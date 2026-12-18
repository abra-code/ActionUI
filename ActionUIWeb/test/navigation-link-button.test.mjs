// Tests for where a NavigationLink is drawn as a row and where as a Button (NavigationLink.js, theme.css): a row as the
// content of a List row, and of a Form row on a phone; a Button anywhere else, which takes buttonStyle and controlSize
// as a Button does (macOS 27 and iOS 27.2, Button.linkStyleProbe and the NavigationStack demo).

import { test, before, beforeEach, afterEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, setSizeClass;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
    ({ setSizeClass } = await import("../src/Helpers/Modality.js"));
});
beforeEach(() => installDom());
afterEach(() => setSizeClass(null));

const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return buildElementView(element, ctx);
}

function byId(node, id) {
    if (node.dataset?.auiId === String(id)) return node;
    for (const child of node.children ?? []) {
        const found = byId(child, id);
        if (found) return found;
    }
    return null;
}

const link = (id, properties = {}) => ({ type: "NavigationLink", id, properties: { title: `Link ${id}`, ...properties } });

test("a NavigationLink in a stack is drawn as a default Button, its title as the Button title", () => {
    for (const size of ["regular", "compact"]) {
        setSizeClass(size);
        const node = byId(build({ type: "VStack", id: 10, children: [link(1)] }), 1);
        assert.ok(node.classList.contains("aui-nav-link"), size);
        for (const name of ["aui-button", "aui-button-bordered", "aui-button-default"]) assert.ok(node.classList.contains(name), `${size}: ${name}`);
        const title = node.children.find((child) => child.classList.contains("aui-nav-link-title"));
        assert.ok(title.classList.contains("aui-button-title"), size);
    }
});

test("a NavigationLink drawn as a Button takes the buttonStyle and controlSize around it, and its own wins", () => {
    const root = build({ type: "HStack", id: 10, properties: { buttonStyle: "borderedProminent", controlSize: "large" }, children: [
        link(1),
        link(2, { buttonStyle: "plain", controlSize: "small" }),
        link(3, { buttonStyle: "automatic", controlSize: "huge" }),
    ] });
    const inherits = byId(root, 1);
    assert.ok(inherits.classList.contains("aui-button-borderedProminent") && inherits.classList.contains("aui-control-large"));
    assert.ok(!inherits.classList.contains("aui-button-default"), "a style around it is no default look");
    const own = byId(root, 2);
    assert.ok(own.classList.contains("aui-button-plain") && own.classList.contains("aui-control-small"));
    assert.ok(!own.classList.contains("aui-button-borderedProminent") && !own.classList.contains("aui-control-large"));
    const automatic = byId(root, 3);
    assert.ok(automatic.classList.contains("aui-button-borderedProminent") && automatic.classList.contains("aui-control-large"), "automatic and unknown values keep the ones around it");
});

test("a NavigationLink that is a List row, also in a Section or Group of the List, stays a row", () => {
    for (const size of ["regular", "compact"]) {
        setSizeClass(size);
        const root = build({ type: "List", id: 10, properties: { buttonStyle: "bordered" }, children: [
            link(1),
            { type: "Section", id: 11, properties: { header: "Header" }, children: [link(2)] },
            { type: "Group", id: 12, children: [link(3)] },
            { type: "HStack", id: 13, children: [link(4)] },
        ] });
        for (const id of [1, 2, 3]) assert.ok(!byId(root, id).classList.contains("aui-button"), `${size}: row ${id}`);
        assert.ok(byId(root, 4).classList.contains("aui-button-bordered"), `${size}: a link in a stack in a row is a Button`);
    }
});

test("a NavigationLink that is a Form row is a Button on a desktop, as on macOS, and a row on a phone, as on iOS", () => {
    const form = { type: "Form", id: 10, children: [link(1), { type: "Section", id: 11, properties: { header: "Header" }, children: [link(2)] }] };
    setSizeClass("regular");
    let root = build(form);
    for (const id of [1, 2]) assert.ok(byId(root, id).classList.contains("aui-button-default"), `desktop ${id}`);
    setSizeClass("compact");
    root = build(form);
    for (const id of [1, 2]) assert.ok(!byId(root, id).classList.contains("aui-button"), `phone ${id}`);
});

test("the row skin applies only to a link that is no Button, and a link drawn as a Button has no chevron", () => {
    assert.ok(css.includes(".aui-nav-link:not(.aui-button) {"));
    assert.ok(css.includes(".aui-nav-link.aui-button > .aui-nav-link-chevron { display: none; }"));
    assert.ok(!/^\.aui-nav-link \{/m.test(css), "no unscoped row rule");
});

// The row rule has two classes, more than a font class (.aui-font-title), so the font reset is a rule of no weight.
test("a font class still sets the font of a NavigationLink drawn as a row", () => {
    assert.match(css, /\n:where\(\.aui-nav-link\) \{ font: inherit; \}\n/);
    assert.doesNotMatch(css, /\n\.aui-nav-link:not\(\.aui-button\) \{[^}]*\bfont:/);
});
