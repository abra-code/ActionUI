// NavigationSplitView.js — NavigationSplitView element.
// Web analog of ActionUI/Views/NavigationSplitView.swift (and ActionUIAndroid
// Views/NavigationSplitView.kt).
//
// A multi-column layout: a sidebar pane, an optional middle content pane, and a
// detail pane. Two forms, matching Apple/Android:
//
//   1. Static panes — no `destinations`. The declared `sidebar`, optional
//      `content`, and `detail` render side by side (two- or three-pane), each
//      built through the registry like any child.
//   2. Selection-driven — a `destinations` array plus a `sidebar` List whose
//      children carry a `destinationViewId`. Selecting a sidebar row shows the
//      matching destination in the detail pane. No NavigationLink needed.
//
// Sidebar rows (selection-driven). The sidebar List element is **not** itself
// built through the registry — that would create a nested, separately-selecting
// List. Instead, like Swift's buildSidebarList / Android's SidebarPane, this
// element builds one row per sidebar child directly (each via ctx.build), so an
// Apple-canonical Label row shows its `systemImage` leading icon for free. A row
// links to a destination by its child `destinationViewId` property.
//
// Detail switching. The default `detail` and every `destinations` entry are built
// once up front and toggled with `display` (like TabView panels), so destination
// ids are host-addressable immediately and each pane keeps its state across
// switches. The shown node is `destinations[selectedDestination]`, else the
// default detail.
//
// State (no value bridge; valueType "none"). Selection lives in element state, not
// the scalar value:
//   states["selectedDestination"]  Int   selected destination id (0 = none).
//   states["columnVisibility"]     String "automatic"|"all"|"doubleColumn"|"detail".
// Both are seeded by initialStates, host-addressable via get/setState, and bound
// when the element has an id. On a user selection the **sidebar List's** actionID
// fires (viewID = sidebar.id, no context) — matching Swift and the web's existing
// no-context selection convention; the host then reads selectedDestination.
// (Android instead fires the NSV's own actionID with context = destId — a
// deliberate divergence.)
//
// Browser back/forward (opt-in, web-only): `browserHistory:web: true` makes a user
// sidebar selection a browser-history entry, so Back returns to the previously
// selected destination; a popstate restores selectedDestination (not the actionID).
// Off by default. Helpers/NavigationHistory.js owns the single global history and
// the user-vs-programmatic rule (programmatic setState syncs, never pushes).
//
// Best-effort vs. Apple. `columnVisibility` drives a container attribute the CSS
// reads ("detail" collapses to the detail pane; other values show all columns) and
// `style` ("balanced"/"prominentDetail"/"automatic") a data-attribute the skin
// reads.
//
// Adaptive width-class collapse (the iPad-expand / iPhone-collapse). A
// ResizeObserver watches the split's own width and toggles a compact mode below
// COMPACT_WIDTH (data-compact / data-compact-pane, read by the CSS). A
// selection-driven split then shows one column at a time - the sidebar until a row
// is picked, then the detail with a "‹ Back" affordance that deselects — while a
// static split stacks its panes vertically. Guarded so the headless test DOM (no
// ResizeObserver) stays in the expanded form.

import { HOST_ORIGIN } from "../Common/TrustPolicy.js";
import { holdsOneView } from "../Common/ModifierResolver.js";
import { register } from "../Common/ActionUIRegistry.js";
import { registerNavigationHistory } from "../Helpers/NavigationHistory.js";
import { navigateRowsOnKey } from "../Helpers/RowKeyboardNav.js";
import { isCompactWidth, onCompactWidthChange, prefersReducedMotion } from "../Helpers/Modality.js";
import { attachEdgeBackSwipe } from "../Helpers/EdgeSwipe.js";
import { applyAccessibility } from "../Helpers/AccessibilityModifier.js";
import {
    persistentToolbarItems,
    buildPersistentToolbar,
    attachPersistentToolbarMounts,
    movePersistentToolbar,
} from "../Helpers/ToolbarHelper.js";

const VALID_COLUMN_VISIBILITIES = ["automatic", "all", "doubleColumn", "detail"];
const VALID_STYLES = ["automatic", "balanced", "prominentDetail"];

// navigationSplitViewColumnWidth (View.md): a Number -> a fixed column, or
// { ideal, min, max } -> a preferred width bounded by min/max (ideal required).
// Declared on the sidebar/content/detail subview; applied to that pane here (the
// modifier is a no-op outside an NSV column, matching the schema). Mirrors the
// SwiftUI .navigationSplitViewColumnWidth modifier; the pane becomes rigid
// (flex:0 0 auto) so its width is governed by the declared values.
function applyColumnWidth(paneNode, element, logger) {
    const cw = element?.properties?.navigationSplitViewColumnWidth;
    if (cw === undefined) return;
    if (typeof cw === "number") {
        paneNode.style.flex = "0 0 auto";
        paneNode.style.width = `${cw}px`;
        paneNode.style.minWidth = `${cw}px`;
        paneNode.style.maxWidth = `${cw}px`;
        return;
    }
    if (typeof cw === "object" && cw !== null && typeof cw.ideal === "number") {
        paneNode.style.flex = "0 0 auto";
        paneNode.style.width = `${cw.ideal}px`;
        if (typeof cw.min === "number") paneNode.style.minWidth = `${cw.min}px`;
        if (typeof cw.max === "number") paneNode.style.maxWidth = `${cw.max}px`;
        return;
    }
    logger.log("navigationSplitViewColumnWidth requires a Number or a dictionary with a numeric 'ideal'; ignoring", "warning");
}

register("NavigationSplitView", {
    // Selection is element state, not the scalar value (Swift valueType Void).
    valueType: "none",

    // Mirrors NavigationSplitView.swift validateProperties (warnings verbatim).
    validateProperties: (properties, logger) => {
        const validated = { ...properties };

        if (typeof validated.columnVisibility === "string" && !VALID_COLUMN_VISIBILITIES.includes(validated.columnVisibility)) {
            logger.log(`Invalid NavigationSplitView columnVisibility: ${validated.columnVisibility}; defaulting to 'all'`, "warning");
            validated.columnVisibility = "all";
        }
        if (typeof validated.style === "string" && !VALID_STYLES.includes(validated.style)) {
            logger.log(`Invalid NavigationSplitView style: ${validated.style}; defaulting to 'automatic'`, "warning");
            validated.style = "automatic";
        }
        // Web-only opt-in (authored `browserHistory:web`): no Swift/Kotlin
        // counterpart, validated here rather than mirrored.
        if (validated.browserHistory !== undefined && typeof validated.browserHistory !== "boolean") {
            logger.log("NavigationSplitView browserHistory (web) must be a Boolean; ignoring", "warning");
            delete validated.browserHistory;
        }

        return validated;
    },

    // selectedDestination 0 = none; columnVisibility from the author or "all"
    // (mirrors NavigationSplitView.kt initialStates).
    initialStates: (element, properties) => ({
        selectedDestination: 0,
        columnVisibility: typeof properties.columnVisibility === "string" ? properties.columnVisibility : "all",
    }),

    buildView: (element, properties, ctx) => {
        const node = document.createElement("div");
        node.className = "aui-nav-split";
        node.dataset.auiSplitStyle = typeof properties.style === "string" ? properties.style : "automatic";

        const sidebar = element.sidebar();
        if (!sidebar) {
            ctx.logger.log("NavigationSplitView requires a 'sidebar'; nothing rendered", "warning");
            return node;
        }
        const content = element.content();   // optional middle pane → three-pane
        const detail = element.detail();
        const destinations = element.destinations();
        const threePane = content !== null;

        let columnVisibility = typeof properties.columnVisibility === "string" ? properties.columnVisibility : "all";
        const applyColumnVisibility = () => { node.dataset.columnVisibility = columnVisibility; };
        applyColumnVisibility();

        // Selection-driven when there are destinations AND the sidebar has children;
        // otherwise the panes render statically (Android's SidebarPane fallback).
        const sidebarChildren = sidebar.children();
        const selectionDriven = destinations.length > 0 && sidebarChildren.length > 0;

        const sidebarPane = document.createElement("div");
        sidebarPane.className = "aui-nav-split-sidebar";
        applyColumnWidth(sidebarPane, sidebar, ctx.logger);
        const detailPane = document.createElement("div");
        detailPane.className = "aui-nav-split-detail";
        applyColumnWidth(detailPane, detail, ctx.logger);

        // Selection state (only meaningful in the selection-driven form).
        let selectedDestination = 0;
        const rowsByDest = new Map();        // destId → row node (for highlight)
        const destinationsById = new Map();  // destId → built detail node
        const destinationNodes = [];
        let defaultDetailNode = null;

        // This split view's persistent items: built ONCE, moved to whichever pane is
        // showing (see placePersistentToolbar). The detail side carries them whenever it
        // is visible, so one authored item never appears once per visible column; the
        // sidebar only carries them in the compact one-column flow, where the detail is
        // hidden and the items would otherwise vanish. Same rule as iOS, which withdraws
        // them from the leading column in regular width.
        const persistentGroups = buildPersistentToolbar(persistentToolbarItems(element), ctx);
        const persistentSlots = persistentGroups === null ? [] : Object.keys(persistentGroups);
        const detailMountsByNode = new Map(); // built detail node -> { slot: mountNode }
        let defaultDetailMounts = {};
        let sidebarMounts = {};
        let sidebarHostNode = null;         // built lazily; hidden whenever it is not in use
        // The sidebar's own bar for the persistent items, built LAZILY on the first placement that targets the sidebar:
        // the items usually live in the detail, and an eagerly-built bar would be a permanently empty strip with a rule
        // under it above the sidebar's content. It sits above that content and does not grow (theme.css).
        // A static sidebar view with a top bar of its own (a navigationTitle or a toolbar) takes the items into that bar,
        // as the detail does, rather than stacking a second bar above it; that bar belongs to the view, so it is never
        // hidden (sidebarHostNode stays null).
        let staticSidebarView = null;
        let sidebarMountsBuilt = false;
        const ensureSidebarMounts = () => {
            if (sidebarMountsBuilt) return;
            sidebarMountsBuilt = true;
            const view = staticSidebarView;
            // An automatic title on a phone has taken its title-only bar out of the view (ToolbarHelper.js
            // placeAutomaticTitle); the mount puts that bar back, so it counts as the view having one.
            const viewHasTopBar = typeof view?.className === "string" && view.className.split(/\s+/).includes("aui-toolbar-host")
                && (Array.from(view.children ?? []).some((child) => typeof child.className === "string"
                    && child.className.split(/\s+/).includes("aui-toolbar-top")) || Boolean(view.auiAutomaticTitle?.bar));
            if (viewHasTopBar && !persistentSlots.includes("bottom")) {
                sidebarMounts = attachPersistentToolbarMounts(view, persistentSlots).mounts;
                return;
            }
            const mounted = attachPersistentToolbarMounts(document.createElement("div"), persistentSlots);
            sidebarMounts = mounted.mounts;
            sidebarHostNode = mounted.node;
            sidebarHostNode.classList.add("aui-nav-split-sidebar-bar");
            sidebarPane.insertBefore(sidebarHostNode, sidebarPane.children[0] ?? null);
        };

        // Opt-in browser back/forward (authored `browserHistory:web`, off by
        // default): a user selection adds a history entry, a popstate restores the
        // selection. See Helpers/NavigationHistory.js.
        const historyEnabled = properties.browserHistory === true;
        let historyHandle = null; // set after the state binding, when enabled
        const commitHistory = (mode) => { if (historyHandle) historyHandle.commit(mode); };

        // Adaptive width-class collapse (the deferred responsive part of Apple's
        // NavigationSplitView: expanded columns when wide, a single navigable column
        // when narrow). A ResizeObserver (wired below, guarded) toggles `compact`
        // when the split's own width drops below COMPACT_WIDTH; the CSS reads
        // data-compact / data-compact-pane. Selection-driven splits show one column
        // at a time (the sidebar until a row is picked, then the detail with a Back
        // affordance); static splits stack vertically. The data-driven `display`
        // toggling of destination nodes is untouched - compact only governs which
        // *pane* shows.
        const COMPACT_WIDTH = 640;
        let compact = false;
        // Pane-transition animation. In compact, switching the visible pane
        // (sidebar <-> detail) is otherwise an instant display swap; a short
        // slide + fade on the incoming pane gives navigation the push/pop feel
        // users expect from a native app. lastShownPane tracks the current pane
        // so we animate only on a real switch - not the first compaction or a
        // resize - and pick direction: forward (sidebar -> detail) enters from
        // the right, back (detail -> sidebar) from the left. Guarded for the
        // headless test DOM (no element.animate) and for reduced-motion;
        // .aui-nav-split overflow:hidden clips the slide so it adds no scrollbar.
        let lastShownPane = null;
        const animatePaneIn = (pane, fromRight) => {
            if (typeof pane.animate !== "function" || prefersReducedMotion()) return;
            pane.animate(
                [{ transform: `translateX(${fromRight ? 24 : -24}px)`, opacity: 0 },
                 { transform: "translateX(0)", opacity: 1 }],
                { duration: 220, easing: "ease-out" },
            );
        };
        // In compact the sidebar fills the column (its declared rail width / the
        // applyColumnWidth inline styles would otherwise pin it narrow); restore
        // re-applies the declared width when expanding.
        const fillSidebarWidth = () => {
            sidebarPane.style.flex = "1 1 auto";
            sidebarPane.style.width = "auto";
            sidebarPane.style.minWidth = "0";
            sidebarPane.style.maxWidth = "none";
        };
        const restoreSidebarWidth = () => {
            sidebarPane.style.flex = "";
            sidebarPane.style.width = "";
            sidebarPane.style.minWidth = "";
            sidebarPane.style.maxWidth = "";
            applyColumnWidth(sidebarPane, sidebar, ctx.logger); // re-apply the declared rail width, if any
        };
        // Reflects compact + the current selection into the data-attributes the CSS
        // reads. Idempotent, so it is safe to call from applySelection and resize.
        const applyPaneVisibility = () => {
            if (!compact) {
                delete node.dataset.compact;
                delete node.dataset.compactPane;
                lastShownPane = null; // re-entering compact should not animate the first show
                return;
            }
            node.dataset.compact = "true";
            if (selectionDriven) {
                const pane = selectedDestination !== 0 ? "detail" : "sidebar";
                node.dataset.compactPane = pane;
                if (lastShownPane !== null && lastShownPane !== pane) {
                    animatePaneIn(pane === "detail" ? detailPane : sidebarPane, pane === "detail");
                }
                lastShownPane = pane;
            } else {
                delete node.dataset.compactPane; // static: the CSS stacks the panes vertically
                lastShownPane = null;
            }
        };
        const setCompact = (next) => {
            if (next === compact) return;
            compact = next;
            if (compact) fillSidebarWidth(); else restoreSidebarWidth();
            applyPaneVisibility();
            // Collapsing or expanding changes which pane is on screen, so the items may
            // have to follow: in compact with nothing selected the sidebar is the only
            // pane visible, and the detail node holding them is hidden.
            placePersistentToolbar();
        };

        // Cross-fade the detail content when the shown destination changes in the
        // expanded (two-column) layout - selecting another sidebar row is otherwise
        // an instant display swap. Skipped when compact (the pane slide already
        // animates that transition) and on the first show. A gentle fade + small
        // rise, reusing the reduced-motion / animate guards above. lastDetailNode
        // tracks the visible detail node so we animate only on a real change.
        let lastDetailNode = null;
        const animateDetailIn = (el) => {
            if (typeof el.animate !== "function" || prefersReducedMotion()) return;
            el.animate(
                [{ opacity: 0, transform: "translateY(8px)" },
                 { opacity: 1, transform: "translateY(0)" }],
                { duration: 200, easing: "ease-out" },
            );
        };
        // Moves the ONE persistent node into whatever is on screen now. The sidebar is the
        // target only when it is the only pane showing (compact and selection-driven with
        // nothing selected, or a static split on a phone, which shows its sidebar alone);
        // otherwise the visible detail node is, so the items sit in the pane the user is
        // actually navigating and appear exactly once.
        const placePersistentToolbar = () => {
            if (persistentGroups === null) return;
            if (compact && (selectionDriven ? selectedDestination === 0 : isCompactWidth())) {
                ensureSidebarMounts();
                if (sidebarHostNode !== null) sidebarHostNode.style.display = "";
                movePersistentToolbar(persistentGroups, sidebarMounts, ctx.logger);
                return;
            }
            // Hide the sidebar's bar again once the items leave it. Building it lazily is
            // not enough on its own: narrowing the window and widening it back would
            // otherwise leave the empty strip - with its bottom rule - permanently above
            // the first sidebar row, which is the thing the lazy build set out to avoid.
            if (sidebarHostNode !== null) sidebarHostNode.style.display = "none";
            const target = destinationsById.get(selectedDestination) ?? null;
            movePersistentToolbar(
                persistentGroups,
                target === null ? defaultDetailMounts : detailMountsByNode.get(target),
                ctx.logger,
            );
        };

        const showDetail = () => {
            if (!selectionDriven) return;
            const target = destinationsById.get(selectedDestination) ?? null;
            defaultDetailNode.style.display = target ? "none" : "";
            destinationNodes.forEach((n) => { n.style.display = (n === target) ? "" : "none"; });
            const shown = target ?? defaultDetailNode;
            if (!compact && lastDetailNode !== null && lastDetailNode !== shown) {
                animateDetailIn(shown);
            }
            lastDetailNode = shown;
            placePersistentToolbar();
        };
        const applySelection = () => {
            rowsByDest.forEach((row, destId) => {
                const on = destId === selectedDestination && selectedDestination !== 0;
                row.classList.toggle("aui-nav-split-row-selected", on);
                row.setAttribute("aria-selected", on ? "true" : "false");
            });
            showDetail();
            applyPaneVisibility(); // a selection flips the visible pane when compact
        };
        // Reconcile the selection from a history entry: no commit (it came from
        // history) and no actionID (a restore, like setState - not a user click).
        const restoreSelection = (destId) => {
            selectedDestination = Number.isInteger(destId) ? destId : 0;
            applySelection();
        };

        if (selectionDriven) {
            if (sidebar.type !== "List") {
                ctx.logger.log(`NavigationSplitView with destinations requires sidebar to be a List for selection support; got '${sidebar.type}'`, "warning");
            }
            const sidebarActionID = sidebar.properties?.actionID;
            const sidebarID = sidebar.id;

            const selectDestination = (destId, fromUser) => {
                if (destId === selectedDestination) return;
                selectedDestination = destId;
                applySelection();
                // Fire the sidebar List's actionID (viewID = sidebar.id), no context;
                // the host reads getState(nsvID, "selectedDestination"). Matches Swift
                // and the web's no-context selection convention.
                if (fromUser && typeof sidebarActionID === "string") {
                    ctx.model.dispatchAction(sidebarActionID, sidebarID, 0, null, ctx.origin ?? HOST_ORIGIN);
                }
                if (fromUser) commitHistory("push"); // user selection = forward nav
            };

            // Compact-mode Back: returns to the sidebar (deselects). Fires the
            // sidebar actionID (so the host sees selectedDestination = 0, the
            // selection convention) but syncs history rather than pushing - a back
            // gesture, not forward nav. Shown only in compact+detail (CSS).
            const goBackToSidebar = () => {
                if (selectedDestination === 0) return;
                selectedDestination = 0;
                applySelection();
                if (typeof sidebarActionID === "string") ctx.model.dispatchAction(sidebarActionID, sidebarID, 0, null, ctx.origin ?? HOST_ORIGIN);
                commitHistory("replace");
            };
            const backButton = document.createElement("button");
            backButton.type = "button";
            backButton.className = "aui-nav-split-back";
            backButton.textContent = "‹ Back";
            backButton.addEventListener("click", goBackToSidebar);
            detailPane.appendChild(backButton); // first child, above the detail content

            // Left-edge swipe-back (the iOS idiom), the gesture twin of the Back
            // button - only in the compact one-column flow (where Back exists) and
            // only while a detail is shown.
            attachEdgeBackSwipe(node, () => node.dataset.compact === "true" && selectedDestination !== 0, goBackToSidebar);

            // Detail host: the default detail plus one node per destination, built
            // once and toggled by display.
            // Every detail node gets its own mount points, because any of them can be the
            // visible one. The wrapped node is what gets stored and display-toggled.
            const mountedDefault = attachPersistentToolbarMounts(
                detail ? ctx.build(detail) : document.createElement("div"),
                persistentSlots,
            );
            defaultDetailNode = mountedDefault.node;
            defaultDetailMounts = mountedDefault.mounts;
            detailPane.appendChild(defaultDetailNode);
            for (const dest of destinations) {
                if (dest.id <= 0) continue; // detail targets are addressed by id
                const mounted = attachPersistentToolbarMounts(ctx.build(dest), persistentSlots);
                destinationsById.set(dest.id, mounted.node);
                destinationNodes.push(mounted.node);
                detailMountsByNode.set(mounted.node, mounted.mounts);
                detailPane.appendChild(mounted.node);
            }

            // Sidebar rows built from the List's children (the List itself is not built).
            // selectableRows keeps the destination-bearing rows in order so the arrow
            // keys can move selection to the adjacent one (skipping any non-selectable
            // header rows).
            sidebarPane.setAttribute("role", "listbox");
            const selectableRows = []; // [{ row, destId }] in sidebar order
            for (const child of sidebarChildren) {
                const row = document.createElement("div");
                row.className = "aui-nav-split-row";
                const childNode = ctx.build(child);
                row.appendChild(childNode);
                holdsOneView(row, childNode); // an EmptyView, or a collapsed view, is no row
                const destId = Number.isInteger(child.properties?.destinationViewId) ? child.properties.destinationViewId : null;
                if (destId !== null) {
                    selectableRows.push({ row, destId });
                    row.dataset.auiDestId = String(destId);
                    rowsByDest.set(destId, row);
                    row.setAttribute("role", "option");
                    row.setAttribute("aria-selected", "false");
                    row.tabIndex = 0;
                    row.addEventListener("click", () => selectDestination(destId, true));
                    row.addEventListener("keydown", (event) => {
                        if (event.key === "Enter" || event.key === " ") {
                            event.preventDefault();
                            selectDestination(destId, true);
                            return;
                        }
                        // Arrow / Home / End move selection+focus to the adjacent
                        // sidebar row - else the key scrolls the sidebar pane.
                        // The rows of collapsed views are passed over.
                        const shownRows = selectableRows.filter((other) => !other.row.classList.contains("aui-wraps-empty"));
                        navigateRowsOnKey(event, shownRows.findIndex((other) => other.row === row), shownRows.length, (target) => {
                            selectDestination(shownRows[target].destId, true);
                            shownRows[target].row.focus();
                        });
                    });
                }
                sidebarPane.appendChild(row);
            }
            applyAccessibility(sidebarPane, sidebar.properties ?? {}, ctx.logger); // the List's own

            // The sidebar builds its rows directly rather than through the registry, so it
            // has no chrome host to merge into: it takes the lazy bar (ensureSidebarMounts).

            if (threePane) {
                const contentPane = document.createElement("div");
                contentPane.className = "aui-nav-split-content";
                applyColumnWidth(contentPane, content, ctx.logger);
                contentPane.appendChild(ctx.build(content));
                node.append(sidebarPane, contentPane, detailPane);
            } else {
                node.append(sidebarPane, detailPane);
            }
        } else {
            // Static form: build each declared pane through the registry. On a desktop both
            // panes are on screen (compact stacks them vertically), so the detail carries the
            // persistent items - the same one-item-once rule as the expanded selection-driven
            // layout; on a phone only the sidebar shows, and its lazy bar takes them. A split
            // with no `detail` still gets a host, or the items would have nowhere to live.
            staticSidebarView = ctx.build(sidebar);
            sidebarPane.appendChild(staticSidebarView);
            if (detail || persistentSlots.length > 0) {
                const mountedStaticDetail = attachPersistentToolbarMounts(
                    detail ? ctx.build(detail) : document.createElement("div"),
                    persistentSlots,
                );
                defaultDetailMounts = mountedStaticDetail.mounts;
                detailPane.appendChild(mountedStaticDetail.node);
            }
            if (threePane) {
                const contentPane = document.createElement("div");
                contentPane.className = "aui-nav-split-content";
                applyColumnWidth(contentPane, content, ctx.logger);
                contentPane.appendChild(ctx.build(content));
                node.append(sidebarPane, contentPane, detailPane);
            } else {
                node.append(sidebarPane, detailPane);
            }
        }

        // State binding (both forms): selectedDestination + columnVisibility,
        // host-addressable. No value binding (valueType "none").
        if (element.id > 0) {
            ctx.model.bindState(element.id, {
                getState: (key) => {
                    if (key === "selectedDestination") return selectedDestination;
                    if (key === "columnVisibility") return columnVisibility;
                    return undefined;
                },
                setState: (key, value) => {
                    if (key === "selectedDestination") {
                        selectedDestination = Number.isInteger(value) ? value : 0;
                        applySelection();
                        commitHistory("replace"); // programmatic sync of the current entry
                    } else if (key === "columnVisibility") {
                        columnVisibility = typeof value === "string" ? value : "all";
                        applyColumnVisibility();
                    }
                },
            });

            // Opt-in browser history: capture/restore selectedDestination only
            // (columnVisibility is presentation, not navigation). Registering
            // folds the current selection into the active entry; restore
            // reconciles without writing history back or firing an actionID.
            if (historyEnabled) {
                historyHandle = registerNavigationHistory(element.id, {
                    capture: () => selectedDestination,
                    restore: (saved) => restoreSelection(saved),
                });
                node._auiDestroy = () => historyHandle.release();
            }
        }

        // Adaptive collapse: watch the split's own width and toggle compact when it
        // crosses COMPACT_WIDTH. Guarded so the headless test DOM (which lacks
        // ResizeObserver) stays expanded; composed with any existing teardown
        // (history release). contentRect.width is the content-box width.
        // On a phone the split is always collapsed, as iOS collapses one in the compact size class whatever its width
        // (iOS 27.2: NavigationSplitView.template, framed 760 wide, shows one column); elsewhere it collapses when
        // narrow.
        let splitWidth = null;
        const updateCompact = () => setCompact(isCompactWidth() || (splitWidth !== null && splitWidth < COMPACT_WIDTH));
        if (typeof ResizeObserver !== "undefined") {
            const observer = new ResizeObserver((entries) => {
                const width = entries[0]?.contentRect?.width;
                if (typeof width === "number") {
                    splitWidth = width;
                    updateCompact();
                }
            });
            observer.observe(node);
            const prevDestroy = node._auiDestroy;
            node._auiDestroy = () => { observer.disconnect(); if (prevDestroy) prevDestroy(); };
        }
        updateCompact();
        {
            // Only an AdaptiveView calls _auiDestroy (a layout left), so the listener drops itself once the split has left
            // the document (once it was in it), as the one below does.
            let wasConnected = false;
            const stop = onCompactWidthChange(() => {
                if (node.isConnected === false && wasConnected) { stop(); return; }
                if (node.isConnected === true) wasConnected = true;
                updateCompact();
            });
            const prevDestroy = node._auiDestroy;
            node._auiDestroy = () => { stop(); if (prevDestroy) prevDestroy(); };
        }
        // A static split's items follow the size class too: on a phone its sidebar is the pane on screen.
        if (!selectionDriven && persistentGroups !== null) {
            // Only an AdaptiveView calls _auiDestroy (a layout left), so the listener also drops itself once the split has
            // left the document (once it was in it: a split built but not yet presented still follows the size class).
            let wasConnected = false;
            const stop = onCompactWidthChange(() => {
                if (node.isConnected === false && wasConnected) { stop(); return; }
                if (node.isConnected === true) wasConnected = true;
                placePersistentToolbar();
            });
            const prevDestroy = node._auiDestroy;
            node._auiDestroy = () => { stop(); if (prevDestroy) prevDestroy(); };
        }

        applySelection();
        // applySelection reaches placePersistentToolbar only through showDetail, which is
        // a no-op in the static form, so the first placement is made explicitly here.
        placePersistentToolbar();
        return node;
    },
});
