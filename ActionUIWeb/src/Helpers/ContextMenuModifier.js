// ContextMenuModifier.js - the `contextMenu` View modifier.
// Web analog of Apple's `.contextMenu` (View.swift applyModifiers) and Android's
// long-press DropdownMenu (Helpers/ContextMenuHelper.kt). Applies to ANY view.
//
// Why two subview slots, not a property array:
// SwiftUI's `.contextMenu(menuItems:preview:)` is itself TWO ViewBuilders - a menu of
// action items, and an optional arbitrary "preview" card shown above the menu on a
// long-press (iOS). The preview is the only slot where free-form layout (an HStack of
// items) or a big Image renders richly. So ActionUI models it the same way: `contextMenu`
// is an ARRAY subview of real menu-item elements (Button / Divider / Section) and
// `contextMenuPreview` is an optional SINGLE arbitrary subview. Real element subtrees let
// a designer place any views, not buttons synthesized from a flat descriptor array.
//
// The menu items reuse Menu's exact interpretation (a Button -> a menu row that fires its
// actionID and dismisses); the preview subtree is rendered as-is (ctx.build) into a block
// above the items - the web stand-in for the iOS lift-and-enlarge preview.
//
// The menu is the shared top-layer floating panel the Menu pull-down uses
// (Helpers/PopoverPlacement.js, the Popover API), anchored to the element; the trigger is
// the web idiom for a context menu: the native `contextmenu` event (right-click) plus a
// long-press on touch.

import { LONG_PRESS_MS, touchPlace, watchForSecondFinger } from "./LongPress.js";
import { buildMenuChildNodes, markPhoneMenu, menuRows } from "./MenuItems.js";
import { isCompactWidth } from "./Modality.js";
import { makeFloatingPanel, pressIsSwallowed } from "./PopoverPlacement.js";
import { fromSurfaceWithin, trackPresentedSurface } from "./PresentationSurfaces.js";

// Attaches a context menu to `node` when the element declares a non-empty `contextMenu`
// subview array, otherwise a no-op. Called from ModifierResolver.applyViewModifiers, so
// any view inherits it. A `contextMenuPreview` subview (optional) renders above the items.
// `owner` is the element's node when `node` is one of several targets of its menu (each
// child's box of a framed Group): the panel and its preview are built once per owner and
// opened next to the target that asked, so the preview's ids are not mounted twice.
export function applyContextMenu(node, element, properties, ctx, owner = node) {
    const items = element.subviews?.contextMenu;
    // An Apple context menu IS its action list; a preview with no items is not one.
    if (!Array.isArray(items) || items.length === 0) return;

    let menu = owner.auiContextMenu;
    if (!menu) {
        const panel = document.createElement("div");
        panel.className = "aui-overlay aui-menu-items aui-context-menu";
        panel.setAttribute("role", "menu");
        // The controller of the target the panel last opened at; an item closes that one.
        menu = { panel, current: null };
        const dismiss = () => menu.current?.close();

        // The preview subtree (when present): an arbitrary element rendered as-is, above the
        // items. Built through the registry (ctx.build), so it is a real view, not interpreted.
        const previewElement = element.subviews?.contextMenuPreview ?? null;
        if (previewElement) {
            const preview = document.createElement("div");
            preview.className = "aui-context-menu-preview";
            preview.appendChild(ctx.build(previewElement));
            panel.appendChild(preview);
        }

        // The action items: real elements interpreted as menu rows (Button -> a row that fires
        // its actionID and dismisses, Divider, Section), reusing Menu's interpretation exactly.
        for (const item of items) {
            for (const itemNode of buildMenuChildNodes(item, ctx, dismiss)) {
                panel.appendChild(itemNode);
            }
        }

        // The panel joins the window only when it opens (showHere), as a popover's does: added
        // here, at build time, each rebuilt template row would leave one more behind.
        owner.auiContextMenu = menu;
        // The model finds the panel by this class when it removes the view (ActionUIModel.collectMountedIds). A target
        // is not always the owner: a frame box or a child box of a Group holds the listeners, the view holds the panel.
        owner.classList.add("aui-context-menu-owner");
    }

    // On a phone the menu opens as an iOS context menu: centered on the screen below the view, with the phone menu look.
    const controller = makeFloatingPanel(menu.panel, node, {
        containmentRoots: [node],
        side: () => (isCompactWidth() ? "centered-below" : "below"),
    });
    // Shows the panel at this target, closing it first where another target opened it. False when the target is gone.
    const showHere = () => {
        // A long press can outlive its target (a template row rebuilt during the hold). Opened
        // there, the panel would be added and tracked after the removal, which no sweep sees.
        if (node.isConnected === false) return false;
        if (menu.current !== controller) menu.current?.close();
        // A top-layer sibling at the window's root (escapes ancestor overflow), closed and
        // removed when this target leaves the document (PresentationSurfaces.js).
        if (!menu.panel.parentNode) (ctx.model.overlayNode ?? ctx.model.rootNode ?? document.body).appendChild(menu.panel);
        trackPresentedSurface(ctx.model, node, menu.panel, () => menu.current?.close());
        menu.current = controller;
        markPhoneMenu(menu.panel, menuRows(menu.panel));
        controller.show();
        return true;
    };

    // Suppress the host's NATIVE long-press behaviour so only our menu shows. On desktop
    // `preventDefault()` on contextmenu (below) cancels the browser menu, but iOS Safari's
    // long-press is a separate mechanism - the callout bar (Save Image / Copy / link
    // preview) and the text-selection magnifier - that contextmenu/preventDefault does not
    // cover (and older iOS does not even fire contextmenu). The CSS class kills both:
    // `-webkit-touch-callout: none` (the callout) + `user-select: none` (the selection).
    node.classList.add("aui-context-menu-host");

    // The long-press fallback timer (for browsers that do NOT fire `contextmenu` on a
    // long-press, e.g. iOS < 16.4); declared first so the contextmenu handler can cancel it.
    let press = null; // { isOpen, hasLeft, stop } while a finger is on the view
    const endPress = () => { press?.stop(); press = null; };

    // Open the menu, ending the wait of a long press. show() is idempotent, so a
    // browser that fires BOTH the timer AND `contextmenu` (modern iOS / Android) opens once
    // instead of the two paths fighting - a toggle here would close the just-opened menu.
    // Dismiss is outside-click / Escape (makeFloatingPanel), so opening need not toggle.
    const open = () => {
        press?.stop();
        const isOpen = showHere();
        if (press) press.isOpen = isOpen;
    };

    // Right-click (desktop) + long-press where the browser fires `contextmenu` (modern
    // iOS/Android): suppress the browser's own menu and open ours.
    node.addEventListener("contextmenu", (event) => {
        // A right-click in a panel at the window's root (an open menu or popover, when this
        // node is the root view) is not one on this view.
        if (fromSurfaceWithin(event, node)) return;
        // The innermost view's menu answers (as in SwiftUI); the event still bubbles to an
        // ancestor with a menu of its own, which would open too.
        if (event.auiContextMenuTaken) return;
        event.auiContextMenuTaken = true;
        event.preventDefault();
        open();
    });

    // Long-press fallback (touch): a hold of one finger opens the menu; a release, or a finger that goes away, ends it.
    node.addEventListener("touchstart", (event) => {
        endPress();
        if (event.touches?.length > 1) return; // two fingers pinch or scroll
        if (fromSurfaceWithin(event, node)) return; // a hold in an open menu or popover at the root
        if (event.auiContextMenuTaken) return; // an inner view's menu answers this hold
        if (pressIsSwallowed()) return; // the touch closed an open panel, and does nothing else
        event.auiContextMenuTaken = true;
        const timer = setTimeout(open, LONG_PRESS_MS);
        const unwatch = watchForSecondFinger(endPress);
        const stop = () => { clearTimeout(timer); unwatch(); };
        press = { isOpen: false, hasLeft: touchPlace(event), stop };
    }, { passive: true });
    node.addEventListener("touchend", (event) => {
        // Or the button or link that was held is clicked as well.
        if (press?.isOpen && event.cancelable !== false) event.preventDefault();
        endPress();
    });
    // The browser scrolls with this touch now, which can be before the finger has gone that far.
    node.addEventListener("touchcancel", endPress, { passive: true });
    // Once the menu is open the finger may go anywhere.
    node.addEventListener("touchmove", (event) => { if (press && !press.isOpen && press.hasLeft(event)) endPress(); }, { passive: true });
}
