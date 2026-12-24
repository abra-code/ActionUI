// Modality.js - input-modality and size-class predicates shared across views.
//
// Two Web-Platform media checks that several views branch on, factored here so
// there is one source of truth - and one place the headless test DOM can drive
// (the dom-stub's controllable matchMedia: setViewportWidth / setReducedMotion):
//   * isCompactWidth()       - the phone size class (Apple's compact horizontal
//     size class) where a popover presents as a bottom sheet, a Menu opens over
//     its button, and the layout follows iOS; the rules of the theme key on the
//     class that the container of each window carries (markSizeClass), so JS and
//     CSS agree on "compact".
//   * prefersReducedMotion() - the user asked the OS to minimize animation, so the
//     WAAPI navigation / cross-fade transitions skip their motion (the end state
//     is applied instantly) and the implicit `animation` transition is not armed.
//
// Both are feature-detected (no window / no matchMedia -> false), so a headless
// DOM defaults to the wide, motion-on path unless a test opts in. This is the
// shared owner the per-view copies (Menu, PresentationModifier, the animated
// navigation views) referred to when they noted "factor this out".

// The compact horizontal size class (iOS's), where the web lays out as on an iPhone: a window at most 480px wide, or a
// touch screen at most 480px tall (a phone on its side, which iOS also gives a compact width). A host, or a test, can
// choose the class instead (setSizeClass). Each presented window's container carries it as a class, aui-size-compact
// or aui-size-regular, which the theme's phone and desktop rules key on, so CSS and JS agree on "compact".
const COMPACT_MAX = 480;
const COMPACT_QUERY = `(max-width: ${COMPACT_MAX}px), (pointer: coarse) and (max-height: ${COMPACT_MAX}px)`;

function mediaMatches(query) {
    return typeof window !== "undefined" && typeof window.matchMedia === "function"
        && window.matchMedia(query).matches;
}

let chosen = null;            // "compact" | "regular" | null (follow the screen)
const marked = new Map();     // the containers that carry the class, each with the number of windows that marked it
const listeners = new Set();  // called when the class changes
let watched = null;           // the shared MediaQueryList
let lastCompact = null;       // the class the listeners last ran for

export function isCompactWidth() {
    if (chosen !== null) return chosen === "compact";
    return mediaMatches(COMPACT_QUERY);
}

// Chooses the size class for every window ("compact" or "regular"), or null to follow the screen again. Marked
// containers and the listeners follow at once.
export function setSizeClass(sizeClass) {
    chosen = sizeClass === "compact" || sizeClass === "regular" ? sizeClass : null;
    refresh();
}

function applyClass(node, compact) {
    node.classList?.toggle("aui-size-compact", compact);
    node.classList?.toggle("aui-size-regular", !compact);
    // The same for the documents of RichText (richtext.css), which would follow the screen and not a class the host chose.
    node.classList?.toggle("rt-size-compact", compact);
    node.classList?.toggle("rt-size-regular", !compact);
}

function watch() {
    if (watched || typeof window === "undefined" || typeof window.matchMedia !== "function") return;
    watched = window.matchMedia(COMPACT_QUERY);
    watched.addEventListener?.("change", refresh);
    lastCompact ??= isCompactWidth();
}

function refresh() {
    const compact = isCompactWidth();
    for (const node of marked.keys()) applyClass(node, compact);
    if (compact === lastCompact) return;
    lastCompact = compact;
    for (const listener of listeners) listener();
}

// Puts the size class on `node` (a window's container) and keeps it current; unmarkSizeClass takes it off again once
// every window that marked the node has unmarked it (a host may present a window into the container of one it closes
// after). Marking leaves lastCompact alone: a screen change whose event is still queued (media query changes are
// reported after a resize event's handlers run) still runs the listeners.
export function markSizeClass(node) {
    if (!node) return;
    marked.set(node, (marked.get(node) ?? 0) + 1);
    applyClass(node, isCompactWidth());
    watch();
}

export function unmarkSizeClass(node) {
    const count = node ? marked.get(node) : undefined;
    if (count === undefined) return;
    if (count > 1) {
        marked.set(node, count - 1);
        return;
    }
    marked.delete(node);
    node.classList?.remove("aui-size-compact", "aui-size-regular", "rt-size-compact", "rt-size-regular");
}

// Calls `listener` whenever the size class changes (the screen crosses the compact width, or a host chooses a class).
// Returns a function that stops the calls (for a view that is torn down).
export function onCompactWidthChange(listener) {
    listeners.add(listener);
    watch();
    return () => listeners.delete(listener);
}

export function prefersReducedMotion() {
    return mediaMatches("(prefers-reduced-motion: reduce)");
}
