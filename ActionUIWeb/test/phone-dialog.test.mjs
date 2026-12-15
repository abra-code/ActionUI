// Tests for a dialog on a phone (Scenes/DialogHost.js, theme.css), as iOS 27.2 draws one (measured on the iPhone 18 Pro
// simulator): an alert is a 320-wide gray card over a light dim with capsule buttons, side by side with the cancel one
// first; a confirmation dialog is a 240-wide card with no dim and stacked buttons, shows no cancel button, and a tap
// outside it runs the cancel button. On a desktop a dialog is as before, and a tap outside does nothing.

import { test, before, beforeEach, afterEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeLogger } from "./dom-stub.mjs";

let presentDialog, setSizeClass;

before(async () => {
    installDom();
    ({ presentDialog } = await import("../src/Scenes/DialogHost.js"));
    ({ setSizeClass } = await import("../src/Helpers/Modality.js"));
});

// A dialog box at x 81...321, y 300...520, and a showModal, close and click that work as in a browser.
beforeEach(() => {
    installDom();
    const create = globalThis.document.createElement;
    globalThis.document.createElement = (tag) => {
        const el = create(tag);
        if (tag === "dialog") {
            el.getBoundingClientRect = () => ({ left: 81, right: 321, top: 300, bottom: 520, width: 240, height: 220 });
            el.showModal = () => { el.open = true; };
            el.close = () => { el.open = false; el.fire("close"); };
        }
        el.click ??= () => el.fire("click");
        return el;
    };
});
afterEach(() => { setSizeClass(null); });

// Presents a dialog and returns it with the actions it dispatched.
function present(style, buttons) {
    const dispatched = [];
    const model = { dispatchAction: (actionID) => dispatched.push(actionID) };
    const host = document.createElement("div");
    const dialog = presentDialog(host, { style, title: "Save changes?", message: "Unsaved.", buttons }, model, makeLogger());
    return { dialog, dispatched };
}

const confirmButtons = [
    { title: "Save", actionID: "save" },
    { title: "Don't Save", role: "destructive", actionID: "discard" },
    { title: "Cancel", role: "cancel", actionID: "cancel" },
];

// A press and a click on the dialog element at a point, as a tap on its backdrop (outside the box) or its padding
// (inside) arrives.
function tapAt(dialog, clientX, clientY) {
    dialog.fire("pointerdown", { target: dialog, clientX, clientY });
    dialog.fire("click", { target: dialog, clientX, clientY });
}

test("on a phone a tap outside a confirmation dialog runs its cancel button", () => {
    setSizeClass("compact");
    const { dialog, dispatched } = present("confirmationDialog", confirmButtons);
    tapAt(dialog, 30, 100);
    assert.deepEqual(dispatched, ["cancel"]);
    assert.equal(dialog.open, false);
});

test("on a phone a tap inside a confirmation dialog, or outside one with no cancel button, runs no action", () => {
    setSizeClass("compact");
    const inside = present("confirmationDialog", confirmButtons);
    tapAt(inside.dialog, 100, 310);
    assert.deepEqual(inside.dispatched, []);
    assert.equal(inside.dialog.open, true);
    const noCancel = present("confirmationDialog", confirmButtons.slice(0, 2));
    tapAt(noCancel.dialog, 30, 100);
    assert.deepEqual(noCancel.dispatched, [], "closed with no action");
    assert.equal(noCancel.dialog.open, false);
});

test("on a phone a press that starts inside a confirmation dialog and ends outside runs no action", () => {
    setSizeClass("compact");
    const { dialog, dispatched } = present("confirmationDialog", confirmButtons);
    const title = dialog.children[0];
    title.fire("pointerdown", { clientX: 100, clientY: 310 });
    dialog.fire("click", { target: dialog, clientX: 30, clientY: 100 });
    assert.deepEqual(dispatched, []);
    assert.equal(dialog.open, true);
    tapAt(dialog, 30, 100);
    assert.deepEqual(dispatched, ["cancel"], "a later tap outside still cancels");
});

test("a tap outside an alert, or outside any dialog on a desktop, does nothing", () => {
    setSizeClass("compact");
    const alert = present("alert", confirmButtons);
    tapAt(alert.dialog, 30, 100);
    assert.equal(alert.dialog.open, true);
    setSizeClass("regular");
    const desktop = present("confirmationDialog", confirmButtons);
    tapAt(desktop.dialog, 30, 100);
    assert.equal(desktop.dialog.open, true);
    assert.deepEqual(desktop.dispatched, []);
});

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");

test("a phone dialog has the iOS metrics", () => {
    const start = css.indexOf(":where(.aui-size-compact) {\n    .aui-dialog {");
    assert.ok(start > 0, "the rules are in a phone block");
    const rules = css.slice(start, css.indexOf("\n}\n", start));
    assert.match(rules, /\.aui-dialog \{[^}]*width: 320px;[^}]*padding: 20px 16px 16px;[^}]*border-radius: 34px;/);
    assert.match(rules, /\.aui-dialog::backdrop \{ background: rgba\(0, 0, 0, 0\.2\);/);
    assert.match(rules, /\.aui-dialog-title \{ margin: 0 14px 5px; font-size: 17px;/);
    assert.match(rules, /\.aui-dialog-message \{ margin: 0 14px 20px; font-size: 15px;/);
    assert.match(rules, /\.aui-dialog-button \{[^}]*min-height: 48px;[^}]*border-radius: 24px;/);
    assert.match(rules, /\.aui-dialog-alert \.aui-dialog-button-cancel \{ order: -1; \}/);
    assert.match(rules, /\.aui-dialog-alert \.aui-dialog-buttons:has\(> :nth-child\(3\)\) \{\n {8}flex-direction: column;/);
    assert.match(rules, /\.aui-dialog-confirmationDialog \{\n {8}width: 240px;[^]*?&::backdrop \{ background: transparent; \}/);
    assert.match(rules, /& \.aui-dialog-buttons:has\(> :not\(\.aui-dialog-button-cancel\)\) > \.aui-dialog-button-cancel \{ display: none; \}/);
});
