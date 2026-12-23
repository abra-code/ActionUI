// A Toggle with style "button" is a push button with its title, filled while on, as SwiftUI's button toggle style draws
// it. It was drawn as a switch, several times as wide, so a row of seven weekdays ran out of a phone's screen.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement;

before(async () => {
    installDom();
    await import("../src/ActionUI.js");
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => { installDom(); });

function build(properties) {
    const logger = makeLogger();
    const model = new ActionUIModel({ logger });
    const node = buildElementView(ActionUIElement.fromObject({ type: "Toggle", id: 7, properties }, logger), { model, logger });
    return { node, model, logger };
}

test("a button-style Toggle is its title in a button, with no switch and no warning", () => {
    const { node, model, logger } = build({ title: "Mo", style: "button", isOn: true });
    assert.ok(node.classList.contains("aui-toggle-button"));
    assert.deepEqual(node.children.map((child) => child.className || child.tagName.toLowerCase()), ["input", "aui-toggle-title"]);
    assert.equal(model.getElementValue(7), true);
    assert.equal(logger.warned("Toggle"), false);
});

test("a button-style Toggle keeps its title with the labels hidden", () => {
    const { node } = build({ title: "Mo", style: "button", labelsHidden: true });
    assert.ok(node.children.some((child) => child.textContent === "Mo"));
});
