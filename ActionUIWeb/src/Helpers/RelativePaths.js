// RelativePaths.js - relative file paths in ActionUI JSON start from the folder of the JSON file.
//
// Decided once, when a file of the page's server is loaded (Window.fromURL, LoadableView): "photo.png" in
// "/ui/home.json" becomes "/ui/photo.png", so the elements need not know which file they came from. JSON the host
// passes to Window.fromJSON has no address of its own, and JSON of another server names its own files by a full
// address; their paths stay as written and the browser resolves them against the page. So do the values and
// properties the host sets later. The port of the Swift RelativeFilePaths.

import { pageBaseURL } from "./URLPolicy.js";

// The properties that hold a file path, in any element.
const PATH_PROPERTIES = ["filePath", "oldFile", "newFile"];
// The properties whose items (Canvas operations, WebView scripts) have such properties themselves.
const ITEM_PROPERTIES = ["operations", "userScripts"];

// `json` (parsed ActionUI JSON, or a part of it) with the relative paths of its elements starting from the folder of
// `address`, the address the JSON finally came from. `json` itself when that is not on the page's server.
export function resolvingRelativePaths(json, address) {
    let file;
    let page;
    try {
        page = new URL(pageBaseURL());
        file = new URL(address, page);
    } catch {
        return json;
    }
    return isSameServer(file, page) ? resolved(json, file) : json;
}

function resolved(json, file) {
    if (Array.isArray(json)) return json.map((item) => resolved(item, file));
    if (!isObject(json)) return json;
    const result = Object.fromEntries(Object.entries(json).map(([key, value]) => [key, resolved(value, file)]));
    if (typeof result.type === "string" && isObject(result.properties)) {
        result.properties = resolvedProperties(result.properties, result.type, file);
    }
    return result;
}

function resolvedProperties(properties, type, file) {
    if (type === "LoadableView") {
        // Its url and name are paths when they have a "/" (LoadableSource.js); a name without one is looked up beside
        // the page, as the app's own.
        const paths = ["url", "name"].filter((key) => typeof properties[key] === "string" && properties[key].includes("/"));
        return replacing(properties, ["filePath", ...paths], file);
    }
    const result = withItems(properties, file);
    return type === "RichText" ? replacing(result, ["baseURL"], file) : result;
}

// The path properties of `object` and of its items, which may have items too (a Canvas layer's operations).
function withItems(object, file) {
    const result = replacing(object, PATH_PROPERTIES, file);
    for (const key of ITEM_PROPERTIES) {
        if (Array.isArray(result[key])) result[key] = result[key].map((item) => (isObject(item) ? withItems(item, file) : item));
    }
    return result;
}

function replacing(object, keys, file) {
    const result = { ...object };
    for (const key of keys) {
        if (isRelativePath(result[key])) result[key] = pathBeside(file, result[key]);
    }
    return result;
}

// Whether `path` is relative: not an absolute path, an address (a ":" before any "/"), "~", or a template's "$1",
// which the row fills in later. The browser drops spaces and control characters around an address, so they do not
// hide what it starts with.
function isRelativePath(path) {
    if (typeof path !== "string") return false;
    const text = path.replace(/^[\u0000-\u0020]+|[\t\n\r]/g, "");
    return text !== "" && !"/\\~$".includes(text[0]) && !/^[^/\\]*:/.test(text);
}

// `path` beside `file`, as a path on the page's server, so that it is still classified as one (LoadableSource.js).
function pathBeside(file, path) {
    let target;
    try {
        target = new URL(path, file);
    } catch {
        return path;
    }
    // The browser would read a path that starts with "//" as the name of another server.
    const start = target.pathname.startsWith("//") ? "/." : "";
    return start + target.pathname + target.search + target.hash;
}

function isSameServer(first, second) {
    return first.protocol === second.protocol && first.host === second.host;
}

function isObject(value) {
    return typeof value === "object" && value !== null && !Array.isArray(value);
}
