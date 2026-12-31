// Tests for the RichText add-on (add-ons/ActionUIRichText/ActionUIRichText.js): the properties it checks, its value
// (the Markdown source, drawn again on each set), links under the trust policy and a disabled view, and the width it
// takes in a stack.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, RichTextConstruction, documentBaseURL, pageBaseURL, applyElementProperty,
    resetConfigurationForTesting;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every core view
    ({ RichTextConstruction, documentBaseURL } = await import("../add-ons/ActionUIRichText/ActionUIRichText.js"));
    ({ pageBaseURL } = await import("../src/ActionUIAddOn.js"));
    ({ resetConfigurationForTesting } = await import("../src/Common/Configuration.js"));
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
    ({ applyElementProperty } = await import("../src/Common/ModifierResolver.js"));
});
beforeEach(() => installDom());

function build(raw, origin) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    model.dispatchAction = () => {};
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, origin, build: (child) => buildElementView(child, ctx) };
    const view = buildElementView(element, ctx);
    if (element.id > 0 && element.initialValue !== undefined) model.seedValue(element.id, element.initialValue);
    return { view, model, logger };
}

function richText(properties, id = 5) {
    return { type: "RichText", id, properties };
}

// The RichText root: the built view, or the first one below it when a modifier wrapped it.
function root(view) {
    if (view.className?.split(/\s+/).includes("aui-richtext")) return view;
    for (const child of view.children ?? []) {
        const found = root(child);
        if (found) return found;
    }
    return null;
}

function textOf(node) {
    if (node.tagName === "#TEXT" || node.children === undefined || node.children.length === 0) return String(node.textContent ?? "");
    return node.children.map(textOf).join("");
}

function find(node, test) {
    if (test(node)) return node;
    for (const child of node.children ?? []) {
        const found = find(child, test);
        if (found) return found;
    }
    return null;
}

const isTag = (tag) => (node) => node.tagName === tag;
const warnings = (logger) => logger.messages.filter((entry) => entry.level === "warning").map((entry) => entry.message);

test("the markdown property is drawn as a document", () => {
    const { view } = build(richText({ markdown: "# Title\n\nA **bold** word." }));
    const node = root(view);
    assert.ok(node, "a RichText root");
    assert.ok(find(node, isTag("H1")), "a heading");
    assert.ok(find(node, isTag("STRONG")), "bold text");
    assert.match(textOf(node), /TitleA bold word\./);
});

test("the value is the Markdown source: seeded from markdown, drawn again on a set, and an empty value draws markdown", () => {
    const { view, model } = build(richText({ markdown: "seed" }));
    const node = root(view);
    assert.equal(model.getElementValue(5), "seed", "before any set, the value is the markdown property, as on Android");
    model.setElementValue(5, 0, "## Second");
    assert.equal(model.getElementValue(5), "## Second");
    assert.ok(find(node, isTag("H2")));
    assert.equal(textOf(node), "Second");
    model.setElementValue(5, 0, "");
    assert.equal(model.getElementValue(5), "");
    assert.equal(textOf(node), "seed", "an empty value draws the markdown property, as on Apple");
    model.setElementValue(5, 0, 42);
    assert.equal(textOf(node), "seed", "a value that is not a String draws the markdown property, as on Apple");
});

test("appendElementText extends the document, as a stream does", () => {
    const { view, model } = build(richText({}));
    assert.equal(model.getElementValue(5), "");
    assert.equal(model.appendElementText(5, "Hello"), true);
    assert.equal(model.appendElementText(5, " **world**"), true);
    assert.equal(model.getElementValue(5), "Hello **world**");
    assert.ok(find(root(view), isTag("STRONG")));
});

test("properties of the wrong type are ignored with a warning", () => {
    const { view, logger } = build(richText({ markdown: 3, baseFontSize: -1, syntaxHighlighting: "yes", showFindBar: 1, baseURL: 2 }));
    const messages = warnings(logger);
    for (const key of ["markdown", "baseFontSize", "syntaxHighlighting", "showFindBar", "baseURL"]) {
        assert.ok(messages.some((m) => m.startsWith(`RichText ${key} must be`)), key);
    }
    assert.equal(root(view).children.length, 1, "an empty document is still drawn");
});

test("widthBehavior: fill takes the width a stack offers, hug sizes to its text, another value warns and fills", () => {
    const fill = root(build(richText({ markdown: "x" })).view);
    assert.ok(fill.classList.contains("aui-expands-w"), "fill is greedy across");
    assert.ok(!fill.classList.contains("aui-expands-h"), "but not down");
    const hug = root(build(richText({ markdown: "x", widthBehavior: "hug" })).view);
    assert.ok(hug.classList.contains("aui-richtext-hug"));
    assert.ok(!hug.classList.contains("aui-expands-w"));
    const odd = build(richText({ markdown: "x", widthBehavior: "wide" }));
    assert.ok(root(odd.view).classList.contains("aui-expands-w"));
    assert.ok(warnings(odd.logger).some((m) => m.includes("widthBehavior")));
});

test("an unknown remoteImages value counts as on-click, so a typo keeps the protection on", () => {
    const logger = makeLogger();
    const validated = RichTextConstruction.validateProperties({ remoteImages: "auto" }, logger);
    assert.equal(validated.remoteImages, "on-click");
    assert.equal(RichTextConstruction.validateProperties({ remoteImages: true }, logger).remoteImages, "on-click", "a value of another type too");
    assert.equal(RichTextConstruction.validateProperties({ remoteImages: "never" }, logger).remoteImages, "never");
});

test("baseFontSize sets the body size of the document", () => {
    const node = root(build(richText({ markdown: "x", baseFontSize: 15 })).view);
    assert.equal(node.style["--rt-body-size"], "15px");
});

test("fenced code is colored by its language unless syntaxHighlighting is false", () => {
    const markdown = "```swift\nlet x = 1 // one\n```";
    const kinds = (properties) => {
        const found = [];
        const walk = (node) => {
            for (const name of node.className?.split(/\s+/) ?? []) {
                if (name.startsWith("rt-syntax-")) found.push(name);
            }
            for (const child of node.children ?? []) walk(child);
        };
        walk(root(build(richText(properties)).view));
        return found;
    };
    assert.deepEqual(kinds({ markdown }), ["rt-syntax-keyword", "rt-syntax-number", "rt-syntax-comment"]);
    assert.deepEqual(kinds({ markdown, syntaxHighlighting: true }), ["rt-syntax-keyword", "rt-syntax-number", "rt-syntax-comment"]);
    assert.deepEqual(kinds({ markdown, syntaxHighlighting: false }), []);
});

test("a link opens through the trust policy, as a Link does", () => {
    const node = root(build(richText({ markdown: "[site](https://example.com/a) and [mail](mailto:a@b.c)" })).view);
    const link = find(node, isTag("A"));
    assert.ok(link.className.split(/\s+/).includes("aui-link") && link.className.split(/\s+/).includes("rt-link"));
    assert.equal(link.href, "https://example.com/a");
    assert.equal(link.target, "_blank");
    assert.equal(link.rel, "noopener noreferrer");
});

test("a link the URL policy refuses stays plain text", () => {
    const node = root(build(richText({ markdown: "[x](javascript:alert(1)) [y](file:///etc/passwd) [z](relative/path)" })).view);
    assert.equal(find(node, isTag("A")), null);
    assert.match(textOf(node), /x y z/);
});

test("links are disabled in a disabled view, also after the document is drawn again", () => {
    const { view, model } = build({ type: "VStack", id: 1, properties: { disabled: true }, children: [richText({ markdown: "[a](https://example.com)" })] });
    const node = root(view);
    assert.equal(find(node, isTag("A")).getAttribute("aria-disabled"), "true");
    model.setElementValue(5, 0, "[b](https://example.org)");
    const redrawn = find(node, isTag("A"));
    assert.equal(textOf(redrawn), "b");
    assert.equal(redrawn.getAttribute("aria-disabled"), "true", "a link drawn after the disabled state is disabled too");
});

test("hostile Markdown is drawn as text, never as markup", () => {
    const node = root(build(richText({ markdown: "<script>alert(1)</script>\n\n<img src=x onerror=alert(1)>" })).view);
    assert.equal(find(node, isTag("SCRIPT")), null);
    assert.equal(find(node, isTag("IMG")), null);
    assert.match(textOf(node), /<script>alert\(1\)<\/script>/);
});

// The src of every <img> the document creates while `run` runs: an image is attached only once it has loaded,
// which never happens here, so the request is seen where it starts.
function requestedImages(run) {
    const doc = globalThis.document;
    const create = doc.createElement;
    const sources = [];
    doc.createElement = function (tag, ...rest) {
        const node = create.call(this, tag, ...rest);
        if (String(tag).toLowerCase() === "img") {
            const set = node.setAttribute.bind(node);
            node.setAttribute = (name, value) => {
                if (name === "src") sources.push(value);
                return set(name, value);
            };
        }
        return node;
    };
    try {
        return { result: run(), sources };
    } finally {
        doc.createElement = create;
    }
}

const isHeld = (n) => typeof n.className === "string" && n.className.includes("rt-image-held");

test("without remoteImages a remote image waits for a click, unless the host's configuration says otherwise", () => {
    const markdown = "![a napping cat](https://example.com/cat.png)";
    const absent = requestedImages(() => root(build(richText({ markdown })).view));
    assert.deepEqual(absent.sources, []);
    assert.ok(find(absent.result, isTag("BUTTON")), "a click placeholder");
    assert.equal(RichTextConstruction.validateProperties({ markdown }, makeLogger()).remoteImages, undefined,
        "validation adds no value when none is given");
    try {
        resetConfigurationForTesting({ trust: { remoteImages: "automatic" } });
        assert.deepEqual(requestedImages(() => build(richText({ markdown }))).sources, ["https://example.com/cat.png"]);
        resetConfigurationForTesting({ trust: { remoteImagesLimit: "on-click" } });
        assert.deepEqual(requestedImages(() => build(richText({ markdown, remoteImages: "automatic" }))).sources, [], "the host's limit holds");
        resetConfigurationForTesting({ trust: { remoteImagesLimit: "never" } });
        const never = requestedImages(() => root(build(richText({ markdown, remoteImages: "automatic" })).view));
        assert.equal(find(never.result, isTag("BUTTON")), null, "nothing to click under never");
    } finally {
        resetConfigurationForTesting();
    }
});

test("the page's own images and those of an image origin load at once where the others wait", () => {
    const markdown = "![own](http://localhost/a.png) ![named](https://img.example.com/b.png) ![other](https://example.com/c.png)";
    try {
        assert.deepEqual(requestedImages(() => build(richText({ markdown }))).sources, ["http://localhost/a.png"]);
        resetConfigurationForTesting({ trust: { remoteImageOrigins: ["https://img.example.com"] } });
        assert.deepEqual(requestedImages(() => build(richText({ markdown }))).sources, ["http://localhost/a.png", "https://img.example.com/b.png"]);
        assert.deepEqual(requestedImages(() => build(richText({ markdown, remoteImages: "never" }))).sources, [], "never stays never");
    } finally {
        resetConfigurationForTesting();
    }
});

test("remoteImages never holds a remote image off and says why; automatic loads it", () => {
    const markdown = "![a napping cat](https://example.com/cat.png)";
    const never = requestedImages(() => root(build(richText({ markdown, remoteImages: "never" })).view));
    assert.deepEqual(never.sources, [], "no request");
    assert.match(textOf(find(never.result, isHeld)), /Not loaded from example\.com/);
    const automatic = requestedImages(() => build(richText({ markdown, remoteImages: "automatic" })));
    assert.deepEqual(automatic.sources, ["https://example.com/cat.png"]);
});

test("remoteImages on-click holds a remote image behind a button, and a click loads it, also after a redraw", () => {
    const markdown = "![a napping cat](https://example.com/cat.png)";
    const built = requestedImages(() => build(richText({ markdown, remoteImages: "on-click" })));
    assert.deepEqual(built.sources, []);
    const { view, model } = built.result;
    const node = root(view);
    const button = find(node, isTag("BUTTON"));
    assert.ok(button, "the held image is a button");
    assert.deepEqual(requestedImages(() => button.fire("click")).sources, ["https://example.com/cat.png"]);
    const redraw = requestedImages(() => model.setElementValue(5, 0, markdown + "\n\nAgain."));
    assert.deepEqual(redraw.sources, ["https://example.com/cat.png"], "released for the life of the view");
    assert.equal(find(node, isTag("BUTTON")), null);
});

test("a held image takes no click in a disabled view", () => {
    const { view } = build({ type: "VStack", id: 1, properties: { disabled: true },
        children: [richText({ markdown: "![cat](https://example.com/cat.png)", remoteImages: "on-click" })] });
    const button = find(root(view), isTag("BUTTON"));
    assert.ok(button.disabled === true || button.getAttribute("disabled") !== null, "disabled");
    assert.deepEqual(requestedImages(() => button.fire("click")).sources, []);
});

test("relative image paths resolve against baseURL, itself read against the page; without it they do not load", () => {
    const markdown = "![logo](img/logo.png)";
    const based = requestedImages(() => build(richText({ markdown, baseURL: "https://docs.example/guide/readme.md", remoteImages: "automatic" })));
    assert.deepEqual(based.sources, ["https://docs.example/guide/img/logo.png"]);
    assert.deepEqual(requestedImages(() => build(richText({ markdown }))).sources, [], "no base: not loaded, as on Apple");
    assert.equal(documentBaseURL("docs/readme.md")?.href, new URL("docs/readme.md", pageBaseURL()).href);
    assert.equal(documentBaseURL(""), null);
    // Only file:, http: and https: bases count, as on Apple: a data: base would make "#x" an image of its own bytes.
    for (const odd of ["data:image/png;base64,AAAA", "javascript:alert(1)", "about:blank", "ftp://f.example/d/"]) {
        assert.equal(documentBaseURL(odd), null, odd);
    }
    assert.equal(documentBaseURL("file:///docs/")?.href, "file:///docs/");
    const viaData = requestedImages(() => build(richText({ markdown: "![x](#x)", baseURL: "data:image/png;base64,AAAA" })));
    assert.deepEqual(viaData.sources, []);
});

// The find bar of a RichText view, or null without one.
const findBar = (node) => find(node, (n) => typeof n.className === "string" && n.className.split(/\s+/).includes("rt-find-bar"));
const findField = (node) => find(node, (n) => typeof n.className === "string" && n.className.split(/\s+/).includes("rt-find-field"));
const findSummary = (node) => find(node, (n) => typeof n.className === "string" && n.className.includes("rt-find-summary"));
// The key that stands for Command on this platform, as attachFindKeys decides it.
const commandKey = /mac|iphone|ipad|ipod/i.test(String(globalThis.navigator?.userAgentData?.platform ?? globalThis.navigator?.platform ?? ""))
    ? { metaKey: true } : { ctrlKey: true };
const fox = "The fox runs. A fox sleeps.";

test("states search paints the matches and opens the bar without the focus; a blank one closes it", () => {
    const { view, model } = build(richText({ markdown: fox, showFindBar: true }));
    const node = root(view);
    const bar = findBar(node);
    assert.ok(bar, "the bar is there");
    assert.equal(bar.hidden, true, "closed at first");
    assert.equal(model.getElementState(5, "search"), "", "seeded empty");
    model.setElementState(5, "search", "fox");
    assert.equal(bar.hidden, false);
    assert.equal(findField(node).value, "fox");
    assert.equal(textOf(findSummary(node)), "1 of 2");
    assert.equal(model.getElementState(5, "search"), "fox");
    model.setElementState(5, "search", "  ");
    assert.equal(bar.hidden, true);
    assert.equal(findField(node).value, "");
});

test("the same search value again does not reopen a bar the reader closed", () => {
    const { view, model } = build(richText({ markdown: fox, showFindBar: true }));
    const node = root(view);
    model.setElementState(5, "search", "fox");
    node.fire("keydown", { key: "Escape" });
    assert.equal(findBar(node).hidden, true, "Escape closes the bar");
    model.setElementState(5, "search", "fox");
    assert.equal(findBar(node).hidden, true);
    model.setElementState(5, "search", "runs");
    assert.equal(findBar(node).hidden, false, "a new query opens it");
});

test("an Escape that closes the bar is taken, so a popover around the document stays open; with the bar closed it is not", () => {
    const { view, model } = build(richText({ markdown: fox, showFindBar: true }));
    const node = root(view);
    model.setElementState(5, "search", "fox");
    assert.equal(node.fire("keydown", { key: "Escape" }).auiEscapeTaken, true);
    assert.equal(findBar(node).hidden, true);
    assert.notEqual(node.fire("keydown", { key: "Escape" }).auiEscapeTaken, true);
});

test("without showFindBar there is no bar and no find key, but states search still finds", () => {
    const { view, model } = build(richText({ markdown: fox }));
    const node = root(view);
    assert.equal(findBar(node), null);
    const event = node.fire("keydown", { key: "f", ...commandKey });
    assert.equal(event.defaultPrevented, false, "Command-F is left to the page");
    model.setElementState(5, "search", "fox");
    assert.equal(model.getElementState(5, "search"), "fox");
});

test("the find keys open the bar, step through the matches and close it, but not in a disabled view", () => {
    const { view, model } = build(richText({ markdown: fox, showFindBar: true }));
    const node = root(view);
    assert.equal(node.fire("keydown", { key: "f", ...commandKey }).defaultPrevented, true);
    assert.equal(findBar(node).hidden, false);
    model.setElementState(5, "search", "fox");
    node.fire("keydown", { key: "g", ...commandKey });
    assert.equal(textOf(findSummary(node)), "2 of 2");
    node.fire("keydown", { key: "g", shiftKey: true, ...commandKey });
    assert.equal(textOf(findSummary(node)), "1 of 2");

    const disabled = build({ type: "VStack", id: 1, properties: { disabled: true },
        children: [richText({ markdown: fox, showFindBar: true })] });
    const inert = root(disabled.view);
    assert.equal(inert.fire("keydown", { key: "f", ...commandKey }).defaultPrevented, false);
    assert.equal(findBar(inert).hidden, true);
    assert.ok(findField(inert).disabled === true || findField(inert).getAttribute("disabled") !== null, "the field is disabled");
});

test("a view enabled again gives the bar back its Next and Previous", () => {
    const nextButton = (node) => find(node, (n) => n.tagName === "BUTTON" && /next/i.test(n.getAttribute?.("aria-label") ?? ""));
    // Disabled at build, searched while disabled.
    const first = build({ type: "VStack", id: 1, properties: { disabled: true },
        children: [richText({ markdown: fox, showFindBar: true })] });
    first.model.setElementState(5, "search", "fox");
    assert.equal(nextButton(root(first.view)).disabled, true);
    applyElementProperty(first.view, "disabled", false, makeLogger());
    assert.equal(nextButton(root(first.view)).disabled, false);
    // Enabled at build, disabled later, searched, enabled again.
    const second = build({ type: "VStack", id: 1, children: [richText({ markdown: fox, showFindBar: true })] });
    applyElementProperty(second.view, "disabled", true, makeLogger());
    second.model.setElementState(5, "search", "fox");
    assert.equal(nextButton(root(second.view)).disabled, true);
    applyElementProperty(second.view, "disabled", false, makeLogger());
    assert.equal(nextButton(root(second.view)).disabled, false);
});

test("a search state that is not a String is ignored with one warning", () => {
    const { view, model, logger } = build(richText({ markdown: fox, showFindBar: true }));
    model.setElementState(5, "search", 3);
    model.setElementState(5, "search", 3);
    assert.equal(logger.messages.filter((m) => m.message.includes("search state must be a String")).length, 1);
    assert.equal(findBar(root(view)).hidden, true);
});

test("an image draws its alt text in a placeholder", () => {
    const node = root(build(richText({ markdown: "![a napping cat](https://example.com/cat.png)", remoteImages: "automatic" })).view);
    const placeholder = find(node, (n) => typeof n.className === "string" && n.className.includes("rt-image-placeholder"));
    assert.ok(placeholder);
    assert.equal(placeholder.getAttribute("aria-label"), "a napping cat");
});

test("Command-A in the element selects within it, not the page; the element can take the focus", () => {
    const { view } = build(richText({ markdown: fox }));
    const node = root(view);
    assert.equal(node.tabIndex, -1);
    const selected = [];
    const saved = globalThis.getSelection;
    globalThis.getSelection = () => ({ selectAllChildren: (n) => selected.push(n) });
    try {
        const event = node.fire("keydown", { key: "a", ...commandKey });
        assert.equal(event.defaultPrevented, true);
        assert.equal(selected.length, 1);
        assert.ok(selected[0] === node || find(node, (n) => n === selected[0]), "the selection stays inside the element");
    } finally {
        globalThis.getSelection = saved;
    }
});
