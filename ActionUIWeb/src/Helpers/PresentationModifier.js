// PresentationModifier.js — element-level sheet / fullScreenCover / popover.
// Web analog of the subview-carrying presentation modifiers in Apple's View.swift
// (SheetHelper.swift / PopoverHelper.swift) and ActionUIAndroid's ViewModifierHelper.
// Part of the build modifier pipeline: buildElementView calls this for every
// element, right after the baseline ModifierResolver, and it is a no-op unless the
// element declares a `sheet`, `fullScreenCover`, or `popover` subview.
//
// Each is driven by a boolean on the *carrier* element's state, the Apple contract:
//   sheet           -> "sheetVisible"
//   fullScreenCover -> "fullScreenCoverVisible"
//   popover         -> "popoverVisible"
// so a host opens/closes it with setElementState(carrierID, key, true|false). A
// Button carrier also opens its sheet/cover and toggles its popover on tap (Apple:
// Button.swift folds the toggle into its action); a non-Button popover toggles on
// its own tap too (PopoverHelper's onTapGesture), while a non-Button sheet/cover is
// host-driven only (SheetHelper adds no gesture). dismiss fires
// sheetOnDismissActionID / fullScreenCoverOnDismissActionID, and a tap that shows
// the popover fires popoverActionID, with viewID = carrier id and viewPartID 0, or
// in a template row the container's id and the row index (presentationActionTarget).
//
// Web rendering. sheet and fullScreenCover are native <dialog>s shown with
// showModal() (the same top-layer modal as Scenes/DialogHost.js, with a ::backdrop
// and Escape-to-cancel for free); popover is a shared top-layer floating panel
// (Helpers/PopoverPlacement.js) anchored to the carrier. The content subview is
// built once, up front (registering its value/state bindings into the window model
// so the value/state API reaches the modal's controls by id even before it is
// shown - the web analog of Apple allocating the content's ViewModel up front), and
// reused across show/hide.
//
// Divergences (web is a desktop target, like macOS):
//   * fullScreenCover renders as a full-viewport <dialog>, not an OS cover; like
//     macOS (where SwiftUI falls back to .sheet) it has no system back gesture, so
//     it is dismissed by Escape, the backdrop, or a host setElementState.
//   * the carrier's own decoration modifiers are not re-applied to the presented
//     content (the content is its own subtree); SwiftUI attaches the presentation
//     to the carrier but renders the content independently too.

import { HOST_ORIGIN } from "../Common/TrustPolicy.js";
import { allows } from "../Common/TrustPolicy.js";
import { makeFloatingPanel } from "./PopoverPlacement.js";
import { fromSurfaceWithin, trackPresentedSurface } from "./PresentationSurfaces.js";
// At phone width Apple presents a popover as a sheet (and the bottom-sheet theme
// rules for .sheet apply at the same 480px breakpoint).
import { isCompactWidth } from "./Modality.js";
import { syncDisabledControls, TINT_VARIABLES } from "../Common/ModifierResolver.js";

// The line spacing of a Text on a phone, set by the nearest text style (theme.css).
const TEXT_LEADING_VARIABLES = ["--aui-text-leading", "--aui-text-trim"];

// SwiftUI's arrowEdge is the edge of the carrier the arrow is at, and the popover
// opens on that side (measured on macOS 27): "top" above the carrier (the default),
// "bottom" below, "leading" before it, "trailing" after it.
const POPOVER_SIDES = { top: "above", bottom: "below", leading: "leading", trailing: "trailing" };

// The placement side (Helpers/PopoverPlacement.js) for a popoverArrowEdge value.
export function popoverSide(arrowEdge) {
    return Object.hasOwn(POPOVER_SIDES, arrowEdge) ? POPOVER_SIDES[arrowEdge] : "above";
}

// Applies any sheet/fullScreenCover/popover presentation declared on `element`.
// A no-op for the (overwhelmingly common) element with none. Returns nothing -
// the carrier `node` is returned unchanged by the caller; this only attaches
// bindings/listeners and the presented surfaces.
export function applyPresentationModifiers(node, element, properties, ctx) {
    const subs = element.subviews;
    if (!subs || (!subs.sheet && !subs.fullScreenCover && !subs.popover)) return;
    // Less-trusted content presents no sheet, cover or popover of its own over the page: none
    // is wired, so its button or state opens nothing.
    if (!allows({ capability: "presentModal" }, ctx.origin, ctx.logger)) {
        ctx.logger.log(`Not presenting a sheet, cover or popover for element ${element.id}: the trust policy refuses it`, "warning");
        return;
    }

    // Compose every presentation visibility key into one state binding that
    // delegates unknown keys to the element's own state binding (if it registered
    // one in buildView), so a carrier that also binds state is not clobbered.
    const prior = ctx.model.getStateBinding?.(element.id);
    const getters = {}; // key -> () => boolean
    const setters = {}; // key -> (value) => void

    if (subs.sheet) {
        wireDialogPresentation(node, element, subs.sheet, "sheet", "sheetVisible",
            properties.sheetOnDismissActionID, ctx, getters, setters);
    }
    if (subs.fullScreenCover) {
        wireDialogPresentation(node, element, subs.fullScreenCover, "cover", "fullScreenCoverVisible",
            properties.fullScreenCoverOnDismissActionID, ctx, getters, setters);
    }
    if (subs.popover) {
        wirePopoverPresentation(node, element, subs.popover, properties, ctx, getters, setters);
    }

    // Bind only for host-addressable carriers; the tap handlers above work without
    // an id (a Button popover with no id still toggles on tap), they just are not
    // reachable by setElementState. The binding always answers the visibility keys,
    // so no states-map seeding is needed (and none clobbers the element's own).
    if (element.id > 0) {
        ctx.model.bindState(element.id, {
            getState(key) {
                if (key in getters) return getters[key]();
                return prior?.getState(key);
            },
            setState(key, value) {
                if (key in setters) { setters[key](value); return; }
                prior?.setState(key, value);
            },
            // A row-bound Toggle in the element's `template` rows writes its cell through the element's own binding.
            setCell: prior?.setCell,
        });
    }
}

// The viewID and viewPartID a presentation's actions (popoverActionID, the on-dismiss actions) fire with:
// in a template row the container's id and the row index, as the row's actionID does, so the host can tell
// the row; elsewhere the element's own id and 0.
function presentationActionTarget(element, ctx) {
    const row = ctx.templateContext;
    return row ? [row.parentID, row.rowIndex] : [element.id, 0];
}

// SwiftUI hands a sheet or a popover the environment of the place it is attached: what the presenter's ancestors set
// (font, foregroundStyle, disabled, tint) reaches it, and the presenter's own modifiers do not, since ActionUI applies
// .sheet and .popover outside them (measured on macOS 27: under a VStack with .font(.title).disabled(true), a sheet's
// and a popover's content get the title font and isEnabled false; a sheet whose presenter itself has those modifiers
// gets neither). The surface lives in the window's overlay layer, outside those ancestors, so when it opens it takes
// the font and color the nearest of them set (a font class or an inline font, an inline color), and its content is
// disabled under a disabled ancestor. A tint is an environment value as the font is (not measured in a sheet): the
// surface takes the tint variables of the nearest tinted ancestor (ModifierResolver applyTint). That mark is a class of its own (aui-disabled-inherited), so it and the
// content's own `disabled`, which a host may change while the surface is open, never undo each other.
// What the theme gives a container is no environment and stays behind: a selected List row's white text, a Section
// header's small secondary style (measured on macOS 27: a sheet or popover from a selected row or a Section header gets
// font nil and standard background prominence). The walk stops at the box that holds the overlay layer (the window's
// container, or the page), whose style the layer inherits anyway.
export function inheritPresenterEnvironment(surface, content, carrier, host) {
    const from = carrier.parentElement;
    const fontFrom = environmentSource(from, host, (el) =>
        /(^|\s)aui-font-/.test(typeof el.className === "string" ? el.className : "") || !!el.style?.font || !!el.style?.fontFamily);
    const colorFrom = environmentSource(from, host, (el) => !!el.style?.color);
    const fontStyle = fontFrom && typeof getComputedStyle === "function" ? getComputedStyle(fontFrom) : null;
    surface.style.font = fontStyle ? fontStyle.font : "";
    // On a phone the lines of a Text are set apart by the leading of the text style it inherits (theme.css), which
    // goes with the font.
    for (const name of TEXT_LEADING_VARIABLES) {
        const value = fontStyle?.getPropertyValue?.(name)?.trim();
        if (value) surface.style.setProperty(name, value);
        else surface.style.removeProperty(name);
    }
    // The value as set (a theme variable for a named color), so it keeps following dark mode.
    surface.style.color = colorFrom ? colorFrom.style.color : "";
    const tintFrom = environmentSource(from, host, (el) => !!el.classList?.contains("aui-tinted"));
    for (const name of TINT_VARIABLES) {
        const value = tintFrom?.style.getPropertyValue(name);
        if (value) surface.style.setProperty(name, value);
        else surface.style.removeProperty(name);
    }
    surface.classList.toggle("aui-tinted", tintFrom != null);
    // Also under a sheet whose content itself inherited it (a popover opened inside it).
    const disabled = from?.closest?.(".aui-disabled, .aui-disabled-inherited") != null;
    content.classList.toggle("aui-disabled-inherited", disabled);
    syncDisabledControls(content, disabled);
    // A NavigationLink in it is outside the navigation container of its presenter, as on Apple; it was not in the page
    // when it was built, so it is checked now that it is (NavigationLink.js).
    for (const link of [content, ...(content.querySelectorAll?.(".aui-nav-link") ?? [])]) link.auiCheckNavigation?.();
}

// The nearest of `from` and its ancestors, inside the window, that `sets` accepts.
function environmentSource(from, host, sets) {
    for (let el = from; el && !el.contains?.(host); el = el.parentElement) {
        if (sets(el)) return el;
    }
    return null;
}

// sheet / fullScreenCover: a native <dialog> built from the content subview, shown
// with showModal(). `style` is "sheet" or "cover" (the CSS variant). Every way it
// closes ends in dismissed(), which fires onDismissActionID once per showing,
// matching SwiftUI's .sheet/.fullScreenCover onDismiss (fired on any transition to
// dismissed): requestClose (the backdrop, the host, a removed carrier, a closed
// window) calls it at once; Escape and any other native close reach it through the
// dialog's `close` event.
function wireDialogPresentation(node, element, contentElement, style, key, onDismissActionID, ctx, getters, setters) {
    const contentNode = ctx.build(contentElement); // built up front: registers the content's bindings
    // (Ids in a template row are the row's, not the window's.)
    if (!ctx.templateContext) ctx.model.addUnshownContent?.(node, contentNode);
    let dialog = null;
    let open = false;

    const ensureDialog = () => {
        if (dialog) return dialog;
        dialog = document.createElement("dialog");
        dialog.className = `aui-overlay aui-modal aui-modal-${style}`;
        dialog.appendChild(contentNode);
        // A click whose target is the dialog itself lands on the backdrop area.
        dialog.addEventListener("click", (event) => { if (event.target === dialog) requestClose(); });
        // Not when the dialog is open again: a browser fires `close` in a later task, after a
        // show() that may have followed requestClose at once.
        dialog.addEventListener("close", () => { if (!dialog.open) dismissed(); });
        return dialog;
    };
    // Marks the sheet dismissed and fires onDismissActionID, once per showing.
    const dismissed = () => {
        if (!open) return;
        open = false;
        if (typeof onDismissActionID === "string") {
            ctx.model.dispatchAction(onDismissActionID, ...presentationActionTarget(element, ctx), null, ctx.origin ?? HOST_ORIGIN);
        }
    };
    const show = () => {
        if (open) return;
        open = true;
        const host = ctx.model.overlayNode ?? ctx.model.rootNode ?? document.body;
        const d = ensureDialog();
        if (d.parentNode !== host) host.appendChild(d);
        inheritPresenterEnvironment(d, contentNode, node, host);
        d.showModal();
        // Closed and removed if the carrier leaves the document (PresentationSurfaces.js).
        trackPresentedSurface(ctx.model, node, d, requestClose);
    };
    // Fires the dismiss action now, not on the browser's later `close` event: when the window
    // is going away (Window.dismiss), its model no longer dispatches by then.
    const requestClose = () => { if (dialog && dialog.open) { dialog.close(); dismissed(); } };

    // Closes it without its dismiss action, for a layout switch that opens it again from the same element in the new
    // layout (ActionUIModel.switchLayout).
    (node.auiPresentations ??= []).push({
        key,
        isOpen: () => open,
        leave() {
            open = false;
            dialog.close();
            dialog.remove();
        },
    });

    getters[key] = () => open;
    setters[key] = (value) => { if (value) show(); else requestClose(); };

    // A Button carrier opens it on tap; non-Button carriers are host-driven only
    // (Apple's SheetHelper adds no gesture).
    if (element.type === "Button") node.addEventListener("click", () => show());
}

// popover: a shared top-layer floating panel (Helpers/PopoverPlacement.js) anchored
// to the carrier, with the same outside-click/Escape dismissal as Menu.
function wirePopoverPresentation(node, element, contentElement, properties, ctx, getters, setters) {
    const side = popoverSide(properties.popoverArrowEdge);
    const popoverActionID = typeof properties.popoverActionID === "string" ? properties.popoverActionID : null;

    const panel = document.createElement("div");
    panel.className = "aui-overlay aui-popover-panel";
    const contentNode = ctx.build(contentElement); // built up front: registers the content's bindings
    // (Ids in a template row are the row's, not the window's.)
    if (!ctx.templateContext) ctx.model.addUnshownContent?.(node, contentNode);
    panel.appendChild(contentNode);

    const controller = makeFloatingPanel(panel, node, {
        side,
        containmentRoots: [node],
        fallbackOpenClass: "is-open",
    });

    const show = () => {
        const host = ctx.model.overlayNode ?? ctx.model.rootNode ?? document.body;
        if (!panel.parentNode) host.appendChild(panel); // top-layer overlay
        inheritPresenterEnvironment(panel, contentNode, node, host);
        // Closed and removed if the carrier leaves the document (PresentationSurfaces.js).
        trackPresentedSurface(ctx.model, node, panel, () => controller.close());
        // Compact (phone): present as a bottom sheet, the way Apple presents a
        // popover in a compact size class. The class makes the theme override the
        // anchored placement with a bottom-sheet shape; the controller still owns
        // open/close + light-dismiss, and its placement call is simply overridden.
        panel.classList.toggle("aui-popover-sheet", isCompactWidth());
        controller.show();
    };

    (node.auiPresentations ??= []).push({
        key: "popoverVisible",
        isOpen: () => controller.open,
        leave() {
            controller.close();
            panel.remove();
        },
    });

    getters.popoverVisible = () => controller.open;
    setters.popoverVisible = (value) => { if (value) show(); else controller.close(); };

    // Tap the carrier to toggle; fire popoverActionID only on the show transition
    // (Apple fires it from the tap, not on dismiss or a host-driven open).
    node.addEventListener("click", (event) => {
        // A click in a surface at the window's root (this popover's own panel, a child's open
        // menu, when this node is the root view) is not a tap on the carrier.
        if (fromSurfaceWithin(event, node)) return;
        if (controller.open) {
            controller.close();
        } else {
            show();
            if (popoverActionID) ctx.model.dispatchAction(popoverActionID, ...presentationActionTarget(element, ctx), null, ctx.origin ?? HOST_ORIGIN);
        }
    });
}
