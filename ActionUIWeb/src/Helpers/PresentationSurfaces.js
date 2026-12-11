// Helpers/PresentationSurfaces.js
//
// A sheet's <dialog>, a popover's panel and a context menu's panel are added to the
// window's overlay layer beside its root view, not inside their carrier (the top layer
// needs it). Removing the
// carrier - a template row the host removed or gave other data, an element removed at
// run time - would leave them behind: in the document for good, and on screen when open.
// Each shown surface is tracked here with its carrier; when the carrier leaves the
// document, the surface is closed (a sheet's close fires its on-dismiss action, as
// SwiftUI does when the presenting view goes away) and removed. A MutationObserver on
// the window's root and its overlay layer (a carrier can be in a sheet) watches while
// any surface is tracked, and stops when none is.

// Keyed by the window's root node, not the model: a dismissed Window can be presented
// again with a new root and the same model, and an observer left on the old root would
// never see the new one's changes.
const trackers = new WeakMap(); // root -> { entries: Map(surface -> { carrier, close }), layer, observer }

// Whether `node` is in the document. A browser answers with isConnected; a DOM without
// it (the tests' stub) is walked up to the window's root or its overlay layer.
function attached(node, root, layer) {
    if (typeof node.isConnected === "boolean") return node.isConnected;
    for (let n = node; n; n = n.parentNode) if (n === root || (layer && n === layer)) return true;
    return false;
}

function rootOf(model) {
    return model.rootNode ?? globalThis.document?.body ?? null;
}

// Closes and removes the surfaces whose carrier left the document. Removing one can take
// a carrier inside it out too (a popover's carrier in a sheet), so it repeats until none
// is left.
function sweep(root) {
    const tracker = trackers.get(root);
    if (!tracker) return;
    let removed = true;
    while (removed) {
        removed = false;
        for (const [surface, { carrier, close }] of tracker.entries) {
            if (attached(carrier, root, tracker.layer)) continue;
            tracker.entries.delete(surface);
            close();
            surface.remove?.();
            removed = true;
        }
    }
    if (tracker.entries.size === 0) {
        tracker.observer?.disconnect();
        trackers.delete(root);
    }
}

// Tracks `surface`, shown for `carrier`; `close` closes it (firing what a close fires).
// Call it each time the surface is shown.
export function trackPresentedSurface(model, carrier, surface, close) {
    const root = rootOf(model);
    if (!root) return;
    let tracker = trackers.get(root);
    if (!tracker) {
        tracker = { entries: new Map(), layer: model.overlayNode ?? null, observer: null };
        if (typeof MutationObserver === "function") {
            tracker.observer = new MutationObserver(() => sweep(root));
            tracker.observer.observe(root, { childList: true, subtree: true });
            if (tracker.layer) tracker.observer.observe(tracker.layer, { childList: true, subtree: true });
        }
        trackers.set(root, tracker);
    }
    tracker.entries.set(surface, { carrier, close });
}

// Whether `event` came from a surface (aui-overlay) below `node`. Surfaces go in the
// window's overlay layer beside its root view; without a Window they fall back to the
// root view, and then an open menu, popover or sheet sits inside it in the document but
// is not part of it, so its clicks, key presses, right-clicks and touches are not the
// view's.
export function fromSurfaceWithin(event, node) {
    for (let n = event.target; n && n !== node; n = n.parentNode) {
        if (n.classList?.contains("aui-overlay")) return true;
    }
    return false;
}

// Closes and removes every surface shown in the model's window: the window is going away
// (Window.dismiss), and every presenter with it. Call it before the model is disposed, so
// a sheet's on-dismiss action still reaches the host, as SwiftUI fires onDismiss when the
// presenting view goes away. A popover or menu closed here unbinds its document listeners.
// A dismiss handler can show another surface meanwhile (the next step of a flow), on a new
// tracker: that one is closed in a next round, a few rounds at most, so a handler that
// shows one on every dismiss cannot hang the page.
const CLOSE_ROUNDS = 8;
export function closePresentedSurfaces(model) {
    const root = model.rootNode;
    if (!root) return;
    for (let round = 0; round < CLOSE_ROUNDS; round++) {
        const tracker = trackers.get(root);
        if (!tracker) return;
        trackers.delete(root);
        tracker.observer?.disconnect();
        for (const [surface, { close }] of tracker.entries) {
            close();
            surface.remove?.();
        }
    }
}
