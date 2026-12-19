// A sheet or a popover takes what its presenter's ancestors set (font, foregroundStyle, disabled), as SwiftUI's does,
// and not the presenter's own modifiers, which ActionUI applies inside .sheet and .popover (measured on macOS 27:
// under a VStack with .font(.title).disabled(true), a sheet's and a popover's content get the title font and isEnabled
// false; a sheet whose presenter itself has those modifiers gets neither). The surface lives in the window's overlay
// layer, so it copies them when it opens. What the theme gives a container (a selected row's white text) is no
// environment and is not copied.

import { test } from "node:test";
import assert from "node:assert/strict";

const { inheritPresenterEnvironment } = await import("../src/Helpers/PresentationModifier.js");

// A DOM-like node: className, an inline style, a computed font, a parent, and contains/closest over the parent chain.
function fakeNode({ className = "", style = {}, font = "13px system-ui", parent = null } = {}) {
    const classes = new Set(className.split(/\s+/).filter(Boolean));
    const node = {
        get className() { return [...classes].join(" "); },
        computed: { font },
        style: {
            font: "", fontFamily: "", color: "", ...style,
            // Custom properties (the tint variables).
            props: { ...(style.props ?? {}) },
            getPropertyValue(name) { return this.props[name] ?? ""; },
            setProperty(name, value) { this.props[name] = value; },
            removeProperty(name) { delete this.props[name]; },
        },
        parentElement: parent,
        classList: {
            contains: (c) => classes.has(c), add: (c) => classes.add(c), remove: (c) => classes.delete(c),
            toggle: (c, on) => { if (on) classes.add(c); else classes.delete(c); return on; },
        },
        contains(other) { for (let n = other; n; n = n.parentElement) if (n === this) return true; return false; },
        closest(selector) {
            const classNames = selector.split(",").map((part) => part.trim().replace(/^\./, ""));
            for (let n = this; n; n = n.parentElement) if (classNames.some((c) => n.classList.contains(c))) return n;
            return null;
        },
    };
    return node;
}

// page > container (the window's) > [root view ... parent > carrier, overlay layer > surface > content]
function setup(build) {
    globalThis.getComputedStyle = (node) => node.computed;
    const page = fakeNode({ style: { color: "green" } });
    const container = fakeNode({ parent: page });
    const host = fakeNode({ className: "aui-window-overlays", parent: container });
    const root = fakeNode({ className: "aui-window", parent: container });
    const parent = build(root);
    const carrier = fakeNode({ parent });
    const surface = fakeNode({ parent: host });
    const content = fakeNode({ parent: surface });
    return { host, carrier, surface, content, parent, root };
}

test("a surface takes the font, color and disabled its presenter's ancestors set", () => {
    const { host, carrier, surface, content } = setup((root) => {
        const stack = fakeNode({ className: "aui-stack aui-font-title aui-disabled", style: { color: "var(--aui-color-red)" }, font: "22px system-ui", parent: root });
        return fakeNode({ className: "aui-frame-box", font: "22px system-ui", parent: stack });
    });
    inheritPresenterEnvironment(surface, content, carrier, host);
    assert.equal(surface.style.font, "22px system-ui", "the computed font of the ancestor with the font class");
    assert.equal(surface.style.color, "var(--aui-color-red)", "the color as set, so it follows dark mode");
    assert.ok(content.classList.contains("aui-disabled-inherited"));
});

test("the root view's own font and color reach a surface from a view in it", () => {
    const { host, carrier, surface, content } = setup((root) => {
        root.classList.add("aui-font-title");
        root.style.color = "#ff0000";
        root.computed.font = "22px system-ui";
        return root;
    });
    inheritPresenterEnvironment(surface, content, carrier, host);
    assert.equal(surface.style.font, "22px system-ui");
    assert.equal(surface.style.color, "#ff0000");
});

test("what the theme gives a container is not copied, nor what the page around the window sets", () => {
    const { host, carrier, surface, content } = setup((root) => {
        // A selected List row: white text and a different computed font from theme rules, no modifier.
        const row = fakeNode({ className: "aui-list-row aui-list-row-selected", font: "11px system-ui", parent: root });
        row.computed.color = "rgb(255, 255, 255)";
        return row;
    });
    surface.style.font = "22px system-ui"; // left from an earlier showing
    surface.style.color = "red";
    inheritPresenterEnvironment(surface, content, carrier, host);
    assert.equal(surface.style.font, "", "the layer's font: it follows the window");
    assert.equal(surface.style.color, "", "the layer's color: it follows dark mode (the page's inline green is not taken)");
});

test("a presenter that is the window's root view takes nothing from the page", () => {
    const { host, surface, content, root } = setup((r) => r);
    const container = root.parentElement;
    inheritPresenterEnvironment(surface, content, root, host);
    assert.equal(container.parentElement.style.color, "green");
    assert.equal(surface.style.color, "");
    assert.equal(surface.style.font, "");
});

test("the nearest setting wins: an inner font and color over an outer one", () => {
    const { host, carrier, surface, content } = setup((root) => {
        const outer = fakeNode({ className: "aui-font-title", style: { color: "#ff0000" }, font: "22px system-ui", parent: root });
        return fakeNode({ className: "aui-font-footnote", style: { color: "#0000ff" }, font: "10px system-ui", parent: outer });
    });
    inheritPresenterEnvironment(surface, content, carrier, host);
    assert.equal(surface.style.font, "10px system-ui");
    assert.equal(surface.style.color, "#0000ff");
});

test("on a phone a surface takes the line spacing of the text style with the font, and drops it without one", () => {
    let stack = null;
    const { host, carrier, surface, content } = setup((root) => {
        stack = fakeNode({ className: "aui-font-title", font: "28px system-ui", parent: root });
        const leading = { "--aui-text-leading": " 34px", "--aui-text-trim": " -0.29px" };
        stack.computed.getPropertyValue = (name) => leading[name] ?? "";
        return stack;
    });
    inheritPresenterEnvironment(surface, content, carrier, host);
    assert.equal(surface.style.getPropertyValue("--aui-text-leading"), "34px");
    assert.equal(surface.style.getPropertyValue("--aui-text-trim"), "-0.29px");
    stack.classList.remove("aui-font-title");
    inheritPresenterEnvironment(surface, content, carrier, host);
    assert.equal(surface.style.getPropertyValue("--aui-text-leading"), "", "the window default again");
});

test("a popover opened from inside a sheet takes what the sheet inherited", () => {
    globalThis.getComputedStyle = (node) => node.computed;
    const container = fakeNode();
    const host = fakeNode({ className: "aui-window-overlays", parent: container });
    const sheet = fakeNode({ style: { font: "22px system-ui", color: "#ff0000" }, font: "22px system-ui", parent: host });
    const inner = fakeNode({ font: "22px system-ui", parent: sheet });
    const carrier = fakeNode({ parent: inner });
    const panel = fakeNode({ parent: host });
    const content = fakeNode({ parent: panel });
    inheritPresenterEnvironment(panel, content, carrier, host);
    assert.equal(panel.style.font, "22px system-ui");
    assert.equal(panel.style.color, "#ff0000");
});

test("the inherited disabled mark comes off again when the ancestors are enabled", () => {
    let stack;
    const { host, carrier, surface, content } = setup((root) => {
        stack = fakeNode({ className: "aui-stack aui-disabled", parent: root });
        return stack;
    });
    inheritPresenterEnvironment(surface, content, carrier, host);
    assert.ok(content.classList.contains("aui-disabled-inherited"));
    assert.ok(!content.classList.contains("aui-disabled"), "the content's own disabled is not touched");
    stack.classList.remove("aui-disabled");
    inheritPresenterEnvironment(surface, content, carrier, host);
    assert.ok(!content.classList.contains("aui-disabled-inherited"));
});

test("a content's own disabled, set while the inherited mark is on, survives reopening under enabled ancestors", () => {
    let stack;
    const { host, carrier, surface, content } = setup((root) => {
        stack = fakeNode({ className: "aui-stack aui-disabled", parent: root });
        return stack;
    });
    inheritPresenterEnvironment(surface, content, carrier, host);
    content.classList.add("aui-disabled"); // the host's own disabled on the sheet's root view
    stack.classList.remove("aui-disabled");
    inheritPresenterEnvironment(surface, content, carrier, host);
    assert.ok(content.classList.contains("aui-disabled"));
    assert.ok(!content.classList.contains("aui-disabled-inherited"));
});

test("a popover opened inside a disabled sheet is disabled too", () => {
    const { host, carrier, surface, content } = setup((root) => fakeNode({ className: "aui-disabled-inherited", parent: root }));
    inheritPresenterEnvironment(surface, content, carrier, host);
    assert.ok(content.classList.contains("aui-disabled-inherited"));
});

test("a surface takes the tint of the nearest tinted ancestor, and loses it under an untinted one", () => {
    const tint = { "--aui-color-accent": "var(--aui-color-red)", "--aui-tint": "var(--aui-color-red)", "--aui-link": "var(--aui-color-red)" };
    const { host, carrier, surface, content } = setup((root) => {
        const outer = fakeNode({ className: "aui-stack aui-tinted", style: { props: { ...tint, "--aui-color-accent": "green" } }, parent: root });
        const inner = fakeNode({ className: "aui-stack aui-tinted", style: { props: tint }, parent: outer });
        return fakeNode({ className: "aui-frame-box", parent: inner });
    });
    inheritPresenterEnvironment(surface, content, carrier, host);
    assert.ok(surface.classList.contains("aui-tinted"));
    assert.deepEqual(surface.style.props, tint, "the nearest tint, as set");
    const plain = setup((root) => fakeNode({ className: "aui-stack", parent: root }));
    plain.surface.classList.add("aui-tinted");
    plain.surface.style.setProperty("--aui-tint", "red");
    inheritPresenterEnvironment(plain.surface, plain.content, plain.carrier, plain.host);
    assert.ok(!plain.surface.classList.contains("aui-tinted"));
    assert.deepEqual(plain.surface.style.props, {});
});
