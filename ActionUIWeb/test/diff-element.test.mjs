// Tests for the Diff add-on (add-ons/ActionUIDiff/ActionUIDiff.js): the properties it checks, the files it reads, the
// words in place of a diff, and a change of a property while it is shown. The diff and its rows: the tests of DiffView.

import { test, before, beforeEach, after } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildElementView, ActionUIModel, ActionUIElement, applyElementProperty;

before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every core view
    await import("../add-ons/ActionUIDiff/ActionUIDiff.js");
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
    ({ applyElementProperty } = await import("../src/Common/ModifierResolver.js"));
});
beforeEach(() => installDom());
const systemFetch = globalThis.fetch;
after(() => { globalThis.fetch = systemFetch; });

function build(properties, origin) {
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const element = ActionUIElement.fromObject({ type: "Diff", id: 5, properties }, logger);
    const ctx = { model, windowUUID: "", logger, origin, build: (child) => buildElementView(child, ctx) };
    const node = buildElementView(element, ctx);
    return {
        node, logger,
        set: (name, value) => applyElementProperty(node, name, value, logger),
        warnings: () => logger.messages.filter((entry) => entry.level === "warning").map((entry) => entry.message),
    };
}

// Each row as "old|new|marker|text", a note or gap as its words.
const drawn = (node) => node.children[0].children.map((child) => (child.classList.contains("dv-row")
    ? child.children.map((cell) => cell.textContent).join("|")
    : child.textContent));

// A count as the element writes it: in the digits of the machine's language.
const written = (count) => count.toLocaleString();

const lines = (count) => Array.from({ length: count }, (_, index) => `line ${index + 1}\n`).join("");

test("a change draws its numbers, markers and lines", () => {
    const { node, warnings } = build({ oldText: "keep\nold\n", newText: "keep\nnew\n" });
    assert.deepEqual(drawn(node), ["1|1||keep", "2||-|old", "|2|+|new"]);
    assert.deepEqual(warnings(), []);
});

// A page's server: `files` by path, each a text, bytes, or a function that gives a Response. The requests are counted.
const PAGE = "http://localhost/";
function serve(files) {
    const requests = [];
    globalThis.fetch = async (url) => {
        requests.push(url);
        const file = files[url.replace(PAGE, "")];
        if (typeof file === "function") return file();
        return file === undefined ? new Response("", { status: 404 }) : new Response(file);
    };
    return requests;
}
const settled = () => new Promise((resolve) => setTimeout(resolve, 5));

test("the files of a JSON file's Diff are read from its folder", async () => {
    const { Window } = await import("../src/ActionUI.js");
    const json = JSON.stringify({ type: "Diff", id: 5, properties: { oldFile: "a.txt", newFile: "new/b.txt" } });
    const requests = serve({ "ui/home.json": json, "ui/a.txt": "keep\nold\n", "ui/new/b.txt": "keep\nnew\n" });
    const logger = makeLogger();
    const window = (await Window.fromURL("ui/home.json", undefined, logger)).present(document.createElement("div"));
    await settled();
    assert.deepEqual(requests, ["ui/home.json", `${PAGE}ui/a.txt`, `${PAGE}ui/new/b.txt`]);
    assert.deepEqual(drawn(window.rootNode), ["1|1||keep", "2||-|old", "|2|+|new"]);
    assert.deepEqual(logger.messages.filter((entry) => entry.level === "warning"), []);
});

test("files are read from the page's server; the element waits for both", async () => {
    let release;
    const requests = serve({ "a.txt": "keep\nold\n", "b.txt": () => new Promise((resolve) => { release = () => resolve(new Response("keep\nnew\n")); }) });
    const { node, warnings } = build({ oldFile: "a.txt", newFile: "b.txt" });
    await settled();
    assert.deepEqual(drawn(node), ["Loading\u2026"]);
    release();
    await settled();
    assert.deepEqual(drawn(node), ["1|1||keep", "2||-|old", "|2|+|new"]);
    assert.deepEqual(requests, [`${PAGE}a.txt`, `${PAGE}b.txt`]);
    assert.deepEqual(warnings(), []);
});

test("a file that cannot be read is named in place of a diff", async () => {
    serve({
        "good.txt": "a\n",
        "large.txt": "x".repeat(4 * 1024 * 1024 + 1),
        "binary": new Uint8Array([0x61, 0xff, 0xfe]),
        "moved.txt": () => Object.defineProperty(new Response("a"), "url", { value: "https://other.example/a.txt" }),
    });
    for (const [path, reason] of [["missing.txt", /404/], ["large.txt", /Larger than 4 MB/], ["binary", /UTF-8/], ["moved.txt", /another server/]]) {
        const { node, warnings } = build({ oldFile: path, newFile: "good.txt" });
        await settled();
        assert.deepEqual(drawn(node), [`Cannot read ${path}`]);
        assert.equal(warnings().length, 1);
        assert.match(warnings()[0], reason);
    }
});

test("a file on another server is not asked for", async () => {
    const requests = serve({});
    const { node } = build({ oldFile: "https://other.example/a.txt", newFile: "//other.example/b.txt" });
    await settled();
    assert.deepEqual(drawn(node), ["Cannot read https://other.example/a.txt", "Cannot read //other.example/b.txt"]);
    assert.deepEqual(requests, []);
});

test("a blank path names no file: the page itself is not read", async () => {
    const requests = serve({ "": "<!DOCTYPE html>\n" });
    const { node } = build({ oldFile: "", newFile: " " });
    await settled();
    assert.deepEqual(drawn(node), ["Cannot read ", "Cannot read  "]);
    assert.deepEqual(requests, []);
});

test("a redirect on the page's server is asked of the trust policy again", async () => {
    const { setTrustPolicy } = await import("../src/Common/TrustPolicy.js");
    serve({ "public/a.txt": () => Object.defineProperty(new Response("a\n"), "url", { value: `${PAGE}private/a.txt` }) });
    const asked = [];
    setTrustPolicy({ allows: (capability) => { asked.push(capability.path); return capability.path.startsWith(`${PAGE}public/`); } });
    try {
        const { node, warnings } = build({ newFile: "public/a.txt" });
        await settled();
        assert.deepEqual(drawn(node), ["Cannot read public/a.txt"]);
        assert.deepEqual(asked, [`${PAGE}public/a.txt`, `${PAGE}private/a.txt`]);
        assert.match(warnings()[0], /redirected to .*private\/a\.txt, and the trust policy refuses it/);
    } finally {
        setTrustPolicy();
    }
});

test("less-trusted content reads no file, unless the host's policy lets it", async () => {
    const { setTrustPolicy } = await import("../src/Common/TrustPolicy.js");
    const remote = { source: "remote", url: "https://other.example/ui.json", trust: "lessTrusted" };
    const requests = serve({ "a.txt": "a\n" });
    const refused = build({ newFile: "a.txt" }, remote);
    await settled();
    assert.deepEqual(drawn(refused.node), ["Cannot read a.txt"]);
    assert.deepEqual(requests, []);
    const asked = [];
    setTrustPolicy({ allows: (capability) => { asked.push(capability); return true; } });
    try {
        const allowed = build({ newFile: "a.txt" }, remote);
        await settled();
        assert.deepEqual(drawn(allowed.node), ["|1|+|a"]);
        assert.deepEqual(asked, [{ capability: "readLocalFile", path: `${PAGE}a.txt` }]);
    } finally {
        setTrustPolicy();
    }
});

test("a side's text wins over its file, which is not read", async () => {
    const requests = serve({ "a.txt": "file\n" });
    const { node, set, warnings } = build({ newText: "text\n", newFile: "a.txt" });
    assert.deepEqual(drawn(node), ["|1|+|text"]);
    assert.deepEqual(requests, []);
    assert.match(warnings()[0], /both text and file set/);
    set("newText", null);
    await settled();
    assert.deepEqual(drawn(node), ["|1|+|file"]);
});

test("a file set later replaces the diff once it is read; set again, it is read again", async () => {
    const files = { "a.txt": "one\n", "slow.txt": () => new Promise((resolve) => setTimeout(() => resolve(new Response("slow\n")), 3)) };
    const requests = serve(files);
    const { node, set } = build({ newText: "text\n" });
    set("newText", undefined);
    set("newFile", "slow.txt");
    set("newFile", "a.txt"); // the slow one is given up
    await settled();
    await settled();
    assert.deepEqual(drawn(node), ["|1|+|one"]);
    set("contextLines", 1);
    assert.equal(requests.length, 2, "another property reads no file");
    files["a.txt"] = "two\n";
    set("newFile", "a.txt");
    assert.deepEqual(drawn(node), ["|1|+|one"], "the old diff stays until then");
    await settled();
    assert.deepEqual(drawn(node), ["|1|+|two"]);
    set("newFile", undefined);
    assert.deepEqual(drawn(node), ["No changes"]);
});

test("the same diff comes back after a file that could not be read", async () => {
    serve({});
    const { node, set } = build({ oldText: "a\n", newText: "b\n" });
    const rows = drawn(node);
    set("newText", undefined);
    set("newFile", "missing.txt");
    await settled();
    assert.deepEqual(drawn(node), ["Cannot read missing.txt"]);
    set("newText", "b\n");
    assert.deepEqual(drawn(node), rows);
});

test("the host changes each property while the element is shown", () => {
    const { node, set, warnings } = build({ oldText: lines(9), newText: lines(9) });
    assert.equal(set("newText", lines(9).replace("line 5\n", "")), true);
    assert.equal(drawn(node).length, 9, "a gap, three lines, the removed one, three lines, a gap");
    set("contextLines", 0);
    assert.deepEqual(drawn(node), [`\u22EF ${written(4)} unchanged lines`, "5||-|line 5", `\u22EF ${written(4)} unchanged lines`]);
    set("contextLines", null);
    assert.equal(drawn(node).length, 9, "null restores the default");
    set("maxRenderedLines", 1);
    assert.equal(drawn(node).length, 3);
    set("oldText", undefined);
    assert.equal(drawn(node)[0], "|1|+|line 1", "a side without a text is empty");
    assert.deepEqual(warnings(), []);
});

test("wrong properties are ignored with a warning, at the start and later", () => {
    const { node, set, warnings } = build({ oldText: 1, newText: "a\n", contextLines: -1, maxRenderedLines: 0 });
    assert.deepEqual(drawn(node), ["|1|+|a"]);
    assert.equal(warnings().length, 3);
    set("maxRenderedLines", 1.5);
    assert.equal(warnings().length, 4);
    assert.deepEqual(drawn(node), ["|1|+|a"]);
});

test("it is as wide as it is offered and as tall as its rows, and has no value", () => {
    const { node } = build({ newText: "a\n" });
    assert.ok(node.classList.contains("aui-expands-w"));
    assert.ok(!node.classList.contains("aui-expands-h"));
});
