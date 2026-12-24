// The adapter between the Diff element (ActionUIDiff.js, which describes it) and DiffView, a component of its own that
// draws the diff of two texts (DiffView/, copied by Scripts/sync-web-component.sh). Here are the properties, the files and
// the look of ActionUI's theme (ActionUIDiff.css).

import { readPageFile } from "../../src/ActionUIAddOn.js";
import { DiffView } from "./DiffView/DiffView.js";

// The stylesheets are linked once, on the first build, from the folder of this module.
let areStylesheetsLinked = false;

function linkStylesheets(doc) {
    if (areStylesheetsLinked || !doc?.head) return;
    areStylesheetsLinked = true;
    for (const file of ["DiffView/diffview.css", "ActionUIDiff.css"]) {
        const link = doc.createElement("link");
        link.rel = "stylesheet";
        link.href = new URL(file, import.meta.url).href;
        link.dataset.auiAddOn = "ActionUIDiff";
        doc.head.appendChild(link);
    }
}

const isText = [(value) => typeof value === "string", "a String"];
const PROPERTIES = Object.freeze({
    oldText: isText,
    newText: isText,
    oldFile: isText,
    newFile: isText,
    contextLines: [(value) => Number.isInteger(value) && value >= 0, "an Integer of 0 or more"],
    maxRenderedLines: [(value) => Number.isInteger(value) && value > 0, "an Integer above 0"],
});

// `value` when it is right for the property `name`, else undefined, with a warning unless it is absent.
function checked(name, value, logger) {
    const [isValid, what] = PROPERTIES[name];
    if (value === undefined || value === null || isValid(value)) return value ?? undefined;
    logger.log(`Diff ${name} must be ${what}; ignoring`, "warning");
    return undefined;
}

function validateProperties(properties, logger) {
    const validated = { ...(properties ?? {}) };
    for (const name of Object.keys(PROPERTIES)) {
        validated[name] = checked(name, validated[name], logger);
        if (validated[name] === undefined) delete validated[name];
    }
    return validated;
}

function make(tag, className, text) {
    const node = document.createElement(tag);
    node.className = className;
    if (text !== undefined) node.textContent = text;
    return node;
}

// The most a file may hold, as on the other platforms.
const MAXIMUM_FILE_SIZE = 4 * 1024 * 1024;

// What each element shows: { diff, properties, files, origin, logger }. `files` has the files of the sides that show one, by
// path: { text } once read, { failed: true }, or neither while it loads.
const shown = new WeakMap();

// The file a side shows, or undefined: its text wins.
const fileOf = (properties, side) => (properties[`${side}Text`] === undefined ? properties[`${side}File`] : undefined);

function load(node, state, path) {
    const file = {};
    state.files.set(path, file);
    readPageFile(path, { origin: state.origin, logger: state.logger, maximumSize: MAXIMUM_FILE_SIZE }).then(
        (text) => { file.text = text; },
        (error) => {
            file.failed = true;
            // Not once another file, or the same one read again, has taken its place.
            if (state.files.get(path) === file) state.logger.log(`Diff: cannot read '${path}' (${error.message}); rendering a note`, "warning");
        },
    ).then(() => { if (state.files.get(path) === file) draw(node, state); });
}

// Reads the files that are shown and not read yet, forgets the others, and draws once all are there. Until then the
// element keeps what it drew before.
function update(node, state) {
    const paths = new Set(["old", "new"].map((side) => fileOf(state.properties, side)).filter((path) => path !== undefined));
    for (const path of state.files.keys()) if (!paths.has(path)) state.files.delete(path);
    for (const path of paths) if (!state.files.has(path)) load(node, state, path);
    draw(node, state);
}

// Words in the place of a diff, each on a line of its own, in a box that looks like DiffView's.
function message(className, texts) {
    const box = make("div", `dv-view ${className}`);
    box.append(...texts.map((text) => make("div", "", text)));
    return box;
}

function draw(node, state) {
    const { diff, properties, files } = state;
    if ([...files.values()].some((file) => file.text === undefined && !file.failed)) {
        if (node.children.length === 0) node.replaceChildren(message("aui-diff-loading", ["Loading\u2026"]));
        return;
    }
    // Not a diff against an empty side, which would look like a file added or deleted whole.
    const unreadable = ["old", "new"].map((side) => fileOf(properties, side)).filter((path) => files.get(path)?.failed);
    if (unreadable.length > 0) {
        node.replaceChildren(message("aui-diff-unreadable", unreadable.map((path) => `Cannot read ${path}`)));
        return;
    }
    const textOf = (side) => {
        const path = fileOf(properties, side);
        return path === undefined ? properties[`${side}Text`] ?? "" : files.get(path).text;
    };
    const { contextLines, maxRenderedLines } = properties;
    diff.show({ oldText: textOf("old"), newText: textOf("new"), contextLines, maxRenderedLines });
    if (node.children[0] !== diff.node) node.replaceChildren(diff.node);
}

function warnOfUnusedFiles(properties, logger) {
    for (const side of ["old", "new"]) {
        if (properties[`${side}Text`] === undefined || properties[`${side}File`] === undefined) continue;
        logger.log(`Diff ${side}: both text and file set; using text`, "warning");
    }
}

function buildView(_element, properties, ctx) {
    linkStylesheets(document);
    const node = make("div", "aui-diff");
    const state = { diff: new DiffView(), properties, files: new Map(), origin: ctx.origin, logger: ctx.logger };
    shown.set(node, state);
    warnOfUnusedFiles(properties, ctx.logger);
    update(node, state);
    return node;
}

function setProperty(name, node, value, logger) {
    const state = shown.get(node);
    const newValue = checked(name, value, logger);
    // A file set again is read again: it may have changed.
    if (name.endsWith("File")) state.files.delete(newValue);
    else if (state.properties[name] === newValue) return;
    state.properties = { ...state.properties, [name]: newValue };
    if (name.endsWith("File") || name.endsWith("Text")) warnOfUnusedFiles(state.properties, logger);
    update(node, state);
}

/** The construction of a Diff. */
export const DiffConstruction = Object.freeze({
    valueType: "none",
    validateProperties,
    buildView,
    // As wide as it is offered, and as tall as its rows.
    greedyAxes: () => [true, false],
    liveProperties: Object.freeze(Object.fromEntries(Object.keys(PROPERTIES)
        .map((name) => [name, (node, value, logger) => setProperty(name, node, value, logger)]))),
});
