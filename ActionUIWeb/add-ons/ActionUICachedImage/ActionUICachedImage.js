// The CachedImage element on the web: an image by URL that reserves its box before it loads, as the ActionUICachedImage
// add-on draws it on the other platforms (Add-ons/ActionUICachedImage/Schemas/CachedImage.json). A page turns it on with
// one import after ActionUI.js:
//
//     import "./actionui/add-ons/ActionUICachedImage/ActionUICachedImage.js";
//
// The browser fetches the image, decodes it off the main thread and keeps it in its own cache, so there is no image
// store here as on the other platforms. What the element adds is the box: the largest one of the image's aspect ratio
// that fits the space offered. The ratio is intrinsicSize's, else the image's own once it has loaded (remembered for the
// page, so the next element with that URL reserves the right box at once), else 4:3. A gray fill shows until the image
// is there, and stays if it cannot be loaded.
//
//   contentMode    "fill" (the default) covers the box, "fit" shows the whole image in it.
//   cornerRadius   rounds the box itself, not the frame around it (handledBaseModifiers).
//   maxPixelWidth  is checked and has no effect: a page cannot tell the browser what size to decode.
//
// Value: the URL. setElementValue loads another image; an empty value shows the url property, as on Apple. A URL that
// failed is not asked for again until another one has been set, as on Linux. Before any
// set, getElementValue returns the url property (Apple returns "", as its add-on cannot read the properties). No action
// fires. On first use the element links its stylesheet (ActionUICachedImage.css beside this file).

import { registerElement } from "../../src/ActionUIAddOn.js";

const CONTENT_MODES = new Set(["fit", "fill"]);
const DEFAULT_RATIO = 4 / 3;

// The aspect ratio of each image loaded, by URL, the newest last. Bounded: a page may show images without end. A long
// URL (a data: URL holds the whole image) is not kept, so the bound holds for memory too.
const MAX_KNOWN_RATIOS = 1000;
const MAX_KNOWN_URL_LENGTH = 2048;
const knownRatios = new Map();

function rememberRatio(url, ratio) {
    if (url.length > MAX_KNOWN_URL_LENGTH) return;
    knownRatios.delete(url);
    knownRatios.set(url, ratio);
    if (knownRatios.size > MAX_KNOWN_RATIOS) knownRatios.delete(knownRatios.keys().next().value);
}

// The stylesheet is linked once, on the first build, from the folder of this module.
let stylesheetLinked = false;

function linkStylesheet(doc) {
    if (stylesheetLinked || !doc?.head) return;
    stylesheetLinked = true;
    const link = doc.createElement("link");
    link.rel = "stylesheet";
    link.href = new URL("./ActionUICachedImage.css", import.meta.url).href;
    link.dataset.auiAddOn = "ActionUICachedImage";
    doc.head.appendChild(link);
}

const isPositive = (value) => typeof value === "number" && Number.isFinite(value) && value > 0;

function validateProperties(properties, logger) {
    const validated = { ...(properties ?? {}) };
    const expect = (key, valid, what) => {
        if (validated[key] === undefined || valid(validated[key])) return;
        logger.log(`CachedImage ${key} must be ${what}; ignoring`, "warning");
        delete validated[key];
    };
    expect("url", (v) => typeof v === "string", "a String");
    expect("intrinsicSize", (v) => isPositive(v?.width) && isPositive(v?.height), "an object with a positive width and height");
    expect("contentMode", (v) => CONTENT_MODES.has(v), "fit or fill");
    expect("maxPixelWidth", isPositive, "a positive number");
    return validated;
}

const boxOf = (node) => node.children[0];

function applyCornerRadius(node, value) {
    boxOf(node).style.borderRadius = isPositive(value) ? `${value}px` : "";
}

function buildView(element, properties, ctx) {
    linkStylesheet(document);
    const node = document.createElement("div");
    node.className = "aui-cached-image";
    const box = document.createElement("div");
    box.className = "aui-cached-image-box";
    if (properties.contentMode === "fit") box.classList.add("aui-cached-image-fit");
    node.appendChild(box);
    applyCornerRadius(node, properties.cornerRadius);

    const hint = properties.intrinsicSize;
    const hintedRatio = hint ? hint.width / hint.height : undefined;
    const reserve = (url) => {
        const ratio = hintedRatio ?? knownRatios.get(url) ?? DEFAULT_RATIO;
        node.style.setProperty("--aui-cached-image-ratio", String(ratio));
    };

    let shown = null; // the URL the box shows or loads
    let current = null; // the img loading or showing it; an earlier one, even of the same URL, is stale
    const show = (url) => {
        if (url === shown) return;
        shown = url;
        current = null;
        box.replaceChildren();
        box.classList.remove("aui-cached-image-loaded");
        reserve(url);
        if (url.length === 0) return;
        const img = document.createElement("img");
        img.alt = "";
        img.decoding = "async";
        img.hidden = true; // until it has loaded, the gray box shows
        img.addEventListener("load", () => {
            // An SVG with no size of its own reports none.
            if (img.naturalWidth > 0 && img.naturalHeight > 0) rememberRatio(url, img.naturalWidth / img.naturalHeight);
            if (current !== img) return; // the element has moved on to another image
            reserve(url);
            img.hidden = false;
            box.classList.add("aui-cached-image-loaded");
        });
        img.addEventListener("error", () => {
            if (current !== img) return;
            ctx.logger.log(`CachedImage failed to load '${url}'`, "warning");
            img.remove();
        });
        current = img;
        img.src = url;
        box.appendChild(img);
    };

    const seed = properties.url ?? "";
    let value = seed;
    show(seed);
    if (element.id > 0) {
        ctx.model.bind(element.id, {
            getValue: () => value,
            setValue: (newValue) => {
                value = typeof newValue === "string" ? newValue : "";
                show(value.length > 0 ? value : seed);
            },
        });
    }
    return node;
}

/** The construction registered for "CachedImage", exported for tests. */
export const CachedImageConstruction = Object.freeze({
    valueType: "string",
    validateProperties,
    initialValue: (element, properties) => properties.url ?? "",
    buildView,
    greedyAxes: () => [true, true],
    handledBaseModifiers: Object.freeze({ cornerRadius: applyCornerRadius }),
});

registerElement("CachedImage", CachedImageConstruction);
