// Tests for a vertical TextField (axis vertical): a <textarea> that grows with its text between the lines its lineLimit
// sets, as on macOS 27 and iOS 27.2 (TextField.linesProbe). On a desktop Return ends the edit and Option-Return or
// Shift-Return starts a new line, as on macOS; on a phone Return starts a new line, as on iOS.

import { test, before, beforeEach, afterEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, setSizeClass, fieldLineLimit;

before(async () => {
    installDom();
    ({ setSizeClass } = await import("../src/ActionUI.js")); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
    ({ fieldLineLimit } = await import("../src/Views/TextField.js"));
});
beforeEach(() => installDom());
afterEach(() => setSizeClass(null));

function build(properties) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const actions = [];
    model.dispatchAction = (actionID) => actions.push(actionID);
    const element = ActionUIElement.fromObject({ type: "TextField", id: 1, properties }, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return { field: buildElementView(element, ctx), actions, logger };
}

test("lineLimit gives the most lines as a number, the fewest and the most as an object", () => {
    assert.deepEqual(fieldLineLimit(5), { max: 5 });
    assert.deepEqual(fieldLineLimit({ min: 3, max: 8 }), { min: 3, max: 8 });
    assert.deepEqual(fieldLineLimit({ min: 2 }), { min: 2, max: undefined });
    assert.deepEqual(fieldLineLimit({ max: 4 }), { min: undefined, max: 4 });
    // A max below the min is raised to it, as in TextField.swift.
    assert.deepEqual(fieldLineLimit({ min: 4, max: 2 }), { min: 4, max: 4 });
    for (const bad of [undefined, null, 0, -1, 2.5, "3", [3]]) assert.deepEqual(fieldLineLimit(bad), {}, String(bad));
    assert.deepEqual(fieldLineLimit({ min: 0, max: "x" }), {});
});

test("a vertical TextField is a one-row textarea with its line counts as variables", () => {
    const { field } = build({ prompt: "About", text: "A\nB", axis: "vertical", lineLimit: { min: 3, max: 8 } });
    assert.equal(field.tagName, "TEXTAREA");
    assert.equal(field.rows, 1);
    assert.ok(field.classList.contains("aui-textfield") && field.classList.contains("aui-textfield-vertical"));
    assert.equal(field.value, "A\nB");
    assert.equal(field.placeholder, "About");
    assert.equal(field.style["--aui-field-min-lines"], "3");
    assert.equal(field.style["--aui-field-max-lines"], "8");
    const exact = build({ axis: "vertical", lineLimit: 5 }).field;
    assert.equal(exact.style["--aui-field-min-lines"], undefined);
    assert.equal(exact.style["--aui-field-max-lines"], "5");
});

test("a TextField with no axis, or a horizontal one, stays a one-line input and ignores lineLimit", () => {
    for (const axis of [undefined, "horizontal", "diagonal"]) {
        const { field, logger } = build({ axis, lineLimit: 5 });
        assert.equal(field.tagName, "INPUT", String(axis));
        assert.equal(field.style["--aui-field-max-lines"], undefined);
        assert.equal(logger.messages?.length ?? 0, 0);
    }
});

test("on a desktop Return ends the edit of a vertical field; Option-Return and Shift-Return start a new line", () => {
    setSizeClass("regular");
    const { field, actions } = build({ axis: "vertical", actionID: "done" });
    const plain = field.fire("keydown", { key: "Enter" });
    assert.ok(plain.defaultPrevented);
    assert.deepEqual(actions, ["done"]);
    for (const modifier of [{ altKey: true }, { shiftKey: true }]) {
        const event = field.fire("keydown", { key: "Enter", ...modifier });
        assert.ok(!event.defaultPrevented);
    }
    assert.deepEqual(actions, ["done"]);
    // Return while an input method composes text is the composition's own.
    assert.ok(!field.fire("keydown", { key: "Enter", isComposing: true }).defaultPrevented);
    assert.ok(!field.fire("keydown", { key: "Enter", keyCode: 229 }).defaultPrevented);
    assert.deepEqual(actions, ["done"]);
});

test("on a phone Return starts a new line in a vertical field, and the edit ends when the field loses focus", () => {
    setSizeClass("compact");
    const { field, actions } = build({ axis: "vertical", actionID: "done" });
    assert.ok(!field.fire("keydown", { key: "Enter" }).defaultPrevented);
    assert.deepEqual(actions, []);
    field.fire("change");
    assert.deepEqual(actions, ["done"]);
});

test("the theme sizes a vertical field by its lines, 16 apart on a desktop and 22 on a phone", () => {
    const css = readFileSync(new URL("../theme.css", import.meta.url), "utf8");
    const at = css.indexOf("\n.aui-textfield.aui-textfield-vertical {");
    assert.ok(at > 0);
    const desktop = css.slice(at, css.indexOf("\n}\n", at));
    assert.doesNotMatch(desktop, /field-sizing/, "the width does not follow the text");
    assert.match(desktop, /resize: none;/);
    assert.match(desktop, /line-height: max\(16px, 1\.23em\);/);
    assert.match(desktop, /min-height: calc\(var\(--aui-field-min-lines, 1\) \* 1lh \+ 8px\);/);
    assert.match(desktop, /max-height: calc\(var\(--aui-field-max-lines\) \* 1lh \+ 8px\);/);
    const phoneAt = css.indexOf("    .aui-textfield.aui-textfield.aui-textfield-vertical {");
    assert.ok(phoneAt > css.indexOf(":where(.aui-size-compact) {"));
    const phone = css.slice(phoneAt, css.indexOf("\n    }\n", phoneAt));
    assert.match(phone, /height: auto;/);
    assert.match(phone, /line-height: max\(22px, 1\.2em\);/);
    assert.match(phone, /min-height: max\(1lh, calc\(var\(--aui-field-min-lines, 1\) \* 1lh - 1\.67px\)\);/);
    assert.match(phone, /max-height: max\(1lh, calc\(var\(--aui-field-max-lines\) \* 1lh - 1\.67px\)\);/);
});
