// Tests for the frame checks the web renderer makes before it applies a frame (FrameValidity.withValidFrame):
// SwiftUI reads "inf" and "infinity" in any case, a maximum fills, any other infinite size is not applied, and each
// warning names the element.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => { installDom(); });

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return { root: buildElementView(element, ctx), logger };
}

// The node that carries the frame: the element itself, or the frame box around it.
function framed(raw) {
    const { root, logger } = build(raw);
    return { node: root.auiFrameBox ?? root, logger };
}

test("every spelling of infinity on a maximum fills", () => {
    for (const spelling of ["infinity", "Infinity", "INFINITY", "inf", "Inf", "INF"]) {
        const { node, logger } = framed({ type: "VStack", id: 1, properties: { frame: { maxWidth: spelling, maxHeight: spelling } } });
        assert.ok(node.classList.contains("aui-fill-width"), `maxWidth "${spelling}" fills the width`);
        assert.ok(node.classList.contains("aui-fill-height"), `maxHeight "${spelling}" fills the height`);
        assert.equal(logger.warningCount(), 0, `no warning for "${spelling}"`);
    }
});

test("an infinite fixed, ideal or minimum size is not applied, with a warning naming the element", () => {
    const { node, logger } = framed({ type: "VStack", id: 7, properties: { frame: { width: "Inf", height: 30 } } });
    assert.ok(!node.style.width, "the infinite width is not applied");
    assert.equal(node.style.height, "30px", "the finite height is");
    assert.ok(logger.warned("Invalid frame dimension (non-finite) of VStack (id 7): width not applied"));

    const ideal = framed({ type: "VStack", id: 8, properties: { frame: { idealWidth: "infinity", minHeight: "INF" } } });
    assert.ok(!ideal.node.style.width);
    assert.ok(!ideal.node.style.minHeight);
    assert.ok(ideal.logger.warned("Invalid frame dimension (non-finite) of VStack (id 8): idealWidth, minHeight not applied"));
});

test("an ignored frame and a negative size name the element", () => {
    const mixed = build({ type: "Text", id: 3, properties: { text: "a", frame: { width: 10, maxWidth: 20 } } });
    assert.ok(mixed.logger.warned("Ignoring the frame of Text (id 3): it mixes the fixed form"));

    const wrong = build({ type: "Text", id: 4, properties: { text: "a", frame: { maxWidth: "wide" } } });
    assert.ok(wrong.logger.warned(`Ignoring the frame of Text (id 4): its "maxWidth" is not a number or "infinity"`));

    const negative = framed({ type: "Color", properties: { color: "red", frame: { width: -5, height: 10 } } });
    assert.ok(negative.logger.warned("Invalid frame dimension (negative) of Color: width laid out as 0"));
    assert.equal(negative.node.style.width, "0px");
});
