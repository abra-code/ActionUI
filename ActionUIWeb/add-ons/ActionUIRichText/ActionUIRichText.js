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
// with relative paths found against baseURL, itself from the JSON file's folder, else the page's. Find: states["search"] paints every
// match of a query and scrolls to the current one; with showFindBar a find bar sits above the document, and
// Command-F (Control-F off a Mac), Command-G, Shift-Command-G and Escape act while the focus is in the element, as
// on Apple, Linux and Windows. Command-A (Control-A off a Mac) while the focus is in the element selects the
// document alone, as in a text view, and a copy of the whole document puts its HTML with inline styles on the
// clipboard (a table keeps its borders in Notes, Mail or Word), every image with its URL, also one the view holds
// back, as on the other platforms. A copy of part of the document is the browser's own. On first use the element
// links its stylesheet (ActionUIRichText.css beside this file), so the page needs no stylesheet of its own.
//
// Value: the Markdown source. setElementValue draws the document again; an empty value draws the markdown property,
// as on Apple. Before any set, getElementValue returns the markdown property, as on Android (Apple returns "", as its
// add-on cannot read the properties). No action fires.
//
// states["search"] (String, seeded ""): a non-empty query paints its matches and, with showFindBar, opens the bar
// without taking the focus; a blank one closes the bar and clears the matches; a value equal to the last one applied
// is ignored, so a host that sets it again does not reopen a bar the reader closed. As on Apple.

import {
    registerElement, wireLink, linkDestination, syncDisabledControls, isViewDisabled, observeViewDisabled, pageBaseURL,
    remoteImagesMode, remoteImageRule,
} from "../../src/ActionUIAddOn.js";
import { parseMarkdown } from "../../src/Helpers/Markdown/RichText/RichTextMarkdownParser.js";
import { renderDocument } from "../../src/Helpers/Markdown/RichText/RichTextDOMRenderer.js";
import { createImageMaker } from "../../src/Helpers/Markdown/RichText/RichTextImages.js";
import { RichTextRemoteImages } from "../../src/Helpers/Markdown/RichText/RichTextURLPolicy.js";
import { resolvingImageURLs } from "../../src/Helpers/Markdown/RichText/RichTextDocumentBaseURL.js";
import { RichTextFindController } from "../../src/Helpers/Markdown/RichText/RichTextFindController.js";
import { RichTextFindHighlighter } from "../../src/Helpers/Markdown/RichText/RichTextFindHighlighter.js";
import { RichTextFindBar, attachFindKeys } from "../../src/Helpers/Markdown/RichText/RichTextFindBar.js";
import { attachSelectAllKey } from "../../src/Helpers/Markdown/RichText/RichTextSelectAll.js";
import { attachDocumentCopy } from "../../src/Helpers/Markdown/RichText/RichTextDocumentCopy.js";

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
    // off. A value that is not a String is unknown too: dropping it would mean the host's default, which may be automatic.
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
    // The document is drawn in its own box, so find searches the document and not the bar above it.
    const body = doc.createElement("div");
    body.className = "aui-richtext-body";
    node.appendChild(body);
    const find = new RichTextFindController();
    let highlighter = null;
    // One maker for the life of the view, so an image released by a click stays released when the document is
    // drawn again. An image that loads or fails changes the text find maps back to the page.
    // What the element asks for, under the host's default, limit and image origins; the page's own images and those
    // of an image origin load at once where the others wait for a click.
    const single = remoteImageRule(properties.remoteImages);
    const makeImage = createImageMaker({
        remoteImages: REMOTE_IMAGES.get(remoteImagesMode(properties.remoteImages)),
        remoteImageRule: single === null ? undefined : (address) => REMOTE_IMAGES.get(single(address)),
        onChange: () => highlighter?.documentChanged(),
    });
    const base = documentBaseURL(properties.baseURL);
    let drawnBlocks = [];
    const render = (source) => {
        const blocks = parseMarkdown(source.length > 0 ? source : seed);
        drawnBlocks = base ? resolvingImageURLs(blocks, base) : blocks;
        body.replaceChildren(renderDocument(drawnBlocks,
            { document: doc, makeLink, makeImage, syntaxHighlighting: properties.syntaxHighlighting !== false }));
        highlighter?.documentChanged();
        // Links drawn after a disabled state was applied are not reached by it otherwise.
        syncDisabledControls(node, isViewDisabled(node));
    };
    let value = seed;
    render(value);
    // Select all and the whole-document copy, as a text view on Apple.
    attachSelectAllKey(node, { target: () => body.firstElementChild });
    attachDocumentCopy(node, { blocks: () => drawnBlocks, target: () => body.firstElementChild });
    const showsFindBar = properties.showFindBar === true;
    let barElement = null;
    // The bar is pinned to the top of the scroller (ActionUIRichText.css): a match is scrolled below it, not under it.
    highlighter = new RichTextFindHighlighter(find, body, {
        obscuredTop: () => (barElement && !barElement.hidden ? barElement.offsetHeight ?? 0 : 0),
    });
    if (showsFindBar) {
        // A disabled view takes no find keys and no input in its bar.
        const disabled = () => isViewDisabled(node);
        const bar = new RichTextFindBar(find, { document: doc, returnFocus: () => node.focus?.(), isDisabled: disabled });
        node.insertBefore(bar.element, body);
        barElement = bar.element;
        attachFindKeys(node, find, { isDisabled: disabled });
        // An Escape the find keys took (it closed the bar) closes nothing else: a popover around the document
        // stays open (PopoverPlacement.js), as one Escape closes one thing on macOS.
        node.addEventListener("keydown", (event) => {
            if (event.key === "Escape" && event.defaultPrevented) event.auiEscapeTaken = true;
        });
        syncDisabledControls(node, isViewDisabled(node));
        // The bar disables Next and Previous with no match: enabling the view again releases only what disabling it
        // took, so the bar draws its state again then.
        observeViewDisabled(node, () => bar.refresh());
    }
    dropRemovedViews();
    // Highlights are painted only when find changes, so that is when the view is seen in the document.
    const entry = { node, highlighter, wasConnected: false };
    liveViews.add(entry);
    find.subscribe(() => {
        if (node.isConnected === true) entry.wasConnected = true;
    });
    // states["search"], as on Apple (RichTextElementView.applySearch).
    let lastSearch = "";
    let lastRejected = null;
    const applySearch = (query) => {
        if (typeof query !== "string") {
            const described = String(query);
            if (described !== lastRejected) {
                lastRejected = described;
                ctx.logger.log("RichText search state must be a String; ignoring", "warning");
            }
            return;
        }
        if (query === lastSearch) return;
        lastSearch = query;
        if (query.trim().length === 0) {
            if (find.isPresented || find.query.length > 0) find.dismiss();
            return;
        }
        find.query = query;
        // Without the focus: the reader is typing in the host field that sent this.
        if (showsFindBar) find.present(false);
    };
    if (element.id > 0) {
        ctx.model.bindState(element.id, {
            getState: (key) => (key === "search" ? lastSearch : undefined),
            setState: (key, newValue) => {
                if (key === "search") applySearch(newValue);
            },
        });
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

// The views built, so the find highlights of one that left the page are taken off: they sit in page-wide
// CSS.highlights sets, and nothing tells a view it was removed. Pruned on each build, as NavigationSplitView.js prunes
// its listener: a view counts as removed once it left the document after being in it (seen there on a build or when
// its find changed, the only time it paints).
const liveViews = new Set();
function dropRemovedViews() {
    for (const view of liveViews) {
        if (view.node.isConnected === true) {
            view.wasConnected = true;
        } else if (view.wasConnected) {
            view.highlighter.disconnect();
            liveViews.delete(view);
        }
    }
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
