// WrapWidth.js - a Text that wraps is as wide as its longest line, as in SwiftUI.
//
// CSS makes wrapped text as wide as the room it wraps in; SwiftUI makes it as wide as its longest line, so the
// views beside it get what it leaves, and a bubble of padding and a background around it hugs its text (measured
// on macOS 27: a LabeledContent's long title leaves its content 53 wide, the web gave 50; a flexible Grid column
// beside a wrapping Text is 148, the web gave 146). CSS has no way to say that, so after each layout change this
// measures the lines of every Text that wraps and holds the Text to its longest line with a max-width. Every line
// fits at that width, so the lines break where they did.
//
// SwiftUI counts the space a line wraps at as part of the line, where a browser hangs it outside: a line that is not
// the last is a space wider (measured on macOS 27: text whose longest line is 259.4 wide in WebKit, the first of
// two, is 263 wide, a space being 3.6 at 13 points; a 22-point title's lines take a 6-point space and fill their
// 284). Text without spaces (Chinese, Japanese) wraps between characters and gets none.
//
// The first pass runs as soon as the window's view is built (a microtask: animation frames do not run in a hidden
// page), later ones at most once a frame, when the window's root view changes size, anything under it changes, or a
// row of a lazy stack or a List comes on screen or goes off it (content-visibility: auto, theme.css). It
// takes off the widths it set, reads every Text in one layout, writes the new widths, then reads the heights once
// more and takes a width off again if its Text's height changed (its lines broke differently). The style changes
// it makes itself do not start another pass. A Text that keeps a max-width of its own (a frame) is left alone.
// A borderless or plain Button's title wraps as a Text does (macOS 27: a long one in a column 150 wide is 140 wide), so
// it is measured too; a bordered Button's title stays on one line on desktop (theme.css). On a phone every Button's
// title and a Menu's wrap (iOS 27.2: a long Menu title in a column 150 wide is 134 wide), so they are measured there;
// not a Button with an icon, which keeps the width it is offered (iOS 27.2: one with a star in 150 is 150 wide).

const WRAPPING = ".aui-text, .aui-labeled-content-title, :is(.aui-button-borderless, .aui-button-plain) > .aui-button-title, "
    + ".aui-size-compact :is(.aui-button:not(.aui-button-has-icon) > .aui-button-title, .aui-menu-trigger > .aui-menu-title)";
// A Text no taller than this has one line: body text is about 16 tall on a desktop width and 22 on a phone (its line
// height, theme.css), two lines of the smallest font about 26.
const ONE_LINE_MAX = 22;

// Starts measuring the Texts under `roots` (the window's root view and its overlay layer). Returns the function that
// stops it. Does nothing where the browser lacks what it needs (the test DOM).
export function installWrapWidth(roots) {
    if (typeof requestAnimationFrame !== "function" || typeof ResizeObserver !== "function"
        || typeof MutationObserver !== "function" || typeof document.createRange !== "function") {
        return () => {};
    }
    let frame = 0;
    let stopped = false;
    const schedule = () => {
        if (frame === 0 && !stopped) frame = requestAnimationFrame(run);
    };
    const mutations = new MutationObserver(schedule);
    const run = () => {
        if (frame !== 0) cancelAnimationFrame(frame);
        frame = 0;
        if (stopped) return;
        for (const root of roots) if (root.isConnected) fitTexts(root);
        mutations.takeRecords(); // its own style changes
    };
    const resizes = new ResizeObserver(schedule);
    // "open": a DisclosureGroup (<details>) or a sheet (<dialog>) shows its content; "hidden": an AsyncImage its image.
    for (const root of roots) {
        resizes.observe(root);
        mutations.observe(root, { childList: true, subtree: true, characterData: true, attributes: true, attributeFilter: ["style", "class", "open", "hidden"] });
    }
    const fonts = document.fonts;
    fonts?.addEventListener?.("loadingdone", schedule);
    // Fired at each row, so taken in the capture phase: it does not bubble.
    for (const root of roots) root.addEventListener("contentvisibilityautostatechange", schedule, true);
    queueMicrotask(run);
    return () => {
        stopped = true;
        if (frame !== 0) cancelAnimationFrame(frame);
        frame = 0;
        resizes.disconnect();
        mutations.disconnect();
        fonts?.removeEventListener?.("loadingdone", schedule);
        for (const root of roots) root.removeEventListener("contentvisibilityautostatechange", schedule, true);
    };
}

// One pass over the Texts under `root` (exported for tests).
export function fitTexts(root) {
    // A Text the browser does not lay out (in an offscreen row of a lazy stack or a List, which theme.css gives
    // content-visibility: auto, or hidden) keeps the width it has until it is shown: measured now, it would read the
    // row's placeholder size (44 wide), and the pass that runs when its row comes on screen fits it.
    const texts = [...root.querySelectorAll(WRAPPING)].filter((text) => text.checkVisibility?.({ contentVisibilityAuto: true }) !== false);
    for (const text of texts) {
        if (text.auiWrapWidth !== undefined && text.style.maxWidth === text.auiWrapWidth) text.style.maxWidth = "";
        delete text.auiWrapWidth;
    }
    const range = document.createRange();
    // A Text held to its longest line leaves room that goes to a Text beside it sharing a row (two wrapped Buttons in
    // an HStack, theme.css), whose lines are then shorter than its box: that one is measured again, as SwiftUI offers
    // the second view what the first leaves (iOS 27.2: two long Button titles in a row 200 wide are 99 and 88.5).
    // A few rounds at most; each round only narrows Texts.
    let pending = texts;
    for (let round = 0; round < 3 && pending.length > 0; round++) {
        const fits = [];
        const skipped = [];
        for (const text of pending) {
            if (text.style.maxWidth !== "" || text.style.width !== "") continue; // its frame's, or fitted
            const box = text.getBoundingClientRect();
            if (box.height <= ONE_LINE_MAX || box.width === 0) continue;
            range.selectNodeContents(text);
            const lines = linesOf(range.getClientRects());
            if (lines.length < 2) continue;
            const style = getComputedStyle(text);
            const space = spaceWidth(text, style);
            const longest = lines.reduce((most, line, i) => Math.max(most, line.right - line.left + (i < lines.length - 1 ? space : 0)), 0);
            const edges = ["paddingLeft", "paddingRight", "borderLeftWidth", "borderRightWidth"]
                .reduce((sum, key) => sum + (parseFloat(style[key]) || 0), 0);
            // Rounded up to a pixel, so no line is a hair too long for it.
            const width = Math.ceil(longest + edges);
            if (width >= box.width) {
                skipped.push(text);
                continue;
            }
            fits.push({ text, width, height: box.height });
        }
        for (const fit of fits) {
            fit.text.style.maxWidth = `${fit.width}px`;
            fit.text.auiWrapWidth = fit.text.style.maxWidth;
        }
        let fitted = 0;
        for (const fit of fits) {
            if (Math.abs(fit.text.getBoundingClientRect().height - fit.height) > 0.5) {
                fit.text.style.maxWidth = "";
                delete fit.text.auiWrapWidth;
            } else {
                fitted += 1;
            }
        }
        pending = fitted > 0 ? skipped : [];
    }
}

// The width of a space in `text`'s font, or 0 when its text has no space. Measured on a canvas: a browser snaps the
// rect of a single character in a line to whole pixels (a 3.6-point space reads as 5), and gives none to the space a
// line wraps at. Kept per font.
const spaceWidths = new Map();
let measuring = null;
function spaceWidth(text, style) {
    if (!/\s/.test(text.textContent ?? "")) return 0;
    const font = style.font || `${style.fontStyle} ${style.fontWeight} ${style.fontSize} ${style.fontFamily}`;
    let width = spaceWidths.get(font);
    if (width === undefined) {
        measuring ??= document.createElement("canvas").getContext?.("2d") ?? null;
        if (measuring === null) return 0;
        measuring.font = font;
        width = measuring.measureText(" ").width;
        spaceWidths.set(font, width);
    }
    return width + (parseFloat(style.wordSpacing) || 0) + (parseFloat(style.letterSpacing) || 0);
}

// The lines that `rects` (a range's client rects) make up, top to bottom, each with its left and right edge.
function linesOf(rects) {
    const lines = [];
    for (const rect of rects) {
        if (rect.width === 0 && rect.height === 0) continue;
        const line = lines.find((other) => rect.top < other.bottom - 1 && rect.bottom > other.top + 1);
        if (line) {
            line.left = Math.min(line.left, rect.left);
            line.right = Math.max(line.right, rect.right);
            line.top = Math.min(line.top, rect.top);
            line.bottom = Math.max(line.bottom, rect.bottom);
        } else {
            lines.push({ left: rect.left, right: rect.right, top: rect.top, bottom: rect.bottom });
        }
    }
    return lines.sort((a, b) => a.top - b.top);
}
