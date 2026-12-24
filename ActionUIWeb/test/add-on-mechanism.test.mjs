// Tests for the add-on interface (src/ActionUIAddOn.js): a fake add-on registers a type, reads its settings after the
// host configures, tells its stack that it fills its proposal (greedyAxes), and a type nobody registered still draws
// the unknown-type placeholder.

import { test, before, beforeEach, after } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let AddOn, C, buildElementView, ActionUIModel, ActionUIElement;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every core view
    AddOn = await import("../src/ActionUIAddOn.js");
    C = await import("../src/Common/Configuration.js");
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
beforeEach(() => { installDom(); C.resetConfigurationForTesting(); });
after(() => C.resetConfigurationForTesting());

function build(raw) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    return { view: buildElementView(element, ctx), logger };
}

function fakeConstruction(extra = {}) {
    return {
        valueType: "String",
        validateProperties: (properties) => properties,
        buildView: (_element, properties) => {
            const node = document.createElement("div");
            node.className = "fake-add-on";
            node.textContent = String(properties.text ?? "");
            node.auiSettings = AddOn.addOnSettings("FakeAddOn");
            return node;
        },
        ...extra,
    };
}

test("the interface exports what an add-on may use", () => {
    for (const name of ["registerElement", "addOnSettings", "allows", "HOST_ORIGIN", "TRUSTED", "LESS_TRUSTED", "wireLink",
        "linkDestination", "isOpenedURL", "pageBaseURL", "syncDisabledControls", "isViewDisabled", "observeViewDisabled",
        "pressIsSwallowed", "isCompactWidth", "onCompactWidthChange"]) {
        assert.ok(AddOn[name] !== undefined, name);
    }
});

test("a registered add-on type is built, and reads its settings when built", () => {
    AddOn.registerElement("FakeAddOn", fakeConstruction());
    C.configure({ addOns: { FakeAddOn: { mode: "quiet" } } });
    const { view } = build({ type: "FakeAddOn", id: 1, properties: { text: "hi" } });
    const node = view.classList.contains("fake-add-on") ? view : view.querySelector(".fake-add-on");
    assert.ok(node, "the add-on view is in the tree");
    assert.equal(node.textContent, "hi");
    assert.deepEqual(node.auiSettings, { mode: "quiet" });
    assert.ok(Object.isFrozen(node.auiSettings), "the settings are read-only");
});

test("an add-on with no settings section reads null", () => {
    assert.equal(AddOn.addOnSettings("NoSuchAddOn"), null);
    assert.equal(AddOn.addOnSettings("toString"), null, "only the sections the host gave");
});

test("greedyAxes lets an add-on type fill its stack like a List", () => {
    AddOn.registerElement("FakeGreedy", fakeConstruction({ greedyAxes: (properties) => [true, properties.tall === true] }));
    const wide = build({ type: "FakeGreedy", id: 1, properties: {} }).view;
    assert.ok(wide.classList.contains("aui-expands-w"));
    assert.ok(!wide.classList.contains("aui-expands-h"));
    const tall = build({ type: "FakeGreedy", id: 1, properties: { tall: true } }).view;
    assert.ok(tall.classList.contains("aui-expands-w") && tall.classList.contains("aui-expands-h"));
    AddOn.registerElement("FakeOdd", fakeConstruction({ greedyAxes: () => ["yes", 1] }));
    const odd = build({ type: "FakeOdd", id: 1, properties: {} }).view;
    assert.ok(!odd.classList.contains("aui-expands-w") && !odd.classList.contains("aui-expands-h"), "only true counts");
    AddOn.registerElement("FakePlain", fakeConstruction());
    const plain = build({ type: "FakePlain", id: 1, properties: {} }).view;
    assert.ok(!plain.classList.contains("aui-expands-w"), "a type without greedyAxes hugs");
});

test("a type nobody registered draws the placeholder and warns", () => {
    const { view, logger } = build({ type: "NotRegisteredAnywhere", id: 1, properties: {} });
    assert.ok(view.classList.contains("aui-unknown"));
    assert.ok(logger.messages.some((m) => /NotRegisteredAnywhere/.test(m.message ?? m)), "a warning names the type");
});

test("isViewDisabled sees a disabled view above", () => {
    const { view } = build({ type: "VStack", id: 1, properties: { disabled: true }, children: [{ type: "Text", id: 2, properties: { text: "x" } }] });
    const text = view.children[0];
    assert.ok(text.classList.contains("aui-text"));
    assert.equal(AddOn.isViewDisabled(text), true);
    assert.equal(AddOn.isViewDisabled(build({ type: "Text", id: 3, properties: { text: "y" } }).view), false);
});

test("an add-on greedyAxes that throws counts as filling neither way", () => {
    AddOn.registerElement("FakeThrows", fakeConstruction({ greedyAxes: () => { throw new Error("broken add-on"); } }));
    const view = build({ type: "FakeThrows", id: 1, properties: {} }).view;
    assert.ok(!view.classList.contains("aui-expands-w") && !view.classList.contains("aui-expands-h"));
});

test("a base modifier an add-on handles is left to it, when built and when the host sets it", async () => {
    const { applyElementProperty } = await import("../src/Common/ModifierResolver.js");
    const applied = [];
    const handledBaseModifiers = { cornerRadius: (_node, value) => applied.push(value) };
    let built;
    AddOn.registerElement("FakeRounded", fakeConstruction({
        handledBaseModifiers,
        buildView: (_element, properties) => {
            built = properties;
            const node = document.createElement("div");
            node.className = "fake-add-on";
            return node;
        },
    }));
    AddOn.registerElement("FakePlain", fakeConstruction());
    const properties = { cornerRadius: 12, opacity: 0.5, frame: { width: 40 } };
    const { view, logger } = build({ type: "FakeRounded", id: 1, properties });
    const node = view.children[0]; // the element, in its frame box
    assert.ok(node.classList.contains("fake-add-on"));
    assert.equal(built.cornerRadius, 12, "buildView reads it");
    assert.equal(view.style.borderRadius ?? "", "", "the frame box does not round");
    assert.equal(view.style.opacity, "0.5", "the other base modifiers apply");
    assert.equal(build({ type: "FakePlain", id: 1, properties }).view.style.borderRadius, "12px", "a view that handles nothing is rounded");

    assert.equal(applyElementProperty(node, "cornerRadius", 20, logger), true);
    assert.equal(applyElementProperty(node, "cornerRadius", undefined, logger), true);
    assert.deepEqual(applied, [20, undefined]);
    assert.equal(view.style.borderRadius ?? "", "");
    applyElementProperty(node, "opacity", 1, logger);
    assert.equal(view.style.opacity, "1", "an unhandled property still uses the shared applier");
});

test("an add-on's own property in liveProperties can change while the view is shown", async () => {
    const { applyElementProperty } = await import("../src/Common/ModifierResolver.js");
    const applied = [];
    AddOn.registerElement("FakeLive", fakeConstruction({ liveProperties: { text: (node, value) => applied.push([node, value]) } }));
    const { view, logger } = build({ type: "FakeLive", id: 1, properties: { text: "a", other: "b" } });
    assert.equal(applyElementProperty(view, "text", "c", logger), true);
    assert.deepEqual(applied, [[view, "c"]]);
    assert.equal(applyElementProperty(view, "other", "d", logger), false, "a property it does not name is refused");
    applyElementProperty(view, "opacity", 0.5, logger);
    assert.equal(view.style.opacity, "0.5", "the shared base modifiers still apply");
});
