// Tests for the side margins of a List on a phone (List.js listMargins and applyListMargins, theme.css): as on iOS 27.2
// (List.marginProbe), each side is the larger of 8 inside the List and 16 inside the screen, and never more than 16.

import { test, before, afterEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { installDom, makeElement, makeLogger } from "./dom-stub.mjs";

let listMargins, buildElementView, ActionUIModel, ActionUIElement, setSizeClass, dom;

before(async () => {
    dom = installDom();
    ({ listMargins } = await import("../src/Views/List.js"));
    ({ setSizeClass } = await import("../src/ActionUI.js")); // registers every view
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
});
afterEach(() => {
    setSizeClass(null);
    delete dom.document.getAnimations;
});

const css = readFileSync(fileURLToPath(new URL("../theme.css", import.meta.url)), "utf8");
const screen = { left: 0, right: 402 };

test("a List at the screen edges has its card 16 in", () => {
    assert.deepEqual(listMargins({ left: 0, right: 402 }, screen), { left: 16, right: 16 });
});

test("a padded List has its card 16 inside the screen, or 8 inside the List where that is more", () => {
    assert.deepEqual(listMargins({ left: 4, right: 398 }, screen), { left: 12, right: 12 });
    assert.deepEqual(listMargins({ left: 10, right: 392 }, screen), { left: 8, right: 8 });
    assert.deepEqual(listMargins({ left: 16, right: 386 }, screen), { left: 8, right: 8 });
    assert.deepEqual(listMargins({ left: 40, right: 362 }, screen), { left: 8, right: 8 });
    // Each side on its own.
    assert.deepEqual(listMargins({ left: 0, right: 392 }, screen), { left: 16, right: 8 });
});

test("the screen is the box given, and a List wider than it keeps 16", () => {
    assert.deepEqual(listMargins({ left: 120, right: 502 }, { left: 100, right: 502 }), { left: 8, right: 16 });
    assert.deepEqual(listMargins({ left: -20, right: 422 }, screen), { left: 16, right: 16 });
});

test("the phone card rows and Section headers take the insets as their side margins, 16 by default", () => {
    assert.match(css, /min-height: 52px;\n\s+margin-left: var\(--aui-list-margin-left, 16px\);\n\s+margin-right: var\(--aui-list-margin-right, 16px\);\n\s+padding: 15px 20px;/);
    assert.match(css, /margin: 27px var\(--aui-list-margin-right, 16px\) 0 var\(--aui-list-margin-left, 16px\);\n\s+padding: 0 20px 9px;/);
});

// A List built on a phone in a window container 402 wide, its box at `left`..`right` (0 wide when it is not shown).
function phoneList() {
    setSizeClass("compact");
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject({ type: "List", id: 1, children: [{ type: "Text", id: 2, properties: { text: "A" } }] }, logger);
    const ctx = { model, windowUUID: "", logger, build: (child) => buildElementView(child, ctx) };
    const list = buildElementView(element, ctx);
    const container = makeElement("div");
    container.classList.add("aui-size-compact");
    container.appendChild(list);
    container.getBoundingClientRect = () => ({ left: 0, right: 402, width: 402 });
    list.isConnected = true;
    const place = (left, right) => { list.getBoundingClientRect = () => ({ left, right, width: right - left }); dom.fireResize(list, right - left); };
    const insets = () => `${list.style.getPropertyValue("--aui-list-margin-left")}/${list.style.getPropertyValue("--aui-list-margin-right")}`;
    return { list, place, insets };
}

test("a List measures itself against its window container when its size changes", () => {
    const { place, insets } = phoneList();
    place(4, 398);
    assert.equal(insets(), "12px/12px");
});

test("a List that is not shown keeps its insets", () => {
    const { place, insets } = phoneList();
    place(10, 392);
    place(0, 0);
    assert.equal(insets(), "8px/8px");
});

test("a List that slides in measures itself when the slide ends, not at its start", async () => {
    const { list, place, insets } = phoneList();
    let finish;
    const slide = {
        playState: "running",
        effect: { target: { contains: (node) => node === list }, getComputedTiming: () => ({ endTime: 220 }) },
        finished: new Promise((resolve) => { finish = resolve; }),
    };
    dom.document.getAnimations = () => [slide];
    place(24, 426); // the start of a NavigationStack push: 24 to the right of the screen edges
    assert.equal(insets(), "/");
    slide.playState = "finished";
    list.getBoundingClientRect = () => ({ left: 0, right: 402, width: 402 });
    finish();
    await slide.finished;
    await Promise.resolve();
    assert.equal(insets(), "16px/16px");
});
