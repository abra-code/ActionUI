// ActionUIModel.js — per-window value store, DOM bindings, action routing.
// Web analog of ActionUI/Core/Common/ActionUIModel.swift (PoC subset).
//
// Instead of a virtual DOM, each value-bearing rendered view registers a
// binding record { getValue, setValue } keyed by viewID. Programmatic
// setElementValue calls update the DOM directly through the binding; reads go
// through the binding so they always reflect live UI state.
//
// Element **states** (the Apple ViewModel.states dictionary — named keys like
// DisclosureGroup's "isExpanded", as opposed to the single element value) work
// the same way: a state-bearing view registers a { getState(key),
// setState(key, value) } record, with a per-view key/value map as the fallback
// for unbound keys.
//
// Runtime structural mutations (insertElement / insertRow / removeElement) follow
// the same binding pattern: a container view registers a **container binding**
// per insertable container (see Helpers/InsertionHelper.js), and the model
// orchestrates parse -> id-conflict check -> build -> place, delegating the DOM
// placement to that binding. The built DOM is the effective tree, so there is no
// separate element-graph merge (the Apple/Android dynamicSubviews step): the
// query `[data-aui-id]` *is* the id registry for conflict checks and cascade
// cleanup. See ActionUIInsertion.js for the vocabulary + pure resolvers.

import {
    ContainerShape,
    InsertError,
    InsertPosition,
    collectElementIds,
    resolveContainer,
    resolveFlatIndex,
    resolveRowIndex,
} from "./ActionUIInsertion.js";
import { ActionUIElement } from "./ActionUIElement.js";
import { layoutTreesIn } from "./LayoutTree.js";
import { PlatformFilter } from "./PlatformFilter.js";
import { getConstruction, getInsertableContainers } from "./ActionUIRegistry.js";
import { applyElementProperty } from "./ModifierResolver.js";
import { playEnterTransition } from "../Helpers/TransitionModifier.js";
import { LoadBudget, jsonRefusal } from "../Helpers/JSONLimits.js";
import { parseLenientJSON } from "../Helpers/LenientJSON.js";
import { allows, HOST_ORIGIN, LESS_TRUSTED } from "./TrustPolicy.js";

// The origin an action is judged by when its element recorded none: less trusted, so a miss cannot
// make other content's action read as the host's.
const UNKNOWN_ORIGIN = Object.freeze({ source: "host", trust: LESS_TRUSTED });

export class ActionUIModel {
    constructor(windowUUID, logger) {
        this.windowUUID = windowUUID;
        this.logger = logger;
        this.values = new Map();        // viewID -> last known value (fallback when unbound)
        this.bindings = new Map();      // viewID -> { getValue(), setValue(value) }
        this.states = new Map();        // viewID -> { key: value } (fallback when unbound)
        this.stateBindings = new Map(); // viewID -> { getState(key), setState(key, value) }
        this.containerBindings = new Map(); // viewID -> { containerName: binding } (insertion)
        this.propertyOverrides = new Map(); // viewID -> { propertyName: value } (setElementProperty)
        this.refreshes = new Map();     // viewID -> { subtreeIds: Set, onEnd, timeout } (pull-to-refresh)
        this.origins = new Map();       // viewID -> where its content came from (Common/TrustPolicy.js)
        this.loadBudget = new LoadBudget(); // the LoadableViews' loads (Helpers/JSONLimits.js)
        this.actionDispatcher = null;   // set by Application
        // Render context for runtime mutations — set once the window is presented.
        this.rootNode = null;           // the window's root DOM node (the id registry)
        this.overlayNode = null;        // the layer beside it for sheets, popovers, menus, alerts, toasts
        this.hostChanges = new Map();   // viewID -> Set of what the host set: "value", "state:<key>" (switchLayout)
        this.sentSizes = new Map();     // viewID -> [width, height] its sizeChangeActionID was last fired with (GeometryReader.js)
        this.unshownContent = new Set(); // { carrier, content } nodes of sheets and covers (addUnshownContent)
        this.buildFn = null;            // (element, parentType?, environment?) => HTMLElement, the registry recursion
        this.rootElementId = null;      // guards against removing the root
        // Pull-to-refresh safety net (ms): a refresh whose client never signals
        // completion ends after this delay so the indicator cannot hang. Mirrors
        // Swift's `refreshTimeoutSeconds` / Android's `refreshTimeoutMillis`; a
        // mutable field only so tests can lower it (production never changes it).
        this.refreshTimeoutMs = 60000;
    }

    // Wires the render context the insertion API needs: the root node (queried by
    // data-aui-id as the live id registry) and the build recursion used to render
    // inserted subtrees. Called by Window.present after the tree is built.
    setRenderContext(rootNode, buildFn, rootElementId, overlayNode = null) {
        this.rootNode = rootNode;
        this.overlayNode = overlayNode;
        this.buildFn = buildFn;
        this.rootElementId = rootElementId;
    }

    // Where element viewID's content came from ({ source, path or url, trust, parentID }), or
    // null when the window has no such element (only elements with a positive id are recorded).
    getElementOrigin(viewID) {
        return this.origins.get(viewID) ?? null;
    }

    seedValue(viewID, value) {
        this.values.set(viewID, value);
    }

    bind(viewID, binding) {
        this.bindings.set(viewID, binding);
    }

    seedStates(viewID, states) {
        this.states.set(viewID, { ...states });
    }

    bindState(viewID, binding) {
        this.stateBindings.set(viewID, binding);
    }

    // The current state binding for a view (or undefined). Used by the presentation
    // modifiers (Helpers/PresentationModifier.js) to compose their visibility keys
    // on top of an element's own state binding without clobbering it.
    getStateBinding(viewID) {
        return this.stateBindings.get(viewID);
    }

    getElementValue(viewID, viewPartID = 0) {
        const binding = this.bindings.get(viewID);
        if (binding) return binding.getValue(viewPartID);
        if (this.values.has(viewID)) return this.values.get(viewID);
        const unshown = this.unshownElement(viewID);
        if (unshown && unshown.construction.valueType !== "none") {
            const { kept, construction, element, properties } = unshown;
            return kept && "value" in kept ? kept.value : construction.initialValue?.(element, properties) ?? null;
        }
        this.logger.log(`getElementValue: no element with id ${viewID}`, "warning");
        return null;
    }

    setElementValue(viewID, viewPartID = 0, value) {
        const binding = this.bindings.get(viewID);
        if (binding?.isReadOnly) {
            this.logger.log(`Not setting the value of viewID ${viewID}: the value of ${this.findNode(viewID)?.dataset.auiType} is read-only`, "warning");
            return;
        }
        const unshown = binding ? null : this.unshownElement(viewID);
        if (unshown?.element.type === "AdaptiveView") {
            this.logger.log(`Not setting the value of viewID ${viewID}: the value of AdaptiveView is read-only`, "warning");
            return;
        }
        if (unshown) {
            const kept = unshown.tree.keep(viewID);
            kept.value = value;
            kept.valueType = unshown.construction.valueType;
            this.endRefreshTargeting(viewID);
            return;
        }
        this.values.set(viewID, value);
        this.noteHostChange(viewID, "value");
        if (binding) {
            binding.setValue(value, viewPartID);
        } else {
            this.logger.log(`setElementValue: no element with id ${viewID}`, "warning");
        }
        this.endRefreshTargeting(viewID); // a value delivered to a refreshing view (or descendant) ends its pull
    }

    // Appends `text` to the value of an element whose value is a String (TextEditor,
    // TextField, SecureField): the value becomes the old value followed by `text`, as a
    // setElementValue of the whole would make it (an external mutation: it ends refresh
    // targeting), and no actionID fires. Returns false, with a warning, for an element
    // that is not found or whose value is not text. The web TextEditor seeds "" and stores
    // no attributed value for markdown, so there is no unset or markdown case. Mirrors the
    // Swift appendElementText.
    appendElementText(viewID, text) {
        const hasValue = this.bindings.has(viewID) || this.values.has(viewID) || this.unshownElement(viewID) !== null;
        if (!hasValue) {
            this.logger.log(`appendElementText: no element with id ${viewID}`, "warning");
            return false;
        }
        const current = this.getElementValue(viewID, 0);
        if (typeof current !== "string") {
            this.logger.log(`appendElementText: the value of element ${viewID} is not text`, "warning");
            return false;
        }
        this.setElementValue(viewID, 0, current + String(text));
        return !this.bindings.get(viewID)?.isReadOnly;
    }

    getElementState(viewID, key) {
        const binding = this.stateBindings.get(viewID);
        if (binding) {
            const value = binding.getState(key);
            if (value !== undefined) return value;
        }
        const states = this.states.get(viewID);
        if (states && key in states) return states[key];
        const unshown = binding || states ? null : this.unshownElement(viewID);
        if (unshown) {
            const { kept, construction, element, properties } = unshown;
            const known = { ...construction.initialStates?.(element, properties), ...kept?.states };
            if (key in known) return known[key];
        }
        this.logger.log(`getElementState: no state "${key}" on element ${viewID}`, "warning");
        return null;
    }

    setElementState(viewID, key, value) {
        const unshown = this.stateBindings.has(viewID) ? null : this.unshownElement(viewID);
        if (unshown) {
            unshown.tree.keep(viewID).states[key] = value;
            this.endRefreshTargeting(viewID);
            return;
        }
        this.noteHostChange(viewID, `state:${key}`);
        const states = this.states.get(viewID) ?? {};
        states[key] = value;
        this.states.set(viewID, states);
        const binding = this.stateBindings.get(viewID);
        if (binding) {
            binding.setState(key, value);
        } else {
            this.logger.log(`setElementState: no element with id ${viewID}`, "warning");
        }
        this.endRefreshTargeting(viewID); // fresh rows/state delivered to a refreshing view (or descendant) ends its pull
    }

    // Runtime property mutation: applies [propertyName]=[value] to the mounted node
    // for [viewID] (web analog of the Swift/Kotlin setElementProperty). Web has no
    // reactive re-render, so this mutates the live node directly via the surgical
    // per-property appliers (ModifierResolver.applyElementProperty) - only the
    // animatable / host-driven *visual* View properties (opacity, hidden, collapsed,
    // cornerRadius, foregroundStyle, tint, background, disabled, help), and those
    // a view names in its liveProperties (ActionUIRegistry.js); an
    // unsupported name warns and is a no-op. Same-node by design, so it does not
    // disturb input focus/scroll and a future `animation` transition can ease it.
    // The override is recorded per id (cleared on removeElement).
    setElementProperty(viewID, propertyName, value) {
        const node = this.findNode(viewID);
        if (!node && !this.unshownElement(viewID)) {
            this.logger.log(`setElementProperty: no element with id ${viewID}`, "warning");
            return;
        }
        // Of a layout that is not shown: applied when it is (switchLayout).
        if (!node || applyElementProperty(node, propertyName, value, this.logger)) {
            const overrides = this.propertyOverrides.get(viewID) ?? {};
            overrides[propertyName] = value;
            this.propertyOverrides.set(viewID, overrides);
        }
    }

    // ---- Element selection API (Table / List) ----
    //
    // Programmatic row selection for content-backed Table and List elements.
    // Web analog of ActionUIModel.swift's selection API. On the web the selection
    // rides as the element **value** — the selected row's columns tab-joined ("" =
    // nothing selected; see Views/List.js / Views/Table.js) — and the rows live in
    // the "content" state. So these read the rows, then write the selection through
    // the value binding, which is silent: like Apple, programmatic selection does
    // NOT fire the element's actionID (no selection-changed feedback loop). Read the
    // result back with getElementValue. They apply to Table and the data-driven List
    // modes (itemType / template); a heterogeneous-children List has no row content,
    // so its selection is by child id and these are a no-op there.

    // The [[String]] content rows of a content-backed Table/List, or null when the
    // view is not one (mirrors Swift's `states["content"] as? [[String]]` guard).
    elementContentRows(viewID) {
        const binding = this.stateBindings.get(viewID);
        if (binding) {
            const rows = binding.getState("content");
            if (Array.isArray(rows)) return rows;
        }
        const states = this.states.get(viewID);
        if (states && Array.isArray(states.content)) return states.content;
        const kept = binding || states ? null : this.unshownElement(viewID)?.kept?.states.content;
        return Array.isArray(kept) ? kept : null;
    }

    // Selects a row by its 0-based index in the element's content rows. An index
    // outside 0..<rowCount clears the selection. Returns the selected row's column
    // values, or null (not a Table/List, or the index was out of range).
    selectElementRow(viewID, index) {
        const content = this.elementContentRows(viewID);
        if (content === null) {
            this.logger.log(`selectElementRow: element ${viewID} is not a Table/List (no row content)`, "warning");
            return null;
        }
        if (!Number.isInteger(index) || index < 0 || index >= content.length) {
            this.logger.log(`selectElementRow: index ${index} out of range (0..<${content.length}) for element ${viewID}; clearing selection`, "debug");
            this.clearElementSelection(viewID);
            return null;
        }
        const rowValues = content[index];
        this.setElementValue(viewID, 0, rowValues.join("\t")); // silent: no actionID dispatch
        this.logger.log(`Selected row ${index} for element ${viewID}`, "debug");
        return rowValues;
    }

    // Selects the first row whose column value equals `text` (exact, case-sensitive).
    // `column` < 0 (or null) matches ANY column; otherwise the given 0-based column
    // only. Returns the 0-based matched index, or -1 if no row matched (selection
    // unchanged).
    selectElementRowWithContent(viewID, text, column = -1) {
        const content = this.elementContentRows(viewID);
        if (content === null) {
            this.logger.log(`selectElementRowWithContent: element ${viewID} is not a Table/List (no row content)`, "warning");
            return -1;
        }
        const col = column == null ? -1 : column;
        const index = content.findIndex((row) =>
            col >= 0 ? (col < row.length && row[col] === text) : row.includes(text));
        if (index < 0) {
            this.logger.log(`selectElementRowWithContent: no row matches "${text}"${col >= 0 ? ` in column ${col}` : ""} for element ${viewID}`, "debug");
            return -1;
        }
        this.selectElementRow(viewID, index);
        return index;
    }

    // Clears the current selection of a Table/List (no-op if nothing is selected).
    clearElementSelection(viewID) {
        const content = this.elementContentRows(viewID);
        if (content === null) {
            this.logger.log(`clearElementSelection: element ${viewID} is not a Table/List`, "warning");
            return;
        }
        if (this.getElementValue(viewID) === "") return; // already cleared
        this.setElementValue(viewID, 0, ""); // silent
        this.logger.log(`Cleared selection for element ${viewID}`, "debug");
    }

    // Writes one cell of a data-driven container's content rows after a user edit of
    // a row-bound control (a Toggle in a template row or in a Table column). Unlike
    // the rows API this is a user change: the row store updates its rows (and keeps a
    // selection resting on that row) without rebuilding the row, whose control already
    // shows the new state. Returns false when the container or the row is gone.
    // Analog of Swift's TemplateHelper.writeRowCell.
    writeRowCell(viewID, rowIndex, column, text) {
        const binding = this.stateBindings.get(viewID);
        if (!binding || typeof binding.setCell !== "function") return false;
        if (!binding.setCell(rowIndex, column, text)) return false;
        const states = this.states.get(viewID);
        if (states) states.content = binding.getState("content");
        return true;
    }

    // User interaction entry point called by view implementations.
    // Mirrors the Swift action callback signature:
    // (actionID, windowUUID, viewID, viewPartID, context)
    // Fires actionID for element viewID, after the trust policy allows it ({ capability: "action",
    // actionID }) for `origin`, else for the origin recorded for viewID: an element with no
    // recorded origin counts as less trusted. Content may give an element id 0 too, so the host's
    // own actions (the menu bar, a toast's or a dialog's button, a modal's dismissal) pass
    // HOST_ORIGIN. Refused, nothing fires and a warning is logged.
    dispatchAction(actionID, viewID, viewPartID = 0, context = null, origin = null) {
        if (!actionID) return;
        const from = origin ?? this.origins.get(viewID) ?? UNKNOWN_ORIGIN;
        if (!allows({ capability: "action", actionID }, from, this.logger)) {
            this.logger?.log(`Not firing action ${actionID} for element ${viewID} in window ${this.windowUUID}: the trust policy refuses it`, "warning");
            return;
        }
        this.actionDispatcher?.(actionID, this.windowUUID, viewID, viewPartID, context);
    }

    // ---- Pull-to-refresh ----
    //
    // Web analog of Swift's `ActionUIModel.runRefresh` + Android's `beginRefresh`.
    // The scrollable view (List / ScrollView, see Helpers/PullToRefreshHelper.js)
    // owns the indicator DOM and the pull gesture; the model owns the *lifecycle*.
    // On a pull, the view calls beginRefresh with an `onEnd` that retracts its
    // indicator; the model captures the view's subtree and fires the actionID. The
    // refresh ends — onEnd runs — when the client delivers data to this view or
    // anything inside it (any setElementValue/setElementState, which both call
    // endRefreshTargeting) or the safety timeout elapses. No dedicated "done" API,
    // matching Apple/Android: the client's natural response retracts the indicator.

    // Ids of the subtree rooted at viewID (itself + every mounted descendant), or
    // null if the view is not mounted. The DOM is the element tree on the web, so
    // this reads it directly (mirrors Swift/Android `WindowModel.subtreeIDs`). The
    // subtree is what makes ScrollView work: its content's id, not the container's
    // own, is the one a client mutates.
    subtreeIds(viewID) {
        const node = this.findNode(viewID);
        if (!node) return null;
        return new Set([...this.collectMountedIds(viewID, node), ...layoutTreesIn(node).flatMap((tree) => [...tree.ids()])]);
    }

    // Starts a refresh for viewID: captures its subtree, arms the safety timeout,
    // then fires the actionID. The timeout and action fire AFTER the record is
    // stored so a client that responds synchronously from its handler (calling
    // setElementValue/Rows inline) finds the in-flight record and ends it, rather
    // than the signal being missed. `onEnd` retracts the view's indicator. `origin` is the
    // content the view is in (null: the origin recorded for viewID), as dispatchAction takes it:
    // a view in a template row may carry another element's id.
    beginRefresh(viewID, actionID, onEnd, origin = null) {
        this.endRefresh(viewID); // restart cleanly if one is somehow already in flight
        const subtreeIds = this.subtreeIds(viewID) ?? new Set([viewID]);
        const timeout = setTimeout(() => this.endRefreshTargeting(viewID), this.refreshTimeoutMs);
        if (timeout && typeof timeout.unref === "function") timeout.unref(); // do not keep Node alive (tests)
        this.refreshes.set(viewID, { subtreeIds, onEnd, timeout });
        this.dispatchAction(actionID, viewID, 0, null, origin);
    }

    // Ends any in-flight refresh whose captured subtree includes viewID. Called from
    // the element-mutation APIs (setElementValue / setElementState) so the client's
    // natural response to a refresh retracts the indicator; the safety timeout calls
    // it with the refreshing view's own id. Idempotent.
    endRefreshTargeting(viewID) {
        if (this.refreshes.size === 0) return;
        const ending = [];
        for (const [refreshID, record] of this.refreshes) {
            if (record.subtreeIds.has(viewID)) ending.push(refreshID);
        }
        for (const refreshID of ending) this.endRefresh(refreshID);
    }

    // Ends the refresh rooted at refreshID: clears its timeout and runs its onEnd
    // (retracting the indicator). A no-op when none is in flight, so it is safe to
    // call from every mutation, the timeout, element cleanup, and dispose.
    endRefresh(refreshID) {
        const record = this.refreshes.get(refreshID);
        if (!record) return;
        this.refreshes.delete(refreshID);
        clearTimeout(record.timeout);
        record.onEnd?.();
    }

    // ---- Runtime structural mutations (insertElement / insertRow / removeElement) ----

    // A container view registers one binding per insertable container at build
    // time. The binding shape (FLAT / ROWS) dictates which methods the model
    // calls; see Helpers/InsertionHelper.js for the two factory shapes.
    bindContainer(viewID, container, binding) {
        const map = this.containerBindings.get(viewID) ?? {};
        map[container] = binding;
        this.containerBindings.set(viewID, map);
    }

    // Inserts a new element into a flat container of `parentID`. `raw` is an
    // element object (or a JSON string of one). `container` may be null to
    // auto-derive the unique flat container. Returns the inserted element's id.
    insertElement(parentID, raw, container = null, position = InsertPosition.APPEND, positionParam = 0) {
        const layoutPlaces = this.layoutPlacesOf(parentID);
        if (layoutPlaces) return this.insertInLayouts(layoutPlaces, parentID, ContainerShape.FLAT, raw, container, position, positionParam)[0];
        const { name, binding } = this.resolveParentContainer(parentID, ContainerShape.FLAT, container);
        const element = this.parseElementObject(raw);
        this.assertNoIdConflict(collectElementIds(element));
        const index = resolveFlatIndex(binding.childIds(), position, positionParam, name);
        this.mountElement(binding, element, index);
        this.logger.log(`insertElement: id ${element.id} into ${parentID}.${name} at index ${index}`, "info");
        return element.id;
    }

    // Builds the element's view and places it in the container of `binding`.
    mountElement(binding, element, index) {
        // Most containers render a child as a built node placed in the DOM. The
        // interpretive containers (TabView tabs, Menu items) instead read the
        // element to synthesize their own structure (a tab strip + panel, a menu
        // item), so the model skips the default build and hands them the element;
        // they build what they need through their own closed-over render context.
        const node = binding.interpretive ? null : this.buildFn(element, binding.parentType, binding.environment);
        binding.insert(node, element.id, index, element);
        // The `transition` modifier: a freshly-inserted node plays its entrance (TransitionModifier.js).
        // Removal/exit is instant - the diff drops the node (documented divergence from Apple).
        if (node && element.properties?.transition != null) {
            playEnterTransition(node, element.properties.transition);
        }
    }

    // Inserts a row of cells into a rows-shaped container (Grid). `rawCells` is an
    // array of cell objects (or a JSON string of one). Rows have no addressable
    // identity, so before/after positions are rejected. Returns the cell ids.
    insertRow(parentID, rawCells, container = null, position = InsertPosition.APPEND, positionParam = 0) {
        const layoutPlaces = this.layoutPlacesOf(parentID);
        if (layoutPlaces) return this.insertInLayouts(layoutPlaces, parentID, ContainerShape.ROWS, rawCells, container, position, positionParam);
        const { name, binding } = this.resolveParentContainer(parentID, ContainerShape.ROWS, container);
        const cells = this.parseCellsArray(rawCells);
        const ids = new Set();
        for (const cell of cells) collectElementIds(cell, ids);
        this.assertNoIdConflict(ids);
        const index = resolveRowIndex(binding.rowCount(), position, positionParam, name);
        this.mountRow(binding, cells, index);
        this.logger.log(`insertRow: ${cells.length} cells into ${parentID}.${name} at row ${index}`, "info");
        return cells.map((cell) => cell.id);
    }

    mountRow(binding, cells, index) {
        // A cell learns what the authored cells learned from the views above them (binding.environment, Grid.js).
        const cellNodes = cells.map((cell) => this.buildFn(cell, binding.parentType, binding.environment));
        binding.insertRow(cellNodes, index);
    }

    // Removes an element (and all its descendants) by viewID. Refuses to remove
    // the window root. Only members of a flat/rows container are removable -
    // single-element slots (content/sidebar/detail) are swapped, not removed.
    removeElement(viewID) {
        if (viewID === this.rootElementId) throw InsertError.rootRemovalForbidden(viewID);
        const layoutPlaces = this.layoutPlacesOf(viewID);
        if (layoutPlaces) {
            this.removeFromLayouts(layoutPlaces, viewID);
            return;
        }
        this.unmountElement(viewID);
    }

    // Removes the views of a built element and forgets the elements in it.
    unmountElement(viewID) {
        const node = this.findNode(viewID);
        if (!node) throw InsertError.viewNotFound(viewID);
        const owner = this.findOwningContainer(viewID, node);
        if (!owner) throw InsertError.notInRemovableContainer(viewID);

        const ids = [...this.collectMountedIds(viewID, node), ...this.dropUnshownContent(node), ...layoutTreesIn(node).flatMap((tree) => [...tree.ids()])];
        if (owner.binding.shape === ContainerShape.ROWS) {
            owner.binding.removeCell(viewID, node);
        } else {
            owner.binding.remove(viewID);
        }
        for (const id of ids) this.cleanupElement(id);
        this.logger.log(`removeElement: id ${viewID} (cleaned ${ids.length} bound ids)`, "info");
    }

    // ---- The layouts of an AdaptiveView (Common/LayoutTree.js) ----

    // The trees of the AdaptiveViews in the window, a sheet's content that is not shown yet included.
    layoutTrees() {
        return [this.rootNode, this.overlayNode, ...[...this.unshownContent].map((entry) => entry.content)].flatMap(layoutTreesIn);
    }

    // The places of an element in the layouts of an AdaptiveView, the one shown first: { tree, places }. Null for an
    // element that is in none.
    layoutPlacesOf(viewID) {
        for (const tree of this.layoutTrees()) {
            const places = tree.placesOf(viewID);
            if (places.length > 0) return { tree, places };
        }
        return null;
    }

    // An element that only layouts not shown have, or null: { tree, element, construction, properties, kept }.
    unshownElement(viewID) {
        const found = this.layoutPlacesOf(viewID);
        if (!found || found.places[0].isShown) return null;
        const { element } = found.places[0];
        const construction = getConstruction(element.type);
        if (!construction) return null;
        const silent = { log() {} };
        return { tree: found.tree, element, construction, properties: construction.validateProperties(element.properties, silent), kept: found.tree.kept.get(viewID) };
    }

    // Records where the elements of the layouts came from, as Window.present does for the window's own.
    recordLayoutOrigins(tree, ctx) {
        for (const id of tree.ids()) {
            if (this.origins.has(id)) continue;
            this.origins.set(id, ctx.origin ?? HOST_ORIGIN);
            for (const ids of ctx.loadedIDSets ?? []) ids.add(id);
        }
    }

    noteHostChange(viewID, what) {
        const changes = this.hostChanges.get(viewID);
        if (changes) changes.add(what); else this.hostChanges.set(viewID, new Set([what]));
    }

    // Shows layout `index` of the AdaptiveView `element`, whose view is `node`: `build` replaces its content. The elements
    // that both layouts have keep what the host or the user changed.
    switchLayout(tree, element, index, node, build) {
        const shownPlaces = () => [...tree.places(element)].filter((place) => place.isShown && place.element.id > 0);
        const leaving = shownPlaces();
        const { presented, closing } = this.leavePresentations(leaving, tree.idsIn(element, index));
        this.keepChanges(tree, leaving);
        for (const [id, key] of closing) tree.keep(id).states[key] = false;
        const inLayouts = tree.ids();
        for (const content of [...node.children]) {
            const dropped = [content];
            const ids = [...this.collectMountedIds(Number(content.dataset?.auiId), content), ...this.dropUnshownContent(content, dropped),
                ...layoutTreesIn(content).flatMap((one) => [...one.ids()])];
            for (const id of ids) if (inLayouts.has(id)) this.unbindElement(id); else this.cleanupElement(id);
            // The views go for good: what they watch (observers, size class listeners) stops.
            for (const root of dropped) for (const one of [root, ...(root.querySelectorAll?.("*") ?? [])]) one._auiDestroy?.();
        }
        // Everything a hidden wrapper may hold (a sheet's content is outside `node`) is among the places.
        for (const place of leaving) this.unbindElement(place.element.id);

        tree.shown.set(element, index);
        build();
        const entering = shownPlaces();
        for (const { element: { id } } of entering) this.seedLayoutElement(tree, id);
        for (const [id, key] of presented) {
            if (entering.some((place) => place.element.id === id)) this.stateBindings.get(id)?.setState(key, true);
        }
        this.logger.log(`AdaptiveView ${element.id} in window ${this.windowUUID} shows layout '${tree.layoutsOf(element)[index].name}'`, "debug");
    }

    // Closes the open sheets, covers and popovers of elements that the layout shown next has too, with no dismiss action:
    // `presented` has the [id, visibility key] of each, to open again. The others, `closing`, close as their views leave
    // (PresentationSurfaces.js), and stay closed when their layout is shown again.
    leavePresentations(places, sharedIDs) {
        const presented = [];
        const closing = [];
        for (const { element: { id } } of places) {
            for (const presentation of this.findNode(id)?.auiPresentations ?? []) {
                if (!presentation.isOpen()) continue;
                if (sharedIDs.has(id)) presentation.leave();
                (sharedIDs.has(id) ? presented : closing).push([id, presentation.key]);
            }
        }
        return { presented, closing };
    }

    // Keeps what the host or the user changed of the built elements in `places`: all that is not as it was built.
    keepChanges(tree, places) {
        for (const { element: { id, type } } of places) {
            const kept = tree.kept.get(id) ?? { states: {} };
            const changes = this.hostChanges.get(id);
            const built = tree.built?.get(id);
            const binding = this.bindings.get(id);
            if (binding && !binding.isReadOnly) {
                const value = binding.getValue(0);
                if ("value" in kept || changes?.has("value") || JSON.stringify(value) !== built?.value) {
                    kept.value = value;
                    kept.valueType = getConstruction(type)?.valueType;
                }
            }
            const keys = new Set([...Object.keys(this.states.get(id) ?? {}), ...Object.keys(kept.states)]);
            for (const key of keys) {
                const value = this.boundState(id, key);
                if (key in kept.states || changes?.has(`state:${key}`) || JSON.stringify(value) !== built?.states[key]) kept.states[key] = value;
            }
            if ("value" in kept || Object.keys(kept.states).length > 0) tree.kept.set(id, kept);
        }
    }

    // A built element's state, with no warning for one it does not have.
    boundState(id, key) {
        return this.stateBindings.get(id)?.getState(key) ?? this.states.get(id)?.[key];
    }

    // Gives a newly built element what was kept for it, noting first, as JSON text, what its own JSON gave it.
    seedLayoutElement(tree, id) {
        const states = Object.fromEntries(Object.keys(this.states.get(id) ?? {}).map((key) => [key, JSON.stringify(this.boundState(id, key))]));
        tree.built ??= new Map();
        tree.built.set(id, { value: JSON.stringify(this.bindings.get(id)?.getValue(0)), states });

        const node = this.findNode(id);
        for (const [name, value] of Object.entries(this.propertyOverrides.get(id) ?? {})) {
            if (node) applyElementProperty(node, name, value, this.logger);
        }
        const kept = tree.kept.get(id);
        if (!kept) return;
        for (const [key, value] of Object.entries(kept.states)) {
            this.states.set(id, { ...this.states.get(id), [key]: value });
            this.stateBindings.get(id)?.setState(key, value);
        }
        if ("value" in kept && kept.valueType === getConstruction(node?.dataset.auiType)?.valueType) {
            this.values.set(id, kept.value);
            this.bindings.get(id)?.setValue(kept.value, 0);
        }
    }

    // insertElement and insertRow for a parent in the layouts of an AdaptiveView: in all of them, as the host need not
    // know which one is shown. Where the position means nothing (a sibling only another layout has), at the end; it
    // throws when it means nothing in all of them. Returns the inserted ids.
    insertInLayouts({ tree, places }, parentID, shape, raw, container, position, positionParam) {
        const containers = getInsertableContainers(places[0].element.type);
        if (!containers) throw InsertError.notAContainer(places[0].element.type);
        const name = resolveContainer(containers, container, shape);
        const isRow = shape === ContainerShape.ROWS;
        const elements = isRow ? this.parseCellsArray(raw) : [this.parseElementObject(raw)];
        const ids = new Set();
        for (const element of elements) collectElementIds(element, ids);
        this.assertNoIdConflict(ids);

        const binding = places[0].isShown ? this.containerBindings.get(parentID)?.[name] : null;
        if (places[0].isShown && !binding) throw InsertError.containerNotMounted(places[0].element.type, name);
        // One parent element can be in several places (one the host inserted in all the layouts).
        const lists = [...new Set(places.map((place) => place.element))].map((parent) => {
            parent.subviews ??= {};
            return parent.subviews[name] ??= [];
        });
        const indexIn = (list) => isRow
            ? resolveRowIndex(list.length, position, positionParam, name)
            : resolveFlatIndex(list.map((child) => child.id), position, positionParam, name);
        const errors = [];
        const indices = lists.map((list) => {
            try { return indexIn(list); } catch (error) { errors.push(error); return list.length; }
        });
        if (errors.length === lists.length) throw errors[0];

        for (const element of elements) element.origin = HOST_ORIGIN;
        for (const id of ids) this.origins.set(id, HOST_ORIGIN);
        lists.forEach((list, i) => list.splice(indices[i], 0, isRow ? [...elements] : elements[0]));
        if (binding) {
            if (isRow) this.mountRow(binding, elements, indices[0]); else this.mountElement(binding, elements[0], indices[0]);
            for (const id of ids) if (tree.placesOf(id)[0]?.isShown) this.seedLayoutElement(tree, id);
        }
        this.logger.log(`Inserted ${elements.map((element) => element.id).join(", ")} into ${parentID}.${name} at ${indices[0]}`, "info");
        return elements.map((element) => element.id);
    }

    // removeElement for an element in the layouts of an AdaptiveView: from all of them, or not at all.
    removeFromLayouts({ tree, places }, viewID) {
        if (places.some((place) => place.list === null)) throw InsertError.notInRemovableContainer(viewID);
        const removed = new Set();
        for (const place of places) collectElementIds(place.element, removed);
        if (places[0].isShown) {
            // An element of the subtree that another layout has elsewhere stays, with what was changed of it.
            this.keepChanges(tree, [...removed].map((id) => tree.placesOf(id)[0]).filter((place) => place?.isShown));
            this.unmountElement(viewID);
        }
        for (const { list, element } of places) {
            const index = list.indexOf(element);
            if (index >= 0) list.splice(index, 1);
        }
        const remaining = tree.ids();
        for (const id of removed) {
            if (remaining.has(id)) continue;
            this.cleanupElement(id);
            tree.kept.delete(id);
        }
        this.logger.log(`removeElement: id ${viewID}, from every layout that has it`, "info");
    }

    // -- insertion internals --

    // Finds a mounted element node by id, in the root view or in a sheet or popover shown
    // over it (the overlay layer), or in one not shown yet. querySelector only searches descendants, so the root node
    // (which can be an addressable container) is matched explicitly.
    findNode(viewID) {
        if (!this.rootNode) return null;
        if (Number(this.rootNode.dataset.auiId) === viewID) return this.rootNode;
        const selector = `[data-aui-id="${viewID}"]`;
        const shown = this.rootNode.querySelector(selector) ?? this.overlayNode?.querySelector(selector);
        if (shown) return shown;
        for (const { content } of this.unshownContent) {
            if (Number(content.dataset?.auiId) === viewID) return content;
            const found = content.querySelector(selector);
            if (found) return found;
        }
        return null;
    }

    // A sheet's, cover's or popover's content is built with its view and enters the document when it is first
    // shown. Until then a host can address the elements in it all the same, as on Apple: findNode looks here too.
    // `carrier` is the view that presents it; its removal ends this.
    addUnshownContent(carrier, content) {
        this.unshownContent.add({ carrier, content });
    }

    // Forgets the content of the sheets, covers and popovers the views under `node` present, and returns the ids in it,
    // those of the layouts of an AdaptiveView in it too. Adds each content node to `dropped` when given.
    dropUnshownContent(node, dropped = null) {
        const ids = [];
        for (const entry of this.unshownContent) {
            if (!node.contains(entry.carrier)) continue;
            this.unshownContent.delete(entry);
            dropped?.push(entry.content);
            const contentID = Number(entry.content.dataset?.auiId);
            ids.push(...this.collectMountedIds(contentID, entry.content).filter(Number.isInteger));
            ids.push(...layoutTreesIn(entry.content).flatMap((tree) => [...tree.ids()]));
            ids.push(...this.dropUnshownContent(entry.content, dropped)); // a sheet of a view in the sheet
        }
        return ids;
    }

    // Locates the parent's declared container of the expected shape and its live
    // binding. Throws the appropriate InsertError when the parent is missing, not
    // a container, or the container is declared but not mounted on the web yet.
    resolveParentContainer(parentID, expectedShape, requestedContainer) {
        const parentNode = this.findNode(parentID);
        if (!parentNode) throw InsertError.parentNotFound(parentID);
        const type = parentNode.dataset.auiType;
        const containers = getInsertableContainers(type);
        if (!containers) throw InsertError.notAContainer(type);
        const name = resolveContainer(containers, requestedContainer, expectedShape);
        const binding = this.containerBindings.get(parentID)?.[name];
        if (!binding) throw InsertError.containerNotMounted(type, name);
        return { name, binding };
    }

    // Parses a single element from an object or JSON string, through the same
    // PlatformFilter + ActionUIElement.fromObject the window root uses.
    parseElementObject(raw) {
        const obj = this.coerceJSON(raw);
        if (typeof obj !== "object" || obj === null || Array.isArray(obj)) {
            throw InsertError.missingType();
        }
        const normalized = PlatformFilter.WEB.withLogger(this.logger).filter(obj);
        const element = ActionUIElement.fromObject(normalized, this.logger);
        if (!element) throw InsertError.missingType();
        return element;
    }

    // Parses an array of cells from an array or a JSON string of an array.
    parseCellsArray(raw) {
        const arr = this.coerceJSON(raw);
        if (!Array.isArray(arr)) throw InsertError.invalidJSON("Expected an array of cell objects");
        return arr.map((cell) => {
            const normalized = PlatformFilter.WEB.withLogger(this.logger).filter(cell);
            const element = ActionUIElement.fromObject(normalized, this.logger);
            if (!element) throw InsertError.missingType();
            return element;
        });
    }

    coerceJSON(raw) {
        if (typeof raw !== "string") return raw;
        const refusal = jsonRefusal(raw);
        if (refusal !== null) throw InsertError.invalidJSON(refusal);
        try {
            return parseLenientJSON(raw);
        } catch (error) {
            throw InsertError.invalidJSON(error.message);
        }
    }

    // Throws idConflict if any of `ids` is already mounted in the live tree.
    assertNoIdConflict(ids) {
        const conflicts = [];
        for (const id of ids) {
            if (this.findNode(id) || this.layoutPlacesOf(id)) conflicts.push(id);
        }
        if (conflicts.length > 0) throw InsertError.idConflict(conflicts.sort((a, b) => a - b));
    }

    // Finds the container binding that holds `viewID` as a direct member. Flat
    // containers match by child id; rows containers match by cell node identity.
    findOwningContainer(viewID, node) {
        for (const [parentID, map] of this.containerBindings) {
            for (const binding of Object.values(map)) {
                if (binding.shape === ContainerShape.ROWS) {
                    if (binding.ownsCell(node)) return { parentID, binding };
                } else if (binding.childIds().includes(viewID)) {
                    return { parentID, binding };
                }
            }
        }
        return null;
    }

    // The host-addressable ids within a subtree (the node itself + every
    // descendant carrying a data-aui-id) - the set to purge from the model maps.
    collectMountedIds(viewID, node) {
        const ids = [viewID];
        const collect = (root) => root.querySelectorAll("[data-aui-id]").forEach((el) => {
            const id = Number(el.dataset.auiId);
            if (Number.isInteger(id)) ids.push(id);
        });
        collect(node);
        // The panel of a context menu is kept at the window root, outside the subtree of its view, and its items can be
        // bound (a Toggle in it is a check item with a value): its ids leave with the view. The panel is stored on the
        // view (the owner), which is not always the node that opens it (a frame box, the child boxes of a Group).
        for (const owner of [node, ...node.querySelectorAll(".aui-context-menu-owner")]) {
            if (owner.auiContextMenu?.panel) collect(owner.auiContextMenu.panel);
        }
        return ids;
    }

    // Drops every binding/value/state record for a removed element id.
    cleanupElement(id) {
        this.unbindElement(id);
        this.propertyOverrides.delete(id);
        this.origins.delete(id);
        this.sentSizes.delete(id);
    }

    // Drops the records of an element's view, which was removed, for an element that stays (switchLayout).
    unbindElement(id) {
        this.endRefresh(id); // clears any in-flight refresh timer rooted at this id
        this.values.delete(id);
        this.bindings.delete(id);
        this.states.delete(id);
        this.stateBindings.delete(id);
        this.containerBindings.delete(id);
        this.hostChanges.delete(id);
    }

    // Drops every binding/value/state/override and the render context, leaving the
    // model inert. Used when a window is closed (Window.dismiss / Application.
    // closeWindow): the model holds no DOM listeners itself (those live on the nodes
    // it built, removed with the root), so clearing its maps is the full teardown.
    dispose() {
        for (const record of this.refreshes.values()) clearTimeout(record.timeout);
        this.refreshes.clear();
        this.values.clear();
        this.bindings.clear();
        this.states.clear();
        this.stateBindings.clear();
        this.containerBindings.clear();
        this.propertyOverrides.clear();
        this.origins.clear();
        this.actionDispatcher = null;
        this.rootNode = null;
        this.overlayNode = null;
        this.unshownContent.clear();
        this.hostChanges.clear();
        this.sentSizes.clear();
        this.buildFn = null;
        this.rootElementId = null;
    }
}
