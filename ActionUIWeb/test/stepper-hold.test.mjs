// Tests for holding a half of the web Stepper: it steps on the press and again while held, at the pace of iOS 27.2.
// In a browser the pointerup, pointercancel and pointermove of a press bubble to the document, where the Stepper follows
// them; here they are fired on the document.

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, dom;

before(async () => {
    dom = installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});

function build(properties) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const values = [];
    model.dispatchAction = (actionID, viewID, partID, value) => values.push(value);
    const element = ActionUIElement.fromObject({ type: "Stepper", id: 2, properties: { actionID: "s", ...properties } }, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const stepper = buildElementView(element, ctx);
    const [minus, plus] = stepper.children[1].children;
    return { minus, plus, values, model };
}

const mouse = { button: 0, pointerType: "mouse", pointerId: 1 };
const touch = { button: 0, pointerType: "touch", pointerId: 2 };
const release = (pointer) => dom.fireDocument("pointerup", pointer);

// The mock timers run in one tick only the timers that were set before it, so time is advanced 10 ms at a time.
function advance(t, ms) {
    for (let done = 0; done < ms; done += 10) t.mock.timers.tick(Math.min(10, ms - done));
}

test("a mouse press steps at once and its click steps nothing more", (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { plus, values } = build({ value: 0 });
    plus.fire("pointerdown", mouse);
    assert.deepEqual(values, [1]);
    release(mouse);
    plus.fire("click", { detail: 1 });
    assert.deepEqual(values, [1]);
    assert.equal(dom.documentListenerCount("pointerup"), 0, "the release stops following the press");
    assert.equal(dom.documentListenerCount("pointermove"), 0);
});

test("a held half repeats after 0.9 s, every 0.5 s for 5 repeats, every 0.1 s to about 4.4 s, then every 0.05 s", (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { plus, values } = build({ value: 0 });
    plus.fire("pointerdown", mouse);
    advance(t, 899);
    assert.equal(values.length, 1, "only the press before 0.9 s");
    advance(t, 1);
    assert.equal(values.length, 2);
    advance(t, 2000); // 1.4, 1.9, 2.4, 2.9
    assert.equal(values.length, 6);
    advance(t, 1500); // every 0.1 s from 3.0 to 4.4
    assert.equal(values.length, 21);
    advance(t, 1000); // every 0.05 s
    assert.equal(values.length, 41);
    release(mouse);
    advance(t, 1000);
    assert.equal(values.length, 41, "the release ends it");
    // iOS 27.2 (Nav.stepRepeatProbe) after holds of 1.0, 2.0, 3.0, 5.0 and 8.0 s: 2, 4, 6, 31 and 90 steps.
});

test("a held half stops at its bound", (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { plus, values } = build({ value: 0, range: { min: 0, max: 3 } });
    plus.fire("pointerdown", mouse);
    advance(t, 5000);
    assert.deepEqual(values, [1, 2, 3]);
    assert.equal(plus.disabled, true);
    release(mouse);
});

test("a touch steps 0.15 s after it lands, or when it lifts if sooner, and a touch that turns into a scroll steps nothing", (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    {
        const { plus, values } = build({ value: 0 });
        plus.fire("pointerdown", touch);
        assert.deepEqual(values, []);
        advance(t, 150);
        assert.deepEqual(values, [1]);
        release(touch);
        plus.fire("click", { detail: 1 });
        assert.deepEqual(values, [1]);
    }
    {
        const { minus, values } = build({ value: 5 });
        minus.fire("pointerdown", touch);
        advance(t, 60);
        release(touch);
        assert.deepEqual(values, [4], "a quick tap steps when it lifts");
        advance(t, 1000);
        minus.fire("click", { detail: 1 });
        assert.deepEqual(values, [4]);
    }
    {
        const { plus, values } = build({ value: 0 });
        plus.fire("pointerdown", touch);
        advance(t, 80);
        dom.fireDocument("pointercancel", touch);
        advance(t, 2000);
        assert.deepEqual(values, []);
    }
});

test("a click with no press just before it (the keyboard, a screen reader) steps once, and a right press steps nothing", (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { plus, values } = build({ value: 0 });
    plus.fire("click", { detail: 0 });
    assert.deepEqual(values, [1]);
    plus.fire("click", {});
    assert.deepEqual(values, [1, 2], "a click with no detail at all");
    plus.fire("click", { detail: 1 });
    assert.deepEqual(values, [1, 2, 3], "a screen reader click, detail 1 with no press");
    plus.fire("pointerdown", { ...mouse, button: 2 });
    advance(t, 2000);
    assert.deepEqual(values, [1, 2, 3]);
});

test("a touch tap whose lift reaches only the document (a swipe row took the capture) still steps", (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { plus, values } = build({ value: 0 });
    plus.fire("pointerdown", touch);
    plus.fire("pointerleave", touch); // what Chromium sends to the half when an ancestor takes the capture
    advance(t, 60);
    release(touch);
    assert.deepEqual(values, [1]);
    advance(t, 2000);
    assert.deepEqual(values, [1]);
});

test("the lift of another finger does not end the press", (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { plus, values } = build({ value: 0 });
    plus.fire("pointerdown", touch);
    advance(t, 200);
    release({ ...touch, pointerId: 9 });
    advance(t, 800);
    assert.deepEqual(values, [1, 2]);
    release(touch);
    advance(t, 1000);
    assert.deepEqual(values, [1, 2]);
});

test("a mouse that leaves the half ends the press, and so does a touch that moves more than 10 px (a swipe of its row)", (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { plus, values } = build({ value: 0 });
    plus.getBoundingClientRect = () => ({ left: 100, right: 147, top: 10, bottom: 42 });
    plus.fire("pointerdown", { ...mouse, clientX: 120, clientY: 20 });
    dom.fireDocument("pointermove", { ...mouse, clientX: 140, clientY: 30 });
    advance(t, 900);
    assert.deepEqual(values, [1, 2]);
    dom.fireDocument("pointermove", { ...mouse, clientX: 160, clientY: 20 });
    advance(t, 2000);
    assert.deepEqual(values, [1, 2]);
    release(mouse);
    plus.fire("pointerdown", { ...touch, clientX: 120, clientY: 20 });
    dom.fireDocument("pointermove", { ...touch, clientX: 126, clientY: 26 });
    advance(t, 900);
    assert.deepEqual(values, [1, 2, 3, 4], "a touch that moves less still holds it");
    dom.fireDocument("pointermove", { ...touch, clientX: 140, clientY: 20 });
    advance(t, 2000);
    release(touch);
    assert.deepEqual(values, [1, 2, 3, 4]);
    plus.fire("pointerdown", { ...touch, clientX: 120, clientY: 20 });
    dom.fireDocument("pointermove", { ...touch, clientX: 90, clientY: 20 });
    release(touch);
    advance(t, 1000);
    assert.deepEqual(values, [1, 2, 3, 4], "a touch that moved before its step steps nothing");
});

test("a half taken out of the page while held stops stepping", (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { plus, values } = build({ value: 0 });
    plus.fire("pointerdown", mouse);
    advance(t, 900);
    assert.deepEqual(values, [1, 2]);
    plus.isConnected = false;
    advance(t, 3000);
    assert.deepEqual(values, [1, 2]);
    assert.equal(dom.documentListenerCount("pointerup"), 0);
});

test("a value set by the host while held steps on from that value", (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { plus, values, model } = build({ value: 0, range: { min: 0, max: 10 } });
    plus.fire("pointerdown", mouse);
    model.setElementValue(2, 0, 9);
    advance(t, 900);
    assert.deepEqual(values, [1, 10]);
    advance(t, 2000);
    assert.deepEqual(values, [1, 10], "the bound ends the repeats");
    release(mouse);
});

test("a press that closes an open swipe row steps nothing", (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { plus, values } = build({ value: 0 });
    plus.fire("pointerdown", { ...touch, auiClosedSwipeRow: true });
    advance(t, 2000);
    release(touch);
    assert.deepEqual(values, []);
});
