// Tests for the CachedImage add-on (add-ons/ActionUICachedImage/ActionUICachedImage.js): the properties it checks, the
// box it reserves before and after an image loads, a URL set by the host, and the corner radius it applies itself.
// Each test uses its own URL: the ratio of a loaded image is remembered for the page.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, applyElementProperty;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every core view
    await import("../add-ons/ActionUICachedImage/ActionUICachedImage.js");
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
    ({ applyElementProperty } = await import("../src/Common/ModifierResolver.js"));
});
beforeEach(() => installDom());

function build(properties, id = 5) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const element = ActionUIElement.fromObject({ type: "CachedImage", id, properties }, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const view = buildElementView(element, ctx);
    const node = view.classList.contains("aui-cached-image") ? view : view.children[0];
    const box = node.children[0];
    return { view, node, box, model, logger, image: () => box.children[0], ratio: () => Number(node.style.getPropertyValue("--aui-cached-image-ratio")) };
}

function load(img, width, height) {
    img.naturalWidth = width;
    img.naturalHeight = height;
    img.fire("load", { bubbles: false });
}

const warnings = (logger) => logger.messages.filter((entry) => entry.level === "warning").map((entry) => entry.message);

test("intrinsicSize reserves the box before the image loads, and keeps it after", () => {
    const { box, image, ratio } = build({ url: "https://a.example/hint.png", intrinsicSize: { width: 300, height: 100 } });
    assert.equal(ratio(), 3);
    assert.equal(image().src, "https://a.example/hint.png");
    assert.equal(image().hidden, true, "the gray box shows while it loads");
    load(image(), 50, 50);
    assert.equal(image().hidden, false);
    assert.ok(box.classList.contains("aui-cached-image-loaded"));
    assert.equal(ratio(), 3, "the hint wins over the size of the file");
});

test("without a hint the box is 4:3 until the image tells its size, and the next element knows it at once", () => {
    const first = build({ url: "https://a.example/known.png" });
    assert.equal(first.ratio(), 4 / 3);
    load(first.image(), 200, 100);
    assert.equal(first.ratio(), 2);
    assert.equal(build({ url: "https://a.example/known.png" }).ratio(), 2);
});

test("an image that reports no size keeps the reserved box", () => {
    const { image, ratio } = build({ url: "https://a.example/no-size.svg" });
    load(image(), 0, 0);
    assert.equal(ratio(), 4 / 3);
    assert.equal(image().hidden, false);
});

test("a failed image leaves the gray box and a warning", () => {
    const { box, image, logger } = build({ url: "https://a.example/missing.png" });
    image().fire("error", { bubbles: false });
    assert.equal(box.children.length, 0);
    assert.match(warnings(logger).join("\n"), /missing\.png/);
});

test("no url shows the gray box and logs nothing", () => {
    const { box, logger } = build({});
    assert.equal(box.children.length, 0);
    assert.deepEqual(warnings(logger), []);
});

test("the value is the URL; an empty one shows the url property again", () => {
    const { model, image } = build({ url: "https://a.example/seed.png" });
    assert.equal(model.getElementValue(5), "https://a.example/seed.png");
    const seeded = image();
    model.setElementValue(5, 0, "https://a.example/seed.png");
    assert.equal(image(), seeded, "the same URL is not loaded again");
    model.setElementValue(5, 0, "https://a.example/second.png");
    assert.equal(image().src, "https://a.example/second.png");
    assert.equal(model.getElementValue(5), "https://a.example/second.png");
    model.setElementValue(5, 0, "");
    assert.equal(image().src, "https://a.example/seed.png");
});

test("an image that arrives after the element moved on changes nothing", () => {
    const { model, box, image, ratio, logger } = build({ url: "https://a.example/late.png" });
    const late = image();
    const alsoLate = build({ url: "https://a.example/late-error.png" });
    const lateError = alsoLate.image();
    model.setElementValue(5, 0, "https://a.example/current.png");
    load(late, 900, 100);
    assert.equal(ratio(), 4 / 3);
    assert.ok(!box.classList.contains("aui-cached-image-loaded"));
    assert.equal(image().src, "https://a.example/current.png");
    alsoLate.model.setElementValue(5, 0, "https://a.example/current.png");
    lateError.fire("error", { bubbles: false });
    assert.deepEqual(warnings(alsoLate.logger), []);
    assert.deepEqual(warnings(logger), []);
});

test("an image of a URL set again is stale once the element moved on and back", () => {
    const { model, box, image, logger } = build({ url: "https://a.example/back.png" });
    const first = image();
    model.setElementValue(5, 0, "https://a.example/away.png");
    model.setElementValue(5, 0, "https://a.example/back.png");
    const second = image();
    assert.notEqual(second, first);
    load(first, 100, 100);
    assert.ok(!box.classList.contains("aui-cached-image-loaded"), "the gray box shows until the image it holds loads");
    first.fire("error", { bubbles: false });
    assert.equal(image(), second);
    assert.deepEqual(warnings(logger), []);
    load(second, 100, 100);
    assert.ok(box.classList.contains("aui-cached-image-loaded"));
});

test("the ratio of an image with a long URL is not remembered", () => {
    const url = `data:image/png;base64,${"A".repeat(4096)}`;
    load(build({ url }).image(), 300, 100);
    assert.equal(build({ url }).ratio(), 4 / 3);
});

test("contentMode fit is marked for the stylesheet; fill is the default", () => {
    assert.ok(build({ contentMode: "fit" }).box.classList.contains("aui-cached-image-fit"));
    assert.ok(!build({}).box.classList.contains("aui-cached-image-fit"));
});

test("cornerRadius rounds the picture and not the frame around it, also when the host sets it", () => {
    const { view, node, box, logger } = build({ cornerRadius: 12, frame: { width: 200 } });
    assert.notEqual(view, node, "a frame box holds it");
    assert.equal(box.style.borderRadius, "12px");
    assert.equal(view.style.borderRadius ?? "", "");
    applyElementProperty(node, "cornerRadius", 20, logger);
    assert.equal(box.style.borderRadius, "20px");
    applyElementProperty(node, "cornerRadius", null, logger);
    assert.equal(box.style.borderRadius, "");
});

test("wrong properties are dropped with a warning each", () => {
    const { box, ratio, logger } = build({ url: 7, intrinsicSize: { width: 0, height: 10 }, contentMode: "stretch", maxPixelWidth: "wide" });
    assert.equal(box.children.length, 0);
    assert.equal(ratio(), 4 / 3);
    assert.equal(warnings(logger).length, 4);
    assert.deepEqual(warnings(build({ maxPixelWidth: 800 }).logger), []);
});

test("it fills the space offered, and an accessibilityLabel makes it an image to a screen reader", () => {
    const { node } = build({ accessibilityLabel: "A boat" });
    assert.ok(node.classList.contains("aui-expands-w") && node.classList.contains("aui-expands-h"));
    assert.equal(node.getAttribute("role"), "img");
    assert.equal(node.getAttribute("aria-label"), "A boat");
});
