// ActionUI.js — public API: Application and Window.
// Deliberately mirrors ActionUINodeJS/index.js (and stays shimmable to the
// window.ActionUI shape from ActionUIWebKitJSBridge.js).
//
//   import { Application, Window } from "./src/ActionUI.js";
//   const app = new Application({ name: "Demo" });
//   const win = await Window.fromURL("ui.json");
//   app.presentWindow(win, document.getElementById("root"));
//   app.action("save", (ctx) => { ... });
//   // no app.run() — the browser event loop is already running

import { ActionUIElement } from "./Common/ActionUIElement.js";
import { ActionUIModel } from "./Common/ActionUIModel.js";
import { buildElementView } from "./Common/ActionUIRegistry.js";
import { ConsoleLogger } from "./Common/ConsoleLogger.js";
import { withValidFrame } from "./Common/FrameValidity.js";
import { PlatformFilter } from "./Common/PlatformFilter.js";
import { InsertPosition, collectElementIds } from "./Common/ActionUIInsertion.js";
import { presentDialog, dismissActiveDialog } from "./Scenes/DialogHost.js";
import { presentModal, dismissActiveModal, ModalStyle } from "./Scenes/ModalHost.js";
import { presentToast, dismissActiveToast } from "./Scenes/ToastHost.js";
import { parseMenuBar, buildAppShell } from "./Scenes/MenuBar.js";
import { installLifecycleHooks } from "./Helpers/LifecycleHooks.js";
import { closePresentedSurfaces } from "./Helpers/PresentationSurfaces.js";
import { pressIsSwallowed } from "./Helpers/PopoverPlacement.js";
import { installWrapWidth } from "./Helpers/WrapWidth.js";
import { showHelpOfDisabledViews } from "./Helpers/DisabledHelp.js";
import { markSizeClass, unmarkSizeClass, setSizeClass } from "./Helpers/Modality.js";
import { HOST_ORIGIN, resolvedOrigin, setTrustPolicy, DefaultTrustPolicy, TRUSTED, LESS_TRUSTED } from "./Common/TrustPolicy.js";
import { configure, getConfiguration, ConfigurationError, fixConfiguration } from "./Common/Configuration.js";
import { fetchWithTimeLimit, jsonRefusal, readJSONText } from "./Helpers/JSONLimits.js";
import { resolvingRelativePaths } from "./Helpers/RelativePaths.js";
import { parseLenientJSON } from "./Helpers/LenientJSON.js";

// Register all built-in view types (side-effect imports).
import "./Views/VStack.js";
import "./Views/HStack.js";
import "./Views/SplitView.js";
import "./Views/ZStack.js";
import "./Views/GeometryReader.js";
import "./Views/AdaptiveView.js";
import "./Views/Spacer.js";
import "./Views/Divider.js";
import "./Views/Text.js";
import "./Views/Button.js";
import "./Views/TextField.js";
import "./Views/Toggle.js";
import "./Views/Image.js";
import "./Views/AsyncImage.js";
import "./Views/VideoPlayer.js";
import "./Views/WebView.js";
import "./Views/Canvas.js";
// Map's dependency-free default provider (an OSM embed + native-maps handoff). It
// registers "Map"; importing a richer provider module (providers/map-maplibre.js)
// after this overrides it (last registration wins) — the pluggable-provider model.
import "./Views/MapEmbed.js";
import "./Views/Label.js";
import "./Views/Slider.js";
import "./Views/Stepper.js";
import "./Views/SecureField.js";
import "./Views/Picker.js";
import "./Views/ProgressView.js";
import "./Views/DatePicker.js";
import "./Views/ColorPicker.js";
import "./Views/ControlGroup.js";
import "./Views/ScrollView.js";
import "./Views/ScrollViewReader.js";
import "./Views/LazyVStack.js";
import "./Views/LazyHStack.js";
import "./Views/Grid.js";
import "./Views/LazyVGrid.js";
import "./Views/LazyHGrid.js";
import "./Views/Form.js";
import "./Views/Section.js";
import "./Views/GroupBox.js";
import "./Views/LabeledContent.js";
import "./Views/DisclosureGroup.js";
import "./Views/TextEditor.js";
import "./Views/Gauge.js";
import "./Views/Rectangle.js";
import "./Views/RoundedRectangle.js";
import "./Views/Capsule.js";
import "./Views/Circle.js";
import "./Views/Ellipse.js";
import "./Views/Color.js";
import "./Views/Tab.js";
import "./Views/TabView.js";
import "./Views/Menu.js";
import "./Views/List.js";
import "./Views/Table.js";
import "./Views/NavigationSplitView.js";
import "./Views/NavigationLink.js";
import "./Views/NavigationStack.js";
import "./Views/LoadableView.js";
// Group-A batch (low effort, no new architecture): the structural/utility
// passthroughs and the external-content elements.
import "./Views/Group.js";
import "./Views/EmptyView.js";
import "./Views/Link.js";
import "./Views/ShareLink.js";
import "./Views/ContentUnavailableView.js";
import "./Views/Chart.js";

// Re-export so hosts can `import { Window, InsertPosition, ModalStyle } from
// ".../ActionUI.js"` (mirrors the Node.js adapter exposing these alongside Window).
export { InsertPosition, ModalStyle, setTrustPolicy, DefaultTrustPolicy, TRUSTED, LESS_TRUSTED };
export { configure, getConfiguration, ConfigurationError };
// The size class every window lays out for: "compact" (as on an iPhone), "regular" (as on a Mac), or null to follow the
// screen (compact at most 480px wide, or on a touch screen at most 480px tall).
export { setSizeClass };

// An ideal size on the window's root view is the size the window takes where it sizes itself, as a macOS window opens at
// it. On a phone the screen is the window and gives the root view its size, as on iOS, where an ideal size applies only
// to a window that sizes itself. So the root view takes the ideal size through a variable the size class reads
// (theme.css, window host) instead of the fixed inline size the frame sets. `frame` is the frame as the build applied it
// (FrameValidity), so a size pinned by an equal minimum and maximum has no ideal and stays fixed, as a fixed size does.
const WINDOW_IDEAL_AXES = [
    { ideal: "idealWidth", property: "width", variable: "--aui-window-ideal-w", className: "aui-window-ideal-w" },
    { ideal: "idealHeight", property: "height", variable: "--aui-window-ideal-h", className: "aui-window-ideal-h" },
];

function markWindowIdealSize(node, frame) {
    if (!frame || typeof frame !== "object") return;
    for (const axis of WINDOW_IDEAL_AXES) {
        const ideal = frame[axis.ideal];
        if (typeof ideal !== "number") continue;
        // Only where the frame set it on this node: a root view whose frame sits inside a wrapper keeps its size.
        if (node.style.getPropertyValue(axis.property) !== `${ideal}px`) continue;
        node.style.removeProperty(axis.property);
        node.style.setProperty(axis.variable, `${ideal}px`);
        node.classList.add(axis.className);
    }
}

// Mobile Safari applies :active to a touched element only when a touch listener runs in the page, so the press look of a
// Button or Stepper (theme.css) shows on a phone. The passive touch listeners on the document, added once, also follow
// a held touch (below), and the same document passes on row clicks (below).
const documentsListeningForTouches = new WeakSet();

function listenForTouches(doc) {
    if (!doc?.addEventListener || documentsListeningForTouches.has(doc)) return;
    documentsListeningForTouches.add(doc);
    doc.addEventListener("touchstart", followHeldTouch, { passive: true });
    doc.addEventListener("touchmove", followHeldTouch, { passive: true });
    doc.addEventListener("touchend", followHeldTouch, { passive: true });
    doc.addEventListener("touchcancel", followHeldTouch, { passive: true });
    doc.addEventListener("scroll", followHeldTouch, { capture: true, passive: true }); // any scroll in the page
    doc.addEventListener("click", followClick, true);
}

function followClick(event) {
    if (noteClickAfterHeldTouch(event)) return;
    passRowClickToControl(event);
}

// On iOS a Button runs its action when a touch held on it is let go there, however long it was held. Mobile Safari sends
// no click after a touch held about 1.5 s or longer (measured on iOS 27.2), so a long press ran nothing and seemed to
// have no effect. When a touch that started on a button ends on it without moving, and no click follows within a short
// wait, the button gets the click. The same for a tap on a row whose control does not get the click (see
// passRowClickToControl). Left alone: a touch that moved (a scroll), one that closed an open menu or popover
// (pressIsSwallowed), a view with a context menu (a long press opens it), and a Stepper half (iOS repeats it while held).
// Also left alone: a touch that stops a scroll still moving (Safari sends no click for it, and iOS does not press the
// button under it) and a touch during which something scrolled. A click of the browser that comes after the wait, on a
// slow device or a page that waits for a double tap, is stopped, so the button does not run twice.
const HELD_TOUCH_SLOP = 10;        // pixels a touch may move and still be a press
const HELD_TOUCH_CLICK_WAIT = 350; // milliseconds to wait for the click of the browser before sending one
const HELD_TOUCH_SCROLL_QUIET = 100; // milliseconds after a scroll before a touch counts as a press
const HELD_TOUCH_LATE_CLICK = 1000;  // milliseconds after a sent click that a late click of the browser is stopped
let heldTouch = null;   // the touch being followed: { control, x, y, time }
let pendingHeld = null; // a touch let go on its control, waiting for its click: { control }
let heldClicked = null; // a control clicked after a touch, until a late click of the browser: { control, until }
let lastScrollTime = -Infinity;

function heldTouchControl(node) {
    const control = node?.closest?.("button");
    if (!control || control.disabled || control.classList.contains("aui-stepper-button")) return null;
    if (control.closest(".aui-context-menu-host") !== null) return null;
    // A touch on an open swipe row closes it and does nothing else (SwipeActionsModifier.js).
    if (control.closest(".aui-swipe-open") !== null) return null;
    return control.closest(".aui-window, .aui-window-overlays") !== null ? control : null;
}

export function followHeldTouch(event) {
    if (event.type === "scroll") {
        lastScrollTime = Date.now();
        return;
    }
    const touch = event.changedTouches?.[0] ?? event.touches?.[0];
    if (event.type === "touchstart") {
        heldTouch = null;
        heldClicked = null; // a click from here on is the one of this touch
        if ((event.touches?.length ?? 1) !== 1 || !touch || pressIsSwallowed()) return;
        if (Date.now() - lastScrollTime < HELD_TOUCH_SCROLL_QUIET) return;
        // A touch on the empty part of a row can land on the row itself rather than on the touch layer of its control,
        // and Safari then sends no click at all: the control at the point is the one touched.
        const doc = event.target?.ownerDocument ?? (typeof document === "undefined" ? undefined : document);
        const control = heldTouchControl(event.target)
            ?? heldTouchControl(rowControlAt(doc?.elementFromPoint?.(touch.clientX, touch.clientY))?.control);
        if (control) heldTouch = { control, x: touch.clientX, y: touch.clientY, time: Date.now() };
        return;
    }
    const held = heldTouch;
    if (!held) return;
    if (event.type === "touchmove") {
        if (!touch || Math.hypot(touch.clientX - held.x, touch.clientY - held.y) > HELD_TOUCH_SLOP) heldTouch = null;
        return;
    }
    heldTouch = null;
    if (event.type !== "touchend" || !touch || pressIsSwallowed()) return;
    if (event.defaultPrevented) return; // the view has taken the touch, as for a long press that opened its menu
    // A swipe row that this touch dragged, closed, or that it pressed to close another open row (SwipeActionsModifier.js).
    if (held.control.closest?.(".aui-swipe-dragged")) return;
    if (Math.hypot(touch.clientX - held.x, touch.clientY - held.y) > HELD_TOUCH_SLOP) return;
    if (lastScrollTime >= held.time) return; // something scrolled under the touch
    const pending = { control: held.control };
    pendingHeld = pending;
    setTimeout(() => {
        if (pendingHeld !== pending) return; // its click came, or a later touch took over
        pendingHeld = null;
        const control = pending.control;
        if (control.isConnected === false || control.disabled) return;
        control.click();
        heldClicked = { control, until: Date.now() + HELD_TOUCH_LATE_CLICK };
    }, HELD_TOUCH_CLICK_WAIT);
}

// The click of the browser after the touch (on the button, or on the row under its touch layer) ends the wait. One that
// comes after the wait, when the button was already clicked, is stopped: the return is true, and the click goes no
// further.
// A click from the keyboard, from assistive technology or from element.click() (detail 0) is never stopped.
export function noteClickAfterHeldTouch(event) {
    const target = event.target;
    if (!target?.contains) return false;
    const onControl = (control) => target.contains(control) || control.contains(target);
    const clicked = heldClicked;
    if (clicked && event.detail !== 0 && onControl(clicked.control)) {
        heldClicked = null;
        if (Date.now() <= clicked.until) {
            event.stopPropagation?.();
            event.preventDefault?.();
            return true;
        }
    }
    // Any click of the browser in the wait is the one of the touch, even where Safari aimed it elsewhere (its touch
    // target adjustment): the touch then did something, and the button gets no second click. A click from a script or
    // the keyboard (detail 0) ends it only on the button or its row.
    const pending = pendingHeld;
    if (pending && (event.detail !== 0 || onControl(pending.control))) pendingHeld = null;
    return false;
}

// On a phone a List or Form row that is a NavigationLink, or a Button with no style or an automatic one, responds to a
// tap anywhere in the row, as on iOS. An empty layer of the control spans the row (theme.css), so a touch there presses
// it, but Mobile Safari sends the click after the tap to the element under the layer, the row or the Form: this passes
// that click on to the control. The point resolves to the control (the layer is part of it). The control comes with the
// List row or the Form it spans.
// A List row with swipe actions has no such layer (its swipe row clips it to the content): a point on the row itself, on
// its swipe row or on the swipe content beside the control resolves to the control when it is the only view of the
// content. Not while the row is open (its actions showing) or right after a drag, whose click belongs to the swipe.
function rowControlAt(node) {
    const control = node?.closest?.("button") ?? swipeRowControlAt(node);
    if (!control || control.disabled) return null;
    const classes = control.classList;
    const plain = classes.contains("aui-nav-link")
        || (classes.contains("aui-button") && (classes.contains("aui-button-default") || classes.contains("aui-button-automatic")));
    if (!plain) return null;
    const parent = control.parentNode;
    const holder = parent?.classList?.contains("aui-list-row") ? parent
        : parent?.classList?.contains("aui-swipe-content") ? restingSwipeRow(parent)
        : classes.contains("aui-form-row") ? control.closest(".aui-form") : null;
    return holder && control.closest(".aui-size-compact") !== null ? { control, holder } : null;
}

function swipeRowControlAt(node) {
    const row = node?.closest?.(".aui-list-row");
    const wrapper = row ? [...row.children].find((child) => child.classList?.contains("aui-swipe-row")) : undefined;
    const content = wrapper ? [...wrapper.children].find((child) => child.classList?.contains("aui-swipe-content")) : undefined;
    if (!content || (node !== row && node !== wrapper && node !== content)) return null;
    const only = content.children.length === 1 ? content.children[0] : null;
    return only?.tagName === "BUTTON" ? only : null;
}

// The List row of a swipe content that holds its control alone and is at rest. Also checked when the point is on the
// control itself: a mouse drag that started on it sends its click to the swipe content, with the control under the point.
function restingSwipeRow(content) {
    const wrapper = content.parentNode;
    const row = wrapper?.parentNode;
    if (!wrapper?.classList?.contains("aui-swipe-row") || !row?.classList?.contains("aui-list-row")) return null;
    if (content.children.length !== 1) return null;
    return wrapper.classList.contains("aui-swipe-dragged") || wrapper.classList.contains("aui-swipe-open") ? null : row;
}

export function passRowClickToControl(event) {
    const target = event.target;
    // A click from the keyboard, from assistive technology or from element.click() has detail 0 and no tapped point
    // (0, 0 for a script). A tap that closed an open menu or popover does nothing else: its click is stopped next.
    if (event.detail === 0 || pressIsSwallowed()) return;
    if (!target?.closest || target.closest("button, a, input, textarea, select") !== null) return;
    const doc = target.ownerDocument ?? (typeof document === "undefined" ? undefined : document);
    const hit = rowControlAt(doc?.elementFromPoint?.(event.clientX, event.clientY));
    // The click is on what lies under the layer: the row or the Form around the control, not a view taken out of the
    // page by the press (a closed panel) or the page around the row.
    if (!hit || !hit.holder.contains(target) || !target.contains(hit.control)) return;
    const control = hit.control;
    event.stopPropagation();
    event.preventDefault();
    control.click();
}

// A UUID for the window/element key space. `crypto.randomUUID()` is the ideal source,
// but it is SECURE-CONTEXT-ONLY: it is `undefined` on a plain-http origin that is not
// localhost (e.g. the Android emulator's `http://10.0.2.2`, or a LAN IP), so calling it
// there throws and blanks the app. Fall back to a v4 UUID from `crypto.getRandomValues`
// (which IS available in insecure contexts) and finally `Math.random`. This id is an
// internal key, not a security token, so non-cryptographic randomness is acceptable.
function generateUUID() {
    if (typeof crypto !== "undefined" && typeof crypto.randomUUID === "function") {
        return crypto.randomUUID();
    }
    const bytes = new Uint8Array(16);
    if (typeof crypto !== "undefined" && typeof crypto.getRandomValues === "function") {
        crypto.getRandomValues(bytes);
    } else {
        for (let i = 0; i < bytes.length; i++) bytes[i] = Math.floor(Math.random() * 256);
    }
    bytes[6] = (bytes[6] & 0x0f) | 0x40; // version 4
    bytes[8] = (bytes[8] & 0x3f) | 0x80; // variant 10xx
    const hex = Array.from(bytes, (b) => b.toString(16).padStart(2, "0"));
    return `${hex.slice(0, 4).join("")}-${hex.slice(4, 6).join("")}-${hex.slice(6, 8).join("")}-${hex.slice(8, 10).join("")}-${hex.slice(10, 16).join("")}`;
}

export class ActionContext {
    constructor(actionID, windowUUID, viewID, viewPartID, context) {
        this.actionID = actionID;
        this.windowUUID = windowUUID;
        this.viewID = viewID;
        this.viewPartID = viewPartID;
        this.context = context; // element-specific payload (e.g. button title) or null
    }
}

export class Window {
    constructor(rootElement, uuid, logger, origin = HOST_ORIGIN) {
        this.uuid = uuid ?? generateUUID();
        this.logger = logger ?? new ConsoleLogger();
        this.rootElement = rootElement;
        // Where the window's own JSON came from: the host's (fromJSON), or as a
        // LoadableView's source is classified (fromURL).
        this.origin = origin;
        // The configuration is fixed from the first window on (Common/Configuration.js).
        fixConfiguration();
        this.model = new ActionUIModel(this.uuid, this.logger);
        this.rootNode = null; // built on present()
        this.overlayNode = null; // beside it: where its sheets, popovers, menus, alerts and toasts go
    }

    // `logger` is optional: a host (e.g. the demo's diagnostics panel) can pass
    // its own ActionUILogger to capture parse + runtime messages; it defaults to
    // a ConsoleLogger. The same instance is used for parsing and handed to the
    // Window, so every message flows through one sink.
    static fromJSON(json, uuid, logger = new ConsoleLogger(), origin = HOST_ORIGIN) {
        return Window.#fromDescription(json, uuid, logger, origin, null);
    }

    // `address`, when the JSON is a file's: where it came from, which its relative paths start
    // from (Helpers/RelativePaths.js); else null.
    static #fromDescription(json, uuid, logger, origin, address) {
        let raw;
        if (typeof json === "string") {
            const refusal = jsonRefusal(json);
            if (refusal !== null) {
                logger.log(`Not loading the window's description: ${refusal}`, "error");
                throw new Error("ActionUI: failed to parse window JSON");
            }
            try {
                raw = parseLenientJSON(json);
            } catch (error) {
                logger.log(`Invalid JSON: ${error.message}`, "error");
                throw new Error("ActionUI: failed to parse window JSON");
            }
        } else {
            raw = json;
        }
        // Resolve `<key>:<platform>` overrides for the web runtime (e.g.
        // "font:web") before building the tree, dropping other platforms' keys.
        const filtered = PlatformFilter.WEB.withLogger(logger).filter(raw);
        const normalized = address === null ? filtered : resolvingRelativePaths(filtered, address);
        const root = ActionUIElement.fromObject(normalized, logger);
        if (!root) throw new Error("ActionUI: failed to parse window JSON");
        return new Window(root, uuid, logger, origin);
    }

    // The ActionUI JSON at `url` (read up to the configuration's size limit), its origin classified
    // as a LoadableView's source is: from the page's origin it is a resource, from a trusted origin
    // trusted, from another origin less trusted (unless the trust policy says otherwise). Relative
    // file paths in a file of the page's server start from its folder.
    static async fromURL(url, uuid, logger) {
        const response = await fetchWithTimeLimit(url);
        if (!response.ok) throw new Error(`ActionUI: failed to load ${url}: ${response.status}`);
        // Judged by where it finally came from (after redirects), resolved against the page.
        const origin = resolvedOrigin({ kind: "remote", fetchURL: url }, null, null, logger ?? null, response.url || null) ?? HOST_ORIGIN;
        return Window.#fromDescription(await readJSONText(response), uuid, logger ?? new ConsoleLogger(), origin, response.url || url);
    }

    // Where element viewID's content came from ({ source, path or url, trust, parentID }), or
    // null when the window has no such element. An action handler can ask this before acting
    // on what less-trusted content sent.
    getElementOrigin(viewID) {
        return this.model.getElementOrigin(viewID);
    }

    present(container) {
        const ctx = {
            model: this.model,
            windowUUID: this.uuid,
            logger: this.logger,
            origin: this.origin,
        };
        ctx.build = (element) => buildElementView(element, ctx);
        // Every id of the window's JSON is the window's from the start, also those of
        // elements built later (a destination, a sheet), so loaded content cannot take one first.
        for (const id of collectElementIds(this.rootElement)) this.model.origins.set(id, this.origin);
        this.rootNode = ctx.build(this.rootElement);
        this.rootNode.classList.add("aui-window");
        // The frame as the build applied it (a negative size 0, equal bounds pinned), not as the JSON wrote it.
        markWindowIdealSize(this.rootNode, withValidFrame(this.rootElement.properties, { log() {} }, this.rootElement)?.frame);
        // Sheets, popovers, context menus, alerts and toasts float above the window, so they go in a layer beside its
        // root view, not in it: inside a root Form or stack they were taken for its rows or children.
        this.overlayNode = document.createElement("div");
        this.overlayNode.className = "aui-window-overlays aui-overlay";
        const doc = container.ownerDocument ?? (typeof document === "undefined" ? undefined : document);
        listenForTouches(doc);
        showHelpOfDisabledViews(doc);
        // Hand the render context to the model so the insertion API can render
        // inserted subtrees and query the live tree by id. What the host adds itself
        // (insertElement, insertRow, presentModal) is the host's, whatever the window's
        // JSON is.
        const hostCtx = { ...ctx, origin: HOST_ORIGIN };
        // An inserted element is placed in a container of the given type, and learns what its siblings learned from the
        // views above them (inForm, formRows, labelsHidden: ActionUIModel.insertElement, InsertionHelper).
        hostCtx.build = (element, parentType, environment) =>
            buildElementView(element, parentType === undefined && environment === undefined ? hostCtx : { ...hostCtx, ...environment, parentType });
        this.model.setRenderContext(this.rootNode, hostCtx.build, this.rootElement.id, this.overlayNode);
        container.replaceChildren(this.rootNode, this.overlayNode);
        // The size class (aui-size-compact or aui-size-regular) on the node holding both the root view and its overlays.
        // Presented again, the window leaves the class on no container it was in before.
        for (const node of this._sizeClassNodes ?? []) unmarkSizeClass(node);
        this._sizeClassNodes = [container];
        markSizeClass(container);
        // Page-lifecycle action hooks declared on the root of the window's JSON
        // (onForeground/onBackground/onTerminateActionID:web). Re-installed on each
        // present(); the prior cleanup removes any stale listeners first.
        this._lifecycleCleanup?.();
        this._lifecycleCleanup = installLifecycleHooks(this.rootElement.properties, this.model, this.logger, this.origin);
        // A Text that wraps is as wide as its longest line, as in SwiftUI (WrapWidth.js).
        this._wrapWidthCleanup?.();
        this._wrapWidthCleanup = installWrapWidth([this.rootNode, this.overlayNode]);
        return this;
    }

    // Tears the window down: closes its open sheets, popovers and context menus, runs the
    // page-lifecycle cleanup, unmounts the root node, and disposes the model (drops every
    // binding/state/value/override + the render context). The window can be re-presented
    // afterwards with present(). Idempotent. Application.closeWindow calls this and also
    // drops the registry entry; a host that presented a window directly (no Application)
    // can call it itself.
    dismiss() {
        // First, while the model still dispatches: an open sheet fires its dismiss action.
        closePresentedSurfaces(this.model);
        this._lifecycleCleanup?.();
        this._lifecycleCleanup = null;
        this._wrapWidthCleanup?.();
        this._wrapWidthCleanup = null;
        this.rootNode?.remove();
        this.rootNode = null;
        this.overlayNode?.remove();
        this.overlayNode = null;
        for (const node of this._sizeClassNodes ?? []) unmarkSizeClass(node);
        this._sizeClassNodes = [];
        this.model.dispose();
        return this;
    }

    // Value bridge — same names as the Node.js adapter.
    getValue(viewID, viewPartID = 0)        { return this.model.getElementValue(viewID, viewPartID); }
    setValue(viewID, viewPartID = 0, value) { this.model.setElementValue(viewID, viewPartID, value); }

    getString(viewID, viewPartID = 0) { return String(this.getValue(viewID, viewPartID) ?? ""); }
    getBool(viewID, viewPartID = 0)   { return Boolean(this.getValue(viewID, viewPartID)); }
    getInt(viewID, viewPartID = 0)    { return Math.trunc(Number(this.getValue(viewID, viewPartID)) || 0); }
    getDouble(viewID, viewPartID = 0) { return Number(this.getValue(viewID, viewPartID)) || 0; }

    setString(viewID, viewPartID = 0, value) { this.setValue(viewID, viewPartID, String(value)); }
    setBool(viewID, viewPartID = 0, value)   { this.setValue(viewID, viewPartID, Boolean(value)); }
    setInt(viewID, viewPartID = 0, value)    { this.setValue(viewID, viewPartID, Math.trunc(value)); }
    setDouble(viewID, viewPartID = 0, value) { this.setValue(viewID, viewPartID, Number(value)); }

    // Appends text to a String value (TextEditor, TextField, SecureField), as a setString of
    // the whole would, firing no actionID. Returns false for a non-text or unknown element.
    appendElementText(viewID, text) { return this.model.appendElementText(viewID, text); }

    // State bridge — named per-element states (e.g. DisclosureGroup's
    // "isExpanded"), same names as the Node.js adapter. The string-transport
    // variants (getStateString/setStateFromString) are a C-bridge concern and
    // have no web counterpart; values here are already JS values.
    getState(viewID, key)        { return this.model.getElementState(viewID, key); }
    setState(viewID, key, value) { this.model.setElementState(viewID, key, value); }

    // Property bridge — runtime mutation of a visual View property (same name as
    // the Swift/Kotlin setElementProperty). Web has no reactive re-render, so this
    // mutates the live node directly; it covers the host-driven visual properties
    // (opacity, hidden, cornerRadius, foregroundStyle, tint, background, disabled,
    // help). See ActionUIModel.setElementProperty / ModifierResolver.applyElementProperty.
    setElementProperty(viewID, propertyName, value) {
        this.model.setElementProperty(viewID, propertyName, value);
    }

    // Rows bridge — the data backing collection elements (Table now; List's
    // itemType/template modes next). Rows live in the `content` state as a
    // [[String]] (the Apple states["content"] contract), so these are sugar over
    // the state bridge: a bound element (e.g. Table) re-renders on set/append/clear.
    getElementRows(viewID) {
        const rows = this.model.getElementState(viewID, "content");
        return Array.isArray(rows) ? rows : [];
    }
    setElementRows(viewID, rows)    { this.model.setElementState(viewID, "content", normalizeRows(rows)); }
    appendElementRows(viewID, rows) { this.setElementRows(viewID, this.getElementRows(viewID).concat(normalizeRows(rows))); }
    clearElementRows(viewID)        { this.setElementRows(viewID, []); }
    getElementColumnCount(viewID) {
        return this.getElementRows(viewID).reduce((max, row) => Math.max(max, Array.isArray(row) ? row.length : 0), 0);
    }

    // Selection bridge — programmatic row selection for Table and the data-driven
    // List modes, shimmable to the window.ActionUI shape (ActionUIWebKitJSBridge.js).
    // Selection is silent: like Apple, it does NOT fire the element's actionID, so
    // the host updates any status UI itself. selectElementRow takes a 0-based index
    // (out of range clears the selection) and returns the selected row's column
    // values, or null. selectElementRowWithContent selects the first row whose column
    // equals text (exact, case-sensitive); column is 0-based, -1 (default) matches
    // any column; it returns the 0-based matched index, or -1. clearElementSelection
    // deselects. Read the selection back with getString(viewID).
    selectElementRow(viewID, index) { return this.model.selectElementRow(viewID, index); }
    selectElementRowWithContent(viewID, text, column = -1) {
        return this.model.selectElementRowWithContent(viewID, text, column);
    }
    clearElementSelection(viewID) { this.model.clearElementSelection(viewID); }

    // Structural mutations — same names/signature as the Node.js adapter's Window.
    // `element`/`cells` accept a JS object/array or a JSON string; `container` may
    // be null to auto-derive the unique container of the right shape; `position`
    // is an InsertPosition (default APPEND), `positionParam` the index (AT) or
    // sibling viewID (BEFORE/AFTER). insertElement returns the new id; insertRow
    // returns the cell ids; all throw InsertError on a bad request.
    insertElement(parentID, element, container = null, position = InsertPosition.APPEND, positionParam = 0) {
        return this.model.insertElement(parentID, element, container, position, positionParam);
    }
    insertRow(parentID, cells, container = null, position = InsertPosition.APPEND, positionParam = 0) {
        return this.model.insertRow(parentID, cells, container, position, positionParam);
    }
    removeElement(viewID) { return this.model.removeElement(viewID); }

    // Window-level dialogs - same names/signature as the Node.js adapter's Window.
    // A dialog is pure data (title, message, buttons) shown as a native top-layer
    // <dialog>; see Scenes/DialogHost.js. `buttons` is an array of
    // { title, role?: "default"|"cancel"|"destructive", actionID? }. presentAlert
    // defaults to a single "OK" (cancel role); presentConfirmationDialog requires
    // its buttons (an empty/absent list falls back to a "Cancel" so it stays
    // dismissable). Only one dialog is active per window at a time.
    presentAlert(title, message = null, buttons = null) {
        this._presentDialog("alert", title, message, buttons ?? [{ title: "OK", role: "cancel" }]);
    }
    presentConfirmationDialog(title, message = null, buttons = null) {
        this._presentDialog("confirmationDialog", title, message, buttons ?? []);
    }
    dismissDialog() { dismissActiveDialog(this.overlayNode); }

    // Window-level modal - same names/signature as the Node.js adapter's Window.
    // Loads JSON for a sub-view (`description`: a JSON string or object) and
    // presents it over the window as a native <dialog> (sheet or fullScreenCover);
    // the modal's own controls bind into the window model (addressable by id) and
    // are removed on dismiss. The modal dismisses itself by routing an actionID the
    // host maps to dismissModal(), or via Escape/the backdrop. See Scenes/ModalHost.js.
    presentModal(description, format = "json", style = ModalStyle.SHEET, onDismissActionID = null) {
        if (!this.rootNode) {
            this.logger.log("presentModal: window not presented yet; call present() first", "error");
            return;
        }
        presentModal(this.overlayNode, {
            data: typeof description === "string" ? description : JSON.stringify(description),
            format,
            style: style === ModalStyle.FULL_SCREEN_COVER ? "fullScreenCover" : "sheet",
            onDismissActionID,
        }, this.model, this.logger);
    }
    dismissModal() { dismissActiveModal(this.overlayNode, this.model); }

    // Window-level toast (snackbar) - same names/signature as the Node.js adapter's
    // Window. A transient, auto-dismissing non-modal banner; if one is already visible
    // the new one is queued and shown after it dismisses. Pass `actionTitle` and
    // `actionId` TOGETHER to add one inline action button (e.g. "Undo") that fires
    // `actionId` (viewID 0, no context) and then dismisses; supplying only one yields a
    // message-only toast. Placement (top default, bottom on Android) is a CSS concern.
    // See Scenes/ToastHost.js.
    presentToast(message, duration = 4.0, actionTitle = null, actionId = null) {
        if (!this.rootNode) {
            this.logger.log("presentToast: window not presented yet; call present() first", "error");
            return;
        }
        const action = (actionTitle != null && actionId != null)
            ? { title: String(actionTitle), actionID: String(actionId) }
            : undefined;
        presentToast(this.overlayNode, {
            message: message == null ? "" : String(message),
            duration,
            action,
        }, this.model, this.logger);
    }
    dismissToast() { dismissActiveToast(this.overlayNode, this.model, this.logger); }

    _presentDialog(style, title, message, buttons) {
        if (!this.rootNode) {
            this.logger.log("presentDialog: window not presented yet; call present() first", "error");
            return;
        }
        presentDialog(this.overlayNode, {
            style,
            title: title == null ? "" : String(title),
            message: message == null ? null : String(message),
            buttons,
        }, this.model, this.logger);
    }
}

// Coerces host-supplied rows to the [[String]] shape: each row an array of
// strings, each cell stringified. A non-array yields no rows; a bare value
// becomes a one-cell row.
function normalizeRows(rows) {
    if (!Array.isArray(rows)) return [];
    return rows.map((row) => (Array.isArray(row) ? row : [row]).map((cell) => String(cell ?? "")));
}

export class Application {
    constructor({ name } = {}) {
        this.name = name ?? "ActionUI";
        this.handlers = new Map(); // actionID -> handler
        this.defaultHandler = null;
        this.windows = new Map();  // uuid -> Window
        this.logger = new ConsoleLogger();
        this.menuBar = null;       // parsed MainMenu.json model (Scenes/MenuBar.js)
    }

    // Application menu bar (the array-root MainMenu.json). `menu` is a JSON string
    // or an already-parsed array. On web this is not a desktop menu strip: it
    // renders as a top app bar (hamburger + optional account menu) wrapping the
    // window - see Scenes/MenuBar.js. Call before presentWindow.
    setMenuBar(menu, logger = this.logger) {
        let raw = menu;
        if (typeof menu === "string") {
            const refusal = jsonRefusal(menu);
            if (refusal !== null) {
                logger.log(`Not loading the menu bar: ${refusal}`, "error");
                return this;
            }
            try {
                raw = parseLenientJSON(menu);
            } catch (error) {
                logger.log(`Invalid menu bar JSON: ${error.message}`, "error");
                return this;
            }
        }
        this.menuBar = parseMenuBar(raw, logger);
        return this;
    }

    async setMenuBarFromURL(url, logger = this.logger) {
        const response = await fetchWithTimeLimit(url);
        if (!response.ok) {
            logger.log(`Failed to load menu bar ${url}: ${response.status}`, "error");
            return this;
        }
        let text;
        try {
            text = await readJSONText(response);
        } catch (error) {
            logger.log(`Failed to load menu bar ${url}: ${error.message}`, "error");
            return this;
        }
        return this.setMenuBar(text, logger);
    }

    // Presents a window into a DOM container and tracks it (by uuid) so the host can
    // drive and later close it. One Application can present several windows - multiple
    // independent in-document surfaces (own uuid + own model each), all sharing this
    // action registry; the dispatched ActionContext.windowUUID disambiguates which
    // surface fired. (That is the web's honest "multi-window": separate OS windows via
    // window.open run in a different realm and cannot be driven by reference - out of
    // scope.) `options.appShell` (default true) wraps the
    // window in the menu-bar app shell when one is set; auxiliary surfaces pass
    // `{ appShell: false }` so the shell stays on the primary window only.
    presentWindow(win, container, { appShell = true } = {}) {
        win.model.actionDispatcher = (actionID, windowUUID, viewID, viewPartID, context) => {
            const handler = this.handlers.get(actionID) ?? this.defaultHandler;
            if (handler) {
                handler(new ActionContext(actionID, windowUUID, viewID, viewPartID, context));
            } else {
                win.logger.log(`No handler for action "${actionID}"`, "info");
            }
        };
        this.windows.set(win.uuid, win);
        // With a menu bar, wrap the window in an app shell (top app bar + drawer +
        // account menu) and present into its stage; menu commands dispatch at the
        // app level (viewID 0). Without one (or when opted out), mount directly.
        if (this.menuBar && appShell) {
            const dispatch = (actionID) => win.model.dispatchAction(actionID, 0, 0, null, HOST_ORIGIN);
            const { shell, stage } = buildAppShell(this.menuBar, this.name, dispatch, win.logger);
            container.replaceChildren(shell);
            win.present(stage);
            // The app shell's own bar, drawer and menus follow the size class too.
            win._sizeClassNodes.push(shell);
            markSizeClass(shell);
            return win;
        }
        return win.present(container);
    }

    // The presented window for a uuid (or undefined) - e.g. to recover the surface a
    // dispatched action came from via ActionContext.windowUUID.
    getWindow(uuid) { return this.windows.get(uuid); }

    // Every presented window, in presentation order.
    get windowList() { return Array.from(this.windows.values()); }

    // Closes a presented window (a Window or its uuid): tears it down (Window.dismiss
    // unmounts + disposes the model) and drops it from the registry. A window this
    // Application did not present is ignored. Returns true when one was closed.
    closeWindow(winOrUuid) {
        const uuid = typeof winOrUuid === "string" ? winOrUuid : winOrUuid?.uuid;
        const win = this.windows.get(uuid);
        if (!win) return false;
        win.dismiss();
        this.windows.delete(uuid);
        return true;
    }

    action(actionID, handler) { this.handlers.set(actionID, handler); return this; }
    registerHandler(actionID, handler) { return this.action(actionID, handler); }
    unregisterHandler(actionID) { this.handlers.delete(actionID); return this; }
    setDefaultHandler(handler) { this.defaultHandler = handler; return this; }

    // File panels. The native app.openPanel (ActionUINodeJS/index.js) returns an
    // array of filesystem PATHS synchronously. The web has neither: a picker yields
    // File objects (name + bytes), reading is async, and access is user-gesture
    // gated. So this returns a Promise<File[] | null> (null on cancel). The File
    // objects carry their bytes (file.text() / .arrayBuffer()), which is how the
    // host actually uploads. config mirrors the native call shape; keys with no web
    // analog are ignored: title, prompt, message, identifier, directory,
    // showsHiddenFiles, treatsFilePackagesAsDirectories, canCreateDirectories,
    // allowsOtherFileTypes.
    openPanel(config = {}) {
        return new Promise((resolve) => {
            const input = document.createElement("input");
            input.type = "file";
            input.style.display = "none";
            if (config.allowsMultiple) input.multiple = true;
            // Directory selection: only when directories are the sole target.
            if (config.canChooseDirectories === true && config.canChooseFiles === false) {
                input.webkitdirectory = true;
            }
            const accept = utTypesToAccept(config.allowedTypes);
            if (accept) input.accept = accept;

            let settled = false;
            const settle = (result) => {
                if (settled) return;
                settled = true;
                input.remove();
                resolve(result);
            };
            input.addEventListener("change", () => {
                const files = Array.from(input.files);
                settle(files.length > 0 ? files : null);
            });
            // Modern browsers fire "cancel" when the picker is dismissed.
            input.addEventListener("cancel", () => settle(null));

            document.body.appendChild(input);
            input.click();
        });
    }

    // savePanel is deferred on web: a download needs the content up front and the
    // File System Access save picker is Chromium-only, so there is no clean
    // universal "return a path to write to". Honest no-op so a shared host that
    // calls it degrades gracefully rather than throwing.
    savePanel(_config = {}) {
        this.logger.log("savePanel is not supported on web (deferred)", "warning");
        return null;
    }
}

// Map native allowedTypes (file extensions like "json" and UTType identifiers like
// "public.image") to an <input accept> string. Unknown UTTypes are skipped. Returns
// null when nothing maps (an unrestricted picker).
const UT_TYPE_MIME = {
    "public.image": "image/*",
    "public.movie": "video/*",
    "public.audio": "audio/*",
    "public.video": "video/*",
    "public.pdf": "application/pdf",
    "public.json": "application/json",
    "public.plain-text": "text/plain",
    "public.text": "text/plain",
    "public.utf8-plain-text": "text/plain",
    "public.html": "text/html",
};

function utTypesToAccept(allowedTypes) {
    if (!Array.isArray(allowedTypes) || allowedTypes.length === 0) return null;
    const tokens = [];
    for (const t of allowedTypes) {
        if (typeof t !== "string" || t.length === 0) continue;
        if (t.includes(".")) {
            // A UTType identifier (e.g. "public.image"); map to a MIME, else skip.
            const mime = UT_TYPE_MIME[t];
            if (mime) tokens.push(mime);
        } else {
            // A bare file extension (e.g. "json", "txt") -> ".json".
            tokens.push("." + t);
        }
    }
    return tokens.length > 0 ? Array.from(new Set(tokens)).join(",") : null;
}
