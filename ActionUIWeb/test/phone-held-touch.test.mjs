// On iOS a Button runs its action when a touch held on it is let go there, however long it was held. Mobile Safari sends
// no click after a touch held about 1.5 s or longer, so the document follows each touch: one that started on a button
// and ends there without moving, with no click within a short wait, clicks the button.

import { test, before, mock } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeElement } from "./dom-stub.mjs";

let followHeldTouch, noteClickAfterHeldTouch;

before(async () => {
    installDom();
    ({ followHeldTouch, noteClickAfterHeldTouch } = await import("../src/ActionUI.js"));
});

// A window holding a List row whose child is a Button; `control.click` counts.
function phoneButton(...classes) {
    installDom();
    const root = makeElement("div");
    root.classList.add("aui-window", "aui-size-compact");
    const row = makeElement("div");
    row.classList.add("aui-list-row");
    const control = makeElement("button");
    control.classList.add("aui-button", ...(classes.length ? classes : ["aui-button-bordered", "aui-button-default"]));
    root.appendChild(row);
    row.appendChild(control);
    let clicks = 0;
    control.click = () => { clicks += 1; };
    document.elementFromPoint = () => control;
    return { root, row, control, clicks: () => clicks };
}

const touch = (type, target, x = 100, y = 50) => ({
    type, target, touches: type === "touchend" || type === "touchcancel" ? [] : [{ clientX: x, clientY: y }],
    changedTouches: [{ clientX: x, clientY: y }],
});

// The clock starts later in each test, so a scroll noted in one test is long past in the next.
let clockStart = 1_000_000;
function withTimers(body) {
    clockStart += 1_000_000;
    mock.timers.enable({ apis: ["setTimeout", "Date"], now: clockStart });
    try { body(); } finally { mock.timers.reset(); }
}

test("a touch held on a button and let go there, with no click from the browser, clicks the button once", () => {
    withTimers(() => {
        const { control, clicks } = phoneButton();
        followHeldTouch(touch("touchstart", control));
        followHeldTouch(touch("touchend", control));
        mock.timers.tick(349);
        assert.equal(clicks(), 0, "the browser has a short wait to send its own click");
        mock.timers.tick(1);
        assert.equal(clicks(), 1);
        mock.timers.tick(1000);
        assert.equal(clicks(), 1);
    });
});

test("the click of the browser, on the button or on the row under its touch layer, ends the wait", () => {
    for (const on of ["control", "row"]) {
        withTimers(() => {
            const parts = phoneButton();
            followHeldTouch(touch("touchstart", parts.control));
            followHeldTouch(touch("touchend", parts.control));
            noteClickAfterHeldTouch({ type: "click", target: parts[on] });
            mock.timers.tick(1000);
            assert.equal(parts.clicks(), 0, on);
        });
    }
});

test("a touch on the empty part of a row clicks the control at the point", () => {
    withTimers(() => {
        const { row, clicks } = phoneButton();
        followHeldTouch(touch("touchstart", row));
        followHeldTouch(touch("touchend", row));
        mock.timers.tick(350);
        assert.equal(clicks(), 1);
    });
});

test("a touch that moved, was canceled, or is on a Stepper half, a disabled button or a context menu host clicks nothing", () => {
    withTimers(() => {
        const { control, clicks } = phoneButton();
        followHeldTouch(touch("touchstart", control));
        followHeldTouch(touch("touchmove", control, 100, 70));
        followHeldTouch(touch("touchend", control, 100, 70));
        mock.timers.tick(1000);
        assert.equal(clicks(), 0, "moved");
    });
    withTimers(() => {
        const { control, clicks } = phoneButton();
        followHeldTouch(touch("touchstart", control));
        followHeldTouch(touch("touchcancel", control));
        mock.timers.tick(1000);
        assert.equal(clicks(), 0, "canceled");
    });
    withTimers(() => {
        const { control, clicks } = phoneButton("aui-stepper-button");
        followHeldTouch(touch("touchstart", control));
        followHeldTouch(touch("touchend", control));
        mock.timers.tick(1000);
        assert.equal(clicks(), 0, "Stepper half");
    });
    withTimers(() => {
        const { control, clicks } = phoneButton();
        control.disabled = true;
        followHeldTouch(touch("touchstart", control));
        followHeldTouch(touch("touchend", control));
        mock.timers.tick(1000);
        assert.equal(clicks(), 0, "disabled");
    });
    withTimers(() => {
        const { row, control, clicks } = phoneButton();
        row.classList.add("aui-context-menu-host");
        followHeldTouch(touch("touchstart", control));
        followHeldTouch(touch("touchend", control));
        mock.timers.tick(1000);
        assert.equal(clicks(), 0, "context menu host");
    });
});

test("a touch whose end a view has taken clicks nothing", () => {
    withTimers(() => {
        const { control, clicks } = phoneButton();
        followHeldTouch(touch("touchstart", control));
        followHeldTouch({ ...touch("touchend", control), defaultPrevented: true });
        mock.timers.tick(1000);
        assert.equal(clicks(), 0);
    });
});

test("a button removed or disabled during the wait is not clicked", () => {
    withTimers(() => {
        const { control, clicks } = phoneButton();
        followHeldTouch(touch("touchstart", control));
        followHeldTouch(touch("touchend", control));
        control.disabled = true;
        mock.timers.tick(1000);
        assert.equal(clicks(), 0);
    });
});

test("a late click of the browser after the button was clicked is stopped, and a click of a later touch is not", () => {
    withTimers(() => {
        const { control, clicks } = phoneButton();
        followHeldTouch(touch("touchstart", control));
        followHeldTouch(touch("touchend", control));
        mock.timers.tick(350);
        assert.equal(clicks(), 1);
        let stopped = 0;
        const late = {
            type: "click", detail: 1, target: control, stopPropagation() { stopped += 1; }, preventDefault() {},
        };
        assert.equal(noteClickAfterHeldTouch(late), true, "the late click goes no further");
        assert.equal(stopped, 1);
        assert.equal(noteClickAfterHeldTouch({ ...late }), false, "only the one late click is stopped");
    });
    withTimers(() => {
        const { control } = phoneButton();
        followHeldTouch(touch("touchstart", control));
        followHeldTouch(touch("touchend", control));
        mock.timers.tick(350);
        const fromKeyboard = { type: "click", detail: 0, target: control };
        assert.equal(noteClickAfterHeldTouch(fromKeyboard), false, "keyboard or script");
        followHeldTouch(touch("touchstart", control));
        assert.equal(noteClickAfterHeldTouch({ type: "click", detail: 1, target: control }), false, "a later touch");
    });
    withTimers(() => {
        const { control } = phoneButton();
        followHeldTouch(touch("touchstart", control));
        followHeldTouch(touch("touchend", control));
        mock.timers.tick(350);
        mock.timers.tick(1001);
        assert.equal(noteClickAfterHeldTouch({ type: "click", detail: 1, target: control }), false, "long after");
    });
});

test("a touch that stops a moving scroll, or one during which something scrolled, clicks nothing", () => {
    withTimers(() => {
        const { control, clicks } = phoneButton();
        followHeldTouch({ type: "scroll" });
        mock.timers.tick(50);
        followHeldTouch(touch("touchstart", control));
        followHeldTouch(touch("touchend", control));
        mock.timers.tick(1000);
        assert.equal(clicks(), 0, "a touch right after a scroll");
    });
    withTimers(() => {
        const { control, clicks } = phoneButton();
        followHeldTouch({ type: "scroll" });
        mock.timers.tick(100);
        followHeldTouch(touch("touchstart", control));
        followHeldTouch(touch("touchend", control));
        mock.timers.tick(350);
        assert.equal(clicks(), 1, "a touch once the scroll has settled");
    });
    withTimers(() => {
        const { control, clicks } = phoneButton();
        followHeldTouch(touch("touchstart", control));
        mock.timers.tick(200);
        followHeldTouch({ type: "scroll" });
        followHeldTouch(touch("touchend", control));
        mock.timers.tick(1000);
        assert.equal(clicks(), 0, "a scroll under the touch");
    });
});

test("any click of the browser in the wait ends it, wherever it lands; a script click elsewhere does not", () => {
    withTimers(() => {
        const { control, clicks } = phoneButton();
        followHeldTouch(touch("touchstart", control));
        followHeldTouch(touch("touchend", control));
        noteClickAfterHeldTouch({ type: "click", detail: 1, target: makeElement("div") });
        mock.timers.tick(1000);
        assert.equal(clicks(), 0);
    });
    withTimers(() => {
        const { control, clicks } = phoneButton();
        followHeldTouch(touch("touchstart", control));
        followHeldTouch(touch("touchend", control));
        noteClickAfterHeldTouch({ type: "click", detail: 0, target: makeElement("div") });
        mock.timers.tick(1000);
        assert.equal(clicks(), 1);
    });
});

test("a touch on a swipe row that is open, or that its release closed or marked, clicks nothing", () => {
    withTimers(() => {
        const { row, control, clicks } = phoneButton();
        row.classList.add("aui-swipe-open");
        followHeldTouch(touch("touchstart", control));
        followHeldTouch(touch("touchend", control));
        mock.timers.tick(1000);
        assert.equal(clicks(), 0, "open at the start of the touch");
    });
    withTimers(() => {
        const { row, control, clicks } = phoneButton();
        followHeldTouch(touch("touchstart", control));
        // The release closed the row, or the press closed another open row (SwipeActionsModifier.js).
        row.classList.add("aui-swipe-dragged");
        followHeldTouch(touch("touchend", control));
        mock.timers.tick(1000);
        assert.equal(clicks(), 0, "marked by the end of the touch");
    });
});
