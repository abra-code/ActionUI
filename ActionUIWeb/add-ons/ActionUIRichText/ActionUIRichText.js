// The RichText element on the web: a whole Markdown document drawn as one selectable block, as the ActionUIRichText
// add-on draws it on the other platforms (Add-ons/ActionUIRichText/Schemas/RichText.json). A page turns it on with one
// import after ActionUI.js:
//
//     import "./actionui/add-ons/ActionUIRichText/ActionUIRichText.js";
//
// The document is parsed by the RichText parser and drawn by the RichText DOM renderer (copies in
// src/Helpers/Markdown/RichText, written by Scripts/sync-richtext-markdown.sh), with createElement and textContent
// only. Links open as a Link opens: the trust policy decides, and a disabled view around the document stops them.
// Fenced code is colored by its language unless syntaxHighlighting is false, as on Apple.
// Images load as remoteImages says (automatic, or held behind a click with on-click, or never fetched with never),
// with relative paths found against baseURL, itself resolved against the page. On first use the element links its stylesheet
// (ActionUIRichText.css beside this file), so the page needs no stylesheet of its own.
//
// Value: the Markdown source. setElementValue draws the document again; an empty value draws the markdown property,
// as on Apple. Before any set, getElementValue returns the markdown property, as on Android (Apple returns "", as its
// add-on cannot read the properties). No action fires.

import { registerElement, wireLink, linkDestination, syncDisabledControls, isViewDisabled, pageBaseURL } from "../../src/ActionUIAddOn.js";
import { parseMarkdown } from "../../src/Helpers/Markdown/RichText/RichTextMarkdownParser.js";
import { renderDocument } from "../../src/Helpers/Markdown/RichText/RichTextDOMRenderer.js";
import { createImageMaker } from "../../src/Helpers/Markdown/RichText/RichTextImages.js";
import { RichTextRemoteImages } from "../../src/Helpers/Markdown/RichText/RichTextURLPolicy.js";
import { resolvingImageURLs } from "../../src/Helpers/Markdown/RichText/RichTextDocumentBaseURL.js";

const WIDTH_BEHAVIORS = new Set(["fill", "hug"]);
// The remoteImages values of the schema, and the RichText modes they name.
const REMOTE_IMAGES = new Map([
    ["automatic", RichTextRemoteImages.automatic],
    ["on-click", RichTextRemoteImages.onClick],
    ["never", RichTextRemoteImages.never],
]);

// The schemes a baseURL may have, as on Apple: another scheme (data:, javascript:) resolves nothing.
const BASE_PROTOCOLS = new Set(["file:", "http:", "https:"]);

/** The URL relative image paths resolve against: baseURL read against the page, or null without one. */
export function documentBaseURL(baseURL) {
    if (typeof baseURL !== "string" || baseURL.length === 0) return null;
    try {
        const url = new URL(baseURL, pageBaseURL());
        return BASE_PROTOCOLS.has(url.protocol) ? url : null;
    } catch {
        return null;
    }
}

// The stylesheet is linked once, on the first build, from the folder of this module.
let stylesheetLinked = false;

function linkStylesheet(doc) {
    if (stylesheetLinked || !doc?.head) return;
    stylesheetLinked = true;
    const link = doc.createElement("link");
    link.rel = "stylesheet";
    link.href = new URL("./ActionUIRichText.css", import.meta.url).href;
    link.dataset.auiAddOn = "ActionUIRichText";
    doc.head.appendChild(link);
}

function validateProperties(properties, logger) {
    const validated = { ...(properties ?? {}) };
    const expect = (key, valid, what) => {
        if (validated[key] === undefined || valid(validated[key])) return;
        logger.log(`RichText ${key} must be ${what}; ignoring`, "warning");
        delete validated[key];
    };
    expect("markdown", (v) => typeof v === "string", "a String");
    expect("baseFontSize", (v) => typeof v === "number" && Number.isFinite(v) && v > 0, "a positive number");
    expect("syntaxHighlighting", (v) => typeof v === "boolean", "a Bool");
    expect("showFindBar", (v) => typeof v === "boolean", "a Bool");
    expect("baseURL", (v) => typeof v === "string", "a String");
    if (validated.widthBehavior !== undefined && !WIDTH_BEHAVIORS.has(validated.widthBehavior)) {
        logger.log(`RichText widthBehavior "${String(validated.widthBehavior)}" is not fill or hug; using fill`, "warning");
        delete validated.widthBehavior;
    }
    // As on Apple, a present but unknown remoteImages value counts as on-click, so a typo never turns the protection
    // off. A value that is not a String is unknown too: dropping it would mean the default, automatic.
    if (validated.remoteImages !== undefined && !REMOTE_IMAGES.has(validated.remoteImages)) {
        logger.log(`RichText remoteImages "${String(validated.remoteImages)}" is not automatic, on-click or never; using on-click`, "warning");
        validated.remoteImages = "on-click";
    }
    return validated;
}

function buildView(element, properties, ctx) {
    const doc = globalThis.document;
    linkStylesheet(doc);
    const node = doc.createElement("div");
    node.className = properties.widthBehavior === "hug" ? "aui-richtext aui-richtext-hug" : "aui-richtext";
    if (properties.baseFontSize !== undefined) {
        node.style.setProperty("--rt-body-size", `${properties.baseFontSize}px`);
    }
    const seed = properties.markdown ?? "";
    const makeLink = (url) => {
        const link = doc.createElement("a");
        link.className = "aui-link rt-link";
        wireLink(link, url.href, linkDestination(url.href), ctx);
        return link;
    };
    // One maker for the life of the view, so an image released by a click stays released when the document is
    // drawn again.
    const makeImage = createImageMaker({ remoteImages: REMOTE_IMAGES.get(properties.remoteImages ?? "automatic") });
    const base = documentBaseURL(properties.baseURL);
    const render = (source) => {
        const blocks = parseMarkdown(source.length > 0 ? source : seed);
        node.replaceChildren(renderDocument(base ? resolvingImageURLs(blocks, base) : blocks,
            { document: doc, makeLink, makeImage, syntaxHighlighting: properties.syntaxHighlighting !== false }));
        // Links drawn after a disabled state was applied are not reached by it otherwise.
        syncDisabledControls(node, isViewDisabled(node));
    };
    let value = seed;
    render(value);
    if (element.id > 0) {
        ctx.model.bind(element.id, {
            getValue: () => value,
            setValue: (newValue) => {
                // As on Apple, a value that is not a String counts as unset: the markdown property is drawn.
                value = newValue;
                render(typeof value === "string" ? value : "");
            },
        });
    }
    return node;
}

/** The construction registered for "RichText", exported for tests. */
export const RichTextConstruction = Object.freeze({
    valueType: "string",
    validateProperties,
    initialValue: (element, properties) => properties.markdown ?? "",
    buildView,
    // fill (the default) takes the width a stack offers, as a block document does on Apple; hug sizes to its text.
    greedyAxes: (properties) => [properties?.widthBehavior !== "hug", false],
});

registerElement("RichText", RichTextConstruction);
