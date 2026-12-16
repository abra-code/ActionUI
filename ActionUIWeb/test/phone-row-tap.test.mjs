// On a phone a List or Form row that is a NavigationLink, or a Button with no style or an automatic one, responds to a
// tap anywhere in the row, as on iOS (Nav.rowPressProbe: the Button is the whole row). An empty layer of the control
// spans the row, so a touch there presses it; Mobile Safari sends the click after the tap to the element under the layer,
// so the document passes that click on to the control at the point.

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { installDom, makeElement, makeLogger } from "./dom-stub.mjs";

let passRowClickToControl, Window, makeFloatingPanel;
const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");

before(async () => {
    installDom();
    ({ passRowClickToControl, Window } = await import("../src/ActionUI.js"));
    ({ makeFloatingPanel } = await import("../src/Helpers/PopoverPlacement.js"));
});

// A phone window holding a List row whose child is `control`; the document resolves every point to `hit`.
function phoneRow(control, { compact = true, form = false } = {}) {
    const dom = installDom();
    const root = makeElement("div");
    root.classList.add(compact ? "aui-size-compact" : "aui-size-regular");
    const holder = makeElement("div");
    holder.classList.add(form ? "aui-form" : "aui-list-row");
    if (form) control.classList.add("aui-form-row");
    root.appendChild(holder);
    holder.appendChild(control);
    let clicks = 0;
    control.click = () => { clicks += 1; };
    return { dom, holder, clicks: () => clicks };
}

function button(...classes) {
    const node = makeElement("button");
    node.classList.add(...classes);
    return node;
}

function clickOn(target, hit, { detail = 1 } = {}) {
    const event = { target, detail, clientX: 300, clientY: 200, stopped: false, prevented: false,
        stopPropagation() { this.stopped = true; }, preventDefault() { this.prevented = true; } };
    document.elementFromPoint = () => hit;
    passRowClickToControl(event);
    return event;
}

test("a click on a phone List row beside its Button goes to the Button", () => {
    const control = button("aui-button", "aui-button-bordered", "aui-button-default");
    const { holder, clicks } = phoneRow(control);
    const event = clickOn(holder, control);
    assert.equal(clicks(), 1);
    assert.ok(event.stopped && event.prevented, "the row does not also take the click (a selectable row would select)");
});

test("the same for a NavigationLink row, an automatic Button and a Form row", () => {
    for (const [control, form] of [[button("aui-nav-link"), false], [button("aui-button", "aui-button-automatic"), false],
        [button("aui-button", "aui-button-bordered", "aui-button-default"), true], [button("aui-nav-link"), true]]) {
        const { holder, clicks } = phoneRow(control, { form });
        clickOn(holder, control);
        assert.equal(clicks(), 1, control.className);
    }
});

test("a click is left alone on a desktop, on a styled or disabled Button, and on a control itself", () => {
    {
        const control = button("aui-button", "aui-button-bordered", "aui-button-default");
        const { holder, clicks } = phoneRow(control, { compact: false });
        assert.equal(clickOn(holder, control).stopped, false);
        assert.equal(clicks(), 0);
    }
    for (const style of ["aui-button-borderless", "aui-button-plain", "aui-button-bordered"]) {
        const control = button("aui-button", style);
        const { holder, clicks } = phoneRow(control);
        clickOn(holder, control);
        assert.equal(clicks(), 0, style);
    }
    {
        const control = button("aui-button", "aui-button-bordered", "aui-button-default");
        control.disabled = true;
        const { holder, clicks } = phoneRow(control);
        clickOn(holder, control);
        assert.equal(clicks(), 0, "disabled");
    }
    {
        const control = button("aui-button", "aui-button-bordered", "aui-button-default");
        const { clicks } = phoneRow(control);
        assert.equal(clickOn(control, control).stopped, false, "the Button already takes its own click");
        assert.equal(clicks(), 0);
    }
});

test("a click with no tapped point, from the keyboard or a script, is left alone", () => {
    const control = button("aui-nav-link");
    const { holder, clicks } = phoneRow(control);
    assert.equal(clickOn(holder, control, { detail: 0 }).stopped, false);
    assert.equal(clicks(), 0, "element.click() on some other view at 0, 0 does not reach a row there");
});

test("a click on a view that is not around the control is left alone, though the point is on the layer", () => {
    const control = button("aui-button", "aui-button-default");
    const { holder, clicks } = phoneRow(control);
    const closedPanel = makeElement("div"); // taken out of the page by the press, its click comes after
    assert.equal(clickOn(closedPanel, control).stopped, false);
    const page = makeElement("div"); // a click that reached the page around the row
    page.appendChild(holder.parentNode);
    assert.equal(clickOn(page, control).stopped, false);
    assert.equal(clicks(), 0);
});

test("a tap that closes an open panel does not also press the row under it", () => {
    const control = button("aui-nav-link");
    const { dom, holder, clicks } = phoneRow(control);
    global.document.documentElement = { clientWidth: 400, clientHeight: 800 };
    const anchor = makeElement("button");
    const panel = makeElement("div");
    const rect = () => ({ top: 10, left: 10, right: 60, bottom: 30, width: 50, height: 20 });
    anchor.getBoundingClientRect = rect;
    panel.getBoundingClientRect = rect;
    makeFloatingPanel(panel, anchor).show();
    dom.fireDocument("pointerdown", { type: "pointerdown", target: holder, preventDefault() {}, stopPropagation() {} });
    assert.equal(clickOn(holder, control).stopped, false);
    assert.equal(clicks(), 0);
    dom.fireDocument("click", { type: "click", detail: 1, target: holder, preventDefault() {}, stopPropagation() {} }); // ends the press
});

test("presented windows add one click listener to their document", () => {
    const dom = installDom();
    for (const id of [1, 2]) {
        Window.fromJSON({ type: "Button", id, properties: { title: "OK" } }, undefined, makeLogger()).present(makeElement("div"));
    }
    assert.equal(dom.documentListenerCount("click"), 1);
});

test("the touch layer spans a phone List row and the card part of a Form row", () => {
    const list = css.slice(css.indexOf("/* Such a row responds to a touch anywhere in it"));
    assert.match(list, /> \.aui-list-row > :is\(\.aui-button:is\(\.aui-button-default, \.aui-button-automatic\), \.aui-nav-link\)::before \{\n\s+content: "";\n\s+position: absolute;\n\s+inset: 0;\n\s+\}/);
    const form = css.slice(css.indexOf("/* It responds to a touch anywhere in its part of the card"));
    assert.match(form, /\.aui-form \.aui-form-row:is\(\.aui-button:is\(\.aui-button-default, \.aui-button-automatic\), \.aui-nav-link\)::before \{\n\s+content: "";\n\s+position: absolute;\n\s+inset-block: calc\(-1 \* var\(--aui-form-row-pad, 15px\)\);\n\s+inset-inline: -20px calc\(100% - 100cqw \+ 20px\);\n\s+\}/);
});

// A phone List row with swipe actions: row > swipe row > swipe content > the control (and anything else in `extra`).
function phoneSwipeRow(control, extra = []) {
    installDom();
    const root = makeElement("div");
    root.classList.add("aui-size-compact");
    const row = makeElement("div");
    row.classList.add("aui-list-row");
    const wrapper = makeElement("div");
    wrapper.classList.add("aui-swipe-row");
    const content = makeElement("div");
    content.classList.add("aui-swipe-content");
    root.appendChild(row);
    row.appendChild(wrapper);
    wrapper.appendChild(content);
    content.appendChild(control);
    for (const node of extra) content.appendChild(node);
    let clicks = 0;
    control.click = () => { clicks += 1; };
    return { row, wrapper, content, clicks: () => clicks };
}

test("a click on the padding of a phone swipe row, or beside its Button, goes to the Button", () => {
    for (const where of ["row", "wrapper", "content"]) {
        const control = button("aui-button", "aui-button-bordered", "aui-button-default");
        const parts = phoneSwipeRow(control);
        const event = clickOn(parts[where], parts[where]);
        assert.equal(parts.clicks(), 1, where);
        assert.ok(event.stopped && event.prevented, where);
    }
});

test("a click on a phone swipe row is left alone when the row is open or was just dragged, or holds more than the control", () => {
    {
        const parts = phoneSwipeRow(button("aui-nav-link"));
        parts.wrapper.classList.add("aui-swipe-open");
        clickOn(parts.row, parts.row);
        assert.equal(parts.clicks(), 0, "open");
        parts.wrapper.classList.remove("aui-swipe-open");
        clickOn(parts.row, parts.row);
        assert.equal(parts.clicks(), 1, "closed again");
    }
    {
        const parts = phoneSwipeRow(button("aui-nav-link"));
        parts.wrapper.classList.add("aui-swipe-dragged");
        clickOn(parts.row, parts.row);
        assert.equal(parts.clicks(), 0, "just dragged");
    }
    {
        const parts = phoneSwipeRow(button("aui-nav-link"), [makeElement("span")]);
        clickOn(parts.row, parts.row);
        assert.equal(parts.clicks(), 0, "two views in the row");
    }
    {
        const parts = phoneSwipeRow(button("aui-button", "aui-button-borderless"));
        clickOn(parts.row, parts.row);
        assert.equal(parts.clicks(), 0, "a styled Button");
    }
});

test("a click on a phone swipe row with the point on its Button is left alone when the row is open or was just dragged", () => {
    // A mouse drag that started on the Button sends its click to the swipe content, with the Button under the point.
    {
        const control = button("aui-nav-link");
        const parts = phoneSwipeRow(control);
        parts.wrapper.classList.add("aui-swipe-dragged");
        clickOn(parts.content, control);
        assert.equal(parts.clicks(), 0, "just dragged");
        parts.wrapper.classList.remove("aui-swipe-dragged");
        clickOn(parts.content, control);
        assert.equal(parts.clicks(), 1, "at rest");
    }
    {
        const control = button("aui-nav-link");
        const parts = phoneSwipeRow(control);
        parts.wrapper.classList.add("aui-swipe-open");
        clickOn(parts.row, control);
        assert.equal(parts.clicks(), 0, "open");
    }
    {
        const control = button("aui-nav-link");
        const parts = phoneSwipeRow(control, [makeElement("span")]);
        clickOn(parts.row, control);
        assert.equal(parts.clicks(), 0, "two views in the row");
    }
});

test("a touched phone swipe row with a lone row control turns gray, not while dragged or on an open action", () => {
    assert.match(css, /> \.aui-list-row:active:has\(> \.aui-swipe-row:not\(\.aui-swipe-dragging, \.aui-swipe-dragged, \.aui-swipe-open\) > \.aui-swipe-content > :is\(\.aui-button:is\(\.aui-button-default, \.aui-button-automatic\), \.aui-nav-link\):only-child:not\(:disabled\)\):not\(:has\(\.aui-swipe-actions:active\)\) \{\n        background: var\(--aui-phone-row-selected\);/);
});
