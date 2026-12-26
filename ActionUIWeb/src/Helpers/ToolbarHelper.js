// ToolbarHelper.js — renders an element's `toolbar` (and `navigationTitle`) as
// screen chrome. Web analog of ActionUI/Helpers/ToolbarHelper.swift and
// ActionUIAndroid Helpers/ToolbarHelper.kt.
//
// SwiftUI's `.toolbar {}` attaches to a view; the enclosing navigation chrome /
// window renders it. The web has no navigation bar to inherit, so — like
// Android's screen-level Scaffold — a `toolbar` (or a `navigationTitle`) wraps
// the view's node in a chrome host: a top bar (leading | title-or-principal |
// trailing) plus an optional bottom bar, with the original node as the body.
// The wrap is applied at the single build choke point (ActionUIRegistry's
// buildElementView), so any view that declares chrome gets it - the root
// view, a NavigationStack destination, an NSV pane's content, etc.
//
// JSON shape (mirrors Apple/Android): a `"toolbar": [ ... ]` array of
//   { "type": "ToolbarItem", "properties": { "placement": "..." }, "content": {...} }
//   { "type": "ToolbarItemGroup", "properties": { "placement": "..." }, "children": [...] }
// A ToolbarItem contributes its single `content`; a ToolbarItemGroup each of its
// `children`; both at the item's placement slot. These carriers are never built
// through the registry — resolveToolbar extracts their content/children here.
//
// Two refinements toward iOS parity:
//   * `secondaryAction`-placed items collapse into an overflow ("...") pull-down
//     at the trailing end (buildOverflowMenu), instead of trailing inline -
//     Apple's own secondary-action reading.
//   * `navigationTitle` honors `toolbarTitleDisplayMode` (automatic/inline/large/
//     inlineLarge): large modes render the title on its own large row beneath the
//     action bar; automatic/inline keep it compact inline (titleDisplayMode).

import { applyKeyboardShortcut } from "./KeyboardShortcut.js";
import { allows } from "../Common/TrustPolicy.js";
import { selectLabelIcon, labelIcon, sfSymbolGlyph } from "./SymbolIcon.js";
import { makeFloatingPanel } from "./PopoverPlacement.js";
import { markPhoneMenu, menuSide } from "./MenuItems.js";

// The navigation containers own their own per-pane chrome (NavigationStack
// renders chrome on each destination it builds; NavigationSplitView on its
// panes), so the container element itself is never wrapped — mirrors Android's
// hasRootToolbarChrome exclusion. The list lives in the model (ActionUIElement.js)
// because the parser needs it too, and the model is the layer neither side can
// avoid importing - one definition rather than two that can drift.
import { isNavigationContainer } from "../Common/ActionUIElement.js";
import { isCompactWidth, onCompactWidthChange } from "./Modality.js";
import { buildElementView, recordElementID } from "../Common/ActionUIRegistry.js";
import { applyDisabled } from "../Common/ModifierResolver.js";
import { applyAccessibility, setHelp, setOwnName } from "./AccessibilityModifier.js";
import { COLLAPSED_CLASS } from "../Common/Collapse.js";

// Maps a SwiftUI toolbar placement to a web chrome slot. The web is a
// macOS-like desktop target: iOS leading/trailing map to the bar ends, the
// macOS `navigation` to leading and `status` to trailing, `bottomBar` to a
// bottom bar, `secondaryAction` to an overflow ("...") menu (Apple's own
// reading: secondary actions collapse into an overflow), `keyboard` is
// unsupported (dropped), and everything else (incl. `automatic` and the primary
// action placements) trails. Pure.
function resolveSlot(placement) {
    switch (placement) {
        case "topBarLeading":
        case "cancellationAction":
        case "navigation":
            return "leading";
        case "principal":
            return "principal";
        case "bottomBar":
            return "bottom";
        case "secondaryAction":
            return "overflow";
        case "keyboard":
            return "unsupported";
        default:
            // automatic / topBarTrailing / confirmationAction / destructiveAction
            // / primaryAction / status / unknown -> trailing
            return "trailing";
    }
}

// The items a navigation container keeps in the bar on every screen inside it: its
// `persistentToolbar`, plus its `toolbar` as a DEPRECATED ALIAS.
//
// The alias exists because a container-level `toolbar` was never a screen toolbar on any
// host - the web dropped it outright at wrapWithToolbar's guard, macOS put it in the
// window toolbar where it already persisted - so reading it here gives all four hosts one
// behavior and keeps existing JSON working. ActionUIElement.fromObject warns at parse
// time when it sees one. Pure.
export function persistentToolbarItems(element) {
    return [...element.persistentToolbar(), ...element.toolbar()];
}

// The items to apply as THIS SCREEN's own toolbar. Empty for a navigation container: its
// `toolbar` belongs to the container, and the container applies it to every screen inside
// instead. Pure.
export function screenToolbarItems(element) {
    return isNavigationContainer(element.type) ? [] : element.toolbar();
}

// `hidden: true` on a piece of chrome removes it from the bar ENTIRELY rather than
// reserving a blank slot - the same role-gating contract Android's
// ToolbarHelper.RenderChrome applies (a control a host hides is ABSENT, not a gap the
// user can still tab into). Read off the CONTENT element, not the ToolbarItem carrier,
// because that is where all three hosts honor it (Apple honors `hidden` on an item's
// content and ignores it on the item itself).
//
// This is the ONE surface where `hidden` does not mean "reserve the space". A bar is a
// list of actions, not a layout, and Apple's behavior here (the slot stays, blank, and
// stays in the accessibility tree, so a host must ALSO author `accessibilityHidden` and
// blank the label) is a wart hosts work around rather than a contract worth spreading.
// Until 2026-08-20 the web honored `hidden`
// on chrome built through the registry but IGNORED it on a toolbar Button, whose node
// renderChromeItem builds directly, bypassing applyViewModifiers - so an admin-only
// button a host hid stayed visible and clickable on the web alone.
//
// The item is still BUILT and then collapsed with `.aui-chrome-hidden` (display:none),
// not filtered out of the buckets. That costs one wasted node and buys the thing
// filtering would have taken away: the id stays registered, so a host can reveal a
// hidden bar item at runtime with `setElementProperty(id, "hidden", false)` the way
// Android's recomposing `chromeHidden` does, and value/state addressing keeps working.
// The `hidden` applier in Common/ModifierResolver.js toggles that class for any node
// carrying `.aui-chrome-item`, which is how the runtime path stays symmetric.
//
// A toolbar Button is reached the same way: buildChromeNode, which builds its node directly, gives it its id.
function chromeHidden(element) {
    return element.properties?.hidden === true || element.properties?.collapsed === true;
}

// Flattens a list of ToolbarItem / ToolbarItemGroup carriers into chrome buckets by slot.
// Pure (logging aside).
function bucketItems(items, logger) {
    const buckets = { leading: [], principal: [], trailing: [], overflow: [], bottom: [] };
    for (const item of items) {
        const placement = item.properties?.placement;
        const contents = item.type === "ToolbarItemGroup"
            ? item.children()
            : (item.content() ? [item.content()] : []);
        const slot = resolveSlot(placement);
        if (slot === "unsupported") {
            logger.log(`Toolbar placement '${placement}' is not supported on the web; item dropped`, "warning");
            continue;
        }
        buckets[slot].push(...contents);
    }
    return buckets;
}

// Flattens an element's own `toolbar` into chrome buckets by slot. Pure (logging
// aside), so it is unit-testable.
export function resolveToolbar(element, logger) {
    return bucketItems(screenToolbarItems(element), logger);
}

// The navigation-title size modes (Apple's `toolbarTitleDisplayMode`, mirrored in
// View.swift). The web is a macOS-like desktop target, so "automatic" and "inline"
// both render the compact in-bar title; "large"/"inlineLarge" render the iOS-style
// large title on its own row beneath the action bar. `inlineLarge`'s collapse-on-
// scroll is not modeled (no scroll listener) - it renders large, the documented
// best-effort divergence. Returns "automatic" for absent/invalid (warns on invalid),
// mirroring View.swift's validation. Pure (logging aside).
const VALID_TITLE_MODES = new Set(["automatic", "inline", "large", "inlineLarge"]);
function titleDisplayMode(properties, logger) {
    const mode = properties.toolbarTitleDisplayMode;
    if (mode === undefined) return "automatic";
    if (typeof mode !== "string" || !VALID_TITLE_MODES.has(mode)) {
        logger.log(`Invalid toolbarTitleDisplayMode '${mode}'; expected one of automatic/inline/large/inlineLarge. Using 'automatic'.`, "warning");
        return "automatic";
    }
    return mode;
}

// Renders one chrome item. A Button becomes a borderless app-bar action (the
// toolbar idiom — firing its actionID with the title as context), the same
// special-case as Android's RenderChrome: the registered Button is a styled
// pill, wrong inside a bar where actions are borderless. Any other content
// (e.g. a Menu) is built through the registry, where it renders itself the same
// everywhere. Like Apple/Android, a toolbar item ignores layout modifiers.
function renderChromeItem(element, ctx) {
    const node = buildChromeNode(element, ctx);
    // Two marks, and they land on different nodes on purpose.
    //
    // `.aui-chrome-item` goes on the node buildElementView RETURNS - the outermost
    // wrapper - because that is what must collapse out of the bar.
    //
    // `data-aui-chrome` goes on the node carrying this element's `data-aui-id`, which is
    // the INNER element node whenever a wrapper is in play. The property bridge resolves
    // an id to that inner node, and the flag is how the `hidden` applier tells "this id IS
    // the chrome item" (collapse the item) from "this id is something NESTED inside it"
    // (an addressable Menu row - hide just the row). Without it every descendant would
    // toggle one shared class with no ownership, so hiding a menu row would vanish the
    // whole Menu and revealing a sibling would resurrect it.
    node.classList.add("aui-chrome-item");
    flagChromeTarget(node, element);
    // Collapsed is out of the bar by the class below, not by the one that takes a view out of a layout.
    node.classList.remove(COLLAPSED_CLASS);
    node.auiBuiltCollapsed = element.properties?.collapsed === true; // its onAppearActionID waits until it is shown
    if (chromeHidden(element)) node.classList.add("aui-chrome-hidden");
    return node;
}

// Marks the node holding `id`'s `data-aui-id` (this node, or a descendant once a wrapper
// wraps it) as the chrome item's own addressable node. A toolbar Button gets its id in
// buildChromeNode. A persistent item is one node moved between panes (movePersistentToolbar),
// so its id is on one node too.
function flagChromeTarget(node, element) {
    const { id } = element;
    if (!(id > 0)) return;
    const wanted = String(id);
    const walk = (n) => {
        if (n?.dataset?.auiId === wanted) return n;
        for (const child of n?.children ?? []) {
            const hit = walk(child);
            if (hit) return hit;
        }
        return null;
    };
    const target = walk(node);
    if (!target) return;
    target.dataset.auiChrome = "1";
    target.auiIsHidden = element.properties?.hidden === true;
    target.auiIsCollapsed = element.properties?.collapsed === true;
}

function buildChromeNode(element, ctx) {
    if (element.type === "Button") {
        const props = element.properties ?? {};
        const node = document.createElement("button");
        node.type = "button";
        node.className = "aui-toolbar-button";
        // It is built here, past buildElementView, so the host finds it by its id only if the id is recorded here.
        recordElementID(node, element, ctx);
        // A Button with its own borderedProminent style is an accent capsule standing apart on a phone (theme.css). A style
        // set on the view that owns the toolbar does not reach it, as on iOS 27.2 (Nav.styledInheritProbe).
        if (props.buttonStyle === "borderedProminent") node.classList.add("aui-toolbar-button-prominent");
        let title = "";
        let label = null;
        let icon = null;
        const setIcon = (source) => {
            icon?.remove();
            icon = labelIcon(source, props, "ToolbarItem", ctx.logger);
            node.classList.toggle("aui-toolbar-button-has-icon", icon !== null);
            if (icon) node.insertBefore(icon, label);
            setOwnName(node, icon ? title : "");
        };
        setIcon(selectLabelIcon(props, "assetImage", "ToolbarItem", ctx.logger));
        node.auiSetIcon = setIcon;
        // The help tag, which also names a button that shows only its icon.
        if (typeof props.help === "string") node.title = props.help;
        setHelp(node, props.help);
        const setTitle = (text) => {
            title = text;
            label?.remove();
            label = null;
            // A phone bar shows the icon alone (theme.css), which would leave the button without a name.
            setOwnName(node, icon ? title : "");
            if (!title) return;
            label = document.createElement("span");
            label.textContent = title;
            node.appendChild(label);
        };
        setTitle(typeof props.title === "string" ? props.title : "");
        node.auiSetTitle = setTitle;
        // A disabled Button is drawn dimmed and takes no click or focus, as everywhere else. It is built here, past the
        // view modifiers, so its own `disabled` is applied here, as the `disabled` applier does, which can then clear it.
        if (props.disabled === true) applyDisabled(node, true);
        // And its key, for the same reason.
        if (props.keyboardShortcut !== undefined) applyKeyboardShortcut(node, props.keyboardShortcut, ctx.logger);
        applyAccessibility(node, props, ctx.logger);
        if (typeof props.actionID === "string") {
            node.addEventListener("click", () => ctx.model.dispatchAction(props.actionID, element.id, 0, { title }, ctx.origin));
        }
        return node;
    }
    // A Toggle is built knowing it is a bar item: iOS draws a Toggle there as a button with its title, even with its
    // labels hidden (Toggle.js). A Menu or Link too: it keeps the bar look, whatever buttonStyle is set around it (Menu.js,
    // Link.js). The context is the one ctx.build uses, with that flag added. The flag names this element, so a view of
    // that type built under it (in an overlay or a popover of the bar item) does not take it as its own.
    if (element.type === "Toggle" || element.type === "Menu" || element.type === "Link") {
        const itemCtx = { ...ctx, toolbarItem: element };
        itemCtx.build = (child) => buildElementView(child, itemCtx);
        return buildElementView(element, itemCtx);
    }
    return ctx.build(element);
}

function slotDiv(cls, items, ctx) {
    const div = document.createElement("div");
    div.className = cls;
    items.forEach((el) => div.appendChild(renderChromeItem(el, ctx)));
    return div;
}

// The overflow menu: an "..." trigger that opens a floating list of the
// `secondaryAction` items - Apple's secondary-action idiom rendered as the web's
// own pull-down. Built on the shared top-layer panel (Helpers/PopoverPlacement.js,
// the same machinery as Menu / the `.popover` modifier), so it escapes the
// toolbar's clip and light-dismisses on outside-click / Escape. Each item is a
// normal chrome item (a toolbar Button becomes a borderless row); clicking one
// fires its actionID and closes the menu. The dropdown reuses Menu's `.aui-menu-
// items` chrome.
function buildOverflowMenu(items, ctx) {
    const wrap = document.createElement("div");
    wrap.className = "aui-toolbar-overflow";

    const trigger = document.createElement("button");
    trigger.type = "button";
    trigger.className = "aui-toolbar-button aui-toolbar-overflow-trigger";
    trigger.setAttribute("aria-label", "More");
    trigger.setAttribute("aria-haspopup", "menu");
    // The ellipsis glyph through the shared SF->Material seam (iOS's overflow icon).
    trigger.appendChild(sfSymbolGlyph("ellipsis", {}, ctx.logger, (name) =>
        `Toolbar overflow systemImage '${name}' has no SF->Material mapping; icon omitted.`));

    const panel = document.createElement("div");
    panel.className = "aui-menu-items aui-toolbar-overflow-items";
    panel.setAttribute("role", "menu");

    // On a phone the menu opens over the trigger as an iOS menu, as a Menu does (MenuItems.js).
    const floating = makeFloatingPanel(panel, trigger, { containmentRoots: [wrap], side: menuSide });
    trigger.addEventListener("click", () => {
        if (floating.open) { floating.close(); return; }
        markPhoneMenu(panel, [...panel.children].filter((n) => !n.classList.contains("aui-chrome-hidden")));
        floating.show();
    });

    items.forEach((el) => {
        const itemNode = renderChromeItem(el, ctx);
        itemNode.classList.add("aui-toolbar-overflow-item");
        // A Menu in the overflow opens its own panel from its row, so a click on its trigger leaves the overflow open; a
        // click on one of its items closes both. A click elsewhere in its panel (a section header, a divider, a submenu
        // row) closes neither: closing the overflow alone would hide the panel of the Menu and leave it open.
        itemNode.addEventListener("click", (event) => {
            const target = event.target;
            if (target?.closest?.(".aui-menu-trigger")) return;
            const nestedPanel = target?.closest?.(".aui-menu-items");
            const row = target?.closest?.(".aui-menu-item");
            if (nestedPanel && nestedPanel !== panel && (!row || row.classList.contains("aui-menu-item-submenu"))) return;
            floating.close();
        });
        panel.appendChild(itemNode);
    });

    wrap.append(trigger, panel);
    return wrap;
}

// Wraps bodyNode in a chrome host when the element declares a `toolbar` or a
// `navigationTitle`; otherwise returns bodyNode unchanged. The navigation
// containers are never wrapped (they own their per-pane chrome).
export function wrapWithToolbar(bodyNode, element, properties, ctx) {
    if (isNavigationContainer(element.type)) return bodyNode;

    let hasToolbar = element.toolbar().length > 0;
    let title = typeof properties.navigationTitle === "string" ? properties.navigationTitle : null;
    // Less-trusted content does not title the screen: it could pass itself off as the app.
    if (title !== null && !allows({ capability: "windowTitle" }, ctx.origin, ctx.logger)) {
        ctx.logger.log(`Not setting the title for element ${element.id}: the trust policy refuses it`, "warning");
        title = null;
    }
    // A view inside a screen of a navigation stack gives its title and toolbar to the bar of the screen, as SwiftUI
    // applies them to the nearest navigation bar (iOS 27.2: Searchable, a List titled "Receivers" below two Texts,
    // shows "Receivers" as the large title of the screen). The screen root, built after the views inside it, takes
    // them below: its own title first, else the first given up, and every toolbar item. A view built once the root is
    // (the content a LoadableView loads, a template row the host sets) keeps its own bar: nothing would take its chrome.
    const screen = ctx.screenChrome;
    if (screen && screen.root !== element && !screen.closed) {
        if (hasToolbar || title !== null) screen.lifted.push({ element, properties, title, node: bodyNode });
        return bodyNode;
    }
    if (screen?.root === element) screen.closed = true;
    const lifted = screen?.root === element ? screen.lifted : [];
    let modeProperties = properties;
    if (title === null) {
        // The outermost title wins, as a navigationTitle nearer the root overrides the ones inside it in SwiftUI; the
        // views inside are built first, so a title is skipped when a titled view around it was lifted too.
        const titled = lifted.filter((entry) => entry.title !== null);
        const source = titled.find((entry) => !titled.some((other) => other !== entry && other.node.contains?.(entry.node)));
        if (source) {
            title = source.title;
            if (properties.toolbarTitleDisplayMode === undefined) modeProperties = source.properties;
        }
    }
    if (lifted.some((entry) => entry.element.toolbar().length > 0)) hasToolbar = true;
    if (!hasToolbar && title === null) return bodyNode;

    const buckets = hasToolbar
        ? bucketItems([...screenToolbarItems(element), ...lifted.flatMap((entry) => screenToolbarItems(entry.element))], ctx.logger)
        : { leading: [], principal: [], trailing: [], overflow: [], bottom: [] };

    const host = document.createElement("div");
    host.className = "aui-toolbar-host";

    // Navigation-title size mode. "large"/"inlineLarge" pull the title out of the
    // action bar and onto its own large row beneath it (the iOS large-title idiom);
    // "automatic"/"inline" keep it compact, inline in the bar. The CSS reads the
    // mode off the host.
    const mode = titleDisplayMode(modeProperties, ctx.logger);
    host.dataset.auiTitleMode = mode;
    const largeTitle = mode === "large" || mode === "inlineLarge";
    const inlineTitle = largeTitle ? null : title; // title shown inside the action bar
    // Unfiltered, like every other bucket. Gating the "..." trigger on having a VISIBLE
    // item read better and was wrong twice over: the panel is only built when the trigger
    // is, so an all-hidden overflow built nothing and its ids were never registered (the
    // same reveal-path regression that filtering in bucketItems would have caused), and
    // the bar itself then failed to render - Android counts overflow items UNFILTERED for
    // exactly that decision (`hasTopBar`, ToolbarHelper.kt:262) and shows a blank bar.
    //
    // Android DOES drop the trigger for an all-hidden overflow (`visibleOverflow`,
    // ToolbarHelper.kt:286). It can afford to: `chromeHidden` re-reads the live override
    // every recomposition, so a filtered item comes back the moment the host reveals it.
    // Here filtering is permanent - an unbuilt item has no registered id and nothing can
    // ever reveal it - so the web keeps the ellipsis. A dead "..." over an all-hidden menu
    // is the accepted cost of keeping the reveal path; it is NOT parity with Android, and
    // it goes away if the bar ever rebuilds on a chrome property write (#41).
    const hasOverflow = buckets.overflow.length > 0;

    // Top action bar: rendered when there are top items (incl. an overflow menu) or
    // an inline title.
    if (buckets.leading.length || buckets.principal.length || buckets.trailing.length || hasOverflow || inlineTitle !== null) {
        const bar = document.createElement("div");
        bar.className = "aui-toolbar-bar aui-toolbar-top";

        const principal = document.createElement("div");
        principal.className = "aui-toolbar-principal";
        // Principal items are built either way (a hidden one collapses but stays
        // addressable); the TITLE fills the slot when nothing VISIBLE is claiming it, so
        // an AUTHORED-hidden principal item falls through to the navigationTitle, as it
        // does on Android for the single-item case. Android only ever consults
        // `buckets.principal.firstOrNull()` (ToolbarHelper.kt:273), so for
        // `principal: [hidden, visible]` it shows the TITLE while the web shows both items
        // - the web has always rendered every principal item, which is the older
        // divergence of the two.
        //
        // Build-time only, and that is a real limitation rather than parity: Android's
        // chromeHidden re-reads the live override on every recomposition, so the title
        // appears and disappears as the host toggles the item. Here the decision is frozen
        // at build - hiding a visible principal item at runtime leaves the slot blank (no
        // title span was ever created), and revealing an authored-hidden one shows the
        // item AND the title. Rebuilding the bar on a chrome property write is the real
        // fix.
        buckets.principal.forEach((el) => principal.appendChild(renderChromeItem(el, ctx)));
        if (!buckets.principal.some((el) => !chromeHidden(el)) && inlineTitle !== null) {
            const t = document.createElement("span");
            t.className = "aui-toolbar-title";
            t.textContent = inlineTitle;
            principal.appendChild(t);
        }

        // Trailing slot: the trailing items, then (if any) the overflow menu at the end.
        const trailing = slotDiv("aui-toolbar-trailing", buckets.trailing, ctx);
        if (hasOverflow) trailing.appendChild(buildOverflowMenu(buckets.overflow, ctx));

        bar.append(
            slotDiv("aui-toolbar-leading", buckets.leading, ctx),
            principal,
            trailing,
        );
        host.appendChild(bar);
    }

    // Large title row (iOS-style), beneath the action bar and above the body.
    if (largeTitle && title !== null) {
        const big = document.createElement("div");
        big.className = "aui-toolbar-largetitle";
        big.textContent = title;
        host.appendChild(big);
    }

    const body = document.createElement("div");
    body.className = "aui-toolbar-body";
    body.appendChild(bodyNode);
    host.appendChild(body);

    // "automatic" is a large title on a phone, as on iOS 27.2 (a root screen and a pushed one alike,
    // NavigationStack.persistentToolbar), and the inline title on a desktop, as on macOS. The inline layout is built
    // above; placeAutomaticTitle moves the title between the two, now and when the size class changes.
    if (mode === "automatic" && title !== null) {
        const big = document.createElement("div");
        big.className = "aui-toolbar-largetitle";
        big.textContent = title;
        const bar = findChildByClass(host, "aui-toolbar-top");
        const principal = bar ? findChildByClass(bar, "aui-toolbar-principal") : null;
        host.auiAutomaticTitle = {
            big,
            body,
            bar,
            principal,
            // The bar was built only to hold the title: on a phone it goes, as for a large title with no items.
            barForTitleOnly: !buckets.leading.length && !buckets.principal.length && !buckets.trailing.length && !hasOverflow,
            inline: principal ? findChildByClass(principal, "aui-toolbar-title") : null,
        };
        host.classList.add("aui-toolbar-title-automatic");
        placeAutomaticTitle(host);
        watchAutomaticTitles();
    }

    if (buckets.bottom.length) {
        const bar = document.createElement("div");
        bar.className = "aui-toolbar-bar aui-toolbar-bottom";
        buckets.bottom.forEach((el) => bar.appendChild(renderChromeItem(el, ctx)));
        host.appendChild(bar);
    }

    return host;
}

// Places the title of a toolbar host built with the "automatic" title mode: large on a phone (the large title row,
// and the mode the CSS reads is "large"), inline in the bar on a desktop.
function placeAutomaticTitle(host) {
    const parts = host.auiAutomaticTitle;
    if (!parts) return;
    const compact = isCompactWidth();
    host.dataset.auiTitleMode = compact ? "large" : "automatic";
    if (compact) {
        if (parts.barForTitleOnly) parts.bar?.remove();
        else parts.inline?.remove();
        if (parts.big.parentNode !== host) host.insertBefore(parts.big, parts.body);
        return;
    }
    parts.big.remove();
    if (parts.barForTitleOnly) {
        if (parts.bar && parts.bar.parentNode !== host) host.insertBefore(parts.bar, host.firstChild);
    } else if (parts.inline && !parts.inline.parentNode) {
        parts.principal?.appendChild(parts.inline);
    }
}

let watchingAutomaticTitles = false;
function watchAutomaticTitles() {
    if (watchingAutomaticTitles) return;
    watchingAutomaticTitles = true;
    onCompactWidthChange(() => {
        for (const host of document.querySelectorAll?.(".aui-toolbar-title-automatic") ?? []) placeAutomaticTitle(host);
    });
}

// ---------------------------------------------------------------------------
// persistentToolbar: ONE instance, reparented
//
// The web builds every destination pane up front and toggles `display`, so all panes are
// live in the DOM at once. Merging a container's persistent items into each pane's bar
// would put N live nodes behind ONE authored id, and `ActionUIModel.findNode` resolves an
// id to a SINGLE node (`querySelector` returns the first match) - so a host
// `setElementProperty` would update the first pane's copy and silently miss the rest. That
// bug is invisible on a one-destination smoke test, which is exactly how it would ship.
//
// Instead the items are built once, owned by the container, and MOVED into the visible
// pane's bar whenever the active pane changes. One node, one id: every existing property
// applier and the whole host-addressing path keep working untouched. And one bar: the
// persistent items share the pane's own bar rather than adding a second, which is what
// both Apple hosts do.
// ---------------------------------------------------------------------------

const PERSISTENT_MOUNT_CLASS = "aui-toolbar-persistent-mount";

// The groups a container's persistent items can form. `overflow` (its secondaryAction items)
// is mounted at the END of the bar's trailing slot, after the screen's items, where the
// menu sits on Apple; the others go first in their slot (insertPersistentMount).
const PERSISTENT_SLOTS = ["leading", "principal", "trailing", "overflow", "bottom"];

function hasClass(node, className) {
    return typeof node?.className === "string" && node.className.split(/\s+/).includes(className);
}

// First direct child carrying `className`, or null. Deliberately not `querySelector`: this
// only ever wants a direct child, and a descendant match would find an inner element's own
// chrome (a pane can contain another toolbar host) and mount the items into the wrong bar.
function findChildByClass(node, className) {
    for (const child of node.children ?? []) {
        if (hasClass(child, className)) return child;
    }
    return null;
}

// Builds the ONE set of nodes for a container's persistent items, keyed by the bar slot
// each belongs in; null when there are none. These nodes are never rebuilt, only moved.
export function buildPersistentToolbar(items, ctx) {
    if (!items.length) return null;
    const buckets = bucketItems(items, ctx.logger);
    const groups = {};
    for (const slot of PERSISTENT_SLOTS) {
        const contents = buckets[slot];
        if (!contents.length) continue;
        const group = document.createElement("span");
        group.className = `aui-toolbar-persistent aui-toolbar-persistent-${slot}`;
        // Persistent secondaryAction items get an overflow menu of their own, at the end of
        // the trailing slot. Apple folds them into the screen's single menu; the web cannot,
        // because a pane's menu is built per pane while this node is built once. So JSON
        // that uses secondaryAction on BOTH a screen and its container shows two
        // "..." menus here where Apple shows one. Documented divergence, not a bug to hunt.
        if (slot === "overflow") group.appendChild(buildOverflowMenu(contents, ctx));
        else contents.forEach((el) => group.appendChild(renderChromeItem(el, ctx)));
        groups[slot] = group;
    }
    return Object.keys(groups).length ? groups : null;
}

function ensureTopMount(host, slot) {
    let bar = findChildByClass(host, "aui-toolbar-top");
    // An automatic title whose bar held only the title: on a phone that bar is out of the host (placeAutomaticTitle).
    // It now holds persistent items, so it stays in the host on both sizes, and the phone keeps the large title.
    const automatic = host.auiAutomaticTitle;
    if (automatic?.barForTitleOnly) {
        automatic.barForTitleOnly = false;
        if (bar === null && automatic.bar) {
            bar = automatic.bar;
            host.insertBefore(bar, host.children[0] ?? null);
        }
        placeAutomaticTitle(host);
    }
    if (bar === null) {
        // The pane declared no toolbar and no navigationTitle, so it has no action bar to
        // merge into. It needs one now: a screen inside a container with persistent items
        // gets a bar even when it declares nothing itself.
        bar = document.createElement("div");
        bar.className = "aui-toolbar-bar aui-toolbar-top";
        const leading = document.createElement("div");
        leading.className = "aui-toolbar-leading";
        const principal = document.createElement("div");
        principal.className = "aui-toolbar-principal";
        const trailing = document.createElement("div");
        trailing.className = "aui-toolbar-trailing";
        bar.append(leading, principal, trailing);
        host.insertBefore(bar, host.children[0] ?? null);
    }
    // The overflow menu lives in the trailing slot, after everything else there.
    const barSlot = slot === "overflow" ? "trailing" : slot;
    let slotNode = findChildByClass(bar, `aui-toolbar-${barSlot}`);
    if (slotNode === null) {
        slotNode = document.createElement("div");
        slotNode.className = `aui-toolbar-${barSlot}`;
        bar.appendChild(slotNode);
    }
    if (slot === "overflow") {
        const mount = document.createElement("span");
        mount.className = PERSISTENT_MOUNT_CLASS;
        slotNode.appendChild(mount);
        return mount;
    }
    return insertPersistentMount(slotNode);
}

// A persistent group's mount goes FIRST in the slot, before whatever the screen declared
// there, as SwiftUI lists a toolbar applied outside the screen's own (measured on iOS and
// macOS, on the leading and the trailing side alike). The screen's items are already in the
// slot when this runs: callers mount on the node the screen built.
//
// Nested containers: today each slot holds at most one mount, because a container's mount
// goes on a host wrapping the INNER container's node, so the outer items get a bar of their
// own above it. Were two mounts ever to share a slot, the inner one is attached first (while
// the outer builds its content) and the outer one after, so front insertion still gives the
// outer container's items, then the inner's, then the screen's.
function insertPersistentMount(slotNode) {
    const mount = document.createElement("span");
    mount.className = PERSISTENT_MOUNT_CLASS;
    slotNode.insertBefore(mount, slotNode.children[0] ?? null);
    return mount;
}

function ensureBottomMount(host) {
    let bar = findChildByClass(host, "aui-toolbar-bottom");
    if (bar === null) {
        bar = document.createElement("div");
        bar.className = "aui-toolbar-bar aui-toolbar-bottom";
        host.appendChild(bar);
    }
    return insertPersistentMount(bar);
}

// Gives one pane a mount point per slot in `slots`, creating the chrome host and whichever
// bar rows it is missing. Returns the node to place in the pane - `builtNode` itself when
// it was already a chrome host, otherwise a new host wrapping it - and the mount per slot.
export function attachPersistentToolbarMounts(builtNode, slots) {
    if (!slots.length) return { node: builtNode, mounts: {} };

    let host = builtNode;
    if (!hasClass(host, "aui-toolbar-host")) {
        host = document.createElement("div");
        host.className = "aui-toolbar-host";
        host.dataset.auiTitleMode = "automatic";
        const body = document.createElement("div");
        body.className = "aui-toolbar-body";
        body.appendChild(builtNode);
        host.appendChild(body);
    }

    const mounts = {};
    for (const slot of slots) {
        mounts[slot] = slot === "bottom" ? ensureBottomMount(host) : ensureTopMount(host, slot);
    }
    return { node: host, mounts };
}

// Moves the persistent groups into one pane's mount points. Called synchronously from the
// pane switch, so it lands before paint and there is no flash of a bar without its items.
// `appendChild` on a node that already has a parent detaches it from that parent, which is
// what keeps exactly one live node per authored id.
//
// A missing mount is a bug in the caller, not an authoring error: every pane is given a
// mount for every slot the container occupies. It leaves the group where it is - stranded
// in the pane the user just left, which is at least visible and traceable - and says so,
// rather than removing it and leaving the author looking for items that are simply gone.
export function movePersistentToolbar(groups, mounts, logger) {
    if (groups === null) return;
    for (const slot of Object.keys(groups)) {
        const mount = mounts?.[slot];
        if (!mount) {
            logger?.log(`persistentToolbar: no '${slot}' mount in the pane being shown; items left in place`, "warning");
            continue;
        }
        // Already there: do nothing. Re-appending a node to its current parent is a real
        // move in the DOM, and moving a node blurs anything focused inside it - so a
        // no-op placement (a repeated setState of the same selection, a compact crossing
        // that does not change which pane shows) would silently steal focus from a
        // persistent button the user is tabbing through.
        if (groups[slot].parentNode === mount) continue;
        mount.appendChild(groups[slot]);
    }
}
