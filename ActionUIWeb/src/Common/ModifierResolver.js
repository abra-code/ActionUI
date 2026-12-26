// ModifierResolver.js — baseline View modifiers applied to every element.
// Web analog of ActionUI/Views/View.swift applyViewModifiers (PoC subset).
//
// Supported subset (property names follow Documentation/Schemas/View.md):
//   padding          Number, "default", or {top, bottom, leading, trailing}
//   hidden           Boolean - SwiftUI `.hidden()`: invisible and non-interactive, but
//                    STILL LAID OUT (its space is reserved). CSS `visibility: hidden`,
//                    not `display: none`. It also drops the element from the accessibility
//                    tree, which Apple's `.hidden()` does NOT - see applyViewModifiers.
//   disabled         Boolean
//   opacity          Number 0..1
//   foregroundStyle  SwiftUI color name or hex string
//   background       SwiftUI color name or hex string
//   cornerRadius     Number
//   font             Named text style ("largeTitle".."caption2") — CSS class
//   frame            {width, height, minWidth, idealWidth, maxWidth,
//                    minHeight, idealHeight, maxHeight, alignment} — sizes
//                    clamped against the viewport per the SwiftUI rules;
//                    "infinity" accepted for maxWidth/maxHeight (see applyFrame).
//                    alignment positions the content within a larger frame box
//                    ("leading".."bottomTrailing"); leaf-oriented (a node that
//                    lays out its own children keeps that layout — see applyFrame).
//   help             String tooltip -> title attribute
//   keyboardShortcut {key, modifiers} -> a key that triggers the control (KeyboardShortcut.js)
//   accessibilityLabel, accessibilityHint, accessibilityHidden
//                    What a screen reader says of the view (AccessibilityModifier.js).
//   actionID         Handled by individual views (interaction semantics differ
//                    per control); plain display views get a click action here.
//   onHoverActionID  String -> fires on pointer enter/exit, context {isHovering}.
//   onDropActionID   String -> fires when a valid drop lands, context
//                    {items:[String], location:{x,y}} plus a web-only files:[File]
//                    so the host can read bytes and upload (other platforms lack it,
//                    having only a path string). Requires non-empty onDropTypes.
//   onDropTypes      [String] of UTType identifiers accepted as a drop target.
//   onDropTargetedActionID  String -> fires when a drag enters/exits, context
//                    {isTargeted}. See Helpers/DropHelper.swift (Apple canonical);
//                    web type-filtering is coarse (the DnD spec hides item
//                    contents during dragover).

import { HOST_ORIGIN } from "./TrustPolicy.js";
// A cycle (ActionUIRegistry.js imports this file); getConstruction is only called while views are built or changed.
import { getConstruction } from "./ActionUIRegistry.js";
import { StackAxis } from "./StackAxis.js";
import { refreshAccessibility, setAccessibilityProperty, setHelp, speakAgain, setTabStop, tabStop } from "../Helpers/AccessibilityModifier.js";
import { COLLAPSED_CLASS, announceAppeared, syncLeftOut } from "./Collapse.js";
import { isCompactWidth, onCompactWidthChange } from "../Helpers/Modality.js";
import { applyContextMenu } from "../Helpers/ContextMenuModifier.js";
import { fromSurfaceWithin } from "../Helpers/PresentationSurfaces.js";
import { applyIgnoresSafeArea } from "../Helpers/SafeAreaModifier.js";
import { applyKeyboardShortcut } from "../Helpers/KeyboardShortcut.js";

const NAMED_COLORS = {
    // Standard SwiftUI color names -> CSS custom properties resolved in theme.css,
    // so they adapt to light/dark mode like SwiftUI semantic colors.
    accentColor: "var(--aui-color-accent)",
    red: "var(--aui-color-red)",
    orange: "var(--aui-color-orange)",
    yellow: "var(--aui-color-yellow)",
    green: "var(--aui-color-green)",
    mint: "var(--aui-color-mint)",
    teal: "var(--aui-color-teal)",
    cyan: "var(--aui-color-cyan)",
    blue: "var(--aui-color-blue)",
    indigo: "var(--aui-color-indigo)",
    purple: "var(--aui-color-purple)",
    pink: "var(--aui-color-pink)",
    brown: "var(--aui-color-brown)",
    white: "#ffffff",
    black: "#000000",
    gray: "var(--aui-color-gray)",
    clear: "transparent",

    // Apple SEMANTIC styles (ActionUI/Helpers/ColorHelper.swift resolveShapeStyle)
    // -> the --aui-* tokens defined in theme.css (light + dark, adaptive). The full
    // set so a semantic color authored once renders theme-correct here exactly as on
    // Apple and Android (Material roles). The .opacity(f) path below color-mixes the
    // resolved var().
    // (primary/secondary keep their existing --aui-color-* meaning, which already
    // tracks the label ink; the rest are new tokens.)
    primary: "var(--aui-color-primary)",
    secondary: "var(--aui-color-secondary)",
    tertiary: "var(--aui-tertiary)",
    quaternary: "var(--aui-quaternary)",
    quinary: "var(--aui-quinary)",
    foreground: "var(--aui-foreground)",
    "foreground.secondary": "var(--aui-foreground-secondary)",
    "foreground.tertiary": "var(--aui-foreground-tertiary)",
    "foreground.quaternary": "var(--aui-foreground-quaternary)",
    background: "var(--aui-background)",
    "background.secondary": "var(--aui-background-secondary)",
    "background.tertiary": "var(--aui-background-tertiary)",
    "background.quaternary": "var(--aui-background-quaternary)",
    windowBackground: "var(--aui-window-background)",
    fill: "var(--aui-fill)",
    "fill.secondary": "var(--aui-fill-secondary)",
    "fill.tertiary": "var(--aui-fill-tertiary)",
    "fill.quaternary": "var(--aui-fill-quaternary)",
    separator: "var(--aui-separator)",
    tint: "var(--aui-tint)",
    link: "var(--aui-link)",
    placeholder: "var(--aui-placeholder)",
    selection: "var(--aui-selection)",
};

const FONT_TEXT_STYLES = new Set([
    "largeTitle", "title", "title2", "title3", "headline", "subheadline",
    "body", "callout", "footnote", "caption", "caption2",
]);

// SwiftUI frame alignment -> CSS place-content / place-items ("<block> <inline>",
// i.e. vertical then horizontal), the same vocabulary ZStack/GeometryReader use.
const FRAME_ALIGN = {
    leading: "center start", center: "center center", trailing: "center end",
    top: "start center", bottom: "end center",
    topLeading: "start start", topTrailing: "start end",
    bottomLeading: "end start", bottomTrailing: "end end",
};
// Verbatim copy of View.swift's validAlignments order, so the warning text matches.
const FRAME_ALIGN_VALID = ["leading", "center", "trailing", "top", "bottom",
    "topLeading", "topTrailing", "bottomLeading", "bottomTrailing"];
const FRAME_ALIGN_LIST_TEXT = `[${FRAME_ALIGN_VALID.map((a) => `"${a}"`).join(", ")}]`;

// Nodes that lay out their own children (a flex/grid container) keep that layout;
// turning them into a frame-alignment grid box would collapse it. Frame alignment
// is therefore leaf-oriented, a deliberate divergence for containers.
const SELF_LAYOUT_CLASSES = ["aui-stack", "aui-zstack", "aui-grid", "aui-geometry-reader", "aui-list"];

function nodeManagesOwnLayout(node) {
    return SELF_LAYOUT_CLASSES.some((c) => node.classList.contains(c));
}

// A font of a fixed size, the object form of `font` (FontSpec.swift): { "name": "Menlo", "size": 12, "weight": "bold",
// "design": "monospaced" }, size required. A named font falls back to the system font in the design when the browser
// lacks it, as ActionUI falls back on macOS (FontHelper.swift). The size goes through the aui-font-sized class, which
// records it as a text style does, so the field rule of a touch screen still keeps a field at 16 or more.
const FONT_WEIGHTS = { ultraLight: 100, thin: 200, light: 300, regular: 400, medium: 500, semibold: 600, bold: 700, heavy: 800, black: 900 };
const FONT_DESIGN_FAMILIES = {
    monospaced: 'ui-monospace, "SF Mono", Menlo, monospace',
    rounded: 'ui-rounded, "SF Pro Rounded", system-ui, sans-serif',
    serif: 'ui-serif, "New York", Georgia, serif',
};
function applySizedFont(node, font, logger) {
    if (typeof font.size !== "number" || !(font.size > 0)) {
        logger.log("Font dictionary requires 'size'; defaulting to body", "warning");
        return;
    }
    node.classList.add("aui-font-sized");
    node.style.setProperty("--aui-font-size-fixed", `${font.size}px`);
    // A weight or a design counts only as a String, as FontSpec.swift reads it, and only by its own names in the tables:
    // "constructor" or "toString" would otherwise return a function.
    if (typeof font.weight === "string") {
        const weight = Object.hasOwn(FONT_WEIGHTS, font.weight) ? FONT_WEIGHTS[font.weight] : null;
        if (weight) node.style.fontWeight = String(weight);
        else logger.log(`Unknown font weight '${font.weight}'; ignoring`, "warning");
    }
    let designFamily = null;
    if (typeof font.design === "string" && font.design !== "default") {
        designFamily = Object.hasOwn(FONT_DESIGN_FAMILIES, font.design) ? FONT_DESIGN_FAMILIES[font.design] : null;
        if (!designFamily) logger.log(`Unknown font design '${font.design}'; using default`, "warning");
    }
    const name = typeof font.name === "string" && font.name ? `"${font.name.replace(/["\\\x00-\x1f\x7f]/g, "")}"` : null;
    const family = [name, designFamily].filter(Boolean).join(", ");
    if (family) node.style.fontFamily = name && !designFamily ? `${name}, system-ui, sans-serif` : family;
}

export function resolveColor(value, logger) {
    if (typeof value !== "string") return null;
    // Own names only: "constructor" or "toString" would otherwise return a function (applyTint calls .includes on it).
    if (Object.hasOwn(NAMED_COLORS, value)) return NAMED_COLORS[value];
    if (/^#[0-9a-fA-F]{3,8}$/.test(value)) return value;
    // SwiftUI's `<color>.opacity(<fraction>)` (e.g. "gray.opacity(0.15)") - fade the base
    // color toward transparent. Mirrors SwiftUI's Color.opacity(_:); CSS color-mix handles
    // the base being a `var()` semantic color (which rgba()/hex math can't).
    const op = value.match(/^(.+)\.opacity\(\s*([0-9]*\.?[0-9]+)\s*\)$/);
    if (op) {
        const base = resolveColor(op[1], logger); // warns itself if the base is unknown
        if (base === null) return null;
        const pct = Math.round(Math.min(1, Math.max(0, parseFloat(op[2]))) * 100);
        return `color-mix(in srgb, ${base} ${pct}%, transparent)`;
    }
    logger.log(`Unknown color "${value}"`, "warning");
    return null;
}

// SwiftUI's .padding() with no length: 16 pt on each edge on macOS (measured: a 10 x 10 view
// padded that way fits 42 x 42), as on Android.
const DEFAULT_PADDING = 16;

function applyPadding(node, padding, logger) {
    const edges = paddingEdges(padding)?.map((edge) => `${Math.max(edge, 0)}px`);
    if (!edges) logger.log(`Invalid padding ${JSON.stringify(padding)}`, "warning");
    else node.style.padding = typeof padding === "object" ? edges.join(" ") : edges[0];
}

// The top, trailing, bottom and leading edge of a padding property, in points; null when it is none of its forms.
function paddingEdges(padding) {
    if (typeof padding === "number") return [padding, padding, padding, padding];
    if (padding === "default") return [DEFAULT_PADDING, DEFAULT_PADDING, DEFAULT_PADDING, DEFAULT_PADDING];
    if (typeof padding !== "object" || padding === null) return null;
    return [padding.top, padding.trailing, padding.bottom, padding.leading].map((edge) => Number(edge) || 0);
}

// The negative edges of a padding, which CSS padding does not take, as margins of the box's `content`: it is offered that
// much more room, takes that much less in the box and reaches past its edge, as in SwiftUI (padding-negative-*).
function applyNegativePadding(content, padding) {
    const edges = (paddingEdges(padding) ?? []).map((edge) => Math.min(edge, 0));
    if (!edges.some((edge) => edge < 0)) return;
    content.classList.add("aui-negative-padding");
    ["marginTop", "marginRight", "marginBottom", "marginLeft"].forEach((margin, i) => {
        // An element that reaches into the safe area has margins of its own (ignoresSafeArea).
        const own = content.style[margin];
        if (edges[i] < 0) content.style[margin] = own ? `calc(${own} + ${edges[i]}px)` : `${edges[i]}px`;
    });
    const [top, trailing, bottom, leading] = edges;
    // What a content of 100% of the box adds to it (theme.css).
    content.style.setProperty("--aui-more-w", `${-leading - trailing}px`);
    content.style.setProperty("--aui-more-h", `${-top - bottom}px`);
    // A cap set before it was in the box (its frame's, its extent pass's) reaches the added room too; a later extent
    // pass writes it so (capLength).
    for (const [name, a] of [["maxWidth", "w"], ["maxHeight", "h"]]) {
        const cap = /^min\((.+), 100%\)$/.exec(content.style[name] ?? "");
        if (cap) content.style[name] = `min(${cap[1]}, 100% + var(--aui-more-${a}))`;
    }
}

// The max size of a capped view: its cap, at most the box it is in, plus the room a negative padding adds to it.
function capLength(node, value, a) {
    const more = node.classList?.contains("aui-negative-padding") ? ` + var(--aui-more-${a})` : "";
    return `min(${value}px, 100%${more})`;
}

// Frame -> CSS, following the SwiftUI frame contract. The browser viewport is the proposed
// size; min/ideal/max clamp against it, per axis:
//   - never below min (the box overflows the window instead of shrinking past it),
//   - apply ideal when it fits the proposal,
//   - never above max even if the proposal is larger.
// In CSS this is the native min/max interaction: ideal -> the base size,
// max -> min(<max>, 100%) (so ideal yields to a smaller window while max caps a
// larger one), min -> the hard floor. A fixed width/height is rigid. maxWidth/
// maxHeight ".infinity" -> a fill class the parent stack resolves per axis (grow
// along its main axis, stretch across its cross axis). An ideal with an infinite max
// is only the size the box asks for where no size is offered (a sheet, a horizontal
// ScrollView); where the parent has a size the box fills it (aui-ideal-fill-*, theme.css).
//
// `alignment` positions the (possibly smaller) element within the frame box
// (wrapWithFrameBox), a grid whose one child is placed by place-content/place-items;
// centered without one, as SwiftUI's frame centers the view it wraps.
function applyFrame(node, frame, logger) {
    // --- width axis ---
    if (typeof frame.width === "number") {
        node.style.width = `${frame.width}px`;            // fixed: exactly this wide
    } else if (typeof frame.idealWidth === "number") {
        node.style.width = `${frame.idealWidth}px`;       // ideal: base; yields to a smaller window
        if (frame.maxWidth === undefined) node.style.maxWidth = "100%";
    }
    if (typeof frame.minWidth === "number") node.style.minWidth = `${frame.minWidth}px`;
    if (frame.maxWidth === "infinity") {
        node.classList.add("aui-fill-width");
        if (frame.width === undefined && typeof frame.idealWidth === "number") {
            node.classList.add("aui-ideal-fill-w");
            if (typeof frame.minWidth === "number") node.style.setProperty("--aui-frame-min-w", `${frame.minWidth}px`);
        }
    } else if (typeof frame.maxWidth === "number") {
        node.style.maxWidth = `min(${frame.maxWidth}px, 100%)`;
        // A finite maxWidth GROWS to the cap (SwiftUI .frame(maxWidth:N) grows up
        // to N, it does not only bound). The axis-aware CAP class makes the element
        // grow - flex along an HStack main axis, width:100% across a VStack cross
        // axis - bounded by the max-width above, and (unlike the fill class) leaves
        // the box positioned by the parent's alignment, so a centered max-width
        // card centers instead of anchoring left. Skipped when the width is already
        // pinned by a fixed/ideal width on this axis.
        if (frame.width === undefined && frame.idealWidth === undefined) {
            node.classList.add("aui-cap-width");
        }
    }

    // --- height axis ---
    if (typeof frame.height === "number") {
        node.style.height = `${frame.height}px`;
    } else if (typeof frame.idealHeight === "number") {
        node.style.height = `${frame.idealHeight}px`;
        if (frame.maxHeight === undefined) node.style.maxHeight = "100%";
    }
    if (typeof frame.minHeight === "number") node.style.minHeight = `${frame.minHeight}px`;
    if (frame.maxHeight === "infinity") {
        node.classList.add("aui-fill-height");
        if (frame.height === undefined && typeof frame.idealHeight === "number") {
            node.classList.add("aui-ideal-fill-h");
            if (typeof frame.minHeight === "number") node.style.setProperty("--aui-frame-min-h", `${frame.minHeight}px`);
        }
    } else if (typeof frame.maxHeight === "number") {
        node.style.maxHeight = `min(${frame.maxHeight}px, 100%)`;
        // Grow to the cap on the height axis too (see the width axis above).
        if (frame.height === undefined && frame.idealHeight === undefined) {
            node.classList.add("aui-cap-height");
            // The cap itself, for a desktop Form row, where a height of 100% of the row is no size (theme.css).
            node.style.setProperty("--aui-frame-max-h", `${Math.max(frame.maxHeight, typeof frame.minHeight === "number" ? frame.minHeight : 0)}px`);
        }
    }

    // A fixed dimension is rigid: it neither grows nor shrinks along that axis.
    if (typeof frame.width === "number" || typeof frame.height === "number") {
        node.style.flexShrink = "0";
    }

    applyFrameAlignment(node, frame.alignment, logger);
}

// Positions content within a larger frame box. Validation is folded in at the
// point of use (the "validate where you read" discipline): a wrong type / value
// logs the same warning string as View.swift validateProperties and is skipped.
function applyFrameAlignment(node, alignment, logger) {
    if (alignment === undefined) return;
    if (typeof alignment !== "string") {
        logger.log(`Invalid type for frame.alignment: expected String, got ${typeof alignment}, ignoring alignment`, "warning");
        return;
    }
    if (!FRAME_ALIGN_VALID.includes(alignment)) {
        logger.log(`Invalid value for frame.alignment: expected one of ${FRAME_ALIGN_LIST_TEXT}, got ${alignment}, ignoring alignment`, "warning");
        return;
    }
    // A frame box holds one element in a track that fills it: the alignment places the
    // element in the track. Its parts are also the box's custom properties, for a filling
    // stack whose children overflow the box (theme.css).
    if (node.classList.contains("aui-frame-box")) {
        node.style.placeItems = FRAME_ALIGN[alignment];
        const [block, inline] = FRAME_ALIGN[alignment].split(" ");
        node.style.setProperty("--aui-frame-block", block);
        node.style.setProperty("--aui-frame-inline", inline);
        return;
    }
    // A container manages its own children's layout; converting it to a grid box
    // would collapse it, so frame.alignment is leaf-oriented (documented divergence).
    if (nodeManagesOwnLayout(node)) return;
    // .aui-frame-align is display:grid via a class, not an inline style, so a view's own
    // inline `display` toggle (TabView panels, NavigationStack panes) still wins.
    node.classList.add("aui-frame-align");
    const place = FRAME_ALIGN[alignment];
    node.style.placeContent = place;
    node.style.placeItems = place;
}

// "This node dispatches its own action." Two consumers, and both readings matter:
//  - at BUILD time, the generic actionID wiring below skips a node already marked, so an
//    interactive control (Button, Toggle, Picker, ...) keeps its control-specific semantics
//    instead of getting a second, generic click handler;
//  - at CLICK time, `innerHandlerServed` treats a marked DESCENDANT as having served the
//    click, so an enclosing tappable container stands down.
// A tappable container marks itself too, after it is wired - it does dispatch its own
// action, so a container above it must not fire as well.
export function markHandlesAction(node) {
    node.dataset.auiHandlesAction = "1";
}

// True when a bubbling click was already served by a descendant that dispatches its
// own action - a Button, a Toggle, a Picker: anything that called markHandlesAction.
// Walking UP from the event target and stopping AT `node` keeps the question local: a
// marked ancestor above this container answered for that container, not for this one,
// and a marked `node` itself never reaches here (the caller checks it first). A surface
// (a context menu, a popover: aui-overlay) floats above the window and is not part of the
// view it sits in, so a click in it is not this view's. Surfaces go in the window's overlay
// layer beside its root view (Window.present); this guards a view that holds one anyway
// (a surface shown without a Window falls back to the root view).
function innerHandlerServed(event, node) {
    for (let n = event.target; n && n !== node; n = n.parentNode) {
        if (n.dataset?.auiHandlesAction) return true;
    }
    return fromSurfaceWithin(event, node);
}

// True when this node, or any ancestor, is disabled - asked at EVENT time, not wire time.
//
// A tappable container is a plain <div role="button">, not a native control, so neither
// defense a real control gets applies to it: there is no `node.disabled` to set, and the
// `.aui-disabled { pointer-events: none }` rule stops POINTER events only. A keyboard
// Enter/Space on a focused disabled cell still reached the listener and dispatched, so
// "a disabled container is inert" held for the mouse and quietly failed for the keyboard -
// exactly the direction this pattern is supposed to be an improvement in.
//
// Reading the class off the nearest disabled ancestor answers both halves in one check -
// the element's own `disabled` and an inherited one - and stays correct when a host flips
// it later through setElementProperty, because that applier toggles this same class.
// Apple needs two separate routes here (ContainerAction.resolve for the container's own
// `disabled`, \.isEnabled for an ancestor's) and Android gets both from LocalActionUIEnabled.
function containerActionDisabled(node) {
    return node?.closest?.(".aui-disabled, .aui-disabled-inherited") != null;
}

// Whether a view is disabled, by its own disabled or by a view above it. For add-ons (ActionUIAddOn.js).
export function isViewDisabled(node) {
    return containerActionDisabled(node);
}

// SwiftUI's `disabled` reaches the view's whole subtree: every control in a disabled VStack or Form is disabled and
// drawn dimmed (seen on macOS 27: Buttons and a Toggle under a disabled VStack), and a view inside a
// disabled one stays disabled whatever its own `disabled` says. The web disabled only the first control it found,
// which for a container was its first child's: the rest stayed live to the keyboard and looked enabled.
// Every control at or under the node is disabled natively (which also gives it its own :disabled look; a Link, an anchor
// with no disabled state, is marked instead, below), and marked,
// so turning it off again releases only the controls this disabled, and only once no disabled view is above them: a
// control disabled on its own, or one its view keeps disabled (a Stepper's button at its bound), keeps its state.
// Content added under a disabled view later (new List rows) is not reached; the mouse is still kept out of it by
// `.aui-disabled { pointer-events: none }`.
const DISABLE_CONTROLS = "button, input, textarea, select, a.aui-link";
export function applyDisabled(node, on) {
    node.classList.toggle("aui-disabled", on);
    syncDisabledControls(node, on);
    speakAgain(node); // its help says why it is disabled
}

// The controls at or under `node` follow a disabled state set on it (its own, or an inherited one: a sheet's or a
// popover's content under a disabled presenter, PresentationModifier.js).
export function syncDisabledControls(node, on) {
    const own = "disabled" in node || isLinkControl(node) ? [node] : [];
    const controls = [...own, ...(node.querySelectorAll?.(DISABLE_CONTROLS) ?? [])];
    for (const control of controls) {
        if (on) {
            if (!isControlDisabled(control)) {
                setControlDisabled(control, true);
                control.auiDisabledByView = true;
            }
        } else if (control.auiDisabledByView && !containerActionDisabled(control) && !control.auiDisabledOutsideNavigation) {
            // (A NavigationLink outside any navigation container stays disabled, NavigationLink.js.)
            setControlDisabled(control, false);
            delete control.auiDisabledByView;
        }
    }
    // A view that keeps its own controls disabled by its own rules (an add-on: the RichText find bar disables Next
    // with no match) is told, once the controls under it are settled, so it can apply those rules again.
    const self = node.classList?.contains(DISABLED_OBSERVER) ? [node] : [];
    for (const observer of [...self, ...(node.querySelectorAll?.(`.${DISABLED_OBSERVER}`) ?? [])]) {
        for (const callback of observer._auiDisabledObservers ?? []) callback(isViewDisabled(observer));
    }
}

const DISABLED_OBSERVER = "aui-disabled-observer";

// Calls callback(disabled) each time a disabled state is applied to the node or a view above it, after the
// controls under it were disabled or released. For add-ons (ActionUIAddOn.js).
export function observeViewDisabled(node, callback) {
    node.classList.add(DISABLED_OBSERVER);
    (node._auiDisabledObservers ??= []).push(callback);
}

// A Link is an anchor, which has no disabled state: disabled, it is marked (aria-disabled and a class, which theme.css
// draws as macOS 27 and iOS 27.2 draw a disabled Link, Button.disabledLinkProbe), taken out of the tab order, and
// ignores a click (Link.js); enabled again, it gets its tab index back.
function isLinkControl(node) {
    return node?.tagName === "A" && node.classList?.contains("aui-link") === true;
}
function isControlDisabled(control) {
    return isLinkControl(control) ? control.getAttribute("aria-disabled") === "true" : control.disabled;
}
function setControlDisabled(control, on) {
    if (!isLinkControl(control)) {
        control.disabled = on;
        return;
    }
    control.classList.toggle("aui-link-disabled", on);
    if (on) {
        control.setAttribute("aria-disabled", "true");
        control.auiLinkTabIndex = tabStop(control);
        setTabStop(control, "-1");
    } else {
        control.removeAttribute("aria-disabled");
        setTabStop(control, control.auiLinkTabIndex ?? null);
        delete control.auiLinkTabIndex;
    }
}

// For a view that sets one of its own controls' `disabled` after it is built (a Stepper's button at its bound): its
// `false` does not lift a disabled ancestor's state, and its `true` is not lifted when that ancestor is enabled.
export function setOwnDisabled(control, on) {
    const byView = !on && containerActionDisabled(control);
    control.disabled = on || byView;
    if (byView) control.auiDisabledByView = true;
    else delete control.auiDisabledByView;
}

// Per-property appliers for runtime `setElementProperty` mutations — each sets ONE
// visual View property on an already-mounted node, bidirectionally (so a host can
// turn a property on AND off). Deliberately surgical (not a re-run of
// applyViewModifiers): re-running that additive pass would clobber styles a view's
// own buildView set (e.g. a shape's fill) and double-bind its listeners. Covers the
// animatable / host-driven visual properties; properties read inside an element's
// buildView (Text `text`, Button `title`, ...) are not here — those are the value
// bridge's job. Each applier resets to the CSS default when the value is absent.
const TEXT_ALIGN = { leading: "start", center: "center", trailing: "end" };
// textSelection: "enabled" or "disabled" marks the view (theme.css); anything else clears the mark.
function applyTextSelection(node, value) {
    node.classList.toggle("aui-text-selection-enabled", value === "enabled");
    node.classList.toggle("aui-text-selection-disabled", value === "disabled");
}

// tint: SwiftUI .tint(_:), an environment value: the accent of the view and of every view in it, so a Button title,
// a prominent capsule, a Toggle when on, a Slider track, a Link and a ProgressView take the color. The theme draws
// those from --aui-color-accent, --aui-tint and --aui-link, which the view sets for its subtree; aui-tinted marks it,
// for the phone rules that draw a tinted control differently from one in the default accent (theme.css). A color
// that refers to the tint itself ("tint", "accentColor") would make the variables refer to themselves; the view then
// keeps the tint it inherits.
export const TINT_VARIABLES = ["--aui-color-accent", "--aui-tint", "--aui-link"];
function applyTint(node, value, logger) {
    let color = resolveColor(value, logger);
    if (color && TINT_VARIABLES.some((name) => color.includes(name))) color = null;
    for (const name of TINT_VARIABLES) {
        if (color) node.style.setProperty(name, color);
        else node.style.removeProperty(name);
    }
    node.classList.toggle("aui-tinted", color !== null);
}

const PROPERTY_APPLIERS = {
    textSelection: (node, value) => applyTextSelection(node, value),
    // Opacity, scale and rotation come after the background and the clip on Apple, so with a
    // frame box they apply to the box (its padding and background fade and turn with the element).
    opacity: (node, value) => {
        for (const target of paintTargets(node)) target.style.opacity = typeof value === "number" ? String(value) : "";
    },
    hidden: (node, value) => {
        const on = value === true;
        node.style.visibility = on ? "hidden" : "";
        // The decoration / safe-area inset wrapper around the node, if any (buildElementView).
        if (node.auiHiddenRoot) node.auiHiddenRoot.style.visibility = on ? "hidden" : "";
        // Toolbar chrome COLLAPSES rather than reserving its slot (Helpers/ToolbarHelper.js).
        // Chrome nodes are built even when authored hidden, precisely so this path works:
        // a host can reveal a hidden bar item at runtime the way Android's recomposing
        // chromeHidden does. `.aui-chrome-item` is the marker; `.aui-chrome-hidden` is
        // display:none in theme.css.
        //
        // Gated on `data-aui-chrome`, THEN closest(): renderChromeItem puts the collapse
        // class on the node buildElementView returns (the outermost wrapper) and the flag
        // on the node carrying `data-aui-id`, which is the inner element node once a
        // wrapper is in play - so the walk up is what finds the class from the node the
        // bridge resolved. The flag is what keeps the walk honest: a chrome item's
        // DESCENDANTS are addressable too (a toolbar Menu stamps `data-aui-id` on every
        // row), and without it hiding one row would vanish the whole Menu, while revealing
        // a sibling row would resurrect it - one shared boolean class, N writers, no
        // ownership. A nested id has no flag, so it just hides itself.
        node.auiIsHidden = on;
        syncLeftOut(node);
    },
    collapsed: (node, value) => {
        const on = value === true;
        node.auiIsCollapsed = on;
        // An item of a toolbar or a menu has two properties that leave it out, `hidden` and this one.
        if (syncLeftOut(node)) return;
        const outer = node.auiOuterNode ?? node;
        outer.classList.toggle(COLLAPSED_CLASS, on);
        refreshExpansion(outer.parentNode);
        if (!on) announceAppeared(outer);
    },
    // A box with a rounded clipShape keeps its radius, as it does when the view is built (applyBoxPaint applies the
    // clipShape last); clearing the cornerRadius leaves the clip of the clipShape.
    cornerRadius: (node, value) => {
        for (const target of paintTargets(node)) {
            if (typeof value === "number") {
                if (target.auiClipShapeRadius === undefined) target.style.borderRadius = `${value}px`;
                clipToCorners(target, "aui-clip-corners");
            } else {
                target.style.borderRadius = target.auiClipShapeRadius ?? "";
                target.classList.remove("aui-clip-corners");
            }
        }
    },
    // On the boxes the help tag was wired on (each child's box of a framed Group, wireInteractions).
    help: (node, value) => {
        for (const target of paintTargets(node)) target.title = typeof value === "string" ? value : "";
        setHelp(node, value);
    },
    disabled: (node, value) => applyDisabled(node, value === true),
    keyboardShortcut: (node, value, logger) => applyKeyboardShortcut(node, value, logger),
    accessibilityLabel: (node, value, logger) => setAccessibilityProperty(node, "accessibilityLabel", value, logger),
    accessibilityHint: (node, value, logger) => setAccessibilityProperty(node, "accessibilityHint", value, logger),
    accessibilityHidden: (node, value, logger) => setAccessibilityProperty(node, "accessibilityHidden", value, logger),
    foregroundStyle: (node, value, logger) => { node.style.color = resolveColor(value, logger) ?? ""; },
    tint: (node, value, logger) => applyTint(node, value, logger),
    // How a view's wrapped lines align, down its whole subtree (SwiftUI's environment value; CSS text-align inherits the
    // same way): leading and trailing follow the writing direction.
    multilineTextAlignment: (node, value) => { node.style.textAlign = TEXT_ALIGN[value] ?? ""; },
    background: (node, value, logger) => {
        for (const target of paintTargets(node)) target.style.backgroundColor = resolveColor(value, logger) ?? "";
    },
    // The independent CSS `translate` / `rotate` / `scale` properties (not `transform`), recomputed
    // from the element's stored effects (applyTransformEffects), so an offset and an anchor stay
    // right and each animates on its own.
    scaleEffect: (node, value) => {
        for (const target of paintTargets(node)) {
            target.auiEffects = { ...(target.auiEffects ?? {}), scale: parseScale(value) };
            applyTransformEffects(target, target.auiEffects);
        }
    },
    rotationEffect: (node, value) => {
        for (const target of paintTargets(node)) {
            target.auiEffects = { ...(target.auiEffects ?? {}), rotation: typeof value === "number" ? value : null };
            applyTransformEffects(target, target.auiEffects);
        }
    },
};

// The nodes a runtime paint or effect goes on: the frame box when there is one, else the element; for a framed Group,
// the frame box of each child (Group.js), which carries the Group's padding, frame and paint; in a List, in the rows.
function paintTargets(node) {
    if (node.auiPaintsChildren) return node.auiChildBoxes?.() ?? [...node.children];
    return [node.auiFrameBox ?? node];
}

// Lets a view module contribute a runtime `setElementProperty` applier for a
// property it reads inside its own buildView (e.g. Picker `options`). Apple/Android
// recompose such properties for free off the mutated element; the web has no
// reactive re-render, so the owning view registers a surgical DOM rebuild here at
// import time. Keeps the structural knowledge in the view, not in this generic file.
export function registerElementPropertyApplier(name, applier) {
    PROPERTY_APPLIERS[name] = applier;
}

// Applies one runtime property mutation to [node]. Returns true if [name] is a
// host-settable visual property (and was applied), false (with a warning) otherwise.
export function applyElementProperty(node, name, value, logger) {
    // A property the view applies itself (liveProperties and handledBaseModifiers, ActionUIRegistry.js), else a shared
    // base modifier.
    const construction = getConstruction(node.dataset?.auiType);
    const own = [construction?.liveProperties, construction?.handledBaseModifiers]
        .find((appliers) => appliers && Object.hasOwn(appliers, name))?.[name];
    const applier = typeof own === "function" ? own : PROPERTY_APPLIERS[name];
    if (!applier) {
        logger.log(
            `setElementProperty: '${name}' is not a host-settable visual property on web; ignored ` +
            `(supported: ${Object.keys(PROPERTY_APPLIERS).join(", ")}).`,
            "warning",
        );
        return false;
    }
    applier(node, value, logger);
    return true;
}

// True when the element gets a frame box (wrapWithFrameBox): it has a frame or padding.
export function needsFrameBox(properties) {
    return properties.padding !== undefined
        || (typeof properties.frame === "object" && properties.frame !== null);
}

// The frame box: a wrapper around the element that carries its padding, frame, background
// and corner radius, in View.applyModifiers' order (padding, then frame, then background and
// the clip), as SwiftUI's modifiers wrap a view. The element keeps its own size inside it and
// is placed by the frame's alignment (centered by default), so a VStack in a bigger frame is
// centered, as SwiftUI's frame centers the view it wraps, and a Color's fill stops at its
// padding. The box is the parent stack's child, so it takes the frame's fill and cap classes.
// data-aui-id stays on the element, like the other wraps; the runtime background and corner
// radius appliers find the box through node.auiFrameBox.
export function wrapWithFrameBox(content, node, properties, logger) {
    return finishFrameBox(makeFrameBox(node, properties, logger), content, node, properties);
}

// The frame box with its padding, frame, background, clip and effects, not yet holding the
// element: made before applyViewModifiers so the interactions it wires (actionID, hover, drop,
// help, contextMenu) cover the padding and background, as on Apple, where they come after the
// modifiers.
export function makeFrameBox(node, properties, logger) {
    const box = document.createElement("div");
    box.className = "aui-frame-box";
    if (properties.padding !== undefined) applyPadding(box, properties.padding, logger);
    if (typeof properties.frame === "object" && properties.frame !== null) {
        applyFrame(box, properties.frame, logger);
    }
    applyBoxPaint(box, properties, logger);
    applyBoxEffects(box, properties);
    node.auiFrameBox = box;
    return box;
}

// Puts `content` (the element, or its pull-to-refresh wrapper) in the box and gives the box its
// content's expansion.
export function finishFrameBox(box, content, node, properties) {
    // The `animation` transition applyAnimation armed on the element: the box carries the
    // background, corner radius, opacity, scale and rotation now, so a runtime change of those
    // eases on the box too.
    for (const name of ["transitionProperty", "transitionDuration", "transitionTimingFunction", "transitionDelay"]) {
        if (node.style[name]) box.style[name] = node.style[name];
    }
    // A control that fills its proposal in SwiftUI (a TextField's width, a List) fills its box:
    // it was marked so at build time (markGreedy).
    box.auiBoxPass = { content, properties };
    applyNegativePadding(content, properties.padding);
    markBoxExtent(box);
    box.appendChild(content);
    return box;
}

// The frame box's expansion and extent from its frame and its content (finishFrameBox); run
// again after a child of the content is inserted or removed (refreshExpansion).
function markBoxExtent(box) {
    const { content, properties } = box.auiBoxPass;
    beginPass(box);
    // Padding gives a Spacer the default spacing again (measured on macOS 27 by a reviewer's pixel probe; no fixture yet):
    // only a box with no padding is a Spacer edge.
    if (properties.padding === undefined && holdsSpacer(content)) {
        for (const name of SPACER_EDGE_CLASS_NAMES) markClass(box, name);
    }
    const frame = typeof properties.frame === "object" && properties.frame !== null ? properties.frame : {};
    const [expandsWidth, expandsHeight] = expansionOf(content, null);
    // The box's extent per axis, as SwiftUI's frame and padding give it: the frame's own size or
    // cap where it sets one; else the content's cap or fixed size plus the padding, at least the
    // frame's minimum; else it expands where the content does.
    const pad = { w: horizontalPadding(properties.padding), h: verticalPadding(properties.padding) };
    for (const a of ["w", "h"]) {
        const fixed = a === "w" ? frame.width : frame.height;
        const maximum = a === "w" ? frame.maxWidth : frame.maxHeight;
        const minimum = a === "w" ? frame.minWidth : frame.minHeight;
        if (typeof fixed === "number") {
            box.auiExtent = { ...(box.auiExtent ?? {}), [a]: { kind: "fixed", value: fixed } };
            // Its content is offered exactly this length: a stack in it shares that out (placeStackShares, theme.css).
            if (properties.padding === undefined) markClass(box, a === "w" ? "aui-box-fixed-w" : "aui-box-fixed-h");
            continue;
        }
        if (typeof maximum === "number") {
            box.auiExtent = { ...(box.auiExtent ?? {}), [a]: { kind: "cap", value: Math.max(maximum, typeof minimum === "number" ? minimum : 0) } };
            continue;
        }
        if (maximum !== undefined) continue; // infinity: the fill class
        const expands = a === "w" ? expandsWidth : expandsHeight;
        const ideal = a === "w" ? frame.idealWidth : frame.idealHeight;
        if (typeof ideal === "number") {
            // The ideal is the box's CSS size (applyFrame), not the content's: no extent is
            // recorded, and the box expands where the content does.
            if (expands) markClass(box, a === "w" ? "aui-expands-w" : "aui-expands-h");
            continue;
        }
        const known = content.auiExtent?.[a];
        const floor = typeof minimum === "number" ? minimum : 0;
        if (expands && known?.kind === "cap") {
            setExtent(box, a, "cap", Math.max(known.value + pad[a], floor));
        } else if (expands) {
            markClass(box, a === "w" ? "aui-expands-w" : "aui-expands-h");
            // A stack beside a Text whose height cap is its flex basis in a VStack (markExpansion): the box takes the
            // cap and the padding, at least the frame's minimum.
            if (a === "h" && content.classList.contains(CAP_CONTENT.h)) {
                markClass(box, CAP_CONTENT.h);
                const cap = parseFloat(content.style.getPropertyValue("--aui-cap-h")) || 0;
                box.style.setProperty("--aui-cap-h", `${Math.max(cap + pad.h, floor)}px`);
            }
            // An HStack sharing its width beside a Text (markExpansion): the box hugs it in a VStack too.
            if (a === "w" && content.classList.contains("aui-text-share-w")) markClass(box, "aui-text-share-w");
            if (a === "w" && content.classList.contains(HUGS_CONTENT_W)) markClass(box, HUGS_CONTENT_W);
        } else if (known?.kind === "fixed" && typeof minimum !== "number") {
            box.auiExtent = { ...(box.auiExtent ?? {}), [a]: { kind: "fixed", value: Math.max(known.value + pad[a], 0) } };
        }
    }
}

// The element types that fill the space they are offered in SwiftUI, in both axes or in width
// only; everything else (Text, Button, Toggle, Image, ...) keeps its own size. A view in a frame
// box takes the box's size only where it fills, so a Text in a wide frame is centered, as in
// SwiftUI. (Shapes and stacks are told by their classes: aui-shape, markExpansion.)
// Measured on macOS 27 (a view hosted alone in a 600 x 400 window): GroupBox, a segmented Picker
// and the circular ProgressView keep their content size; the lazy stacks and grids fill their
// scroll axis only (LazyVStack and LazyVGrid the width, LazyHStack and LazyHGrid the height); a
// ScrollView fills the axes it scrolls. A NavigationStack fills only through its children (with a
// List it fills both), which this list cannot see, so it is taken as filling, its usual content.
// A Form fills the width on a phone only (greedyAxes).
const GREEDY_BOTH = new Set(["List", "Table", "MapEmbed", "Map", "WebView", "VideoPlayer", "Canvas", "Chart", "GeometryReader",
    "AdaptiveView", "TabView", "NavigationStack", "NavigationSplitView", "TextEditor"]);
const GREEDY_WIDTH = new Set(["TextField", "SecureField", "Slider", "DisclosureGroup", "LazyVGrid", "LazyVStack"]);
const GREEDY_HEIGHT = new Set(["LazyHGrid", "LazyHStack"]);

// Marks an element whose type fills its proposal in SwiftUI (greedyAxes: the GREEDY_* lists and
// the ProgressView, Gauge and ScrollView cases) as expanding in those axes, so its stack or frame
// box gives it the space, as SwiftUI does for a TextField's width or a List.
export function markGreedy(node, type, properties) {
    const [greedyWidth, greedyHeight] = greedyAxes(type, properties);
    if (greedyWidth) node.classList.add("aui-expands-w");
    if (greedyHeight) node.classList.add("aui-expands-h");
}

// A LabeledContent's box of several views outside a Form (LabeledContent.js) lays them out as the LabeledContent laid
// them out before it had the box: without the even shares of an HStack (measured on macOS 27 for the LabeledContent;
// unmeasured for its views among themselves). A Form row's box is the Form's content cell and shares as an HStack.
const OWN_LABELED_BODY = (node) => node.classList.contains("aui-labeled-content-body") && node.classList.contains("aui-default-spacing");

// A ContentUnavailableView is at most 400 wide on macOS, the cap of frame(maxWidth: 400), so its stack and frame box stop
// at it; on a phone it fills the width with no cap and shares a row evenly (measured on iOS:
// contentunavailable-width-1000, 500 of 1000 beside a Color).
export function capContentUnavailable(node) {
    const { w, ...rest } = node.auiExtent ?? {};
    if (isCompactWidth()) {
        node.style.maxWidth = "";
        node.auiExtent = rest;
    } else {
        node.style.maxWidth = "min(400px, 100%)";
        node.auiExtent = { ...rest, w: { kind: "cap", value: 400 } };
    }
}

// A GroupBox card's padding across each axis, which its extent pass adds to its children's (theme.css): 5 on each side
// on macOS; 16 on a phone, where a titled box holds the title above the content and the card has none at its top.
export function groupBoxCardInset(titled) {
    if (!isCompactWidth()) return { w: 10, h: 10 };
    return { w: 32, h: titled ? 16 : 32 };
}
const hasGroupBoxTitle = (box) => [...(box?.children ?? [])].some((child) => child.classList?.contains("aui-groupbox-title"));

// What the size class decides is decided again when it changes (a phone turned, a browser window resized across the
// compact width, a host choosing a class): a Form fills its proposal only on a phone, a LabeledContent and a titled
// GroupBox fill the width only there, a GroupBox card's padding differs, so their extent passes run again, and their parents' after them (refreshExpansion).
function relayoutForSizeClass() {
    const compact = isCompactWidth();
    for (const form of document.querySelectorAll?.(".aui-form") ?? []) {
        form.classList.toggle("aui-expands-w", compact);
        form.classList.toggle("aui-expands-h", compact);
        refreshExpansion(form);
    }
    for (const unavailable of document.querySelectorAll?.(".aui-content-unavailable.aui-cap-width") ?? []) {
        capContentUnavailable(unavailable);
        refreshExpansion(unavailable.parentNode);
    }
    for (const card of document.querySelectorAll?.(".aui-groupbox-card") ?? []) {
        const box = card.parentNode;
        const titled = hasGroupBoxTitle(box);
        if (card.auiPass) card.auiPass.inset = groupBoxCardInset(titled);
        box?.classList?.toggle("aui-expands-w", compact && titled);
        refreshExpansion(card);
    }
    for (const labeled of document.querySelectorAll?.(".aui-labeled-content") ?? []) {
        labeled.classList.toggle("aui-expands-w", compact);
        refreshExpansion(labeled);
    }
}
onCompactWidthChange(relayoutForSizeClass);

// A ScrollView takes its content's size across its axis (measured on macOS: scrollview-vertical-in-hstack hugs its
// 100-wide content, scrollview-vertical-expanding-content fills beside a fixed view because its content fills), so
// it expands across when its content does. Called by ScrollView.js once the content is built, and again by
// refreshExpansion after a view is inserted into or removed from the content. Across its axis only this pass marks
// the ScrollView (greedyAxes marks it along), so the class is set or taken off here.
export function markScrollContent(scroll, content, axis) {
    scroll.auiScrollPass = { content, axis };
    const [width, height] = expansionOf(content, null);
    if (axis === "vertical") scroll.classList.toggle("aui-expands-w", width);
    if (axis === "horizontal") scroll.classList.toggle("aui-expands-h", height);
}

// A GeometryReader offers its content its whole size (measured on macOS, geometry-fills-with-flexible-content): content
// that fills a way (an unframed Color, a frame's maxWidth infinity, a stack that expands) is stretched that way; content
// with a cap (a frame's finite maxWidth) grows to it (theme.css) and, like fixed-size content, keeps the reader's
// alignment, `place` (CSS place-self). Called by GeometryReader.js once the content is built, and again by
// refreshExpansion after a view is inserted into or removed from the content.
export function markReaderContent(reader, content, place) {
    reader.auiReaderPass = { content, place };
    const [width, height] = expansionOf(content, null);
    // The stretch an earlier pass set is taken off first (place-self alone sets both again).
    content.style.justifySelf = "";
    content.style.alignSelf = "";
    content.style.placeSelf = place;
    if (width && !content.classList.contains("aui-cap-width")) content.style.justifySelf = "stretch";
    if (height && !content.classList.contains("aui-cap-height")) content.style.alignSelf = "stretch";
}

function greedyAxes(type, properties, node = null) {
    if (GREEDY_BOTH.has(type)) return [true, true];
    if (GREEDY_WIDTH.has(type)) return [true, false];
    if (GREEDY_HEIGHT.has(type)) return [false, true];
    // A Form fills its proposal on a phone, an iOS inset-grouped list that scrolls (measured on iOS: form-rows-hug, a Form
    // and a Color in a VStack 200 tall are 100 and 100); on macOS it hugs its rows unless one fills (measured on macOS
    // 27, form-rows-hug), as a VStack does (placeFormRows).
    if (type === "Form") return [isCompactWidth(), isCompactWidth()];
    // A LabeledContent fills the width on a phone, its content at the trailing edge (measured on iOS:
    // labeledcontent-hugs-in-vstack); on macOS it hugs its title and content.
    if (type === "LabeledContent") return [isCompactWidth(), false];
    // A titled GroupBox fills the width on a phone, so it takes an even share of an HStack (measured on iOS:
    // groupbox-titled-in-hstack, 150 of 300 beside a Color); an untitled one hugs its content, as on macOS.
    if (type === "GroupBox") return [isCompactWidth() && (typeof properties.title === "string" || hasGroupBoxTitle(node)), false];
    if (type === "ProgressView") {
        // A bar fills the width; SwiftUI's automatic style draws a spinner of its content size
        // (62 x 53 with a title, measured on macOS 27) while there is no progress.
        if (properties.progressViewStyle === "linear") return [true, false];
        const value = properties.value;
        const determinate = typeof value === "number" && value >= 0 && value <= (properties.total ?? 1);
        return [properties.progressViewStyle !== "circular" && determinate, false];
    }
    if (type === "Gauge") return [!(typeof properties.style === "string" && properties.style.includes("Circular")), false];
    if (type === "ScrollView") {
        // As ScrollView.js reads it: a non-string axis scrolls vertically. Across its axis a ScrollView takes its
        // content's size, so it fills that way only when the content does (markScrollContent).
        const axis = typeof properties.axis === "string" ? properties.axis : "vertical";
        return [axis !== "vertical", axis !== "horizontal"];
    }
    // A type registered by an add-on says itself whether it fills its proposal (ActionUIAddOn.js): the construction may
    // have greedyAxes(properties, node), returning [fillsWidth, fillsHeight]. Only true counts, and a hook that throws
    // counts as filling neither way, so one add-on cannot stop the layout pass of the views after it.
    const own = getConstruction(type)?.greedyAxes;
    if (typeof own === "function") {
        let axes = null;
        try {
            axes = own(properties ?? {}, node);
        } catch {
            axes = null;
        }
        if (Array.isArray(axes)) return [axes[0] === true, axes[1] === true];
    }
    return [false, false];
}

// Whether a stack child (its outermost node) expands in width and in height, as SwiftUI's
// views do: a Color or shape with no fixed size in that axis, a frame that fills or caps it,
// a container one of whose children does (markExpansion), a Spacer along its stack's axis, and a
// Divider across it.
export function expansionOf(child, parentAxis) {
    const c = child.classList;
    if (!c || c.contains(COLLAPSED_CLASS)) return [false, false];
    // A Spacer expands along its stack; in a ZStack (no axis) it expands both ways, as in SwiftUI
    // (measured on macOS and iOS, spacer-in-zstack-fills).
    if (c.contains("aui-spacer")) {
        if (parentAxis === null) return [true, true];
        return [parentAxis === StackAxis.Horizontal, parentAxis === StackAxis.Vertical];
    }
    // A Divider fills across its stack: a vertical rule in an HStack, a horizontal one in a VStack.
    if (c.contains("aui-divider")) {
        return [parentAxis === StackAxis.Vertical, parentAxis === StackAxis.Horizontal];
    }
    const shape = c.contains("aui-shape");
    // A Divider behind padding or an overlay or background view fills across its stack too (macOS 27: a padded one
    // spans its VStack, a background colors the line across it).
    const across = parentAxis !== null && dividerFillsAcross(child, parentAxis);
    const width = (shape && !child.style.width) || c.contains("aui-fill-width") || c.contains("aui-cap-width")
        || c.contains("aui-expands-w") || (across && parentAxis === StackAxis.Vertical);
    const height = (shape && !child.style.height) || c.contains("aui-fill-height") || c.contains("aui-cap-height")
        || c.contains("aui-expands-h") || (across && parentAxis === StackAxis.Horizontal);
    return [width, height];
}

// Whether `child` shows a Divider that fills across a stack of `parentAxis`: the Divider in an overlay or background
// view's wrapper, or in a frame box that sets no width (in a VStack; no height in an HStack) of its own, or both.
function dividerFillsAcross(child, parentAxis) {
    let node = child;
    if (node.classList?.contains("aui-decorated")) node = node.auiCarrier;
    if (node && node !== child && node.classList?.contains("aui-divider")) return true;
    if (!node?.classList?.contains("aui-frame-box")) return false;
    const { content, properties = {} } = node.auiBoxPass ?? {};
    if (!content?.classList?.contains("aui-divider")) return false;
    const frame = typeof properties.frame === "object" && properties.frame !== null ? properties.frame : {};
    const sizes = parentAxis === StackAxis.Vertical ? [frame.width, frame.maxWidth] : [frame.height, frame.maxHeight];
    return sizes.every((size) => size === undefined);
}

// A stack or ZStack expands in an axis when one of its children does, as in SwiftUI (a VStack
// holding a Color fills what it is offered): marked with aui-expands-w / aui-expands-h, which
// the parent stack and the frame box read. Where every child's extent in an axis is known (a
// fixed size, or a cap such as a frame's maxWidth or ContentUnavailableView's 400), the
// container's own extent follows, as SwiftUI's stacks compute it: the sum along the stack plus
// its spacing, the largest across it. Then an expanding container is capped there (aui-cap-*
// and a max size, as a frame's maxWidth is) instead of expanding without limit, and a container
// that does not expand records its fixed size for its own parent. `inset` adds a container's
// own CSS padding (a GroupBox card's 5 on each side). Called once the children are built.
export function markExpansion(node, inset = { w: 0, h: 0 }) {
    if (node.classList.contains("aui-grid-explicit")) {
        markGridTracks(node);
        return;
    }
    const zstack = node.classList.contains("aui-zstack");
    if (!node.classList.contains("aui-stack") && !zstack) return;
    beginPass(node);
    node.auiPass = { inset };
    if (node.classList.contains("aui-form")) placeFormRows(node);
    const axis = zstack ? null : (node.dataset.auiAxis ?? null);
    let children = layoutChildren(node);
    if (!zstack) markSpacerEdges(node, axis, children);
    // A ZStack's Spacers expand it both ways only when it holds nothing else (spacer-in-zstack-fills); beside
    // another view they take no room, and the ZStack keeps that view's size (measured on macOS 27).
    if (zstack && children.some((child) => !child.classList.contains("aui-spacer") && !isEmptyView(child))) {
        children = children.filter((child) => !child.classList.contains("aui-spacer"));
    }
    // Not a safeAreaInset's wrapper: its content takes what the inset view leaves (measured on macOS: a LazyVGrid with a
    // 50-wide trailing inset is 342 of 400).
    if (!zstack && !node.classList.contains("aui-safe-area-inset")) placeLazyGridShares(node, axis, children);
    if (!zstack && !node.classList.contains("aui-safe-area-inset")) placeStackShares(node, axis, children);
    if (!zstack && !node.classList.contains("aui-safe-area-inset")) placeNestedLazyGridStacks(node, axis, children);
    let width = false;
    let height = false;
    for (const child of children) {
        const [childWidth, childHeight] = expansionOf(child, axis);
        width ||= childWidth;
        height ||= childHeight;
    }
    // A lazy stack gives each child its ideal length along its axis and does not grow there (measured on macOS:
    // lazyvstack-expanding-child), so a child that fills that way does not make it fill (theme.css).
    if (node.classList.contains("aui-lazyvstack")) height = false;
    if (node.classList.contains("aui-lazyhstack")) width = false;
    // An HStack that fills its height only through its Dividers takes an even share of a VStack's height with its
    // content as its minimum, as SwiftUI shares it (measured on macOS: divider-hstack-height, 30 and 30 of 60 beside a
    // Color), where a flex basis of its content would add the content to its share (theme.css). A padded Divider or one
    // with a background view counts as one (macOS 27: 30 and 30 of 60 too).
    if (height && axis === StackAxis.Horizontal
        && children.every((child) => child.classList?.contains("aui-divider") || dividerFillsAcross(child, axis)
            || !expansionOf(child, axis)[1])) {
        markClass(node, "aui-fills-height-by-dividers");
    }
    const along = (a) => (a === "w" ? axis === StackAxis.Horizontal : axis === StackAxis.Vertical);
    // A container that fills an axis by type (a Form, a LazyVStack) is not held to its children.
    const [greedyWidth, greedyHeight] = greedyAxes(node.dataset?.auiType, {}, node);
    // Whether every child that fills the width fills it only up to its content (HUGS_CONTENT_W): then so does the stack.
    // A desktop Form of such rows hugs them and is centered, as a Form of rows that do not fill (measured on macOS 27:
    // a Form of an HStack of "Row" and a Color capped at 40 puts the Color at 147 of 300).
    const hugsWidth = width && children.every((child) => !expansionOf(child, axis)[0] || child.classList.contains(HUGS_CONTENT_W));
    if (hugsWidth && node.classList.contains("aui-form") && !greedyWidth) width = false;
    for (const [a, expands] of [["w", width], ["h", height]]) {
        const extents = children.map((child) => extentOf(child, a, axis));
        const greedy = a === "w" ? greedyWidth : greedyHeight;
        // Not a Form with a title column: its rows' caps are for the content column, and the Form is wider by its titles
        // (measured on macOS: a Form of a titled row and a Color capped at 100 keeps the Color 100 wide).
        if (expands && a === "w" && !greedy && !along(a) && !node.classList.contains("aui-form-titled")
            && extents.some((e) => e.kind === "cap")
            && extents.every((e) => e.kind === "cap" || e.kind === "fixed" || e.kind === "unknown")
            && extents.some((e) => e.kind === "unknown")) {
            capByContent(node, a, extents, inset);
            continue;
        }
        // Across its height, a stack of capped views beside a Text is as tall as the larger of the largest cap and the
        // Text (measured on macOS 27: an HStack of a large title and a Color capped at 20 is 31 tall, of a body Text
        // and that Color 20). A Text's height is known only after it wraps, so the stack stays a filling one for its
        // parent's pass, and in a VStack theme.css gives it the cap as its flex basis with its content as the floor
        // (--aui-cap-h); a max-height would beat that floor and let a tall Text spill over the next view.
        // A child that is itself such a stack is both: its cap, and its content's height (macOS 27: a LabeledContent of
        // an HStack of "Hi" and a Color capped at 20 is a 20-tall Form row, of a long Text and that Color the Text's 48).
        const capsWithContent = a === "h" ? extents.map((e, i) => (e.kind === "unbounded" && children[i].classList.contains(CAP_CONTENT.h)
            ? { kind: "cap", value: parseFloat(children[i].style.getPropertyValue("--aui-cap-h")) || 0, content: true } : e)) : extents;
        if (expands && a === "h" && !greedy && !along(a)
            && capsWithContent.some((e) => e.kind === "cap")
            && capsWithContent.every((e) => e.kind === "cap" || e.kind === "fixed" || e.kind === "unknown")
            && capsWithContent.some((e) => e.kind === "unknown" || e.content)) {
            const most = capsWithContent.reduce((largest, e) => (e.kind === "unknown" ? largest : Math.max(largest, e.value)), 0);
            markClass(node, "aui-expands-h");
            markClass(node, CAP_CONTENT.h);
            node.style.setProperty("--aui-cap-h", `${most + inset.h}px`);
            continue;
        }
        // Along its width, an HStack of views capped in width beside a Text offers each view an even share and sizes
        // the caps first, as SwiftUI does (measured on macOS 27: a large title beside a Color capped at 40 is 112 wide
        // and centered; a long Text beside a Color capped at 200 gets 146 of 300, the Color 146). It stays a filling
        // view for its parent's pass, and in a VStack theme.css lets it hug its content (aui-text-share-w). Not a
        // LabeledContent, whose content goes to the trailing edge.
        if (a === "w") {
            for (const child of children) {
                child.style?.setProperty("--aui-cap-basis", "");
                child.style?.setProperty("--aui-text-share", "");
                child.style?.setProperty("--aui-fill-share", "");
                child.style?.setProperty("--aui-pad-basis", "");
            }
        }
        // A row of Buttons and Menus that keep their titles on one line, with nothing else but Spacers: theme.css shares
        // it evenly on a desktop, as SwiftUI offers each the same width (aui-control-row).
        if (a === "w" && axis === StackAxis.Horizontal && rowOfOneLineControls(children)) markClass(node, "aui-control-row");
        if (expands && a === "w" && axis === StackAxis.Horizontal && !greedy
            && !node.classList.contains("aui-labeled-content") && !OWN_LABELED_BODY(node)
            && extents.some((e) => e.kind === "cap")
            && extents.every((e) => e.kind === "cap" || e.kind === "fixed" || e.kind === "unknown")
            && extents.some((e) => e.kind === "unknown")) {
            shareTextBesideCaps(node, extents, children);
            continue;
        }
        // Beside a view that fills the width (a Color), a Text is offered an even share too and wraps in it, and the
        // filling view takes what the Text leaves (measured on macOS 27: a long Text beside a filling Color in 300 is
        // 144 wide, the Color 156; beside a Color 50 wide and a filling one, 124 and 126; a short Text keeps its width).
        // Not beside a Spacer, which SwiftUI sizes last (the Text then takes the row less the Spacer's minimum). Not a
        // safeAreaInset's wrapper, whose inset view is sized first (macOS 27: a long Text inset at the leading edge of a
        // filling Color in 300 is 263 wide, the Color 29).
        if (expands && a === "w" && axis === StackAxis.Horizontal && !greedy
            && !node.classList.contains("aui-labeled-content") && !OWN_LABELED_BODY(node) && !node.classList.contains("aui-safe-area-inset")
            && extents.some((e) => e.kind === "unknown")
            && extents.some((e, i) => e.kind === "unbounded" && fillsWidth(children[i]))
            && extents.every((e, i) => e.kind !== "unbounded" || fillsWidth(children[i]))) {
            shareTextBesideFill(node, extents, children);
            continue;
        }
        // Views that fill the width share it evenly with their padding inside the share, as SwiftUI offers each the
        // same width (measured on iOS 27.2: a Color padded by 20 beside a Color in 402 is 201 with its padding, 161
        // without). Flexbox adds the padding on top of an even share instead, so each filling view starts from the
        // largest padding among them, which the even share then follows.
        if (expands && a === "w" && axis === StackAxis.Horizontal && !greedy
            && !node.classList.contains("aui-labeled-content") && !OWN_LABELED_BODY(node)) sharePaddedFill(node, extents, children);
        // The same down a VStack (measured on macOS 27 and iOS 27.2: an empty Table with the default padding beside a
        // Color in 280 gets 140 with its padding, the Color 140, table-empty-padded-in-vstack).
        if (a === "h" && axis === StackAxis.Vertical) {
            for (const child of children) child.style?.setProperty("--aui-pad-basis-h", "");
            if (expands && !greedy) sharePaddedFillDown(children, extents);
        }
        if (greedy || extents.some((e) => e.kind === "unknown" || e.kind === "unbounded")) {
            // A container that fills by type keeps the class markGreedy gave it: a pass that marked it for a filling
            // child takes it off first (beginPass), so a later pass with no such child marks it again.
            if (expands || greedy) markClass(node, a === "w" ? "aui-expands-w" : "aui-expands-h");
            if (expands && a === "w" && hugsWidth && !greedy) markClass(node, HUGS_CONTENT_W);
            continue;
        }
        const values = extents.map((e) => e.value);
        let total;
        if (along(a)) {
            total = values.reduce((sum, value) => sum + value, 0) + spacingTotal(node, axis, children);
        } else {
            total = values.reduce((most, value) => Math.max(most, value), 0);
        }
        total += inset[a];
        setExtent(node, a, expands ? "cap" : "fixed", total);
        if (expands && a === "w" && children.some((child) => child.classList.contains(CAP_CONTENT.w))) markClass(node, CAP_CONTENT.w);
    }
}

// Across a stack, children that fill only up to a cap beside ones sized by their content (a Text, a GroupBox's title)
// cap the stack at the largest cap, as SwiftUI's stack is capped (measured on macOS: groupbox-titled-capped-in-hstack,
// the GroupBox 110 with its padding beside a filling Color, where the web gave it an even share; a VStack of a Text
// and a Color capped at 100 is 100 wide, and a Text wider than that wraps in it). Only across the width: a Text or a
// Button taller than a height cap keeps its height in SwiftUI (an HStack of a large title and a Color capped at 20 is
// 31 tall), and WebKit lets max-height win over a min-height floor, so a height cap would let them spill over the next
// view. Across its width the stack is at least its content's narrowest width (measured on macOS: beside a Color capped at 20 a VStack holding a Button "OK"
// is the Button's 43 wide, one holding a Checkbox its 54, and one holding an Image its 17). The floor class goes on
// to a stack capped by such a stack (markExpansion) and to its decoration (syncDecoratedExtent), so neither holds it
// narrower.
const CAP_CONTENT = { w: "aui-cap-content-w", h: "aui-cap-content-h" };
// An HStack of views capped in width beside a Text (markExpansion), sized as SwiftUI offers it: each capped view and
// each Text grows from 0 by an even share of the width, up to its cap or its own width, and what one cannot take goes
// to the others (flexbox, theme.css). That is SwiftUI's order: the least flexible first, each offered an even share
// of what is left (macOS 27: a long Text beside Colors capped at 60 and 200 in 300 gives the Colors 60 and 112). A
// capped view's width is its cap, for the stack's own size when it hugs its content.
// Not a view whose width is its own CSS width rather than its content's (a Divider's 1, a circular Gauge's 58, an
// indeterminate bar's 100%): growing from 0 up to its content's width would leave it 0 wide.
// Such a stack fills its width only up to its content's width, as SwiftUI's HStack does, and so does a stack (a
// LabeledContent, a VStack, a Section) whose views that fill the width all fill it that way (markExpansion).
const HUGS_CONTENT_W = "aui-hugs-content-w";
const OWN_WIDTH_CLASSES = ["aui-divider", "aui-gauge-circular", "aui-progress", "aui-progress-bar"];
function shareTextBesideCaps(node, extents, children) {
    children.forEach((child, i) => {
        if (extents[i].kind === "cap") child.style?.setProperty("--aui-cap-basis", `${extents[i].value}px`);
        if (extents[i].kind === "unknown" && !OWN_WIDTH_CLASSES.some((name) => child.classList?.contains(name))) {
            child.style?.setProperty("--aui-text-share", "1");
        }
    });
    markClass(node, "aui-expands-w");
    markClass(node, "aui-text-share-w");
    markClass(node, HUGS_CONTENT_W);
}

// A stack child that fills the width as a view does, not as a Spacer (a Spacer, or a frame box or Group of Spacers),
// and not only up to its content (HUGS_CONTENT_W: a desktop Form of such rows still hugs them, macOS 27).
function fillsWidth(child) {
    if (child.classList?.contains("aui-spacer") || child.classList?.contains("aui-spacer-leading")
        || child.classList?.contains("aui-spacer-trailing") || child.classList?.contains(HUGS_CONTENT_W)) return false;
    const content = child.classList?.contains("aui-frame-box") ? child.auiBoxPass?.content : null;
    return !(content && holdsSpacer(content));
}

// An HStack of a Text beside views that fill the width (markExpansion): the Text, the capped views and the filling
// views each grow from 0 by an even share (flexbox, theme.css); the Text stops at its own width (and WrapWidth.js holds
// a wrapped one to its longest line), and the filling views take the rest.
function shareTextBesideFill(node, extents, children) {
    children.forEach((child, i) => {
        if (extents[i].kind === "cap") child.style?.setProperty("--aui-cap-basis", `${extents[i].value}px`);
        if (extents[i].kind === "unbounded") child.style?.setProperty("--aui-fill-share", "1");
        if (extents[i].kind === "unknown" && !OWN_WIDTH_CLASSES.some((name) => child.classList?.contains(name))) {
            child.style?.setProperty("--aui-text-share", "1");
        }
    });
    markClass(node, "aui-expands-w");
    markClass(node, "aui-fill-share-w");
    // A padded filling view: the Text and the filling views all start from the largest padding, so each is offered
    // the same even share (measured on iOS 27.2: a padded Text, a Color padded by 30 and a Color in 402 give the two
    // Colors 171 and 170).
    const sharing = children.filter((child, i) => extents[i].kind === "unbounded"
        || (extents[i].kind === "unknown" && child.style?.getPropertyValue("--aui-text-share")));
    const most = children.reduce((largest, child, i) => (extents[i].kind === "unbounded"
        ? Math.max(largest, framedHorizontalPadding(child)) : largest), 0);
    if (most > 0) for (const child of sharing) child.style?.setProperty("--aui-pad-basis", `${most}px`);
}

// The horizontal padding a filling view holds in its frame boxes (its padding, and frames around it).
function framedHorizontalPadding(view) {
    let total = 0;
    for (let box = view; box?.classList?.contains("aui-frame-box"); box = box.auiBoxPass?.content) {
        total += horizontalPadding(box.auiBoxPass?.properties?.padding);
    }
    return total;
}

// An HStack whose views all fill the width or have a fixed one, some filling views padded (markExpansion): each
// filling view gets the largest padding as its flex basis (--aui-pad-basis, theme.css), so the even share flexbox adds
// to it comes out the same width for each, padding included.
function sharePaddedFill(node, extents, children) {
    if (!extents.every((e, i) => e.kind === "fixed" || (e.kind === "unbounded" && fillsWidth(children[i])))) return;
    const fills = children.filter((child, i) => extents[i].kind === "unbounded");
    const most = fills.reduce((largest, child) => Math.max(largest, framedHorizontalPadding(child)), 0);
    if (fills.length < 2 || most === 0) return;
    for (const child of fills) child.style?.setProperty("--aui-pad-basis", `${most}px`);
}

// The vertical padding a filling view holds in its frame boxes.
function framedVerticalPadding(view) {
    let total = 0;
    for (let box = view; box?.classList?.contains("aui-frame-box"); box = box.auiBoxPass?.content) {
        total += verticalPadding(box.auiBoxPass?.properties?.padding);
    }
    return total;
}

// A VStack child that fills the height as a view does, not as a Spacer (a Spacer, or a frame box or Group of Spacers).
function fillsHeight(child) {
    if (child.classList?.contains("aui-spacer") || child.classList?.contains("aui-spacer-leading")
        || child.classList?.contains("aui-spacer-trailing")) return false;
    const content = child.classList?.contains("aui-frame-box") ? child.auiBoxPass?.content : null;
    return !(content && holdsSpacer(content));
}

// A VStack whose views fill the height (not a Spacer), have a fixed one or take their content's (a Text, sized first, as
// SwiftUI sizes the least flexible view first), some filling views padded (markExpansion): each filling view gets the largest
// padding as its flex basis (--aui-pad-basis-h, theme.css), so the even share of the rest comes out the same height for
// each, padding included. Not with a capped view, which SwiftUI sizes between the two.
function sharePaddedFillDown(children, extents) {
    if (!extents.every((e, i) => e.kind === "fixed" || e.kind === "unknown" || (e.kind === "unbounded" && fillsHeight(children[i])))) return;
    const fills = children.filter((child, i) => extents[i].kind === "unbounded");
    const most = fills.reduce((largest, child) => Math.max(largest, framedVerticalPadding(child)), 0);
    if (fills.length < 2 || most === 0) return;
    for (const child of fills) child.style?.setProperty("--aui-pad-basis-h", `${most}px`);
}

function capByContent(node, a, extents, inset) {
    const most = extents.reduce((largest, e) => (e.kind === "unknown" ? largest : Math.max(largest, e.value)), 0);
    setExtent(node, a, "cap", most + inset[a]);
    markClass(node, CAP_CONTENT.w);
}

// A Form on macOS lays out its rows in two columns (measured on macOS 27: form-rows-hug, form-empty-control-title,
// form-title-on-content-bottom): a row with a title (a LabeledContent, a Picker or TextField, whose title makes the
// column even when empty) puts it in a label column at its trailing edge, and its content in a content column at
// its leading edge, the title on the content's baseline; a row without one sits in the content column. The Form
// hugs its columns unless a row fills, and its rows are 8 apart; a Section adds no space of its own, its rows are
// the Form's (its header one of them), and a Spacer row takes the height the Form has to spare. So the Form is a CSS
// grid on a desktop width (theme.css): each row is marked here, a titled row a subgrid across both columns, and the
// rows' track sizes are listed in --aui-form-rows, a Spacer's flexible. Called by markExpansion, so again after a
// view is inserted or removed. A phone lays the same rows out as iOS's inset-grouped list (placePhoneFormRows).
const FORM_TITLES = ["aui-labeled-content-title", "aui-field-label"];
function formRows(node) {
    const rows = [];
    for (const child of node.children) {
        if (child.classList.contains("aui-overlay")) continue; // floats above the window (layoutChildren)
        if (child.classList.contains(COLLAPSED_CLASS)) continue; // no row, nor are the rows of a collapsed Section
        const contents = child.classList.contains("aui-group") || child.classList.contains("aui-section");
        child.classList.toggle("aui-form-contents", contents);
        if (contents) rows.push(...formRows(child));
        else rows.push(child);
    }
    return rows;
}
// A LabeledContent or a control's labeled field, unless its labels are hidden (it then has no title). A switch Toggle's
// title goes in the label column too, where a checkbox keeps its title beside the box (measured on macOS 27: a switch
// titled "On" at 110 of a Form whose other rows start at 136, a checkbox at 136).
function hasFormTitle(node) {
    const switchTitle = node.classList.contains("aui-toggle-switch");
    return [...node.children].some((child) => FORM_TITLES.some((name) => child.classList?.contains(name))
        || (switchTitle && child.classList?.contains("aui-toggle-title")));
}
// The titled view a padding box wraps, or null. Padded, a LabeledContent keeps its title and content in the Form's columns:
// its leading padding widens its title's cell, its trailing padding its content's cell, and the Form stays centered
// (measured on macOS 27: padding 10 on a LabeledContent beside a longer title moves every row's content 5 left, the
// content column 10 wider; leading padding 40 moves it 3 right, the label column 6 wider). theme.css makes the box a
// subgrid around the view's own subgrid, whose padding adds to the edge columns just so. A frame that sets a size is
// left out: it would fight the columns.
function formBoxedTitled(row) {
    const pass = row.classList.contains("aui-frame-box") ? row.auiBoxPass : null;
    if (!pass || pass.properties.frame !== undefined || !pass.content?.classList) return null;
    return hasFormTitle(pass.content) ? pass.content : null;
}
function placeFormRows(form) {
    const rows = formRows(form);
    let titled = false;
    for (const row of rows) {
        const boxed = formBoxedTitled(row);
        const hasTitle = boxed !== null || hasFormTitle(row);
        row.classList.add("aui-form-row");
        row.classList.toggle("aui-form-row-titled", hasTitle);
        row.classList.toggle("aui-form-row-boxed", boxed !== null);
        // Cleared again when the view loses its title (a default Toggle drawn as a checkbox after a switch).
        const inner = row.classList.contains("aui-frame-box") ? row.auiBoxPass?.content : null;
        inner?.classList?.toggle("aui-form-row-titled", boxed !== null);
        inner?.classList?.toggle("aui-form-boxed-titled", boxed !== null);
        titled ||= hasTitle;
    }
    form.classList.toggle("aui-form-titled", titled);
    // Only the shown rows take tracks: a hidden one (an EmptyView, a view hidden by display) takes no cell, and its
    // track would be left empty at the end, a gap with it.
    const shown = rows.filter((row) => !isEmptyView(row) && row.style?.display !== "none");
    placeFormGaps(shown);
    // A row that fills its height (a VStack of a Spacer and a Text) takes the Form's free height (measured on macOS 27:
    // in a 400-tall frame such a row puts its Text at 348 and the next row at 372). A Spacer row takes it only when no
    // other row fills: beside one it keeps its minimum (Color, that VStack, Spacer, Color puts the Text at 348 too).
    // An unframed Color fills too (macOS 27: a Color row between two Colors spans the free height); one with a set or
    // capped height does not.
    // A row of capped views beside a Text (aui-cap-content-h, markExpansion) is no filling row: it is as tall as the
    // larger of its cap and its content (macOS 27: a LabeledContent, or an HStack of a Text, with a Color capped at 50
    // is 50). A titled one gets a track that grows to its cap, so the title on the content's bottom edge (on its
    // baseline) still adds its descent below; an untitled one has its own height (theme.css) in an auto track, as
    // a row stretched across the track would be 3 taller when pulled up to a 5-point gap. In a vertical ScrollView the
    // row is its content's height (macOS 27: 16), so theme.css sets --aui-form-row-caps to 0 there and the cap is off.
    const capped = (row) => row.classList.contains(CAP_CONTENT.h);
    const fills = (row) => !capped(row) && (row.classList.contains("aui-expands-h") || row.classList.contains("aui-fill-height")
        || (row.classList.contains("aui-shape") && !row.style.height && !row.style.maxHeight));
    const flexible = shown.some(fills) ? fills : (row) => row.classList.contains("aui-spacer");
    // A titled capped row whose content is on a Text's line (a stack of a Text beside caps, or a capped Text) is as tall
    // as that content, the title on the Text's baseline (macOS 27: a LabeledContent of an HStack of "Hi" and a Color
    // capped at 20 is 20, of a Text capped at 50 is 50). theme.css sets it from its top (aui-form-row-on-text), pulled
    // up by its gap's margin, so its track is that much less than its cap, or the next row would be that much lower.
    // Other content (a VStack of Colors, a padded Color) has the title on its bottom edge and is taller by the title's
    // descent (macOS 27: 83 for Colors capped at 50 and 30), as the row stretched across its cap's track is.
    const onText = (row) => [...row.children].some((child) => child.classList?.contains(CAP_CONTENT.h)
        || (child.classList?.contains("aui-frame-box") && child.auiBoxPass?.content?.classList?.contains("aui-text")));
    for (const row of rows) {
        // A padded titled view's own views, not the view itself (capped beside its title even when not on text).
        const views = row.classList.contains("aui-form-row-boxed") ? row.auiBoxPass.content : row;
        row.classList.toggle("aui-form-row-on-text", capped(row) && row.classList.contains("aui-form-row-titled") && onText(views));
    }
    const capOf = (row) => {
        const cap = row.style.getPropertyValue("--aui-cap-h");
        const pull = row.classList.contains("aui-form-row-on-text") ? FORM_GAP_PULLS.find(([name]) => row.classList.contains(name))?.[1] ?? 0 : 0;
        return pull > 0 ? `(${cap} - ${pull}px)` : cap;
    };
    const tracks = shown.map((row) => (flexible(row) ? "minmax(0, 1fr)"
        : capped(row) && row.classList.contains("aui-form-row-titled") ? `minmax(max-content, calc(${capOf(row)} * var(--aui-form-row-caps, 1)))`
        : "auto"));
    form.style.setProperty("--aui-form-rows", tracks.length > 0 ? tracks.join(" ") : "none");
    placePhoneFormRows(form);
}

// A phone Form row of a set height under 22 takes more than 15 above and below, so it is 52 (theme.css gives every
// other row a minimum height of 22 instead, which would stretch it). Its height is its recorded extent: a frame's, also
// with padding, or a stack's of such views; a Divider is a 1-point line.
function setPhoneRowPad(row) {
    const extent = extentOf(row, "h", StackAxis.Vertical);
    const height = row.classList.contains("aui-divider") ? 1 : extent.kind === "fixed" ? extent.value : NaN;
    row.style.setProperty("--aui-form-row-pad", height < 22 ? `${(52 - height) / 2}px` : "");
}

// On a phone a Form is iOS's inset-grouped list (measured on iOS 26: form-rows-hug, form-text-row-spacing,
// form-section-spacer): its rows are in groups 35 apart, the first 35 from the top; a Section is a group, and so is each
// run of rows outside a Section. A Section's header is between its card and the one before, which are then 58 apart
// with a one-line header, and a first card under a header is 40.33 from the top (iOS 27.2, iPhone 18 Pro:
// Form.headerProbe): the header's track is 31 (theme.css), so 27 before it, or 9.33 in the first group. A Section with
// no rows and no header takes no place, and the next group is the first if it was (Form.emptySectionProbe). A row is
// at least 52 tall, its content 15 from its top and bottom and centered: a
// row of a set height under 22 gets the margins that make it 52 here, and every other row has a minimum height of 22
// (theme.css), so a row is 52 also in a Form that scrolls, where its track has no room to grow. Each
// group is a rounded card behind its rows. theme.css lays the Form out as a grid with the tracks listed here in
// --aui-form-phone-rows: a gap before each group (35, or before a header 27 or 9.33), the Section's header, then a
// track per row. Each row and header
// gets its line (--aui-form-line), and each card the lines it spans (--aui-form-card on a Section; the Form's own
// ::before and ::after draw the cards of the first and the last run of rows outside a Section, so a run between two
// Sections has none). The variables are set at every size; only the phone's rules read them.
function placePhoneFormRows(form) {
    const groups = [];
    const loose = () => {
        const last = groups[groups.length - 1];
        if (last?.section === null) return last;
        const group = { section: null, header: null, rows: [] };
        groups.push(group);
        return group;
    };
    const shown = (row) => !isEmptyView(row) && row.style?.display !== "none";
    const visit = (node) => {
        for (const child of node.children) {
            if (child.classList.contains("aui-overlay") || child.classList.contains(COLLAPSED_CLASS)) continue;
            if (child.classList.contains("aui-section")) {
                const header = [...child.children].find((c) => c.classList.contains("aui-section-header")) ?? null;
                groups.push({ section: child, header, rows: formRows(child).filter((row) => row !== header && shown(row)) });
            } else if (child.classList.contains("aui-group")) {
                visit(child);
            } else if (shown(child)) {
                loose().rows.push(child);
            }
        }
    };
    visit(form);
    const tracks = [];
    const cards = [];
    let firstGroup = true;
    for (const group of groups) {
        if (!group.header && group.rows.length === 0) {
            if (group.section) group.section.style.setProperty("--aui-form-card", "");
            continue;
        }
        const first = firstGroup;
        firstGroup = false;
        if (group.header) {
            tracks.push(first ? "9.33px" : "27px");
            tracks.push("min-content");
            group.header.style.setProperty("--aui-form-line", String(tracks.length));
        } else {
            tracks.push("35px");
        }
        const firstLine = tracks.length + 1;
        for (const row of group.rows) {
            // The last row of a card draws no separator under it; the first and the last round a pressed row to the
            // card (theme.css).
            row.classList.toggle("aui-form-row-card-first", row === group.rows[0]);
            row.classList.toggle("aui-form-row-card-last", row === group.rows[group.rows.length - 1]);
            tracks.push("min-content");
            row.style.setProperty("--aui-form-line", String(tracks.length));
            setPhoneRowPad(row);
            if (row.classList.contains("aui-disclosure")) placePhoneDisclosureRows(row);
        }
        const span = group.rows.length > 0 ? `${firstLine} / ${tracks.length + 1}` : null;
        // An empty value takes the property off.
        if (group.section) group.section.style.setProperty("--aui-form-card", span ?? "");
        else if (span) cards.push(span);
    }
    form.style.setProperty("--aui-form-card-first", cards[0] ?? "");
    form.style.setProperty("--aui-form-card-last", cards.length > 1 ? cards[cards.length - 1] : "");
    // 35 below the last group too, where the Form has the room: a scrolling Form's height is its frame's, and
    // padding would make the rows share less than that.
    if (tracks.length > 0) tracks.push("minmax(0, 35px)");
    form.style.setProperty("--aui-form-phone-rows", tracks.length > 0 ? tracks.join(" ") : "none");
}

// A DisclosureGroup row's children are rows of their own on iOS, and so are those of a DisclosureGroup among them
// (theme.css draws them in its row). aui-form-disclosure marks each DisclosureGroup laid out so, and not one in a
// row's stack, which keeps the DisclosureGroup's own phone layout.
export function placePhoneDisclosureRows(disclosure) {
    disclosure.classList.add("aui-form-disclosure");
    const content = [...disclosure.children].find((child) => child.classList.contains("aui-disclosure-content"));
    for (const child of content?.children ?? []) {
        setPhoneRowPad(child);
        if (child.classList.contains("aui-disclosure")) placePhoneDisclosureRows(child);
    }
}

// Rows of a Form are 8 apart, less where a row's edge holds text (measured on macOS 27: form-text-row-spacing and
// recordings of Text, LabeledContent, HStack and VStack rows). Each row edge is classed by what reaches it: no text,
// text only (a Text, a LabeledContent of a title and a Text), or mixed (text beside another view, as a LabeledContent
// of a title and a Color, or an HStack of a Color and a Text). The rows are then
//   upper \ lower   none  mixed  text
//   none              8     5      5
//   mixed             8     8      5
//   text              8     8      0
// A Section's header and a Label (with its icon or not) are text too, a Group is its children, and a Spacer beside
// other views in a row adds nothing (measured on macOS 27). A control's title (a TextField's, measured 8 apart), a Link
// and any other view are not text. A frame that sets only a width keeps its content's edges (a Text framed 50 wide or
// maxWidth infinity, an HStack framed 60 wide); padding on the edge or a frame that sets a height hides them (a Text
// padded 2, or framed 40 tall, is 8 apart; a LabeledContent padded only at its leading or trailing edge keeps them, 8
// above a LabeledContent row as unpadded, measured on macOS 27). A titled switch Toggle is mixed (5 below a Color, 8
// above one), and a titled checkbox Toggle is a kind of its own: 6 apart from a row without text and from another
// checkbox, otherwise as a row without text (8 below a Text or a switch, 5 above one; measured on macOS 27). A Spacer
// row, and a row whose edge is a Spacer (a VStack starting with one, markSpacerEdges), get no spacing on that side, as
// in a stack (measured on macOS 27: Color, VStack[Spacer, Text], Spacer of minLength 0 or 60, Color puts the Text right
// on the Spacer and the Spacer right on the last Color). theme.css pulls a row up by its class.
// How far up theme.css pulls a row of each gap class from the Form's 8 (its negative margin-top): change both together.
const FORM_GAP_PULLS = [["aui-form-gap-6", 2], ["aui-form-gap-5", 3], ["aui-form-gap-0", 8]];
const FORM_FRAME_HEIGHTS = ["height", "minHeight", "idealHeight", "maxHeight"];
const FORM_EDGE_TEXT = 1;
const FORM_EDGE_OTHER = 2;
const FORM_EDGE_CHECKBOX = 4;
function formEdge(node, top, depth = 0) {
    const c = node?.classList;
    if (!c || depth > 16) return FORM_EDGE_OTHER;
    // Only body-size text: a title-font Text's gaps depend on its font (macOS puts Color, title, title, Color at
    // 0/28/55/94), so it keeps 8, as before, until that is modeled.
    if (/(^|\s)aui-font-(?!body(\s|$))/.test(node.className ?? "")) return FORM_EDGE_OTHER;
    if (c.contains("aui-text") || c.contains("aui-labeled-content-title") || c.contains("aui-section-header")
        || c.contains("aui-label")) return FORM_EDGE_TEXT;
    if (c.contains("aui-toggle")) {
        if (![...node.children].some((child) => child.classList?.contains("aui-toggle-title"))) return FORM_EDGE_OTHER;
        if (c.contains("aui-toggle-checkbox")) return FORM_EDGE_CHECKBOX;
        return c.contains("aui-toggle-switch") ? FORM_EDGE_TEXT | FORM_EDGE_OTHER : FORM_EDGE_OTHER;
    }
    if (c.contains("aui-decorated")) {
        const own = [...node.children].find((child) => !child.classList?.contains("aui-deco"));
        return formEdge(own, top, depth + 1);
    }
    if (c.contains("aui-frame-box")) {
        const { content, properties = {} } = node.auiBoxPass ?? {};
        const frame = typeof properties.frame === "object" && properties.frame !== null ? properties.frame : {};
        if (paddingOnEdge(properties.padding, top) !== 0 || FORM_FRAME_HEIGHTS.some((key) => frame[key] !== undefined)) return FORM_EDGE_OTHER;
        return formEdge(content, top, depth + 1);
    }
    const shown = layoutChildren(node).filter((child) => !isEmptyView(child) && child.style?.display !== "none");
    if (shown.length === 0) return FORM_EDGE_OTHER;
    if (c.contains("aui-labeled-content") || c.contains("aui-hstack") || c.contains("aui-zstack")) {
        const views = shown.filter((child) => !child.classList?.contains("aui-spacer"));
        if (views.length === 0) return FORM_EDGE_OTHER;
        // A checkbox keeps its kind beside views without text and is mixed beside text (measured on macOS 27: an
        // HStack of a checkbox and a Color, or of two checkboxes, is 6 from a Color row; of a checkbox and a Text, 5
        // below and 8 above one).
        const bits = views.reduce((all, child) => all | formEdge(child, top, depth + 1), 0);
        if (!(bits & FORM_EDGE_CHECKBOX)) return bits;
        return bits & FORM_EDGE_TEXT ? FORM_EDGE_TEXT | FORM_EDGE_OTHER : FORM_EDGE_CHECKBOX;
    }
    if (c.contains("aui-vstack") && !c.contains("aui-form")) return formEdge(top ? shown[0] : shown[shown.length - 1], top, depth + 1);
    return FORM_EDGE_OTHER;
}
const FORM_GAP = {
    [FORM_EDGE_OTHER]: { 2: 8, 3: 5, 1: 5, 4: 6 },
    3: { 2: 8, 3: 8, 1: 5, 4: 8 },
    [FORM_EDGE_TEXT]: { 2: 8, 3: 8, 1: 0, 4: 8 },
    [FORM_EDGE_CHECKBOX]: { 2: 6, 3: 5, 1: 5, 4: 6 },
};
function placeFormGaps(rows) {
    rows.forEach((row, i) => {
        const spacer = i > 0 && (spacerAtEdge(rows[i - 1], "aui-spacer-bottom") || spacerAtEdge(row, "aui-spacer-top"));
        const gap = i === 0 ? 8 : spacer ? 0 : FORM_GAP[formEdge(rows[i - 1], false)][formEdge(row, true)];
        row.classList.toggle("aui-form-gap-6", gap === 6);
        row.classList.toggle("aui-form-gap-5", gap === 5);
        row.classList.toggle("aui-form-gap-0", gap === 0);
    });
}

// A Grid (Grid.js) shares its size among its columns and rows as a stack shares its own (measured on macOS:
// grid-flexible-cell, grid-flexible-lines, grid-in-hstack-shares): a column holding a cell that fills its width (an
// unframed Color) is flexible, and the flexible columns take equal shares of what the others leave; every other
// column is as wide as its widest cell. Rows likewise with heights. So a flexible track is minmax(0, 1fr) and any
// other auto, a filling cell stretches across its track (theme.css), and the Grid expands where a track is flexible.
// A Spacer makes no track flexible: a track of nothing but Spacers takes no room, and with the default spacing no
// spacing either side of it, as a stack puts none beside a Spacer; a given spacing stays (measured on macOS:
// grid-spacer-column-last, grid-spacer-row-last, grid-spacer-explicit-spacing, grid-spacer-mixed-lines). A Divider is
// a horizontal rule that fills its column's width (grid-divider-in-row). CSS gaps are all one size, so the spacing is
// its own track between each two (placeGridCells puts the cells on the odd lines). Where every cell's extent in an
// axis is known, the Grid's own follows: the widest cell of each column plus the spacing (the tallest of each row for
// the height). An EmptyView has no track.
function markGridTracks(node) {
    // Placed again first: a view inserted into or removed from a Group in a row moves the cells after it.
    node.auiPlaceCells?.();
    beginPass(node);
    node.auiPass = { inset: { w: 0, h: 0 } };
    const cells = layoutChildren(node).filter((cell) => !isEmptyView(cell));
    const tracks = { w: [], h: [] };
    for (const cell of cells) {
        const spacer = cell.classList?.contains("aui-spacer");
        // A Divider in a row is a horizontal rule: its column takes the row's free width (measured on macOS,
        // grid-divider-in-row), and it is 1 point tall (theme.css).
        const divider = cell.classList?.contains("aui-divider");
        const expands = spacer ? [false, false] : divider ? [true, false] : expansionOf(cell, null);
        // parseInt, as a browser may read the shorthand back as "1 / auto"; a cell is on line 2i + 1.
        const index = { w: (parseInt(cell.style.gridColumn, 10) - 1) / 2, h: (parseInt(cell.style.gridRow, 10) - 1) / 2 };
        for (const [a, flexible] of [["w", expands[0]], ["h", expands[1]]]) {
            const i = index[a];
            if (!Number.isInteger(i) || i < 0) continue;
            const track = (tracks[a][i] ??= { flexible: false, spacersOnly: true, extents: [] });
            track.flexible ||= flexible;
            track.spacersOnly &&= spacer;
            const extent = spacer ? { kind: "fixed", value: 0 }
                : divider ? (a === "w" ? { kind: "unbounded" } : { kind: "fixed", value: 1 })
                : extentOf(cell, a, null);
            track.extents.push(extent);
        }
    }
    for (const a of ["w", "h"]) {
        const list = Array.from(tracks[a], (track) => track ?? { flexible: false, spacersOnly: false, extents: [] });
        const spacing = node.auiGridSpacing?.[a] ?? { value: 0, given: true };
        // A negative spacing is 0, as a negative CSS gap was: a negative track size would drop the whole template.
        const gaps = list.slice(1).map((track, i) => (!spacing.given && (track.spacersOnly || list[i].spacersOnly) ? 0 : Math.max(spacing.value, 0)));
        const flexible = list.some((track) => track.flexible);
        // Beside a flexible column, a column sized by its content (a Text that wraps) is offered an even share of
        // what the fixed columns leave, as a stack offers its children, and takes at most that: SwiftUI wraps the Text
        // in its share and gives the flexible column the rest (measured on macOS: grid-long-text-beside-flexible, the
        // Color 148 of 300 beside the Text, where an auto track took the Text's whole line and left it 0).
        const sized = (track) => a === "w" && flexible && !track.flexible && track.extents.some((e) => e.kind === "unknown");
        // A flexible track whose cells all have a cap (a frame's maxWidth) or a size takes its cap, but no more than
        // an even share of what the other tracks leave; the flexible tracks share the rest (measured on macOS 27: a
        // column capped at 50 beside a flexible one in a Grid 300 wide is 50 at x 0 and the other 242; capped at 200
        // beside two flexible ones, all three take 95, as in a stack). A Text that wraps beside them is offered an
        // even share of what the capped tracks leave (50, 117, 117).
        // What a smaller cap leaves goes to the others, as in a stack (macOS 27: caps 20 and 200 beside a flexible
        // column in 300 are 20, 132 and 132; caps 20 and 200 alone are 20 and 200): the share is the level the
        // tracks fill to, the largest of (room - the j smallest caps) / (count - j) (it rises while the next cap is
        // under it, then falls).
        // Across the rows a Text's height is not known here, so capped rows beside a row sized by its content stay
        // flexible (macOS 27: a row capped at 80, a Text row and a filling row in 100 are 36, the Text, 36).
        const unknownRows = a === "h" && list.some((track) => !track.flexible && track.extents.some((e) => e.kind === "unknown"));
        const caps = unknownRows ? list.map(() => null) : list.map(capOf);
        const sharingCount = list.filter((track) => track.flexible || sized(track)).length;
        const fixedTotal = list.filter((track) => !track.flexible && !sized(track))
            .reduce((sum, track) => sum + track.extents.reduce((most, e) => Math.max(most, e.value ?? 0), 0), 0)
            + gaps.reduce((sum, gap) => sum + gap, 0);
        const ascending = caps.filter((cap) => cap !== null).sort((x, y) => x - y);
        const levels = [`(100% - ${fixedTotal}px) / ${sharingCount}`];
        for (let j = 1, taken = fixedTotal; j <= ascending.length && j < sharingCount; j++) {
            taken += ascending[j - 1];
            levels.push(`(100% - ${taken}px) / ${sharingCount - j}`);
        }
        const level = levels.length > 1 ? `max(${levels.join(", ")})` : `calc(${levels[0]})`;
        // Where the Grid's length is its content's (in a ScrollView along that axis) the percentage has nothing to
        // resolve against and the capped track collapsed; theme.css makes it flexible there, as before (macOS 27: a
        // column capped at 50 beside a flexible one in a horizontal ScrollView, both 10, their ideal).
        const capped = caps.map((cap) => (cap === null ? null : `var(--aui-grid-capped-${a}, min(${cap}px, ${level}))`));
        const share = `fit-content(${level})`;
        const template = list.flatMap((track, i) => [
            ...(i > 0 ? [`${gaps[i - 1]}px`] : []),
            capped[i] !== null ? `minmax(0, ${capped[i]})` : track.flexible ? "minmax(0, 1fr)" : sized(track) ? share : "auto",
        ]).join(" ");
        if (a === "w") node.style.gridTemplateColumns = template || "auto";
        else node.style.gridTemplateRows = template;
        const extents = list.flatMap((track) => track.extents);
        if (extents.some((e) => e.kind === "unknown" || e.kind === "unbounded")) {
            if (flexible) markClass(node, a === "w" ? "aui-expands-w" : "aui-expands-h");
            continue;
        }
        const sizes = list.map((track) => track.extents.reduce((most, e) => Math.max(most, e.value), 0));
        const total = [...sizes, ...gaps].reduce((sum, size) => sum + size, 0);
        setExtent(node, a, flexible ? "cap" : "fixed", total);
    }
}

// The cap of a flexible Grid track whose cells all have a size or a cap (a frame's maxWidth), or null.
function capOf(track) {
    if (!track.flexible || !track.extents.some((e) => e.kind === "cap")) return null;
    if (!track.extents.every((e) => e.kind === "cap" || e.kind === "fixed")) return null;
    return track.extents.reduce((most, e) => Math.max(most, e.value), 0);
}

// A stack's children as its layout sees them: a Group's children (display: contents) in its place.
// An EmptyView takes no room and no spacing in SwiftUI, also with a frame, padding or a background (measured on macOS 27:
// in a VStack and an HStack its neighbors sit as if it were not there): its own node is aui-empty, and the box of a
// decorated one is aui-wraps-empty (ActionUIRegistry, Group). Both are display: none in theme.css. A view that is
// `collapsed` is laid out as an EmptyView, its outermost node marked aui-collapsed.
export function isEmptyView(node) {
    const c = node?.classList;
    return c?.contains("aui-empty") === true || c?.contains("aui-wraps-empty") === true || c?.contains(COLLAPSED_CLASS) === true;
}

// Makes `box`, which holds only `view` (a List's row, a framed Group's box around a child), take no room while the view
// is an EmptyView: it is one itself then. Looked at again when the view is collapsed or shown (refreshExpansion).
export function holdsOneView(box, view) {
    box.auiHeldView = view;
    box.classList.toggle("aui-wraps-empty", isEmptyView(view));
}

// An overlay (a sheet, an alert, a popover, a context menu, a toast) floats above the window and is never one of a
// view's children for layout. It goes in the window's overlay layer beside its root view (Window.present), but without
// a Window it falls back to the root view, which may be a stack or a Form, and the layer itself is an overlay to a
// window presented inside another window's view. A collapsed view is none of them either, nor is what a collapsed Group
// holds.
export function layoutChildren(node) {
    const result = [];
    for (const child of node.children) {
        if (child.classList?.contains("aui-overlay") || child.classList?.contains(COLLAPSED_CLASS)) continue;
        if (child.classList?.contains("aui-group")) {
            result.push(...layoutChildren(child));
        } else {
            result.push(child);
        }
    }
    return result;
}

// The classes that say a stack's leading (top) or trailing (bottom) edge along its axis is a Spacer's.
const SPACER_EDGE_CLASSES = Object.freeze({
    [StackAxis.Horizontal]: ["aui-spacer-leading", "aui-spacer-trailing"],
    [StackAxis.Vertical]: ["aui-spacer-top", "aui-spacer-bottom"],
});
const SPACER_EDGE_CLASS_NAMES = Object.freeze(Object.values(SPACER_EDGE_CLASSES).flat());
const SPACER_EDGE_STACK_TYPES = Object.freeze({ [StackAxis.Horizontal]: "HStack", [StackAxis.Vertical]: "VStack" });

// SwiftUI puts no spacing next to a Spacer, and a stack's edge along its axis is its first (last) view's: in an
// HStack given no spacing, an HStack whose first view is a Spacer gets none before it, one whose last view is a
// Spacer none after it, and one holding only a Spacer none on either side (measured on macOS and iOS,
// hstack-nested-spacer-leading-edge, hstack-nested-spacer-trailing-edge, hstack-spacer-only-stack-no-spacing).
// The stack is marked (SPACER_EDGE_CLASSES), and theme.css cancels the gap on that side as it does a Spacer's.
// Padding or a frame on the nested stack hides its edge (hstack-padded-nested-spacer-edge,
// hstack-framed-nested-spacer-edge): the parent then holds the frame box, which has no mark. A background keeps
// it (hstack-background-nested-spacer-edge; a decoration wrapper carries the mark, syncDecoratedExtent). A VStack
// holding a Spacer gets spacing in an HStack (hstack-vstack-spacer-gets-spacing): only a stack along the same
// axis is marked. Vertically the same by symmetry (unmeasured: an ActionUI VStack has no default spacing).
function markSpacerEdges(node, axis, children) {
    if (axis === null || node.dataset.auiType !== SPACER_EDGE_STACK_TYPES[axis]) return;
    const shown = children.filter((child) => !isEmptyView(child));
    if (shown.length === 0) return;
    const [start, end] = SPACER_EDGE_CLASSES[axis];
    if (spacerAtEdge(shown[0], start)) markClass(node, start);
    if (spacerAtEdge(shown[shown.length - 1], end)) markClass(node, end);
}

// Whether a stack child's edge (one of SPACER_EDGE_CLASSES) is a Spacer's: it is a Spacer, or marked so.
function spacerAtEdge(child, edge) {
    return child.classList?.contains("aui-spacer") || child.classList?.contains(edge);
}

// Whether a frame box holds a Spacer: the Spacer itself, or a Group of nothing but Spacers (an EmptyView is no
// view). SwiftUI puts no spacing next to a Spacer with a frame either (measured on macOS, hstack-spacer-framed-fixed),
// and frames each of a Group's children (hstack-group-framed-spacer-fixed), so the box gets every Spacer-edge mark
// (markBoxExtent).
function holdsSpacer(content) {
    if (content.classList?.contains("aui-spacer")) return true;
    if (!content.classList?.contains("aui-group")) return false;
    const children = layoutChildren(content).filter((child) => !isEmptyView(child));
    return children.length > 0 && children.every((child) => child.classList?.contains("aui-spacer"));
}

// A lazy grid that fills along its stack's axis (a LazyVGrid in an HStack, a LazyHGrid in a VStack) lays out its
// columns (rows) for an even share of the stack, and keeps that length even when its siblings then take less, so the
// stack can be narrower than its frame: the stack's length, less its spacing, its Spacers' minimum lengths and the
// fixed-size views before the grid, over the views not yet sized, a Spacer not counted (measured on macOS:
// lazyvgrid-in-hstack-beside-flexible, 196 of 400 beside a Color capped at 50; lazyvgrid-in-hstack-between-capped, 128
// between two; lazyvgrid-fixed-column-in-hstack-beside-capped; lazyhgrid-in-vstack-between-capped; before a Spacer and
// a 50-wide Color, 196; lazyvgrid-in-hstack-beside-fixed, 342 after a 50-wide Color). So such a grid gets that share
// as its flex basis (theme.css), shrinking where its siblings leave less (beside a 300-wide Color SwiftUI lays out one
// column for 92 and the other for 196, lazyvgrid-in-hstack-before-fixed; the web gives both 42). Not beside a Text,
// whose share is not measured. A grid nested in a stack that is itself sized by its share is not covered.
const LAZY_GRID_ALONG = Object.freeze({ [StackAxis.Horizontal]: "aui-lazyvgrid", [StackAxis.Vertical]: "aui-lazyhgrid" });
function placeLazyGridShares(node, axis, children) {
    const gridClass = LAZY_GRID_ALONG[axis];
    if (!gridClass) return;
    const a = axis === StackAxis.Horizontal ? "w" : "h";
    for (const child of children) {
        if (child.classList?.contains(gridClass)) child.style.setProperty("--aui-lazygrid-share", "");
    }
    const views = children.filter((child) => !isEmptyView(child) && !child.classList?.contains("aui-spacer"));
    const grids = views.filter((child) => child.classList?.contains(gridClass) && expansionOf(child, axis)[a === "w" ? 0 : 1]);
    if (grids.length === 0) return;
    const extents = views.map((child) => (grids.includes(child) ? null : extentOf(child, a, axis)));
    if (extents.some((extent) => extent?.kind === "unknown")) return;
    // Every gap the stack has, none beside a Spacer with the default spacing, and each Spacer's minimum length, wherever
    // it is (measured on macOS: grid, Spacer, 50-wide Color 186 with spacing 10, (400 - 20 - 8) / 2).
    const spacers = children.filter((child) => child.classList?.contains("aui-spacer"));
    const spacing = spacingTotal(node, axis, children) + spacers.reduce((sum, spacer) => sum + spacerMinLength(spacer), 0);
    for (const grid of grids) {
        let fixed = 0;
        let sized = 0;
        for (const extent of extents.slice(0, views.indexOf(grid))) {
            if (extent?.kind !== "fixed") continue;
            fixed += extent.value;
            sized += 1;
        }
        grid.style.setProperty("--aui-lazygrid-share", `calc((100% - ${spacing + fixed}px) / ${views.length - sized})`);
    }
}

// An HStack that holds a LazyVGrid, nested in an HStack, takes only what its views take, the grid laid out for its
// share of what the outer stack offers the inner one, and the outer stack's other views share the rest (measured on
// macOS and iOS: hstack-nested-leaves-room-to-sibling, a Color capped at 50 and a grid in an HStack beside a filling
// Color in 400: the grid is laid out for (196 - 8) / 2 = 94, the inner stack is 152 and the Color 240;
// hstack-nested-takes-less-than-share, between two Colors capped at 50 and before a 50-wide Color: the inner stack is
// offered 342 and takes 224, and the row is centered). In flexbox the inner stack grows to its share, so its sizes are
// computed here as calc() of the length of the frame the outer stack is directly in (100cqw of the outer stack, which
// fills that frame, theme.css): the inner stack is offered an even share of what the outer stack's fixed views and its
// spacing leave, its grid gets its share of that as placeLazyGridShares computes it, each view capped in width the
// smaller of its cap and that share. Only where that frame has a fixed width, the outer stack has no Spacer, its other
// views are fixed or fill, the inner stack's other views are fixed or capped, and none of them is in a Group.
function placeNestedLazyGridStacks(node, axis, children) {
    for (const child of children) {
        child.style?.setProperty("--aui-nested-grid-stack", "");
        for (const inner of child.children ?? []) inner.style?.setProperty("--aui-nested-grid-share", "");
    }
    if (axis !== StackAxis.Horizontal || !node.classList.contains("aui-hstack")) return;
    const shown = children.filter((child) => !isEmptyView(child));
    if (shown.some((child) => child.classList?.contains("aui-spacer") || child.parentNode !== node)) return;
    const nested = shown.filter((child) => child.classList?.contains("aui-hstack") && nestedGridOf(child) !== null);
    if (nested.length !== 1) return;
    const stack = nested[0];
    let fixed = 0;
    let open = 0;
    for (const child of shown) {
        if (child === stack) { open += 1; continue; }
        const extent = extentOf(child, "w", axis);
        if (extent.kind === "fixed") fixed += extent.value;
        else if (extent.kind === "unbounded") open += 1;
        else return;
    }
    const offered = `((100cqw - ${spacingTotal(node, axis, children) + fixed}px) / ${open})`;
    const { grid, views } = nestedGridOf(stack);
    const gridIndex = views.find((view) => view.node === grid).index;
    const fixedBefore = views.filter((view) => view.index < gridIndex && view.extent.kind === "fixed");
    const share = `((${offered} - ${spacingTotal(stack, axis, layoutChildren(stack)) + fixedBefore.reduce((sum, view) => sum + view.extent.value, 0)}px) / ${views.length - fixedBefore.length})`;
    const parts = views.map((view) => (view.node === grid ? share : view.extent.kind === "fixed" ? `${view.extent.value}px` : `min(${view.extent.value}px, ${share})`));
    stack.style.setProperty("--aui-nested-grid-stack", `calc(${spacingTotal(stack, axis, layoutChildren(stack))}px + ${parts.join(" + ")})`);
    grid.style.setProperty("--aui-nested-grid-share", `calc${share}`);
}

// The LazyVGrid that fills along an HStack, with the stack's other views, each fixed or capped in width, and its
// place, or null: one such grid, no Spacer, nothing in a Group (placeNestedLazyGridStacks).
function nestedGridOf(stack) {
    const shown = layoutChildren(stack).filter((child) => !isEmptyView(child));
    if (shown.some((child) => child.classList?.contains("aui-spacer") || child.parentNode !== stack)) return null;
    const grids = shown.filter((child) => child.classList?.contains("aui-lazyvgrid") && expansionOf(child, StackAxis.Horizontal)[0]);
    if (grids.length !== 1) return null;
    const views = [];
    for (const [index, child] of shown.entries()) {
        const extent = child === grids[0] ? null : extentOf(child, "w", StackAxis.Horizontal);
        if (extent !== null && extent.kind !== "fixed" && extent.kind !== "cap") return null;
        views.push({ node: child, extent, index });
    }
    return { grid: grids[0], views };
}

// SwiftUI's stack offers its children, least flexible first (the narrowest range between the smallest and largest size
// each takes, in order where they tie), an even share of the length still left, and each takes that share held
// between its smallest and largest size. Flexbox shares out from each child's own size instead, so where a child that
// is neither rigid nor free has a minimum of its own the two differ: two Colors framed 38 to 51 and 31 to 44 in an
// HStack 107 wide with spacing 12 are 47.5 and 44 in SwiftUI, centered, and 51 and 44 in flexbox (measured on macOS:
// hstack-ideal-exact-width, hstack-ideal-slightly-wider, the leading and VStack variants, group-frame-ideal-hstack).
// Where every child's range is known (stackRange), each gets its size as a calc() of the stack's length (theme.css),
// when the stack is directly in a frame of fixed length along its axis, so it is offered exactly that length; with no
// such child flexbox's sharing already matches. A stack sized by its parent's sharing is not covered: nested in an
// HStack, or in a VStack aligned leading, SwiftUI gives each child its ideal size (hstack-ideal-nested-in-hstack,
// hstack-ideal-in-leading-vstack), as flexbox does. A Spacer is sized after the other views, which share what the
// spacing and the Spacers' minimum lengths leave; it then grows into the rest (theme.css) (measured on macOS: a Spacer
// between Colors framed 38 to 51 and 31 to 44 in an HStack 100 wide leaves them 46 and 44, (100 - 8) / 2 first).
const STACK_SHARE_LIMIT = 6; // each child's expression holds the ones before it twice over
function placeStackShares(node, axis, children) {
    for (const child of children) child.style?.setProperty("--aui-stack-share", "");
    const a = axis === StackAxis.Horizontal ? "w" : axis === StackAxis.Vertical ? "h" : null;
    if (!a || !node.classList.contains(a === "w" ? "aui-hstack" : "aui-vstack")) return;
    const shown = children.filter((child) => !isEmptyView(child));
    if (shown.length < 2 || shown.length > STACK_SHARE_LIMIT) return;
    const spacers = shown.filter((child) => child.classList?.contains("aui-spacer"));
    const views = shown.filter((child) => !spacers.includes(child));
    const ranges = views.map((child) => stackRange(child, a));
    if (ranges.some((range) => range === null)) return;
    if (!ranges.some(([min, max]) => min > 0 && Number.isFinite(max) && max > min)) return;
    const order = views.map((_, i) => i).sort((i, j) => (ranges[i][1] - ranges[i][0]) - (ranges[j][1] - ranges[j][0]) || i - j);
    const spacing = spacingTotal(node, axis, children) + spacers.reduce((sum, spacer) => sum + spacerMinLength(spacer), 0);
    const sizes = [];
    order.forEach((i, k) => {
        const [min, max] = ranges[i];
        const taken = sizes.map((size) => ` - ${size}`).join("");
        const offered = `(100% - ${spacing}px${taken}) / ${views.length - k}`;
        const size = Number.isFinite(max) ? `clamp(${min}px, ${offered}, ${max}px)` : `max(${min}px, ${offered})`;
        views[i].style.setProperty("--aui-stack-share", size);
        sizes.push(size);
    });
    markClass(node, "aui-stack-shares");
}

// The smallest and largest length a stack's child other than a Spacer takes along axis `a`, where a frame or the
// child's kind sets both whatever it holds: a fixed size, a frame's minimum and maximum, or a shape's 0 and its frame's
// maximum, if any. Null where its content decides.
function stackRange(child, a) {
    const c = child.classList;
    if (c?.contains("aui-shape") && !child.style[a === "w" ? "width" : "height"]) return [0, Infinity];
    const pass = child.auiBoxPass;
    if (!pass || pass.properties.padding !== undefined) return null;
    const frame = typeof pass.properties.frame === "object" && pass.properties.frame !== null ? pass.properties.frame : {};
    const [fixed, min, max] = a === "w" ? [frame.width, frame.minWidth, frame.maxWidth] : [frame.height, frame.minHeight, frame.maxHeight];
    if (typeof fixed === "number") return [fixed, fixed];
    const most = max === "infinity" ? Infinity : max;
    if (typeof most !== "number") return null;
    if (typeof min === "number") return [min, Math.max(min, most)];
    return pass.content.classList?.contains("aui-shape") ? [0, most] : null;
}

// A Spacer's minimum length along its stack: its minLength (--aui-spacer-min, Spacer.js), else 8 (theme.css).
function spacerMinLength(spacer) {
    const given = parseFloat(spacer.style.getPropertyValue("--aui-spacer-min"));
    return Number.isFinite(given) ? given : 8;
}

// The spacing between a stack's shown children along its axis: its inline gap between each two, or SwiftUI's
// default, 8, except beside a Spacer edge (a framed Spacer has a known size, so it can be among them; theme.css
// cancels those gaps).
function spacingTotal(node, axis, children) {
    const shown = children.filter((child) => !isEmptyView(child));
    if (shown.length < 2) return 0;
    const spacing = stackSpacing(node);
    if (!node.classList.contains("aui-default-spacing")) return (shown.length - 1) * spacing;
    const [start, end] = SPACER_EDGE_CLASSES[axis];
    let total = 0;
    for (let i = 0; i + 1 < shown.length; i++) {
        if (!spacerAtEdge(shown[i], end) && !spacerAtEdge(shown[i + 1], start)) total += spacing;
    }
    return total;
}

// The spacing between two of a stack's shown children: its inline gap, or 8 for SwiftUI's default
// (aui-default-spacing).
function stackSpacing(node) {
    if (node.classList.contains("aui-default-spacing")) return 8;
    const gap = parseFloat(node.style.gap);
    return Number.isFinite(gap) ? gap : 0;
}

// A child's extent in axis `a` ("w" or "h") inside a parent laid out along `parentAxis`: a fixed
// size, a cap (it expands up to it), unbounded (it expands without one) or unknown (its content
// decides, as a Text's does).
function extentOf(child, a, parentAxis) {
    const c = child.classList;
    if (isEmptyView(child)) return { kind: "fixed", value: 0 };
    const alongParent = a === "w" ? parentAxis === StackAxis.Horizontal : parentAxis === StackAxis.Vertical;
    // In a ZStack (no axis) a Spacer is unbounded both ways, as it expands both ways (expansionOf).
    if (c?.contains("aui-spacer")) return alongParent || parentAxis === null ? { kind: "unbounded" } : { kind: "fixed", value: 0 };
    const [expandsWidth, expandsHeight] = expansionOf(child, parentAxis);
    const known = child.auiExtent?.[a];
    if (a === "w" ? expandsWidth : expandsHeight) {
        return known?.kind === "cap" ? known : { kind: "unbounded" };
    }
    return known?.kind === "fixed" ? known : { kind: "unknown" };
}

// Records a node's extent in axis `a` and, for a cap, makes it expand only up to it.
function setExtent(node, a, kind, value) {
    node.auiExtent = { ...(node.auiExtent ?? {}), [a]: { kind, value } };
    if (kind !== "cap") return;
    markClass(node, a === "w" ? "aui-cap-width" : "aui-cap-height");
    if (a === "w") {
        node.style.maxWidth = capLength(node, value, a);
        node.auiMarks.maxWidth = true;
    } else {
        node.style.maxHeight = capLength(node, value, a);
        // The cap itself, as a frame's (applyFrame): in a desktop Form titled row the stack takes it (theme.css).
        node.style.setProperty("--aui-frame-max-h", `${value}px`);
        node.auiMarks.maxHeight = true;
    }
}

// Starts an extent pass on a node: takes off what its last pass set (the classes and max sizes
// recorded in auiMarks, never a frame's own) and forgets its extent.
function beginPass(node) {
    const marks = node.auiMarks;
    if (marks) {
        for (const name of marks.classes) node.classList.remove(name);
        if (marks.maxWidth) node.style.maxWidth = "";
        if (marks.maxHeight) {
            node.style.maxHeight = "";
            node.style.setProperty("--aui-frame-max-h", "");
        }
    }
    node.auiMarks = { classes: [], maxWidth: false, maxHeight: false };
    node.auiExtent = undefined;
}

// Whether every child is a Button or a Menu that keeps its title on one line on a desktop (a bordered style, with its
// decorations and frame boxes), or a Spacer, with at least two such controls. Not one in a frame that sets a width: a
// frame's fixed width or its fill (maxWidth infinity, the usual way to make Buttons the same width) decides its share.
function rowOfOneLineControls(children) {
    let controls = 0;
    for (const child of children) {
        if (child.classList?.contains("aui-spacer")) continue;
        let view = child;
        while (view?.auiCarrier || view?.classList?.contains("aui-frame-box")) {
            if (view.auiCarrier) {
                view = view.auiCarrier;
                continue;
            }
            const frame = view.auiBoxPass?.properties?.frame;
            if (typeof frame === "object" && frame !== null
                && FRAME_WIDTH_KEYS.some((key) => frame[key] !== undefined)) return false;
            view = view.auiBoxPass?.content;
        }
        const c = view?.classList;
        if (!c?.contains("aui-menu") && !(c?.contains("aui-button")
            && ONE_LINE_BUTTON_STYLES.some((name) => c.contains(name)))) return false;
        controls += 1;
    }
    return controls >= 2;
}
const ONE_LINE_BUTTON_STYLES = ["aui-button-automatic", "aui-button-bordered", "aui-button-borderedProminent"];
const FRAME_WIDTH_KEYS = ["width", "minWidth", "idealWidth", "maxWidth"];

// Adds a class an extent pass decided, so the next pass can take it off.
function markClass(node, name) {
    node.classList.add(name);
    node.auiMarks.classes.push(name);
}

// A decoration wrapper (DecorationModifier.js) stands in its carrier's place in the parent's layout, so it
// carries what the carrier's extent pass decided: the expansion, cap and Spacer-edge classes, the max sizes
// and the extent itself. A ZStack holding only a Spacer framed maxWidth 50 is capped at 50; with a background, the wrapper
// had no cap and the parent VStack left it 0 wide (measured on macOS and iOS, zstack-spacer-max-width).
// What the last sync added is taken off first, so a refresh (refreshExpansion) does not leave a stale mark.
// The fill classes of a frame's infinite maximum are mirrored too: a decoration's carrier has none left (applyDecorations
// moved them to the wrapper), a LoadableView's content keeps its own.
export function syncDecoratedExtent(wrapper) {
    const carrier = wrapper.auiCarrier;
    if (!carrier) return;
    for (const name of wrapper.auiMirrored ?? []) wrapper.classList.remove(name);
    wrapper.auiMirrored = [];
    // A bare Color or shape (aui-shape, no frame box) fills its proposal by its own class, which the wrapper does
    // not take: it expands in its place, or the wrapper is 0 x 0 and the shape is not drawn (as expansionOf reads it).
    const shape = carrier.classList.contains("aui-shape");
    const expandsWidth = shape && !carrier.style.width;
    const expandsHeight = shape && !carrier.style.height;
    const mirrored = ["aui-expands-w", "aui-expands-h", "aui-fill-width", "aui-fill-height", "aui-cap-width", "aui-cap-height",
        ...Object.values(CAP_CONTENT), "aui-text-share-w", HUGS_CONTENT_W,
        ...SPACER_EDGE_CLASS_NAMES];
    for (const name of mirrored) {
        const carried = carrier.classList.contains(name)
            || (name === "aui-expands-w" && expandsWidth) || (name === "aui-expands-h" && expandsHeight);
        if (carried && !wrapper.classList.contains(name)) {
            wrapper.classList.add(name);
            wrapper.auiMirrored.push(name);
        }
    }
    // With the cap, or the fill class the wrapper took over (applyDecorations), goes the frame's minimum: the
    // stacks' cap and fill rules set min-width/min-height 0 and a flex basis of 0, so without it the wrapper
    // shrinks below the carrier, which spills out of its decorations.
    const capWidth = carrier.classList.contains("aui-cap-width");
    const capHeight = carrier.classList.contains("aui-cap-height");
    const minWidth = capWidth || wrapper.classList.contains("aui-fill-width");
    const minHeight = capHeight || wrapper.classList.contains("aui-fill-height");
    wrapper.style.maxWidth = capWidth ? carrier.style.maxWidth : "";
    wrapper.style.minWidth = minWidth ? (carrier.style.minWidth ?? "") : "";
    wrapper.style.maxHeight = capHeight ? carrier.style.maxHeight : "";
    wrapper.style.minHeight = minHeight ? (carrier.style.minHeight ?? "") : "";
    // The height cap itself, which a desktop Form titled row gives the wrapper in place of 100% (theme.css).
    wrapper.style.setProperty("--aui-frame-max-h", capHeight ? carrier.style.getPropertyValue("--aui-frame-max-h") : "");
    // The height cap a stack beside a Text takes as its flex basis in a VStack (aui-cap-content-h) goes with its class.
    wrapper.style.setProperty("--aui-cap-h", carrier.classList.contains(CAP_CONTENT.h) ? carrier.style.getPropertyValue("--aui-cap-h") : "");
    wrapper.auiExtent = carrier.auiExtent;
}

// `content` is what the LoadableView `node` shows from now on, or null for a message in its place. It is in the layout of
// the view around it as its content would be there itself, as on Apple, where a LoadableView adds no layout of its own:
// content that fills its space fills it in a stack too. The views around it were laid out before the content was loaded, so
// they are marked again.
export function setLoadedContent(node, content) {
    if (!content && !node.auiCarrier) return;
    // Nothing is mirrored from an element with no marks: what the content before gave is taken off.
    node.auiCarrier = content ?? document.createElement("div");
    syncDecoratedExtent(node);
    if (!content) node.auiCarrier = null;
    refreshExpansion(node);
}

// After a child is inserted into or removed from `container` at run time: its extent pass runs
// again, and each ancestor's, stack or frame box, up the tree, as the marks made at build time
// no longer hold (a Text inserted beside a capped Color makes its stack unbounded again).
export function refreshExpansion(container) {
    for (let node = container; node && node.nodeType === 1; node = node.parentNode) {
        if (node.auiHeldView) node.classList.toggle("aui-wraps-empty", isEmptyView(node.auiHeldView));
        if (node.auiScrollPass) markScrollContent(node, node.auiScrollPass.content, node.auiScrollPass.axis);
        if (node.auiCarrier) syncDecoratedExtent(node);
        if (node.auiPass) markExpansion(node, node.auiPass.inset);
        if (node.auiBoxPass) markBoxExtent(node);
        if (node.auiReaderPass) markReaderContent(node, node.auiReaderPass.content, node.auiReaderPass.place);
        if (node.auiInsetPass) node.auiInsetPass();
        if (node.auiRowsPass) node.auiRowsPass(); // a List marks its rows' cards again (List.js)
    }
    refreshAccessibility(container);
}

// The leading plus trailing padding of a padding property, in points.
function horizontalPadding(padding) {
    const [, trailing, , leading] = paddingEdges(padding) ?? [0, 0, 0, 0];
    return leading + trailing;
}

// The padding of a padding property on its top or its bottom edge, in points.
function paddingOnEdge(padding, top) {
    return (paddingEdges(padding) ?? [0, 0, 0, 0])[top ? 0 : 2];
}

// The top plus bottom padding of a padding property, in points.
function verticalPadding(padding) {
    const [top, , bottom] = paddingEdges(padding) ?? [0, 0, 0, 0];
    return top + bottom;
}

// Background, corner radius, clip shape and border, on the frame box when there is one, else on the element.
function applyBoxPaint(target, properties, logger) {
    if (typeof properties.cornerRadius === "number") {
        target.style.borderRadius = `${properties.cornerRadius}px`;
        clipToCorners(target, "aui-clip-corners");
    }
    applyClipShape(target, properties.clipShape);
    const background = resolveColor(properties.background, logger);
    if (background) target.style.backgroundColor = background;
    applyBorder(target, properties.border, logger);
}

// clipShape (ModifierParsing.clipShape): a shape name, or a roundedRectangle with cornerRadius or both cornerRadiusX
// and cornerRadiusY; anything else is ignored, as on Apple. A rounded clip (border-radius with overflow hidden, like
// cornerRadius) keeps the border and the shadow outside it, as SwiftUI applies them after the clip; only a circle,
// which a border-radius cannot draw in a box that is not square, takes a clip-path, which clips a shadow too.
// A rectangle clips to the bounds only: it keeps a corner radius (cornerRadius, or the rounded corners of a control),
// as the SwiftUI clip of a rounded view to its rectangle leaves it rounded.
function applyClipShape(target, shape) {
    let radius = null;
    if (shape === "rectangle") {
        clipToCorners(target, "aui-clip-shape");
        return;
    } else if (shape === "capsule") radius = "9999px";
    else if (shape === "ellipse") radius = "50%";
    else if (shape === "circle") {
        target.style.clipPath = "circle(closest-side)";
        return;
    } else if (typeof shape === "object" && shape !== null && shape.type === "roundedRectangle") {
        if (typeof shape.cornerRadius === "number") radius = `${shape.cornerRadius}px`;
        else if (typeof shape.cornerRadiusX === "number" && typeof shape.cornerRadiusY === "number") {
            radius = `${shape.cornerRadiusX}px / ${shape.cornerRadiusY}px`;
        }
    }
    if (radius === null) return;
    target.style.borderRadius = radius;
    target.auiClipShapeRadius = radius;
    clipToCorners(target, "aui-clip-shape");
}

// Clips the content of the target to its edge and corners, with a class (theme.css) whose overflow hidden yields to
// any overflow of the view: a view that scrolls (a ScrollView sets its overflow on each axis inline, a phone List by
// its class) clips to them already, and an inline overflow hidden would stop it scrolling.
function clipToCorners(target, className) {
    target.classList.add(className);
}

// border (ModifierParsing.border): a line of the color (black when none is named) and width (1 when none is given),
// drawn inside the edge of the view over its content, taking no space, as SwiftUI .border draws it. An outline with
// a negative offset draws that; it follows a corner radius, where SwiftUI draws a square border over rounded content.
function applyBorder(target, border, logger) {
    if (typeof border !== "object" || border === null) return;
    if ((border.width !== undefined && typeof border.width !== "number") || (border.color !== undefined && typeof border.color !== "string")) return;
    const width = border.width ?? 1;
    // A color that does not resolve is black, as on Apple (View+SwiftUI.swift).
    const color = (border.color === undefined ? null : resolveColor(border.color, logger)) ?? "#000";
    if (!(width > 0)) return;
    target.style.outline = `${width}px solid ${color}`;
    target.style.outlineOffset = `${-width}px`;
}

// shadow (ModifierParsing.shadow): a drop shadow of what the view draws, with its color (black at a third opacity
// when none is named, as SwiftUI), blur radius and offset. Applied to the outermost decoration of the view, as
// SwiftUI applies it after the overlay and the safe-area inset; a drop-shadow filter follows the drawn shape, as a
// SwiftUI shadow does, where a box-shadow would shade the whole box.
export function applyShadow(target, shadow, logger) {
    if (typeof shadow !== "object" || shadow === null) return;
    const fields = ["radius", "x", "y"];
    if (fields.some((key) => shadow[key] !== undefined && typeof shadow[key] !== "number")) return;
    if (shadow.color !== undefined && typeof shadow.color !== "string") return;
    if (shadow.color === undefined && fields.every((key) => shadow[key] === undefined)) return;
    // A color that does not resolve is the default one, as on Apple (View+SwiftUI.swift).
    const color = (shadow.color === undefined ? null : resolveColor(shadow.color, logger)) ?? "rgba(0, 0, 0, 0.33)";
    target.style.filter = `drop-shadow(${shadow.x ?? 0}px ${shadow.y ?? 0}px ${Math.max(0, shadow.radius ?? 0)}px ${color})`;
}

// Opacity, scale and rotation, on the frame box when there is one, else on the element (they
// come after the background and the clip on Apple).
function applyBoxEffects(target, properties) {
    if (typeof properties.opacity === "number") target.style.opacity = String(properties.opacity);
    target.auiEffects = {
        offset: parseOffset(properties.offset),
        rotation: typeof properties.rotationEffect === "number" ? properties.rotationEffect : null,
        scale: parseScale(properties.scaleEffect),
    };
    applyTransformEffects(target, target.auiEffects);
}

// An offset: {x, y}, numbers (a missing one is 0); null otherwise (ModifierParsing.offset).
function parseOffset(value) {
    if (typeof value !== "object" || value === null) return null;
    const x = value.x === undefined ? 0 : value.x;
    const y = value.y === undefined ? 0 : value.y;
    if (typeof x !== "number" || typeof y !== "number" || (value.x === undefined && value.y === undefined)) return null;
    return { x, y };
}

// A scale: a number (both axes, around the center), or {x, y, anchor} (a missing factor is 1, an
// unknown anchor the center); null otherwise (ModifierParsing.scale).
function parseScale(value) {
    if (typeof value === "number") return { x: value, y: value, anchor: "center" };
    if (typeof value !== "object" || value === null) return null;
    const x = value.x === undefined ? 1 : value.x;
    const y = value.y === undefined ? 1 : value.y;
    if (typeof x !== "number" || typeof y !== "number") return null;
    const anchor = Object.prototype.hasOwnProperty.call(UNIT_POINTS, value.anchor) ? value.anchor : "center";
    if (value.x === undefined && value.y === undefined && anchor === "center") return null;
    return { x, y, anchor };
}

// An anchor name as a unit point: (0, 0) top leading, (1, 1) bottom trailing.
const UNIT_POINTS = {
    topLeading: [0, 0], top: [0.5, 0], topTrailing: [1, 0],
    leading: [0, 0.5], center: [0.5, 0.5], trailing: [1, 0.5],
    bottomLeading: [0, 1], bottom: [0.5, 1], bottomTrailing: [1, 1],
};

// offset, rotationEffect and scaleEffect as SwiftUI applies them (View.applyModifiers): offset
// first, then the rotation around the center, then the scale around its anchor. CSS's independent
// rotate and scale turn and scale around the center (the default transform origin), so the rest
// is one translate: the offset rotated and scaled, plus (1 - scale) x (anchor - center), the
// latter in percent of the element's own size. Exact, except a non-uniform scale with a rotation
// (CSS scales before it rotates). The independent properties keep a runtime change animatable,
// and leave `transform` to transitions.
function applyTransformEffects(target, effects) {
    const sx = effects.scale?.x ?? 1;
    const sy = effects.scale?.y ?? 1;
    const [ax, ay] = UNIT_POINTS[effects.scale?.anchor ?? "center"];
    const degrees = effects.rotation ?? 0;
    const radians = degrees * Math.PI / 180;
    const ox = effects.offset?.x ?? 0;
    const oy = effects.offset?.y ?? 0;
    const tx = sx * (ox * Math.cos(radians) - oy * Math.sin(radians));
    const ty = sy * (ox * Math.sin(radians) + oy * Math.cos(radians));
    const px = (1 - sx) * (ax - 0.5) * 100;
    const py = (1 - sy) * (ay - 0.5) * 100;
    const round = (value) => Math.round(value * 1000) / 1000;
    target.style.translate = tx || ty || px || py
        ? `calc(${round(tx)}px + ${round(px)}%) calc(${round(ty)}px + ${round(py)}%)` : "";
    target.style.rotate = degrees ? `${degrees}deg` : "";
    target.style.scale = sx !== 1 || sy !== 1 ? (sx === sy ? String(sx) : `${sx} ${sy}`) : "";
}

export function applyViewModifiers(node, element, properties, ctx) {
    const { logger } = ctx;
    // With a frame box, padding, frame, background and corner radius go on the box instead.
    const boxed = needsFrameBox(properties);

    if (properties.padding !== undefined && !boxed) applyPadding(node, properties.padding, logger);
    // `hidden` is SwiftUI's `.hidden()`, not `display: none`: the element stays LAID OUT -
    // its space is reserved - while being invisible and untouchable. CSS
    // `visibility: hidden` is that primitive: the box is still generated and sized, it is
    // not painted, it is not hit-tested, and it drops out of both the tab order and the
    // accessibility tree, so no extra `pointer-events` or `aria-hidden` is needed.
    // `display: none` - what this was until 2026-08-20 - COLLAPSED the box instead, so
    // identical JSON laid out differently here than on Apple (`.hidden()`) and Android
    // (`Modifier.hiddenSubtree()` plus the environment narrowing around it - however
    // Android suppresses input at any given time, all of it is layout-inert and the space
    // stays reserved).
    //
    // One place where matching Apple is NOT the goal, deliberately: accessibility. Apple's
    // `.hidden()` leaves the element IN the accessibility tree, which is why a host hiding
    // chrome on Apple must also author `accessibilityHidden` and blank the label. Web and
    // Android both drop it. That is better, not parity.
    //
    // The element's painted decoration hides with it on every host: Apple applies
    // `.hidden()` after the background, border, overlay, safe-area inset and shadow.
    // Here `visibility: hidden` covers the element's own paint (background color, corner
    // radius), and buildElementView puts it on the outermost decoration / swipe /
    // safe-area inset wrapper too, so the view-valued background/overlay and the inset bar
    // hide as well. The searchable field and toolbar chrome outside those stay, as on Apple.
    //
    // A hidden view keeps its place; `collapsed` is the property that gives it up (buildElementView). Toolbars and
    // menus are the exception: they leave a hidden item out - see the chrome note in Helpers/ToolbarHelper.js.
    if (properties.hidden === true) node.style.visibility = "hidden";
    if (!boxed) applyBoxPaint(node, properties, logger);

    const foreground = resolveColor(properties.foregroundStyle, logger);
    if (foreground) node.style.color = foreground;
    if (properties.tint !== undefined) applyTint(node, properties.tint, logger);
    // How the view's wrapped lines align, down its whole subtree: SwiftUI's environment value, which CSS text-align
    // inherits the same way; leading and trailing follow the writing direction.
    const textAlign = TEXT_ALIGN[properties.multilineTextAlignment];
    if (textAlign) node.style.textAlign = textAlign;

    if (typeof properties.font === "string") {
        if (FONT_TEXT_STYLES.has(properties.font)) {
            node.classList.add(`aui-font-${properties.font}`);
        } else {
            node.style.fontFamily = properties.font;
        }
    } else if (typeof properties.font === "object" && properties.font !== null) {
        applySizedFont(node, properties.font, logger);
    }

    if (typeof properties.frame === "object" && properties.frame !== null && !boxed) {
        applyFrame(node, properties.frame, logger);
    }

    // opacity, scaleEffect / rotationEffect (the independent CSS scale / rotate transform
    // properties, SwiftUI .scaleEffect / .rotationEffect). Animatable, and the
    // setElementProperty bridge mutates the same three for runtime animation. With a frame box
    // they go on the box (wrapWithFrameBox): on Apple they come after the background and the
    // clip, so the padding and background fade and turn with the element.
    if (!boxed) applyBoxEffects(node, properties);

    if (properties.disabled === true) applyDisabled(node, true);
    if (properties.keyboardShortcut !== undefined) applyKeyboardShortcut(node, properties.keyboardShortcut, logger);
    // textSelection: "enabled" lets the text of the view be selected on a touch screen too, where text is not
    // selectable by default (as a SwiftUI Text); "disabled" turns it off everywhere (theme.css).
    if (properties.textSelection !== undefined) applyTextSelection(node, properties.textSelection);

    // The interactions cover the frame box when there is one: its padding and background are
    // part of the view a tap, a hover, a drop or a help tag reaches, as on Apple. A Group with
    // padding or a frame gives each child its own box (Group.js), and SwiftUI makes each child a
    // target of the Group's tap, hover, drop and context menu, so each box is wired: the Group
    // node generates no box, so it cannot take keyboard focus. A child the host inserts later is
    // wired as Group.js boxes it (node.auiWireChild).
    const wire = (hit) => wireInteractions(hit, node, element, properties, ctx);
    if (node.auiPaintsChildren) {
        // An EmptyView's box (aui-wraps-empty) is no target: SwiftUI gives an EmptyView nothing to tap.
        // The box of a collapsed child is: it can be shown later, and takes no tap until then.
        const wireChild = (box) => { if (!box.classList.contains("aui-wraps-empty") || box.auiHeldView?.classList.contains(COLLAPSED_CLASS)) wire(box); };
        for (const box of node.auiChildBoxes?.() ?? node.children) wireChild(box);
        node.auiWireChild = wireChild;
    } else {
        wire(node.auiFrameBox ?? node);
    }

    // onAppearActionID: SwiftUI `.onAppear` parity (Apple/Android fire it when the
    // element enters composition; see ActionHookHelper.kt / View.swift). The web has
    // no reactive lifecycle, so we fire once after the synchronous mount via a
    // microtask - by then the node is in the DOM and the host's app.action handlers
    // are registered (they run in the same synchronous task as presentWindow). viewID
    // is the element id and context is null, matching the native hosts. Guarded per
    // node so a rebuild of the same node fires at most once. (onDisappearActionID has
    // no web element-unmount lifecycle yet; deferred.)
    if (typeof properties.onAppearActionID === "string" && !node.dataset.auiAppeared) {
        node.dataset.auiAppeared = "1";
        const onAppearActionID = properties.onAppearActionID;
        const viewID = element.id;
        // Not while the view is in a collapsed one: SwiftUI does not make a view that is not there appear. It does when
        // the collapsed view is shown (announceAppeared).
        const announce = () => {
            if (node.closest?.(`.${COLLAPSED_CLASS}`) || node.closest?.(".aui-chrome-hidden")?.auiBuiltCollapsed) {
                node.dataset.auiAwaitsAppear = "1";
                return;
            }
            delete node.dataset.auiAwaitsAppear;
            node.auiAnnounceAppear = undefined;
            ctx.model.dispatchAction(onAppearActionID, viewID, 0, null, ctx.origin ?? HOST_ORIGIN);
        };
        node.auiAnnounceAppear = announce;
        queueMicrotask(announce);
    }

    // ignoresSafeArea: extend this view into the safe area (negative env() margins on the chosen
    // edges). A no-op when absent/false, or on a non-notched / desktop screen (env() is 0).
    applyIgnoresSafeArea(node, properties);
}

// The help tag, the tap (actionID, with its keyboard and accessibility half), hover, drop and
// context menu of `node`, wired on `hit`: the node itself, its frame box, or one child's box of a
// framed Group.
function wireInteractions(hit, node, element, properties, ctx) {
    if (typeof properties.help === "string") hit.title = properties.help;
    setHelp(node, properties.help);

    // A view carrying an actionID is tappable as a whole - the way a rich cell wants to
    // be: one target, one a11y element, instead of a small glyph Button inside it.
    //
    // Two things were wrong here. Inside a template row the dispatch carried
    // `element.id`, which Helpers/TemplateHelper.js forces to 0 on every cloned
    // instance, so a whole-cell tap arrived with NO row identity and no way to recover
    // one - the handler could not tell row 0 from row 9. It now reads
    // ctx.templateContext, exactly as Views/Button.js does two files over.
    //
    // And a DOM click BUBBLES, which the other two hosts do not have to think about:
    // SwiftUI resolves a tap to the innermost control and Compose's inner clickable
    // consumes the press, so on those hosts exactly one handler runs. On the web every
    // ancestor listener runs unless something stops it, and that produced three separate
    // double-dispatches:
    //
    //   1. a Button (or any control that called markHandlesAction) inside a tappable
    //      container fired its own action AND the container's;
    //   2. a tappable container inside ANOTHER tappable container fired both;
    //   3. a tappable container inside a selectable List row fired the cell action AND
    //      selected the row - List guards with its own `INTERACTIVE_SELECTOR` of native
    //      control tags, and a container is a plain <div> that never matches it.
    //
    // `innerHandlerServed` answers (1). Marking the node and stopping propagation answers
    // (2) and (3) together, and is the convention already used by Views/List.js and
    // Views/Table.js for a cell's own tap: once this container has served the click, no
    // ancestor should treat it as theirs. markHandlesAction must come AFTER the wire-time
    // check above, or the container would opt itself out before it is wired.
    // A blank actionID is refused rather than wiring a target that dispatches an
    // unroutable empty id - matching ContainerAction.resolve on Apple and
    // containerActionDispatch on Android, so all three hosts agree.
    if (typeof properties.actionID === "string" && properties.actionID.trim() !== ""
        && !node.dataset.auiHandlesAction) {
        const actionID = properties.actionID;
        const templateContext = ctx.templateContext;
        const viewID = templateContext ? templateContext.parentID : element.id;
        const viewPartID = templateContext ? templateContext.rowIndex : 0;
        markHandlesAction(hit);
        const dispatch = () => ctx.model.dispatchAction(actionID, viewID, viewPartID, null, ctx.origin ?? HOST_ORIGIN);
        hit.addEventListener("click", (event) => {
            if (containerActionDisabled(node)) return;
            if (innerHandlerServed(event, hit)) return;
            event.stopPropagation();
            dispatch();
        });
        // The accessibility and keyboard half of "one tap target". A bare <div> with a click
        // listener is invisible to a screen reader and unreachable by keyboard, so without
        // this the pattern is an improvement for a mouse and a regression for everyone else -
        // the opposite of the reason to prefer it over a leading-glyph Button. Views/List.js
        // does the same for its rows (role, tabIndex, Enter/Space). Apple gets there with
        // .accessibilityAddTraits(.isButton); Android with clickable(role = Role.Button),
        // which merges descendant semantics for free.
        //
        // A container disabled at build time is kept OUT of the tab order rather than left
        // as a focusable stop that does nothing - `disabled` is not a real attribute on a
        // <div>, so nothing else would remove it. `containerActionDisabled` above is still
        // what makes it inert, since a host can flip `disabled` later.
        hit.setAttribute("role", "button");
        hit.tabIndex = containerActionDisabled(node) ? -1 : 0;
        hit.style.cursor = "pointer";
        hit.addEventListener("keydown", (event) => {
            if (event.key !== "Enter" && event.key !== " ") return;
            if (containerActionDisabled(node)) return;
            if (innerHandlerServed(event, hit)) return; // a focused inner control answers first
            event.preventDefault();                      // Space would scroll the page
            event.stopPropagation();
            dispatch();
        });
    }

    applyHoverDrop(hit, element, properties, ctx);

    // contextMenu (any view): a right-click / long-press floating menu of action
    // items (Helpers/ContextMenuModifier.js). A no-op unless a valid contextMenu is
    // declared. The Apple parity is `.contextMenu`; the Android parity is the
    // long-press DropdownMenu.
    applyContextMenu(hit, element, properties, ctx, node);
}

// UTType identifiers that the web treats as a plain-text drag (DataTransfer
// "text/plain"); anything else in onDropTypes is treated as a file drag. Mirrors
// DropHelper.swift's utf8PlainText/plainText -> file-url priority, but coarsely:
// the HTML5 DnD spec hides item contents during dragover, so we cannot filter by
// concrete type until the drop actually lands.
const DROP_TEXT_TYPES = new Set([
    "public.utf8-plain-text", "public.plain-text", "public.text", "public.rtf",
]);

function dropTypesAccept(types) {
    let text = false;
    let files = false;
    for (const t of types) {
        if (DROP_TEXT_TYPES.has(t)) text = true;
        else files = true; // file-url / url / image / folder / data / item / ...
    }
    return { text, files };
}

// onHover / onDrop / onDropTargeted base modifiers (Apple: View.swift +
// Helpers/DropHelper.swift). Validation is folded in at the point of use ("validate
// where you read"): a present-but-wrong-typed property logs the same warning string
// as Swift and is skipped. Listeners are GC'd with the node, so no cleanup hook is
// needed (unlike a Map provider instance).
function applyHoverDrop(node, element, properties, ctx) {
    const { logger } = ctx;

    // onHover -> pointerenter/pointerleave (do not bubble across children, matching
    // .onHover). isHovering travels as the action context dict.
    if (properties.onHoverActionID !== undefined) {
        if (typeof properties.onHoverActionID === "string") {
            const actionID = properties.onHoverActionID;
            node.addEventListener("pointerenter", () => {
                ctx.model.dispatchAction(actionID, element.id, 0, { isHovering: true }, ctx.origin ?? HOST_ORIGIN);
            });
            node.addEventListener("pointerleave", () => {
                ctx.model.dispatchAction(actionID, element.id, 0, { isHovering: false }, ctx.origin ?? HOST_ORIGIN);
            });
        } else {
            logger.log(`Invalid type for onHoverActionID: expected String, got ${typeof properties.onHoverActionID}, ignoring`, "warning");
        }
    }

    // onDropActionID / onDropTypes / onDropTargetedActionID. A view is a drop target
    // only when onDropActionID is a String AND onDropTypes is a non-empty [String]
    // (matches the View.swift gate). Validate each independently so wrong types log
    // the verbatim Swift warning.
    let onDropActionID = null;
    if (properties.onDropActionID !== undefined) {
        if (typeof properties.onDropActionID === "string") onDropActionID = properties.onDropActionID;
        else logger.log(`Invalid type for onDropActionID: expected String, got ${typeof properties.onDropActionID}, ignoring`, "warning");
    }

    let onDropTypes = null;
    if (properties.onDropTypes !== undefined) {
        if (Array.isArray(properties.onDropTypes) && properties.onDropTypes.length > 0
            && properties.onDropTypes.every((t) => typeof t === "string")) {
            onDropTypes = properties.onDropTypes;
        } else {
            logger.log(`Invalid type for onDropTypes: expected non-empty [String], got ${typeof properties.onDropTypes}, ignoring`, "warning");
        }
    }

    let onDropTargetedActionID = null;
    if (properties.onDropTargetedActionID !== undefined) {
        if (typeof properties.onDropTargetedActionID === "string") onDropTargetedActionID = properties.onDropTargetedActionID;
        else logger.log(`Invalid type for onDropTargetedActionID: expected String, got ${typeof properties.onDropTargetedActionID}, ignoring`, "warning");
    }

    if (!onDropActionID || !onDropTypes) return; // not a drop target

    const accept = dropTypesAccept(onDropTypes);

    // dragenter/dragleave fire once per descendant, so track depth and only report
    // the 0<->1 transition as the targeted state change.
    let depth = 0;
    const setTargeted = (isTargeted) => {
        if (!onDropTargetedActionID) return;
        ctx.model.dispatchAction(onDropTargetedActionID, element.id, 0, { isTargeted }, ctx.origin ?? HOST_ORIGIN);
    };

    node.addEventListener("dragenter", (e) => {
        e.preventDefault();
        depth += 1;
        if (depth === 1) setTargeted(true);
    });
    node.addEventListener("dragleave", () => {
        depth = Math.max(0, depth - 1);
        if (depth === 0) setTargeted(false);
    });
    node.addEventListener("dragover", (e) => {
        e.preventDefault(); // required to permit a drop
        if (e.dataTransfer) e.dataTransfer.dropEffect = "copy";
    });
    node.addEventListener("drop", (e) => {
        e.preventDefault();
        if (depth !== 0) { depth = 0; setTargeted(false); }

        const dt = e.dataTransfer;
        const fileList = dt && accept.files ? Array.from(dt.files) : [];
        const items = [];
        if (dt && accept.text) {
            const text = dt.getData("text/plain");
            if (text) items.push(text);
        }
        // items carries file NAMES (the web's closest analog to Apple's file path);
        // the real File objects ride along in `files` so the host can upload bytes.
        for (const f of fileList) items.push(f.name);

        ctx.model.dispatchAction(onDropActionID, element.id, 0, {
            items,
            location: { x: e.offsetX, y: e.offsetY },
            files: fileList,
        }, ctx.origin ?? HOST_ORIGIN);
    });
}
