// List.js — List element.
// Web analog of ActionUI/Views/List.swift (and ActionUIAndroid Views/List.kt).
//
// A vertical collection of rows. Apple's List has three modes:
//
//   1. Homogeneous (itemType)  — one cell type per row, rows supplied as data.
//   2. Heterogeneous (children) — arbitrary child views, one per row.
//   3. Template (data-driven)  — one substituted template instance per row.
//
// Web ships all three modes. Mode precedence matches Swift / Android: template
// (when present) → children → homogeneous.
//
// Data-driven rows. Modes 1 and 3 read their rows from `states["content"]`
// ([[String]]) via the rows API on Window (set/append/clearElementRows) — the
// same store Table uses. The List binds its "content" state, so a host
// set/append/clear re-renders the rows in place. Homogeneous mode displays each
// row's **first column** (matching Apple/Android) as the `itemType.viewType`
// cell; the web renders real Image / AsyncImage cells (Android downgrades those
// to text, its B2 deferral). Template mode renders one substituted template
// instance per row ($1/$2/$N column references; see Helpers/TemplateHelper.js).
//
// Selection (value bridge). Apple exposes the selection as a `[String]`; the web
// value vocabulary is scalar, so — like Android's tab-joined string transport —
// the selection is carried as a **String**. In children mode it is the
// stringified id of the selected child; in the data-driven modes it is the
// selected row's columns tab-joined ("" = nothing selected). A host reads/writes
// it with get/setString(listID). A row can also be selected programmatically
// (without replacing the rows, firing no actionID) via the model selection API —
// selectElementRow(index) / selectElementRowWithContent(text, column) /
// clearElementSelection (the data-driven modes only; heterogeneous children select
// by child id). Data rows (template and itemType) are selectable whether or not the List
// has an `actionID`, children only with one (as on Apple, Linux and Windows): clicking a row selects it,
// highlights it, and fires `actionID` (the host then reads the selection — Apple
// fires with no context and reads model.value, so the web matches and sends none).
// A row whose click lands on an interactive control (a Button cell) lets that
// control consume the tap, so per-row actions and row selection coexist — the web
// can disambiguate by event target, where Apple asks for Label/Text children.
//
// Properties (mirroring List.swift):
//   itemType         { viewType, actionContext, actionID, dataInterpretation } —
//                    homogeneous cell config.
//   actionID         Fires on selection change (and makes children rows selectable).
//   onRefreshActionID String; when set, enables pull-to-refresh: a downward pull at
//                    the top fires this actionID and an indicator stays up until the
//                    client delivers fresh rows to this list or anything inside it
//                    (the web side of SwiftUI's .refreshable; see PullToRefreshHelper).
//   doubleClickActionID  macOS double-click; row index as context (data modes).
//   listStyle        "automatic"|"plain"|"inset"|"sidebar" (the macOS set).
//   listRowBackground / listRowSeparator / listRowSeparatorTint / listRowInsets
//                    Row styling applied uniformly to every row.

import { HOST_ORIGIN } from "../Common/TrustPolicy.js";
import { register } from "../Common/ActionUIRegistry.js";
import { holdsOneView, isEmptyView, markHandlesAction, resolveColor, placePhoneDisclosureRows } from "../Common/ModifierResolver.js";
import { COLLAPSED_CLASS } from "../Common/Collapse.js";
import { buildDataImageCell } from "../Helpers/DataImageCell.js";
import { buildTemplateRow, rowsWithCell } from "../Helpers/TemplateHelper.js";
import { commonRowPrefix } from "../Helpers/RowDiff.js";
import { reconciledSelection } from "../Helpers/RowSelection.js";
import { navigateRowsOnKey } from "../Helpers/RowKeyboardNav.js";
import { isCompactWidth, onCompactWidthChange } from "../Helpers/Modality.js";
import { ContainerShape } from "../Common/ActionUIInsertion.js";
import { flatContainerBinding } from "../Helpers/InsertionHelper.js";
import { refreshAccessibility, speakWithoutBoxes } from "../Helpers/AccessibilityModifier.js";

// The macOS-valid listStyles (the web's default skin is macOS-flavored). The
// other SwiftUI styles ("grouped", "insetGrouped") are iOS/tvOS/visionOS-only and
// warn here exactly as they do on macOS.
const VALID_LIST_STYLES = ["automatic", "plain", "inset", "sidebar"];
const ITEM_VIEW_TYPES = ["Text", "Button", "Image", "AsyncImage"];
const DATA_INTERPRETATIONS = ["path", "systemName", "assetName", "resourceName", "mixed"];
const ITEM_ACTION_CONTEXTS = ["title", "rowIndex"];

// Interactive descendants that should consume their own tap instead of selecting
// the row (so a Button cell fires its action while a Text cell selects the row).
// A Toggle is a <label> around its input, so a click on its drawn box or title lands
// on neither tag; its class covers the whole control.
const INTERACTIVE_SELECTOR = "button, input, select, textarea, a, .aui-toggle";

// Whether [event] happened in a selectable row of a List inside [row]: that List selects it, and the event, bubbling
// on, is not this row's. The nearest selectable row counts, past the rows of a non-selectable List between: in a
// non-selectable List inside a selectable List inside [row], the middle List's row has the event.
function eventBelongsToInnerRow(row, event) {
    for (let nearest = event.target.closest?.(".aui-list-row"); nearest != null && nearest !== row;
        nearest = nearest.parentNode?.closest?.(".aui-list-row")) {
        if (nearest.getAttribute?.("role") === "option") return row.contains(nearest);
    }
    return false;
}

// Whether a key in a selectable [row] belongs to a control in it rather than to the row: Enter and Space to any control
// or a DisclosureGroup's title; the arrow, Home and End keys only to one that moves within itself (a text field, a
// menu, a slider), so they still move between rows from a focused Button or title.
function keyBelongsToControl(row, event) {
    const control = event.target.closest?.(`${INTERACTIVE_SELECTOR}, summary`);
    if (!control || !row.contains(control)) return false;
    if (event.key === "Enter" || event.key === " ") return true;
    return control.closest?.("input, select, textarea") != null;
}

register("List", {
    // The selected child id / row, as a String ("" = nothing selected). See header.
    valueType: "string",

    // Opts into the pull-to-refresh build wrapper (Helpers/PullToRefreshHelper.js):
    // a no-op unless `onRefreshActionID` is set. Apple parity is `.refreshable`.
    refreshable: true,

    // Children mode accepts runtime insertions (insertElement / removeElement);
    // each inserted child is wrapped in a row and joins selection like the
    // statically authored rows. The data-driven modes mutate via the rows API
    // (set/append/clearElementRows), not this container.
    insertableContainers: { children: ContainerShape.FLAT },

    // Normalizes as Apple's List.Props reads the properties (List.swift), warning about some
    // values the verifier refuses (the warning texts are those of Apple's former validator).
    validateProperties: (properties, logger) => {
        const validated = { ...properties };

        // itemType — normalized to an object with a valid viewType (Apple always
        // writes back a validated itemType, defaulting to Text).
        const itemType = (typeof properties.itemType === "object" && properties.itemType !== null)
            ? { ...properties.itemType } : { viewType: "Text" };
        const viewType = typeof itemType.viewType === "string" ? itemType.viewType : "Text";
        if (viewType === "Toggle") {
            // A one-column item has nowhere to hold both a title and a state.
            logger.log("List itemType.viewType 'Toggle' is not supported; use a template with a Toggle (\"isOn\": \"$1\", \"title\": \"$2\") instead; defaulting to Text", "warning");
            itemType.viewType = "Text";
        } else if (!ITEM_VIEW_TYPES.includes(viewType)) {
            logger.log("List itemType.viewType must be 'Text', 'Button', 'Image', or 'AsyncImage'; defaulting to Text", "warning");
            itemType.viewType = "Text";
        }
        // dataInterpretation and actionContext are optional: a missing one takes its default
        // silently, as Apple's List.Props reads it; only a value that is there and wrong warns.
        if (viewType === "Image" && !DATA_INTERPRETATIONS.includes(itemType.dataInterpretation)) {
            if (itemType.dataInterpretation !== undefined) {
                logger.log(`List itemType.dataInterpretation must be 'path', 'systemName', 'assetName', 'resourceName', or 'mixed' for ${viewType}; defaulting to systemName`, "warning");
            }
            itemType.dataInterpretation = "systemName";
        }
        if (viewType === "Button" && !ITEM_ACTION_CONTEXTS.includes(itemType.actionContext)) {
            if (itemType.actionContext !== undefined) {
                logger.log("List itemType.actionContext must be 'title' or 'rowIndex' for Button; defaulting to title", "warning");
            }
            itemType.actionContext = "title";
        }
        validated.itemType = itemType;

        // doubleClickActionID — must be a string, else dropped.
        if (validated.doubleClickActionID !== undefined && typeof validated.doubleClickActionID !== "string") {
            logger.log("List doubleClickActionID must be a string; ignoring", "warning");
            delete validated.doubleClickActionID;
        }

        // onRefreshActionID (pull-to-refresh) — must be a string, else dropped.
        if (validated.onRefreshActionID !== undefined && typeof validated.onRefreshActionID !== "string") {
            logger.log("List onRefreshActionID must be a string; ignoring", "warning");
            delete validated.onRefreshActionID;
        }

        // listStyle — must be a String valid on this (macOS-flavored) platform.
        if (typeof validated.listStyle === "string") {
            if (!VALID_LIST_STYLES.includes(validated.listStyle)) {
                logger.log(`List listStyle '${validated.listStyle}' is not available on this platform; ignoring`, "warning");
                delete validated.listStyle;
            }
        } else if (validated.listStyle !== undefined) {
            logger.log("List listStyle must be a String; ignoring", "warning");
            delete validated.listStyle;
        }

        // listRowBackground — must be a color string.
        if (validated.listRowBackground !== undefined && typeof validated.listRowBackground !== "string") {
            logger.log("List listRowBackground must be a color string; ignoring", "warning");
            delete validated.listRowBackground;
        }

        // listRowSeparator — must be one of visible/hidden/automatic.
        if (typeof validated.listRowSeparator === "string") {
            if (!["visible", "hidden", "automatic"].includes(validated.listRowSeparator)) {
                logger.log("List listRowSeparator must be 'visible', 'hidden', or 'automatic'; ignoring", "warning");
                delete validated.listRowSeparator;
            }
        } else if (validated.listRowSeparator !== undefined) {
            logger.log("List listRowSeparator must be a String; ignoring", "warning");
            delete validated.listRowSeparator;
        }

        // listRowSeparatorTint — must be a color string.
        if (validated.listRowSeparatorTint !== undefined && typeof validated.listRowSeparatorTint !== "string") {
            logger.log("List listRowSeparatorTint must be a color string; ignoring", "warning");
            delete validated.listRowSeparatorTint;
        }

        // listRowInsets — must be a number or an edge dictionary.
        if (validated.listRowInsets !== undefined) {
            const insets = validated.listRowInsets;
            const isNumber = typeof insets === "number";
            const isDict = typeof insets === "object" && insets !== null && !Array.isArray(insets);
            if (!isNumber && !isDict) {
                logger.log("List listRowInsets must be a number or dictionary {top, leading, bottom, trailing}; ignoring", "warning");
                delete validated.listRowInsets;
            }
        }

        return validated;
    },

    // Nothing selected initially (Apple's empty [String] → the empty string here).
    initialValue: () => "",

    // The documented row store (states["content"] = [[String]]); empty until a
    // host fills it via the rows API. Read by the data-driven modes.
    initialStates: () => ({ content: [] }),

    buildView: (element, properties, ctx) => {
        // The context its children build in: a Section among them is the List's rows only in children mode
        // (buildChildrenRows sets this), not in a template row or as the rows of a List around this one.
        ctx.listRows = undefined;
        const node = document.createElement("div");
        node.className = "aui-list";
        if (typeof properties.listStyle === "string") {
            node.dataset.auiListStyle = properties.listStyle;
            if (properties.listStyle === "sidebar") {
                applySidebarStyle(node);
                watchSizeClassForSidebars();
            } else {
                node.classList.add(`aui-list-style-${properties.listStyle}`);
            }
        }
        watchListMargins(node);
        // The list owns its actionID semantics (selection), so it opts out of the
        // generic click→dispatch handler in applyViewModifiers.
        markHandlesAction(node);

        const children = element.children();
        // Data rows (template and itemType) are selectable whether or not there is an actionID, and children only
        // with one, as on Apple, Linux and Windows.
        const childrenSelectable = typeof properties.actionID === "string";
        const rowStyle = computeRowStyle(properties, ctx.logger);

        // Mode precedence (matching List.swift / List.kt): template → children →
        // homogeneous.
        const template = element.template();
        if (template) {
            // Template (data-driven repeater): one substituted instance per content
            // row, reusing the shared data-row plumbing.
            return buildDataRows(node, element, properties, ctx, true, rowStyle,
                (row, index) => buildTemplateRow(template, row, index, element.id, ctx));
        }

        if (children.length > 0) {
            return buildChildrenRows(node, element, properties, ctx, children, childrenSelectable, rowStyle);
        }

        // Homogeneous (itemType) mode: each row renders its first column as a
        // single typed cell. validateProperties has already normalized itemType.
        const itemType = (typeof properties.itemType === "object" && properties.itemType !== null)
            ? properties.itemType : { viewType: "Text" };
        return buildDataRows(node, element, properties, ctx, true, rowStyle,
            (row, index) => renderHomogeneousCell(itemType, row[0] ?? "", index, element, ctx));
    },
});

// Whether [node] holds rows of the List it is in: a Section's or a Group's node among the List's children (Section.js,
// Group.js build them through ctx.listRows), at any depth.
function holdsListRows(node) {
    return !!node.classList?.contains("aui-list-rows");
}

// The selectable rows of a children List [node], in order: its own rows, and those of each Section and Group in it,
// which are the List's own, not those of a List inside a row. A row with nothing to show (an EmptyView, a collapsed view)
// and the rows of a collapsed Section or Group are none of them.
function rowsOf(node, rows = []) {
    for (const child of node.children ?? []) {
        if (isEmptyView(child)) continue;
        if (child.classList?.contains("aui-list-row")) rows.push(child);
        else if (holdsListRows(child)) rowsOf(child, rows);
    }
    return rows;
}

// Marks where the List's cards begin and end, for theme.css: a Section's rows are a card of their own, and so is each
// run of the List's rows between Sections; a Group's rows go on in the card they are in; a Section with neither rows
// nor a header takes no place. Each row is marked as the first of its card (aui-list-row-card-first), right under a
// header (aui-list-row-headed), the last of its card (aui-list-row-card-last), the List's last (aui-list-row-end), or
// the first of a Section with no header after rows before it (aui-list-row-section-gap); a header with nothing before
// it is aui-section-header-first, and one with no row after it, a header-only last Section, ends the List in place of
// the last row (aui-section-header-end). Run after the build and after every insertion or removal (refreshExpansion).
function markListRows(node) {
    const marks = [];
    const headers = [];
    let start = true, headed = false, gap = false, headerFirst = true, lastHeader = null;
    (function walk(container) {
        for (const child of container.children ?? []) {
            if (isEmptyView(child)) continue; // no row, or a collapsed Section or Group
            if (child.classList?.contains("aui-list-row")) {
                marks.push({ row: child, start, headed, gap });
                start = false; headed = false; gap = false; headerFirst = false; lastHeader = null;
            } else if (child.classList?.contains("aui-list-group")) {
                walk(child);
            } else if (child.classList?.contains("aui-list-section")) {
                const header = [...child.children].find((part) => part.classList?.contains("aui-section-header"));
                if (!header && rowsOf(child).length === 0) continue;
                header?.classList.toggle("aui-section-header-first", headerFirst);
                if (header) { headerFirst = false; headers.push(header); lastHeader = header; }
                start = true; headed = !!header; gap = !header && marks.length > 0;
                walk(child);
                start = true; headed = false; gap = false;
            }
        }
    })(node);
    marks.forEach((mark, i) => {
        const next = marks[i + 1];
        mark.row.classList.toggle("aui-list-row-card-first", mark.start);
        mark.row.classList.toggle("aui-list-row-headed", mark.headed);
        mark.row.classList.toggle("aui-list-row-section-gap", mark.gap);
        mark.row.classList.toggle("aui-list-row-card-last", !next || next.start);
        mark.row.classList.toggle("aui-list-row-end", !next && !lastHeader);
    });
    for (const header of headers) header.classList.toggle("aui-section-header-end", header === lastHeader);
}

// The Section's or Group's node that a List child's [view] is, when it holds the List's rows, past the boxes its
// modifiers wrapped it in (padding or a frame, a background or overlay view); else null. Another element's own node
// (a decoration layer's view) ends the search.
function listRowsHolderIn(view) {
    if (holdsListRows(view)) return view;
    if (view.dataset?.auiType !== undefined) return null;
    for (const child of view.children ?? []) {
        const holder = listRowsHolderIn(child);
        if (holder) return holder;
    }
    return null;
}

// The Right and Left arrows open and close the DisclosureGroup whose title has the focus, or the row's own group, as in
// a macOS outline (mirrored in right-to-left text): on a phone a click on a group's title selects it and leaves it as it
// is, so the keyboard had no way to open it. True when the key was one of them (it then does nothing else).
function toggleDisclosureOnKey(row, event) {
    if (event.key !== "ArrowRight" && event.key !== "ArrowLeft") return false;
    // With Command, Option or Control the key is the browser's (Command-Left is Back) or the system's.
    if (event.metaKey || event.ctrlKey || event.altKey) return false;
    const group = disclosureForKey(row, event);
    if (group) {
        event.preventDefault();
        const rtl = typeof getComputedStyle === "function" && getComputedStyle(group).direction === "rtl";
        const open = (event.key === "ArrowRight") !== rtl;
        if (group.open !== open) group.open = open;
    }
    return true;
}

// The DisclosureGroup a Right or Left arrow in [row] opens or closes: the one whose title has the focus, or, on the row
// itself, the group that is the row's view. Null where there is none (the key then does nothing).
function disclosureForKey(row, event) {
    const summary = event.target.closest?.("summary");
    if (summary && row.contains(summary) && summary.parentNode?.tagName === "DETAILS") return summary.parentNode;
    if (event.target !== row) return null;
    for (const child of row.children ?? []) {
        if (child.tagName === "DETAILS") return child;
        // Past the box of its padding or frame only: a stack holding a group is another view, not the group.
        if (child.dataset?.auiType !== undefined) continue;
        const inner = child.querySelector?.(":scope > details");
        if (inner) return inner;
    }
    return null;
}

// Heterogeneous children mode: each child is a full ActionUI view built through
// the registry into a row. Selection (when the list has an actionID) is carried
// as the stringified selected child id. Selection styling reads the live rows
// (the List's children), so a runtime-inserted child (insertElement) participates
// without extra bookkeeping; an inserted row is styled as it is wrapped.
function buildChildrenRows(node, element, properties, ctx, children, selectable, rowStyle) {
    if (selectable) node.setAttribute("role", "listbox");

    let selectedId = "";

    const styleRow = (row) => {
        // On a phone the selection may be a row inside a DisclosureGroup child: only that row is highlighted.
        const sub = selectable && selectedId !== "" ? phoneSubrowSelected(row, selectedId, properties) : null;
        for (const old of row.auiSelectedSubrows ?? []) old.classList.remove("aui-list-subrow-selected");
        row.auiSelectedSubrows = sub ? [sub] : [];
        sub?.classList.add("aui-list-subrow-selected");
        // The group's row above the selected one (a child row, or the group a selected title heads) is marked too, for
        // theme.css to hide the lines between them: a :has(+ ...) there made WebKit hide lines it should keep.
        for (const old of row.auiBeforeSelectedSubrows ?? []) old.classList.remove("aui-list-subrow-before-selected");
        const above = (sub?.classList.contains("aui-disclosure-title") ? sub.parentNode : sub)?.previousElementSibling ?? null;
        row.auiBeforeSelectedSubrows = above ? [above] : [];
        above?.classList.add("aui-list-subrow-before-selected");
        row.classList.toggle("aui-list-row-subselected", sub !== null);
        const isSelected = selectable && row.dataset.auiRowId === selectedId && selectedId !== "" && sub === null;
        row.classList.toggle("aui-list-row-selected", isSelected);
        if (row.dataset.auiRowId !== undefined) row.setAttribute("aria-selected", isSelected || sub !== null ? "true" : "false");
    };
    // This List's own rows (its children), not those of a List inside one of them, which keeps its own selection.
    // The row above a selected row, or above a row whose DisclosureGroup title is selected, is marked too (theme.css
    // hides the separator between them), as rows in a Group have no sibling across its edges for a CSS rule to see.
    // Not across a Section header: iOS 27.2 keeps the line under the last row of the Section above (Nav.selectSectionProbe).
    const applySelectionStyles = () => {
        const rows = rowsOf(node);
        for (const row of rows) styleRow(row);
        rows.forEach((row, i) => {
            const next = rows[i + 1];
            const title = next?.auiSelectedSubrows?.[0];
            const titleSelected = !!title && title.classList.contains("aui-disclosure-title") && title.parentNode?.parentNode === next;
            const marked = !!next && !next.classList.contains("aui-list-row-headed") && (next.classList.contains("aui-list-row-selected") || titleSelected);
            row.classList.toggle("aui-list-row-before-selected", marked);
        });
    };
    if (selectable) {
        node.auiApplySelectionStyles = applySelectionStyles;
        watchSizeClassForSubrows();
    }

    const selectRow = (id, fromUser) => {
        if (!selectable || id === selectedId) return;
        selectedId = id;
        applySelectionStyles();
        // As Apple, Linux and Windows do (RowSelection.commitChildSelection), the actionID fires with the
        // selected child's id as context; the value holds the same id as text.
        if (fromUser && typeof properties.actionID === "string") {
            const context = id === "" ? null : Number(id);
            ctx.model.dispatchAction(properties.actionID, element.id, 0, context, ctx.origin ?? HOST_ORIGIN);
        }
    };

    // Wraps one built child view in a row + selection wiring. Shared by the
    // initial build and runtime insertion (the container binding's `wrap`).
    const wrapRow = (childNode, childId) => {
        // A Section's or Group's children are the List's rows (wrapped each through ctx.listRows); the Section or Group
        // itself is no row, and holds them. The boxes of its padding, frame or decoration are left out: its modifiers reach
        // none of its rows, as on Linux (a box around them would make it a row holding rows).
        const holder = listRowsHolderIn(childNode);
        if (holder) {
            if (holder !== childNode) {
                holder.remove();
                // Collapsed or shown by itself from here on, as the box that would be is gone.
                holder.auiOuterNode = holder;
                speakWithoutBoxes(holder);
                holder.classList.toggle(COLLAPSED_CLASS, childNode.classList.contains(COLLAPSED_CLASS));
            }
            return holder;
        }
        const row = document.createElement("div");
        row.className = "aui-list-row";
        applyRowStyle(row, rowStyle);
        row.appendChild(childNode);
        holdsOneView(row, childNode); // an EmptyView, or a collapsed view, is no row
        placeDisclosureRow(childNode);
        // A row of a Section's or Group's `template` has no id (null), so there is nothing to select it by.
        if (selectable && childId !== null) {
            row.dataset.auiRowId = String(childId);
            row.setAttribute("role", "option");
            row.setAttribute("aria-selected", "false");
            row.tabIndex = 0;
            row.addEventListener("click", (event) => {
                if (eventBelongsToInnerRow(row, event)) return;
                // A click on an interactive cell (e.g. a Button) is the cell's
                // own; only a click on inert content selects the row.
                const control = event.target.closest?.(INTERACTIVE_SELECTOR);
                if (control && row.contains(control)) return;
                // On a phone, a row inside a DisclosureGroup child selects by its own id, as on iOS.
                const sub = phoneSubrowClicked(row, event, properties);
                if (sub !== null) {
                    if (sub.chevron) { // the details element toggles; nothing is selected
                        if (sub.toggle) sub.toggle.open = !sub.toggle.open; // beside the summary: toggled here
                        return;
                    }
                    if (sub.title) event.preventDefault?.(); // the title selects the group and leaves it as it is
                    if (sub.id !== undefined) selectRow(String(sub.id), true);
                    return;
                }
                selectRow(row.dataset.auiRowId, true);
            });
            row.addEventListener("keydown", (event) => {
                // A key on an interactive cell (Space in a TextField, Enter on a DisclosureGroup's title) is the
                // cell's own, as in a data row.
                if (eventBelongsToInnerRow(row, event) || keyBelongsToControl(row, event)) return;
                if (event.key === "Enter" || event.key === " ") {
                    event.preventDefault();
                    selectRow(row.dataset.auiRowId, true);
                    return;
                }
                if (toggleDisclosureOnKey(row, event)) return;
                // Arrow / Home / End move selection+focus to the adjacent row, a Section's rows included. The
                // rows are read live (insertion can add and reorder them). The rows of a hidden Section are passed
                // over: they take no focus, and the selection would stop on them. So are rows with no id.
                const rows = rowsOf(node).filter((other) => other.dataset.auiRowId !== undefined
                    && (other === row || other.checkVisibility?.({ visibilityProperty: true }) !== false));
                navigateRowsOnKey(event, rows.indexOf(row), rows.length, (target) => {
                    selectRow(rows[target].dataset.auiRowId, true); // string id, like the click path
                    rows[target].focus();
                });
            });
        }
        return row;
    };

    // A row the List wraps for a Section's child, built now or inserted later: styled for the selection too.
    const wrapSectionRow = (childNode, id) => {
        const row = wrapRow(childNode, id);
        // An inserted Section is no row (its rows were styled as it built them): no aria-selected on its group.
        if (selectable && row.dataset.auiRowId !== undefined) styleRow(row);
        return row;
    };
    // A Section among the children wraps its own children as the List's rows, as SwiftUI and the other platforms make
    // them (measured on iOS 27.2: each selects by its own id, the header by none). Only the List's own children read
    // this: a Section in a row's view is laid out by that view (Section.js checks that its parent is the List).
    ctx.listRows = wrapSectionRow;
    const slots = children.map((child) => {
        const row = wrapRow(ctx.build(child), child.id);
        node.appendChild(row);
        return { id: child.id, dom: row };
    });
    // Where the cards begin and end, now and after each insertion or removal in the List, a Section or a Group.
    markListRows(node);
    node.auiRowsPass = () => {
        markListRows(node);
        if (selectable) applySelectionStyles(); // the row above a selected one may have changed
    };

    if (element.id > 0) {
        ctx.model.bind(element.id, {
            getValue: () => selectedId,
            setValue: (value) => { // programmatic: silent (no actionID dispatch)
                selectedId = String(value ?? "");
                applySelectionStyles();
            },
        });
        // The insertion container: a new child is wrapped via wrapRow and tracked
        // by its element id (so before/after-sibling positions resolve).
        // An inserted row is styled for the selection too: it may be the selected child, or hold the row that is.
        const binding = flatContainerBinding(node, slots, { wrap: wrapSectionRow });
        // An inserted Section is built as the authored ones are: its children are the List's rows. An inserted row takes
        // what the authored rows take from the List and the views around it: buttonStyle, controlSize, labelsHidden, and
        // whether it is in a Form.
        binding.parentType = "List";
        binding.environment = { listRows: wrapSectionRow, inForm: ctx.inForm, labelsHidden: ctx.labelsHidden, buttonStyle: ctx.buttonStyle, controlSize: ctx.controlSize, layoutTree: ctx.layoutTree };
        ctx.model.bindContainer(element.id, "children", binding);
    }

    return node;
}

// Shared plumbing for the data-driven row modes (homogeneous itemType now, and
// the template repeater next): rows come from states["content"], and the
// selection rides as the tab-joined row String. `renderCell(row, index)` builds
// the mode's row body; everything else (selection, styling, re-render on a rows
// change) is identical across the modes.
function buildDataRows(node, element, properties, ctx, selectable, rowStyle, renderCell) {
    if (selectable) node.setAttribute("role", "listbox");

    let rows = [];
    let rowNodes = [];
    let selectedRow = ""; // the selected row's columns tab-joined ("" = none)
    let marksRows = false; // a row has been empty, so the rows' cards are marked (markListRows)

    const rowValue = (row) => row.join("\t");

    const applySelectionStyles = () => {
        rowNodes.forEach((rowNode, i) => {
            const isSelected = selectable && selectedRow !== "" && rowValue(rows[i]) === selectedRow;
            rowNode.classList.toggle("aui-list-row-selected", isSelected);
            if (selectable) rowNode.setAttribute("aria-selected", isSelected ? "true" : "false");
        });
    };

    const selectRow = (index, fromUser) => {
        const value = rowValue(rows[index]);
        if (value === selectedRow) return;
        selectedRow = value;
        applySelectionStyles();
        // Apple fires the selection actionID with no context and reads
        // model.value; the web matches — the selection is the element value.
        if (fromUser && typeof properties.actionID === "string") {
            ctx.model.dispatchAction(properties.actionID, element.id, 0, null, ctx.origin ?? HOST_ORIGIN);
        }
    };

    const buildRowNode = (row, index) => {
        const rowNode = document.createElement("div");
        rowNode.className = "aui-list-row";
        applyRowStyle(rowNode, rowStyle);
        const cell = renderCell(row, index);
        rowNode.appendChild(cell);
        holdsOneView(rowNode, cell); // a template whose view is collapsed for this row
        placeDisclosureRow(cell);
        if (selectable) {
            rowNode.setAttribute("role", "option");
            rowNode.setAttribute("aria-selected", "false");
            rowNode.tabIndex = 0;
            rowNode.addEventListener("click", (event) => {
                if (eventBelongsToInnerRow(rowNode, event)) return;
                const control = event.target.closest?.(INTERACTIVE_SELECTOR);
                if (control && rowNode.contains(control)) return;
                selectRow(index, true);
            });
            rowNode.addEventListener("keydown", (event) => {
                // A key on an interactive cell (Space on a Toggle, Enter on a DisclosureGroup's title) is the cell's own.
                if (eventBelongsToInnerRow(rowNode, event) || keyBelongsToControl(rowNode, event)) return;
                if (event.key === "Enter" || event.key === " ") {
                    event.preventDefault();
                    selectRow(index, true);
                    return;
                }
                if (toggleDisclosureOnKey(rowNode, event)) return;
                // Arrow / Home / End move the selection (and focus) to the adjacent
                // row, the listbox keyboard pattern - else the key scrolls the parent.
                const shown = rowNodes.map((_, i) => i).filter((i) => !isEmptyView(rowNodes[i]));
                navigateRowsOnKey(event, shown.indexOf(index), shown.length, (target) => {
                    selectRow(shown[target], true);
                    rowNodes[shown[target]].focus();
                });
            });
            rowNode.addEventListener("dblclick", (event) => {
                if (eventBelongsToInnerRow(rowNode, event)) return;
                // The row as it is now: a Toggle in it may have written a cell since the node was built.
                if (typeof properties.doubleClickActionID === "string" && rowValue(rows[index] ?? row) === selectedRow) {
                    ctx.model.dispatchAction(properties.doubleClickActionID, element.id, 0, index, ctx.origin ?? HOST_ORIGIN);
                }
            });
        }
        return rowNode;
    };

    // Apply a new rows array with a common-prefix diff (Helpers/RowDiff.js) instead
    // of a full rebuild: an append (the rows API re-sends the whole array) keeps
    // every unchanged prefix row - its node, selection styling and wiring - in place
    // and builds only the new tail; a prepend / mid-list edit rebuilds from the first
    // change (which re-bakes the shifted per-row indices in the click/dblclick
    // handlers). The diff preserves the selection across an append.
    const applyRows = (next) => {
        next = Array.isArray(next) ? next : [];
        const oldRows = rows;
        const keep = commonRowPrefix(rows, next);
        while (rowNodes.length > keep) { rowNodes[rowNodes.length - 1].remove(); rowNodes.pop(); }
        for (let index = keep; index < next.length; index++) {
            const rowNode = buildRowNode(next[index], index);
            rowNodes.push(rowNode);
            node.appendChild(rowNode);
        }
        rows = next;
        node.classList.toggle("aui-list-empty", rows.length === 0);
        // A rows change keeps the selection on its row, silently (Helpers/RowSelection.js).
        // The selected columns come from the old row itself where it is there, so a tab
        // inside a cell does not split it.
        if (selectedRow !== "") {
            const selected = oldRows.find((row) => rowValue(row) === selectedRow) ?? selectedRow.split("\t");
            selectedRow = rowValue(reconciledSelection(selected, oldRows, rows));
        }
        // Where the cards begin and end, when a row at an end of the List may be an empty one.
        marksRows ||= rowNodes.some(isEmptyView);
        if (marksRows) markListRows(node);
        applySelectionStyles();
        refreshAccessibility(node);
    };

    if (element.id > 0) {
        // The rows store: set/append/clearElementRows route through here and
        // re-render the rows in place (incrementally - see applyRows).
        ctx.model.bindState(element.id, {
            getState: (key) => (key === "content" ? rows : undefined),
            setState: (key, value) => { if (key === "content") applyRows(value); },
            // A user edit of a row-bound control (a Toggle in the template): the control
            // already shows the new state, so the rows are updated and the row nodes stay
            // in place. A selection resting on that row follows it, silently.
            setCell: (rowIndex, column, text) => {
                if (rowIndex < 0 || rowIndex >= rows.length) return false;
                const wasSelected = selectedRow !== "" && rowValue(rows[rowIndex]) === selectedRow;
                rows = rowsWithCell(rows, rowIndex, column, text);
                if (wasSelected) selectedRow = rowValue(rows[rowIndex]);
                return true;
            },
        });
        // The selection value: the selected row tab-joined; highlighted silently
        // when set programmatically.
        ctx.model.bind(element.id, {
            getValue: () => selectedRow,
            setValue: (value) => {
                selectedRow = String(value ?? "");
                applySelectionStyles();
            },
        });
    }

    applyRows([]);
    return node;
}

// One homogeneous itemType cell: the row's first column rendered as the
// itemType.viewType. Text shows the value; Button fires itemType.actionID
// (context = the row index or the value) and consumes its tap; Image / AsyncImage
// render a real image (via the shared data-image-cell helper).
function renderHomogeneousCell(itemType, value, index, element, ctx) {
    const viewType = itemType.viewType ?? "Text";
    if (viewType === "Button") {
        const button = document.createElement("button");
        button.className = "aui-list-button";
        button.textContent = value;
        button.addEventListener("click", (event) => {
            event.stopPropagation(); // the cell's own tap, not row selection
            if (typeof itemType.actionID === "string") {
                const context = itemType.actionContext === "rowIndex" ? index : value;
                ctx.model.dispatchAction(itemType.actionID, element.id, 0, context, ctx.origin ?? HOST_ORIGIN);
            }
        });
        return button;
    }
    if (viewType === "Image") {
        return buildDataImageCell(value, itemType.dataInterpretation ?? "systemName", ctx.logger, "List");
    }
    if (viewType === "AsyncImage") {
        const img = document.createElement("img");
        img.className = "aui-data-image";
        img.loading = "lazy";
        img.src = value;
        img.alt = "";
        return img;
    }
    const span = document.createElement("span");
    span.textContent = value;
    return span;
}

// The rows inside a DisclosureGroup child of a selectable List on a phone, as iOS selects them (measured on the iOS 27
// simulator): the title row selects the group by its id and does not expand or collapse it, the chevron alone does that
// and selects nothing, and each child row shown selects by the child's id. A sidebar on a phone does the same (it is an
// inset grouped List there; its taps are not measured); the desktop keeps one row per child of the List. The groups among a child's rows are the ones placePhoneDisclosureRows marked (aui-form-disclosure).

// The width at the trailing end of a title row that counts as its chevron: a touch target's.
const CHEVRON_TARGET = 44;

function phoneSubrows() {
    return isCompactWidth();
}

function hasClass(node, cls) {
    return !!node?.classList?.contains(cls);
}

// The group's own id: the details element's, which carries it as the element built.
function idOf(node) {
    return node?.auiElementID;
}

// A click in [row]: null where it is no row inside a group (the List's row selects), else what it hit.
function phoneSubrowClicked(row, event, properties) {
    if (!phoneSubrows()) return null;
    // The innermost group's title or content row under the click: walk up from the target.
    for (let node = event.target; node && node !== row; node = node.parentNode) {
        const parent = node.parentNode;
        if (!parent) break;
        if (node.tagName === "SUMMARY" && hasClass(parent, "aui-form-disclosure")) {
            const chevron = onChevron(node, event);
            return { title: !chevron, chevron, id: idOf(parent) };
        }
        // On a group's content itself, not on one of its rows: beside a row narrower than the List's (a content row
        // hugs its width) or in the margins between rows, which the row's highlight covers.
        if (hasClass(node, "aui-disclosure-content") && hasClass(parent, "aui-form-disclosure")) {
            return subrowAtPoint(node, event);
        }
        if (hasClass(parent, "aui-disclosure-content") && hasClass(parent.parentNode, "aui-form-disclosure")) {
            // A nested group's rows are its own: on the group's own box, its row at the click's height.
            if (hasClass(node, "aui-form-disclosure")) return groupRowAtPoint(node, event);
            return { id: firstElementID(node) };
        }
    }
    // On the List's row itself (its padding beside the group, or the group's own box): the group's row at that height.
    const group = [...(row.children ?? [])].find((child) => hasClass(child, "aui-form-disclosure"));
    return group ? groupRowAtPoint(group, event) : null;
}

// Whether a click was made at a point. A click from the keyboard, from assistive technology or from element.click() has
// detail 0 (a pointer's click counts 1 or more) and a point that is not where anyone pointed (0, 0 for a keyboard
// click). What it hit is its target alone.
function clickHasPoint(event) {
    return event.detail !== 0;
}

// The title row or the content row of [group] at the click's height. A click beside the title on the chevron's side
// toggles the group, as the chevron does (the click is not on the summary, so the details element would not).
function groupRowAtPoint(group, event) {
    const summary = [...(group.children ?? [])].find((child) => child.tagName === "SUMMARY");
    const content = [...(group.children ?? [])].find((child) => hasClass(child, "aui-disclosure-content"));
    const rect = typeof summary?.getBoundingClientRect === "function" ? summary.getBoundingClientRect() : null;
    if (!content || !group.open || !rect || !clickHasPoint(event) || typeof event.clientY !== "number"
        || event.clientY < rect.bottom) {
        const chevron = summary ? onChevron(summary, event) : false;
        return { title: !chevron, chevron, toggle: chevron ? group : null, id: idOf(group) };
    }
    return subrowAtPoint(content, event);
}

// The row of a group's [content] whose band (the row and its margins) holds the click's height; a nested group's own
// title or row there. Nothing where no row does.
function subrowAtPoint(content, event) {
    if (!clickHasPoint(event) || typeof event.clientY !== "number") return {};
    for (const child of content.children ?? []) {
        if (typeof child.getBoundingClientRect !== "function") continue;
        const rect = child.getBoundingClientRect();
        if (rect.width === 0 && rect.height === 0) continue; // not drawn
        const style = typeof getComputedStyle === "function" ? getComputedStyle(child) : null;
        const top = rect.top - (parseFloat(style?.marginTop) || 0);
        const bottom = rect.bottom + (parseFloat(style?.marginBottom) || 0);
        if (event.clientY < top || event.clientY >= bottom) continue;
        return hasClass(child, "aui-form-disclosure") ? groupRowAtPoint(child, event) : { id: firstElementID(child) };
    }
    return {};
}

// Whether a click on a title row is on its chevron: the trailing CHEVRON_TARGET of the row (theme.css draws the
// chevron there, after the title).
function onChevron(summary, event) {
    // A click with no point (Enter on a focused title) has clientX 0, which in right-to-left text is on the chevron's
    // side. It is a click on the title, as in left-to-right text.
    if (!clickHasPoint(event)) return false;
    if (typeof summary.getBoundingClientRect !== "function" || typeof event.clientX !== "number") return false;
    const rect = summary.getBoundingClientRect();
    const rtl = typeof getComputedStyle === "function" && getComputedStyle(summary).direction === "rtl";
    return rtl ? event.clientX <= rect.left + CHEVRON_TARGET : event.clientX >= rect.right - CHEVRON_TARGET;
}

// The id of the element a content row stands for: the row's node, or the first node inside a wrapper that holds one
// (a frame or padding wraps the element's own node). A row of a DisclosureGroup's `template` (id 0, in the group's
// column of rows) stands for none, so there is nothing to select it by.
function firstElementID(node) {
    for (let n = node; n; n = n.children?.[0]) {
        if (n.auiElementID !== undefined) return n.auiElementID === 0 ? undefined : n.auiElementID;
    }
    return undefined;
}

// The node to highlight in [row] for the selection [id] on a phone: a group's title row or one of its content rows;
// null where the List's row itself is the selection's, or the desktop.
function phoneSubrowSelected(row, id, properties) {
    if (!phoneSubrows()) return null;
    const groups = [];
    (function collect(node) {
        for (const child of node?.children ?? []) {
            if (hasClass(child, "aui-form-disclosure")) groups.push(child);
            if (hasClass(child, "aui-form-disclosure") || hasClass(child, "aui-disclosure-content")) collect(child);
        }
    })(row);
    for (const group of groups) {
        if (String(idOf(group)) === id) return [...group.children].find((child) => child.tagName === "SUMMARY") ?? null;
        const content = [...group.children].find((child) => hasClass(child, "aui-disclosure-content"));
        for (const child of content?.children ?? []) {
            if (!hasClass(child, "aui-form-disclosure") && String(firstElementID(child)) === id) return child;
        }
    }
    return null;
}

// On a phone iOS takes the side margins of a List from the screen edges, not from the List, in every style: each side is
// the larger of 8 inside the List and 16 inside the screen (measured on iOS 27.2, List.marginProbe and List.marginProbe3:
// a List at the screen edges has its margins 16, a List padded 4 has them 12, a List padded 10, 16 or 40 has them 8). The
// screen is the window container that carries the size class, or the viewport. listMargins gives the two margins for the
// List box and the screen box; never more than 16, so a List wider than the screen keeps the margins of a List at its
// edges.
const SCREEN_MARGIN = 16;
const LIST_MARGIN = 8;
export function listMargins(list, screen) {
    const inset = (distance) => Math.min(SCREEN_MARGIN, Math.max(LIST_MARGIN, SCREEN_MARGIN - distance));
    return { left: inset(list.left - screen.left), right: inset(screen.right - list.right) };
}

// Sets the margins as --aui-list-margin-left and --aui-list-margin-right on a phone, where theme.css uses them (the sides
// of the card of the default style; the content, separators and Section headers of the plain and inset styles), and
// takes them off on a desktop. A List measures itself again whenever its size changes; the variables do not change its
// size.
function applyListMargins(node) {
    if (!isCompactWidth() || !node.isConnected) {
        node.style.removeProperty("--aui-list-margin-left");
        node.style.removeProperty("--aui-list-margin-right");
        return;
    }
    // A List that is not shown (a pane not pushed, a tab not selected) has an empty box at the page origin: it keeps its
    // insets, and measures itself again when it is shown, as its size changes then.
    const box = node.getBoundingClientRect();
    if (!(box.width > 0)) return;
    // The box includes the transforms that move the List or a view above it, and a pushed view slides in (the push of a
    // NavigationStack starts 24 to the right): while such an animation runs the List keeps its insets, and it measures
    // itself when the animation ends, as its size does not change then.
    let sliding = false;
    for (const animation of document.getAnimations?.() ?? []) {
        const target = animation.effect?.target;
        if (animation.playState !== "running" || !target?.contains?.(node)) continue;
        if (!Number.isFinite(animation.effect.getComputedTiming?.().endTime)) continue;
        sliding = true;
        const measure = () => applyListMargins(node);
        animation.finished.then(measure, measure);
    }
    if (sliding) return;
    const container = node.closest?.(".aui-size-compact");
    const screen = container ? container.getBoundingClientRect()
        : { left: 0, right: document.documentElement?.clientWidth ?? 0 };
    const { left, right } = listMargins(box, screen);
    node.style.setProperty("--aui-list-margin-left", `${left}px`);
    node.style.setProperty("--aui-list-margin-right", `${right}px`);
}
let watchingMargins = false;
function watchListMargins(node) {
    if (typeof ResizeObserver !== "function") return;
    new ResizeObserver(() => applyListMargins(node)).observe(node);
    // A change of the size class need not change the size of a List.
    if (watchingMargins) return;
    watchingMargins = true;
    onCompactWidthChange(() => {
        for (const list of document.querySelectorAll?.(".aui-list") ?? []) applyListMargins(list);
    });
}

// A sidebar List takes the look of a macOS sidebar on a desktop only. On a phone iOS 27.2 draws it in the default style
// (the List.styling demo: a card on the grouped background, rows 52 tall, the icons in the accent color), so there it
// has no style class and the phone List rules apply as to a List with no style. It follows a change of the size class.
function applySidebarStyle(node) {
    node.classList.toggle("aui-list-style-sidebar", !isCompactWidth());
}
let watchingSidebars = false;
function watchSizeClassForSidebars() {
    if (watchingSidebars) return;
    watchingSidebars = true;
    onCompactWidthChange(() => {
        for (const list of document.querySelectorAll?.(".aui-list[data-aui-list-style=\"sidebar\"]") ?? []) applySidebarStyle(list);
    });
}

// A change of the size class moves the highlight between a List's row and a row inside it.
let watchingSizeClass = false;
function watchSizeClassForSubrows() {
    if (watchingSizeClass) return;
    watchingSizeClass = true;
    onCompactWidthChange(() => {
        for (const list of document.querySelectorAll?.(".aui-list") ?? []) list.auiApplySelectionStyles?.();
    });
}

// On a phone a DisclosureGroup row's children are rows of their own, as in a Form (theme.css), also in a template
// row and in a sidebar, which a phone draws as an inset grouped List (measured on iOS 27.2: a sidebar List of Labels
// and DisclosureGroups, its group children rows 52 tall, 20 further in, each with its separator).
function placeDisclosureRow(cell) {
    if (cell.classList?.contains("aui-disclosure")) placePhoneDisclosureRows(cell);
}

// Resolves the row-styling properties once; the result is applied to every row.
function computeRowStyle(properties, logger) {
    const style = {};
    if (typeof properties.listRowBackground === "string") {
        style.background = resolveColor(properties.listRowBackground, logger);
    }
    if (typeof properties.listRowSeparatorTint === "string") {
        style.separatorColor = resolveColor(properties.listRowSeparatorTint, logger);
    }
    style.separatorHidden = properties.listRowSeparator === "hidden";
    const insets = properties.listRowInsets;
    if (typeof insets === "number") {
        style.padding = `${insets}px`;
        style.insetStart = insets;
    } else if (typeof insets === "object" && insets !== null) {
        const { top = 0, leading = 0, bottom = 0, trailing = 0 } = insets;
        style.padding = `${top}px ${trailing}px ${bottom}px ${leading}px`;
        style.insetStart = leading;
    }
    return style;
}

function applyRowStyle(row, style) {
    // The swipe content of a row (SwipeActionsModifier.js), opaque, takes the background of the row, and on a phone
    // its padding too, where it takes over the padding of the row (theme.css). Each is read back from the row: a value
    // the browser rejects (an inset of null, a 5-digit hex color) leaves the row as it was, where a custom property,
    // which takes any text, would make the content transparent or take away its padding.
    if (style.background) {
        row.style.backgroundColor = style.background;
        if (row.style.backgroundColor) {
            row.style.setProperty("--aui-swipe-rest", row.style.backgroundColor);
            row.classList.add("aui-list-row-own-background");
        }
    }
    if (style.padding) {
        row.style.padding = style.padding;
        if (row.style.padding) {
            row.style.setProperty("--aui-row-padding", row.style.padding);
            // On a phone the separator under the row starts at its leading inset (theme.css).
            if (Number.isFinite(style.insetStart)) {
                row.style.setProperty("--aui-row-inset-start", `${style.insetStart}px`);
                row.classList.add("aui-list-row-insets");
            }
        }
    }
    if (style.separatorHidden) row.classList.add("aui-list-row-no-separator");
    if (style.separatorColor) {
        row.style.borderBottomColor = style.separatorColor;
        row.style.setProperty("--aui-list-separator", style.separatorColor); // the phone separator (theme.css)
    }
}
