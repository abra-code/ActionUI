// PopoverPlacement.js — shared top-layer floating-panel placement.
// The Popover-API mechanism Menu pioneered, factored out so the element-level
// `.popover` modifier (Helpers/PresentationModifier.js) and Menu both share one
// implementation. Web analog of the placement/anchoring half of Apple's
// PopoverHelper.swift (SwiftUI does this inside `.popover`; the web has to anchor
// a top-layer element to the carrier itself).
//
// A floating panel renders in the browser top layer (the Popover API), so it
// overlays content and escapes every ancestor overflow/clip (e.g. the
// NavigationSplitView pane's overflow:scroll), the way a SwiftUI popover/menu
// escapes its window. We drive it as a "manual" popover with our own open/close
// and dismissal, NOT the declarative popovertarget invoker with auto
// light-dismiss: that keeps open/close, positioning, and dismissal uniform across
// engines (Safari's declarative-invoker and toggle-event timing diverge from
// Blink/Gecko) while still getting the top layer. When the Popover API is
// unavailable the panel degrades to a fixed, class-toggled element positioned the
// same way (no top layer, so an overflow ancestor of the host can clip it).

export const SUPPORTS_POPOVER = typeof HTMLElement !== "undefined"
    && Object.prototype.hasOwnProperty.call(HTMLElement.prototype, "popover");

const GAP = 4; // px between the anchor and the panel
const SUBMENU_GAP = 5; // px from a desktop menu row to its submenu: the padding of the menu panel and its border
const SUBMENU_LIFT = 14; // px a phone submenu sits above its row (iOS 27.2: Nav.overflow2Probe)
const CONTEXT_GAP = 16; // px between a view and its context menu on a phone (iOS 27.2: Nav.ctxProbe)

// Positions `panel` (already sized by the browser) relative to `anchor` on the
// given side of it: "below" (the default, where menus open), "above", "leading"
// (to the left, LTR) or "trailing" (to the right). A popover's arrow edge maps to
// its side in popoverSide (PresentationModifier.js). The panel flips to the
// opposite side when it would overflow and there is room, then is clamped
// on-screen - the way SwiftUI menus/popovers flip and clamp.
export function placeFloatingPanel(panel, anchor, side = "below") {
    const rect = anchor.getBoundingClientRect();
    const vw = document.documentElement.clientWidth;
    const vh = document.documentElement.clientHeight;
    const pw = panel.offsetWidth;
    const ph = panel.offsetHeight;

    let left;
    let top;
    if (side === "leading" || side === "trailing") {
        // Horizontal: beside the anchor, top edges aligned (clamped vertically).
        top = Math.max(GAP, Math.min(rect.top, vh - ph - GAP));
        if (side === "trailing") {
            left = rect.right + GAP;                               // to the right
            if (left + pw > vw - GAP && rect.left - pw - GAP >= GAP) left = rect.left - pw - GAP;
        } else {
            left = rect.left - pw - GAP;                           // to the left
            if (left < GAP && rect.right + pw + GAP <= vw - GAP) left = rect.right + GAP;
        }
        left = Math.max(GAP, Math.min(left, vw - pw - GAP));
    } else if (side === "submenu") {
        // A macOS submenu: beside the parent menu, after the row in the writing direction (before it when there is no
        // room), its first item level with the row.
        const rtl = getComputedStyle(anchor).direction === "rtl";
        const after = rtl ? rect.left - SUBMENU_GAP - pw : rect.right + SUBMENU_GAP;
        const before = rtl ? rect.right + SUBMENU_GAP : rect.left - SUBMENU_GAP - pw;
        left = after >= GAP && after + pw <= vw - GAP ? after : before;
        left = Math.max(GAP, Math.min(left, vw - pw - GAP));
        top = rect.top - (parseFloat(getComputedStyle(panel).paddingTop) || 0);
        top = Math.max(GAP, Math.min(top, vh - ph - GAP));
    } else if (side === "submenu-over") {
        // An iOS submenu: over its row, at the side the row is on (as "over"), lifted so that its header row covers the
        // row (iOS 27.2: Nav.overflow2Probe, the panel 14 above the row).
        left = rect.left + rect.width / 2 > vw / 2 ? rect.right - pw : rect.left;
        left = Math.max(GAP, Math.min(left, vw - pw - GAP));
        top = Math.max(0, Math.min(rect.top - SUBMENU_LIFT, vh - ph));
    } else if (side === "centered-below") {
        // As an iOS context menu opens: centered on the screen, 16 below the anchor, or 16 above it when there is no
        // room below, its items then listed from the bottom, the first nearest the anchor (theme.css).
        left = Math.max(GAP, (vw - pw) / 2);
        const upward = rect.bottom + CONTEXT_GAP + ph > vh && rect.top - CONTEXT_GAP - ph >= 0;
        top = upward ? rect.top - CONTEXT_GAP - ph : rect.bottom + CONTEXT_GAP;
        top = Math.max(0, Math.min(top, vh - ph));
        panel.classList.toggle("aui-panel-upward", upward);
    } else if (side === "over") {
        // Over the anchor, as an iOS menu opens: its top at the top of the anchor (its bottom at the bottom of the anchor
        // when it would run past the screen), its left edge at the left of the anchor, or its right edge at the right of
        // the anchor when the anchor is in the right half of the screen.
        left = rect.left + rect.width / 2 > vw / 2 ? rect.right - pw : rect.left;
        left = Math.max(GAP, Math.min(left, vw - pw - GAP));
        const upward = rect.top + ph > vh;
        top = upward ? rect.bottom - ph : rect.top;
        top = Math.max(0, Math.min(top, vh - ph)); // as the anchor may: a bar item sits at the top edge
        // An iOS menu that opens upward lists its items from the bottom, the first nearest the anchor (theme.css).
        panel.classList.toggle("aui-panel-upward", upward);
    } else {
        // Vertical: left edge aligned to the anchor (clamped horizontally).
        left = Math.max(GAP, Math.min(rect.left, vw - pw - GAP));
        if (side === "above") {
            top = rect.top - ph - GAP;                             // above
            if (top < GAP && rect.bottom + ph + GAP <= vh - GAP) top = rect.bottom + GAP;
        } else {
            top = rect.bottom + GAP;                               // below (default)
            if (top + ph > vh - GAP && rect.top - ph - GAP >= GAP) top = rect.top - ph - GAP;
        }
        top = Math.max(GAP, Math.min(top, vh - ph - GAP));
    }
    panel.style.left = `${left}px`;
    panel.style.top = `${top}px`;
}

// The open panels, in the order they opened. Escape closes only the last one, as Escape on macOS closes only the
// innermost menu (a Menu inside the toolbar overflow, a Menu inside a popover).
const openPanels = [];

// A press outside every open panel closes them and does nothing else, as on iOS and macOS: the control under it is not
// pressed, focused or clicked. The press is stopped below the document, its mouse events are canceled (so focus and
// text selection stay), and the click, context menu and release that follow it are stopped too; a touch hold in it
// opens no context menu (pressIsSwallowed). A press in a menu that the panel opened from (the menu under a submenu,
// the overflow menu under a Menu in it) is that menu's own and goes on as usual; a press in any other open panel (a
// popover under a context menu) is stopped as well.
const PRESS_FOLLOW_UPS = ["click", "auxclick", "contextmenu", "pointerup"];
// How long after the release a press with no click (a right press, a scroll) keeps stopping its follow-ups. The click of
// a touch tap is a separate task that can come after a zero timeout queued at pointerup (measured in Chromium).
const PRESS_RELEASE_FALLBACK_MS = 1000;

// The anchor of each open panel, to find the menus it opened from.
const panelAnchors = new WeakMap();
const MENU_PANEL_CLASSES = ["aui-menu-items", "aui-toolbar-overflow-items"];

// True when `target` is in an open menu that `panel` opened from, directly or through other menus.
function insideParentMenu(target, panel) {
    let anchor = panelAnchors.get(panel);
    while (anchor) {
        const parent = openPanels.findLast((p) => p !== panel && p.isConnected !== false && p.contains(anchor));
        if (!parent || !MENU_PANEL_CLASSES.some((cls) => parent.classList?.contains(cls))) return false;
        if (parent.contains(target)) return true;
        anchor = panelAnchors.get(parent);
    }
    return false;
}

// The press being stopped, or null. A late fallback timer of an earlier press does not end a later one.
let swallowedPress = null;
// True while a press outside the open panels is being stopped, for a touch hold (ContextMenuModifier) that starts its
// own timer from touchstart, which is not a pointer event.
export function pressIsSwallowed() {
    return swallowedPress !== null;
}

// Also for a press that closes an open swipe row (SwipeActionsModifier.js).
export function swallowPress(event) {
    if (event.auiPressTaken) return;
    event.auiPressTaken = true;
    const thisPress = {};
    swallowedPress = thisPress;
    event.preventDefault?.();
    event.stopPropagation?.();
    const stop = (e) => {
        // A click from the keyboard or from a script (detail 0) is not part of the press.
        if (e.type === "click" && e.detail === 0) return;
        e.preventDefault?.();
        e.stopPropagation?.();
        if (e.type === "click") release(); // the last event of the press
        else if (e.type === "pointerup" || e.type === "pointercancel") setTimeout(release, PRESS_RELEASE_FALLBACK_MS);
    };
    function release() {
        if (swallowedPress === thisPress) swallowedPress = null;
        for (const type of [...PRESS_FOLLOW_UPS, "pointercancel"]) document.removeEventListener(type, stop, true);
        document.removeEventListener("pointerdown", release, true);
    }
    for (const type of [...PRESS_FOLLOW_UPS, "pointercancel"]) document.addEventListener(type, stop, true);
    // A press released outside the page sends no pointerup here; the next press then ends this one.
    document.addEventListener("pointerdown", release, true);
}

// A floating-panel controller. Promotes `panel` to the top layer (or a fallback
// class), anchors it to `anchor`, keeps it placed while open (scroll/resize), and
// dismisses on an outside pointerdown (which goes no further) or Escape. The caller wires the trigger(s)
// and reads/sets visibility through the returned controller - positioning runs
// synchronously right after show (not from the async `toggle` event, whose timing
// differs in Safari). This is event-driven floating-element placement (what any
// menu/popover needs; a native <select> does the same internally), not the JS
// measure/relayout layout loop the layout engine avoids - the browser still sizes
// the panel.
//
// Options:
//   side               placement side (see placeFloatingPanel); default "below".
//   containmentRoots   nodes whose subtree counts as "inside" for outside-click
//                      dismissal (the panel itself is always inside); default [anchor].
//   fallbackOpenClass  class toggled on the panel when the Popover API is absent.
//   onAutoDismiss      called when an outside-click/Escape closes the panel (not a
//                      programmatic close()), so the caller can sync its own state.
export function makeFloatingPanel(panel, anchor, options = {}) {
    const {
        side = "below",
        containmentRoots = [anchor],
        fallbackOpenClass = "is-open",
        onAutoDismiss = null,
    } = options;

    if (SUPPORTS_POPOVER) panel.setAttribute("popover", "manual"); // top layer; we own dismissal

    // `side` may be a function, read at each placement (a Menu opens below its trigger on a desktop, over it on a phone).
    const place = () => placeFloatingPanel(panel, anchor, typeof side === "function" ? side() : side);
    let open = false;

    const isInside = (target) => panel.contains(target)
        || containmentRoots.some((root) => root && root.contains(target));
    const onPointerDown = (event) => {
        if (isInside(event.target)) return;
        if (!insideParentMenu(event.target, panel)) swallowPress(event);
        autoClose();
    };
    // A panel taken out of the page while open (its view was rebuilt) no longer counts as the last one.
    const onKeyDown = (event) => {
        if (event.key !== "Escape" || event.auiEscapeTaken) return;
        if (openPanels.findLast((p) => p.isConnected !== false) !== panel) return;
        event.auiEscapeTaken = true;
        // The key closes this panel and nothing else: a sheet or dialog under it stays open, as on macOS.
        event.preventDefault();
        autoClose();
    };

    function bindGlobal() {
        window.addEventListener("scroll", place, true); // capture: follow a scrolling ancestor
        window.addEventListener("resize", place);
        document.addEventListener("pointerdown", onPointerDown, true);
        document.addEventListener("keydown", onKeyDown);
    }
    function unbindGlobal() {
        window.removeEventListener("scroll", place, true);
        window.removeEventListener("resize", place);
        document.removeEventListener("pointerdown", onPointerDown, true);
        document.removeEventListener("keydown", onKeyDown);
    }

    function show() {
        if (open) return;
        open = true;
        openPanels.push(panel);
        panelAnchors.set(panel, anchor);
        if (SUPPORTS_POPOVER) panel.showPopover();
        else panel.classList.add(fallbackOpenClass);
        place();
        bindGlobal();
    }
    function close() {
        if (!open) return;
        open = false;
        const index = openPanels.lastIndexOf(panel);
        if (index >= 0) openPanels.splice(index, 1);
        if (SUPPORTS_POPOVER) { if (panel.matches(":popover-open")) panel.hidePopover(); }
        else panel.classList.remove(fallbackOpenClass);
        unbindGlobal();
    }
    function autoClose() {
        if (!open) return;
        close();
        if (onAutoDismiss) onAutoDismiss();
    }

    return { show, close, get open() { return open; } };
}
