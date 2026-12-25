// Tests for Helpers/RelativePaths.js: the relative file paths of a JSON file start from its folder.
// The page here is http://localhost/ (the stub DOM has no base address).

import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let resolvingRelativePaths, Window;
const savedFetch = globalThis.fetch;
const FILE = "http://localhost/ui/home.json";

before(async () => {
    installDom();
    ({ resolvingRelativePaths } = await import("../src/Helpers/RelativePaths.js"));
    ({ Window } = await import("../src/ActionUI.js"));
});

after(() => {
    globalThis.fetch = savedFetch;
});

const image = (filePath) => ({ type: "Image", properties: { filePath } });
const imagePath = (filePath, address = FILE) => resolvingRelativePaths(image(filePath), address).properties.filePath;

test("a relative path starts from the folder of the JSON file", () => {
    for (const [path, expected] of [
        ["photo.png", "/ui/photo.png"],
        ["./photo.png", "/ui/photo.png"],
        ["images/photo.png?v=2", "/ui/images/photo.png?v=2"],
        ["../photo.png", "/photo.png"],
        [" photo.png", "/ui/photo.png"],
        ["images/a:b.png", "/ui/images/a:b.png"],
    ]) assert.equal(imagePath(path), expected, path);
    assert.equal(imagePath("photo.png", "ui/home.json"), "/ui/photo.png", "an address read against the page");
});

test("other paths stay as written", () => {
    for (const path of ["", "/photo.png", "//cdn.example/p.png", "\\\\cdn\\p.png", "\t//cdn.example/p.png", "https://example.com/p.png",
        "ht\ntps://example.com/p.png", "data:image/png;base64,AA/A", "C:\\p.png", "~/p.png", "$1", "$1/p.png"]) {
        assert.equal(imagePath(path), path, JSON.stringify(path));
    }
});

test("the JSON of another server and JSON without an address stay as written", () => {
    for (const address of ["https://example.com/ui/home.json", "https://localhost/ui/home.json", "http://localhost:81/ui/home.json", "http://["]) {
        assert.equal(imagePath("photo.png", address), "photo.png", address);
    }
    const window = Window.fromJSON(image("photo.png"), undefined, makeLogger());
    assert.equal(window.rootElement.properties.filePath, "photo.png");
});

test("a resolved path never names another server", () => {
    for (const path of ["photo.png", "..//cdn.example/p.png", ".//cdn.example/p.png"]) {
        for (const address of ["http://localhost//ui/home.json", "http://localhost/home.json"]) {
            const result = imagePath(path, address);
            assert.equal(new URL(result, "http://localhost/").host, "localhost", `${path} in ${address}: ${result}`);
            assert.equal(new URL(result, "http://localhost/").href, new URL(path, address).href);
        }
    }
});

test("every property that holds a file path is resolved, and names are not", () => {
    const element = (type, properties) => resolvingRelativePaths({ type, properties }, FILE).properties;
    assert.deepEqual(element("Diff", { oldFile: "a.txt", newFile: "b.txt" }), { oldFile: "/ui/a.txt", newFile: "/ui/b.txt" });
    assert.deepEqual(element("RichText", { baseURL: "../" }), { baseURL: "/" });
    assert.deepEqual(element("WebView", { baseURL: "docs/", url: "help.html" }), { baseURL: "docs/", url: "help.html" });
    assert.deepEqual(element("Image", { resourceName: "a.png", assetName: "b" }), { resourceName: "a.png", assetName: "b" });
    assert.deepEqual(element("LoadableView", { name: "parts/a.json" }), { name: "/ui/parts/a.json" });
    assert.deepEqual(element("LoadableView", { name: "a.json", url: "b.json" }), { name: "a.json", url: "b.json" });
    assert.deepEqual(element("LoadableView", { filePath: "a.json" }), { filePath: "/ui/a.json" });
    assert.deepEqual(element("Canvas", { operations: [{ op: "layer", operations: [{ op: "image", filePath: "a.png" }] }] }),
        { operations: [{ op: "layer", operations: [{ op: "image", filePath: "/ui/a.png" }] }] });
});

test("elements anywhere in the JSON are resolved, and the given JSON is not changed", () => {
    const json = { type: "NavigationStack", content: { type: "VStack", children: [image("a.png")] }, sheet: image("b.png") };
    const copy = structuredClone(json);
    const result = resolvingRelativePaths(json, FILE);
    assert.equal(result.content.children[0].properties.filePath, "/ui/a.png");
    assert.equal(result.sheet.properties.filePath, "/ui/b.png");
    assert.deepEqual(json, copy);
});

test("Window.fromURL and a LoadableView start from the address the JSON finally came from", async () => {
    const files = {
        "/start.json": { to: "/ui/home.json", json: { type: "VStack", id: 1, children: [
            { ...image("root.png"), id: 2 }, { type: "LoadableView", id: 3, properties: { filePath: "parts/part.json" } }] } },
        "/ui/parts/part.json": { json: { ...image("part.png"), id: 4 } },
    };
    const fetched = [];
    globalThis.fetch = async (url) => {
        const { pathname } = new URL(url, "http://localhost/");
        fetched.push(pathname);
        const file = files[pathname];
        return { ok: file !== undefined, status: file ? 200 : 404, url: `http://localhost${file?.to ?? pathname}`, text: async () => JSON.stringify(file?.json) };
    };
    const window = await Window.fromURL("start.json", undefined, makeLogger());
    const container = document.createElement("div");
    window.present(container);
    await new Promise((resolve) => setTimeout(resolve, 20));
    assert.deepEqual(fetched, ["/start.json", "/ui/parts/part.json"]);
    const sources = [];
    const visit = (node) => { if (node.src) sources.push(node.src); for (const child of node.children ?? []) visit(child); };
    visit(container);
    assert.deepEqual(sources, ["/ui/root.png", "/ui/parts/part.png"]);
    assert.equal(window.getElementOrigin(4).trust, "trusted");
});
