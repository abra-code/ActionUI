// A toolbar Button is built past buildElementView, so it had no id in the page: a host could not hide, disable or rename
// it at run time, as it can on Apple and Android.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeElement, makeLogger } from "./dom-stub.mjs";

let wrapWithToolbar, applyElementProperty, ActionUIModel, ActionUIElement;

before(async () => {
    installDom();
    await import("../src/ActionUI.js");
    ({ wrapWithToolbar } = await import("../src/Helpers/ToolbarHelper.js"));
    ({ applyElementProperty } = await import("../src/Common/ModifierResolver.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => { installDom(); });

const allNodes = (node) => [node, ...(node?.children ?? []).flatMap(allNodes)];

function build(button) {
    const logger = makeLogger();
    const model = new ActionUIModel({ logger });
    const element = ActionUIElement.fromObject({
        type: "VStack",
        toolbar: [{ type: "ToolbarItem", id: 14, properties: { placement: "topBarTrailing" }, content: { type: "Button", id: 15, properties: button } }],
    }, logger);
    const host = wrapWithToolbar(makeElement("div"), element, element.properties, { model, logger });
    return { model, logger, node: allNodes(host).find((n) => n.dataset?.auiId === "15") };
}

test("a toolbar Button carries its id, and the host hides and shows it by that id", () => {
    const { node, model, logger } = build({ title: "Add", actionID: "add" });
    assert.ok(node, "the button has its id");
    assert.ok(model.origins.has(15), "and its origin is recorded");
    applyElementProperty(node, "hidden", true, logger);
    assert.ok(node.classList.contains("aui-chrome-hidden"), "the whole item leaves the bar");
    applyElementProperty(node, "hidden", false, logger);
    assert.equal(node.classList.contains("aui-chrome-hidden"), false);
});

test("a toolbar Button takes a new title, and its click carries it", () => {
    const { node, model, logger } = build({ title: "Follow", actionID: "follow" });
    const contexts = [];
    model.dispatchAction = (...args) => contexts.push(args[3]);
    applyElementProperty(node, "title", "Unfollow", logger);
    assert.deepEqual(node.children.map((child) => child.textContent), ["Unfollow"]);
    node.fire("click");
    assert.deepEqual(contexts, [{ title: "Unfollow" }]);
});

test("the help text of a toolbar Button is its tooltip", () => {
    assert.equal(build({ systemImage: "bell", help: "Notifications" }).node.title, "Notifications");
});

test("a toolbar Button that starts disabled is enabled and disabled again by the host", () => {
    const { node, logger } = build({ title: "Save", disabled: true });
    assert.equal(node.disabled, true);
    applyElementProperty(node, "disabled", false, logger);
    assert.equal(node.disabled, false, "it takes a click again");
    assert.equal(node.classList.contains("aui-disabled"), false);
    applyElementProperty(node, "disabled", true, logger);
    assert.equal(node.disabled, true);
});
