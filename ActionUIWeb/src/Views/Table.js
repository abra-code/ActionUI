// Table.js — Table element.
// Web analog of ActionUI/Views/Table.swift (and ActionUIAndroid Views/Table.kt).
//
// A multi-column data table. SwiftUI's Table draws on macOS as a table with headers and
// resizable columns, which the web's desktop follows with a real <table>. On an iPhone
// (iOS 16 and later) it shows only the first column, as a plain list with no headers;
// on a phone (the compact size class) theme.css draws the same <table> that way, and
// Android's Table does the same.
//
// Table is purely data-driven: it has no static (children) mode. Rows come from
// states["content"] ([[String]]) via the rows API on Window
// (set/append/clearElementRows, getElementColumnCount) — landed alongside this
// element, since Table is the first consumer that needs it. The Table binds its
// "content" state so a set/append/clear re-renders the body in place.
//
// Selection (value bridge). Like List, the selected row is carried as a String:
// its columns tab-joined ("" = nothing selected), read/written with
// get/setString(tableID) — Android's string transport for the Apple [String]
// value. A row can also be selected programmatically (without replacing the rows,
// firing no actionID) via the model selection API — selectElementRow(index) /
// selectElementRowWithContent(text, column) / clearElementSelection.
// The table-level actionID fires on selection change (no context; the host
// reads the value, matching Apple). doubleClickActionID fires on a double-click of
// the selected row with the row index as context. A Button cell fires its own
// columnTypes[c].actionID and consumes the click, so per-cell actions and row
// selection coexist. A rows change keeps the selection on its row, as on Apple
// (Helpers/RowSelection.js), and fires nothing.
//
// A Toggle column shows a checkbox with no title (the header names it) whose state
// is the cell text ("true" or "1" is on; see Helpers/TemplateHelper.rowBool). A user
// toggle writes "true" or "false" into that cell of the rows, leaves the selection
// alone, and then fires columnTypes[c].actionID with viewPartID = the column index
// and context = the row index, so a handler reads the new state from the rows.
// columnTypes[c].disabledColumn (1-based) names a column that disables the cell.
//
// Properties (mirroring Table.swift):
//   columns          Required [String] of header titles.
//   columnHeadersVisibility  "automatic"|"hidden"|"visible".
//   columnTypes      Per-column { viewType, actionContext, actionID,
//                    dataInterpretation, style, disabledColumn }; padded to
//                    columns with Text.
//   widths / minWidths  [Int] ideal / minimum column widths, the room for a cell's
//                    content: the cell's padding comes on top (macOS). The
//                    widest-ideal column (each of them, when several have it)
//                    auto-sizes to fill the frame (macOS), the rest take
//                    their ideal. Every column is user-resizable by dragging its
//                    header border (down to the resolved minimum); the table is
//                    wrapped in a scroller, so resizing past the frame (or adding
//                    rows) scrolls rather than clips. Resizing needs visible headers.
//   actionID / doubleClickActionID  selection / double-click actions.

import { HOST_ORIGIN } from "../Common/TrustPolicy.js";
import { register } from "../Common/ActionUIRegistry.js";
import { markHandlesAction } from "../Common/ModifierResolver.js";
import { buildDataImageCell } from "../Helpers/DataImageCell.js";
import { commonRowPrefix } from "../Helpers/RowDiff.js";
import { reconciledSelection, sameRow } from "../Helpers/RowSelection.js";
import { navigateRowsOnKey } from "../Helpers/RowKeyboardNav.js";
import { refreshAccessibility } from "../Helpers/AccessibilityModifier.js";
import { rowBool, rowBoolText, rowsWithCell } from "../Helpers/TemplateHelper.js";

const CELL_VIEW_TYPES = ["Text", "Button", "Image", "AsyncImage", "Toggle"];
const TOGGLE_STYLES = ["checkbox", "switch", "button"];
const DATA_INTERPRETATIONS = ["path", "systemName", "assetName", "resourceName", "mixed"];
const CELL_ACTION_CONTEXTS = ["title", "rowIndex", "columnIndex", "rowColumnIndex"];
const HEADER_VISIBILITIES = ["visible", "hidden", "automatic"];

register("Table", {
    // The selected row, columns tab-joined, as a String ("" = none). See header.
    valueType: "string",

    // Normalizes as Apple's Table.Props reads the properties (Table.swift), warning about some
    // values the verifier refuses (the warning texts are those of Apple's former validator).
    validateProperties: (properties, logger) => {
        const validated = { ...properties };

        // columns — an array of strings, else []. (Apple writes back [] when nil
        // or wrong-typed; only the wrong-typed case warns.)
        if (validated.columns === undefined) {
            validated.columns = [];
        } else if (!isStringArray(validated.columns)) {
            logger.log("Table columns must be an array of strings; defaulting to []", "warning");
            validated.columns = [];
        }

        // columnTypes — pad to columns.length with Text, then validate each entry.
        const columnTypes = Array.isArray(properties.columnTypes)
            ? properties.columnTypes.map((entry) => ({ ...entry })) : [];
        while (columnTypes.length < validated.columns.length) {
            columnTypes.push({ viewType: "Text" });
        }
        columnTypes.forEach((ct, i) => {
            const vt = typeof ct.viewType === "string" ? ct.viewType : "Text";
            if (!CELL_VIEW_TYPES.includes(vt)) {
                logger.log(`Table columnTypes[${i}].viewType must be 'Text', 'Button', 'Image', 'AsyncImage', or 'Toggle'; defaulting to Text`, "warning");
                ct.viewType = "Text";
            }
            if (vt === "Toggle") {
                if (ct.style !== undefined && !TOGGLE_STYLES.includes(ct.style)) {
                    logger.log(`Table columnTypes[${i}].style must be 'checkbox', 'switch', or 'button' for Toggle; defaulting to checkbox`, "warning");
                    delete ct.style;
                }
                if (ct.disabledColumn !== undefined && !(Number.isInteger(ct.disabledColumn) && ct.disabledColumn >= 1)) {
                    logger.log(`Table columnTypes[${i}].disabledColumn must be a 1-based column number for Toggle; ignoring`, "warning");
                    delete ct.disabledColumn;
                }
            }
            // dataInterpretation and actionContext are optional: a missing one takes its default
            // silently, as Apple's Table.Props reads it; only a value that is there and wrong warns.
            if (vt === "Image" && !DATA_INTERPRETATIONS.includes(ct.dataInterpretation)) {
                if (ct.dataInterpretation !== undefined) {
                    logger.log(`Table columnTypes[${i}].dataInterpretation must be 'path', 'systemName', 'assetName', 'resourceName', or 'mixed' for Image; defaulting to systemName`, "warning");
                }
                ct.dataInterpretation = "systemName";
            }
            if (vt === "Button") {
                if (!CELL_ACTION_CONTEXTS.includes(ct.actionContext)) {
                    if (ct.actionContext !== undefined) {
                        logger.log(`Table columnTypes[${i}].actionContext must be 'title', 'rowIndex', 'columnIndex', or 'rowColumnIndex' for Button; defaulting to title`, "warning");
                    }
                    ct.actionContext = "title";
                }
                if (ct.dataInterpretation !== undefined && !DATA_INTERPRETATIONS.includes(ct.dataInterpretation)) {
                    logger.log(`Table columnTypes[${i}].dataInterpretation must be 'path', 'systemName', 'assetName', 'resourceName', or 'mixed' for Button; ignoring`, "warning");
                    delete ct.dataInterpretation;
                }
            }
        });
        validated.columnTypes = columnTypes;

        // widths / minWidths — arrays of integers, else dropped.
        if (validated.widths !== undefined && !isIntArray(validated.widths)) {
            logger.log("Table widths must be an array of integers; ignoring", "warning");
            delete validated.widths;
        }
        if (validated.minWidths !== undefined && !isIntArray(validated.minWidths)) {
            logger.log("Table minWidths must be an array of integers; ignoring", "warning");
            delete validated.minWidths;
        }

        // columnHeadersVisibility — a String in the valid set, else dropped.
        if (validated.columnHeadersVisibility !== undefined) {
            const chv = validated.columnHeadersVisibility;
            if (typeof chv === "string") {
                if (!HEADER_VISIBILITIES.includes(chv)) {
                    logger.log(`Invalid columnHeadersVisibility '${chv}'; expected one of ["visible", "hidden", "automatic"], ignoring`, "warning");
                    delete validated.columnHeadersVisibility;
                }
            } else {
                logger.log(`Invalid type for columnHeadersVisibility: expected String, got ${typeof chv}, ignoring`, "warning");
                delete validated.columnHeadersVisibility;
            }
        }

        // doubleClickActionID — must be a string, else dropped.
        if (validated.doubleClickActionID !== undefined && typeof validated.doubleClickActionID !== "string") {
            logger.log("Table doubleClickActionID must be a string; ignoring", "warning");
            delete validated.doubleClickActionID;
        }

        // stackedCards (:web) — a boolean opt-in: on a phone-width screen the rows
        // render as label:value cards instead of a horizontal table (a lossy web
        // convenience, per the perf-not-parity principle). Web-only, no Apple analog.
        if (validated.stackedCards !== undefined && typeof validated.stackedCards !== "boolean") {
            logger.log("Table stackedCards must be a boolean; ignoring", "warning");
            delete validated.stackedCards;
        }

        return validated;
    },

    initialValue: () => "",
    initialStates: () => ({ content: [] }),

    buildView: (element, properties, ctx) => {
        const columns = Array.isArray(properties.columns) ? properties.columns : [];
        const columnTypes = Array.isArray(properties.columnTypes) ? properties.columnTypes : [];
        const widths = Array.isArray(properties.widths) ? properties.widths : null;
        const minWidths = Array.isArray(properties.minWidths) ? properties.minWidths : null;
        // columnHeadersVisibility: "hidden" suppresses the header row entirely;
        // "visible" / "automatic" show it. A static (build-time) choice, matching
        // Apple/Android - there is no runtime toggle.
        const headersHidden = properties.columnHeadersVisibility === "hidden";
        // Opt-in (:web) phone layout: render rows as label:value cards on a compact
        // screen (CSS-driven; each cell carries its column name as data-label).
        const stackedCards = properties.stackedCards === true;

        // A scroll container wraps the table so it can grow past its frame: when the
        // columns are wider, or the rows taller, than the bounded frame, the wrapper
        // scrolls (horizontally / vertically) instead of clipping. The frame and the
        // data-aui-id land on this wrapper (it is the returned node); the header is
        // sticky so it stays visible while the rows scroll. (macOS SwiftUI.Table is
        // itself scroll-backed; this is the web equivalent.)
        const scroll = document.createElement("div");
        scroll.className = "aui-table-scroll";
        if (stackedCards) scroll.classList.add("aui-table-stackable"); // CSS swaps to cards at phone width
        markHandlesAction(scroll); // selection owns the table's actionID (opt out of the generic click handler)

        const table = document.createElement("table");
        table.className = "aui-table";
        scroll.appendChild(table);

        // Column sizing. The widest-ideal columns auto-size to fill the frame width,
        // in equal shares (matching macOS SwiftUI.Table); the others take their ideal width. Every
        // column is user-resizable by dragging its right-edge header handle.
        // `.aui-table` is `table-layout: fixed`, so the <col> widths are authoritative
        // and a drag is honored exactly.
        //
        // Widths are JS-managed (colWidths) rather than left to CSS so we can have BOTH
        // an auto-filling widest column AND a resize that pushes the table past the
        // frame (CSS alone gives one or the other: a width:100% table absorbs into its
        // auto column and never overflows). A ResizeObserver re-fills the widest columns
        // when the frame changes; a drag sets the dragged column's width and the
        // wrapper scrolls once the total exceeds the frame. Dragging during a frame
        // that has room does not shrink other columns (the divider tracks the cursor) -
        // a deliberate, more predictable divergence from macOS' live column absorb.
        const idealWidths = columns.map((_, i) => (widths && Number.isInteger(widths[i])) ? widths[i] : 100);
        // Resolved minimum per column: an explicit minWidths entry, else min(ideal, 10)
        // (the Table.swift default). The floor a drag cannot cross.
        const resolvedMins = columns.map((_, i) =>
            (minWidths && Number.isInteger(minWidths[i])) ? minWidths[i] : Math.min(idealWidths[i], 10));
        // The widest-ideal columns flex (auto-fill the frame), all of them on a tie.
        const maxIdeal = idealWidths.length ? Math.max(...idealWidths) : 0;
        const flexIndexes = new Set(columns.map((_, i) => i).filter((i) => idealWidths[i] === maxIdeal));
        // Live width per column, the room for a cell's content. Starts at the ideal (floored at the
        // resolved minimum); relayout() widens the flex columns to fill once the frame is measured.
        // A flex column the user drags leaves flexIndexes: it keeps that manual width and stops
        // auto-filling (the host took control of it).
        const colWidths = idealWidths.map((w, i) => Math.max(w, resolvedMins[i]));

        const colEls = [];
        const colgroup = document.createElement("colgroup");
        columns.forEach((_, i) => {
            const col = document.createElement("col");
            if (minWidths && Number.isInteger(minWidths[i])) col.style.minWidth = `${minWidths[i]}px`;
            colgroup.appendChild(col);
            colEls.push(col);
        });
        table.appendChild(colgroup);

        // Push the live widths to the <col>s and size the table to their sum, so the
        // table is exactly as wide as its columns - the wrapper scrolls when that sum
        // exceeds the frame. A <col>'s width holds the cell's padding too (theme.css,
        // --aui-table-cell-padding at each side), so it is added.
        const applyWidths = () => {
            let sum = 0;
            colWidths.forEach((w, i) => { colEls[i].style.width = `calc(${w}px + 2 * var(--aui-table-cell-padding))`; sum += w; });
            table.style.width = `calc(${sum}px + ${2 * columns.length} * var(--aui-table-cell-padding))`;
        };

        // Re-fill the flex (widest) columns so the table fills the frame width. `shrink`
        // lets them shrink back toward their ideal (used on a frame resize); without it a
        // flex column only grows to fill freed space (used on drag release), so
        // widening another column scrolls rather than silently shrinking the widest.
        // Short of room they give up what the padding of all columns takes, down to their
        // minimum, so a table as wide as its ideal widths shows without scrolling.
        const relayout = ({ shrink } = {}) => {
            const avail = scroll.clientWidth;
            if (flexIndexes.size > 0 && avail > 0) {
                const padding = 2 * columns.length * (parseFloat(getComputedStyle(scroll).getPropertyValue("--aui-table-cell-padding")) || 0);
                const least = (i) => Math.max(idealWidths[i] - padding / flexIndexes.size, resolvedMins[i]);
                const taken = colWidths.reduce((s, w, i) => s + (flexIndexes.has(i) ? least(i) : w), padding);
                const share = Math.max(0, avail - taken) / flexIndexes.size;
                for (const i of flexIndexes) {
                    const fill = least(i) + share;
                    colWidths[i] = shrink ? fill : Math.max(colWidths[i], fill);
                }
            }
            applyWidths();
        };

        // Drag a column's right-edge handle to resize it. Pointer capture keeps the
        // drag tracking even when the pointer leaves the thin handle. The dragged
        // column tracks the cursor and the wrapper scrolls when the table outgrows the
        // frame; dragging the flex column pins it, and on release the flex column grows
        // to fill any freed space. (setPointerCapture / releasePointerCapture are
        // guarded so the headless test DOM still drives the move/up path.)
        const startResize = (colIndex, handle, event) => {
            event.preventDefault?.();
            event.stopPropagation?.(); // a header drag, never a row selection
            const startX = event.clientX;
            const startWidth = colWidths[colIndex];
            flexIndexes.delete(colIndex);
            handle.setPointerCapture?.(event.pointerId);
            scroll.classList.add("aui-table-resizing");
            const onMove = (moveEvent) => {
                colWidths[colIndex] = Math.max(resolvedMins[colIndex], startWidth + (moveEvent.clientX - startX));
                applyWidths();
            };
            const onUp = (upEvent) => {
                handle.releasePointerCapture?.(upEvent.pointerId);
                scroll.classList.remove("aui-table-resizing");
                handle.removeEventListener("pointermove", onMove);
                handle.removeEventListener("pointerup", onUp);
                relayout(); // grow the widest columns to fill any freed space
            };
            handle.addEventListener("pointermove", onMove);
            handle.addEventListener("pointerup", onUp);
        };

        // The header row (suppressed entirely when columnHeadersVisibility is
        // "hidden"). Every column gets a drag handle on its right edge (the widest
        // column too - dragging it pins its width). Resizing needs a visible header to
        // grab, so a hidden-header table is not resizable.
        if (!headersHidden) {
            const thead = document.createElement("thead");
            const headRow = document.createElement("tr");
            columns.forEach((name, i) => {
                const th = document.createElement("th");
                th.textContent = String(name);
                const handle = document.createElement("div");
                handle.className = "aui-table-resizer";
                handle.setAttribute("aria-hidden", "true");
                handle.addEventListener("pointerdown", (event) => startResize(i, handle, event));
                th.appendChild(handle);
                headRow.appendChild(th);
            });
            thead.appendChild(headRow);
            table.appendChild(thead);
        }

        const tbody = document.createElement("tbody");
        table.appendChild(tbody);

        let rows = [];
        let trNodes = [];
        let selectedIndex = -1;

        const rowValue = () =>
            (selectedIndex >= 0 && selectedIndex < rows.length) ? rows[selectedIndex].join("\t") : "";

        const applySelectionStyles = () => {
            trNodes.forEach((tr, i) => {
                const selected = i === selectedIndex;
                tr.classList.toggle("aui-table-row-selected", selected);
                tr.setAttribute("aria-selected", selected ? "true" : "false");
            });
        };

        const selectIndex = (index, fromUser) => {
            if (index === selectedIndex) return;
            selectedIndex = index;
            applySelectionStyles();
            // Apple fires the selection action with no context and reads
            // model.value; the web matches — the selection is the element value.
            if (fromUser && typeof properties.actionID === "string") {
                ctx.model.dispatchAction(properties.actionID, element.id, 0, null, ctx.origin ?? HOST_ORIGIN);
            }
        };

        const buildCell = (value, colIndex, rowIndexRef, row) => {
            const td = document.createElement("td");
            const colType = columnTypes[colIndex] ?? { viewType: "Text" };
            const viewType = colType.viewType ?? "Text";
            if (viewType === "Toggle") {
                // The same markup as a Toggle element without a title, so the theme's
                // checkbox / switch drawing applies. A cell has no title for a button to hold: a switch.
                const style = colType.style === "switch" || colType.style === "button" ? "switch" : "checkbox";
                const label = document.createElement("label");
                label.className = `aui-toggle aui-toggle-${style} aui-table-toggle`;
                const input = document.createElement("input");
                input.type = "checkbox";
                input.checked = rowBool(value) === true;
                input.disabled = Number.isInteger(colType.disabledColumn)
                    && rowBool(row[colType.disabledColumn - 1] ?? "") === true;
                const visual = document.createElement("span");
                visual.className = "aui-toggle-visual";
                label.append(input, visual);
                // The cell's own click and keys, not row selection.
                label.addEventListener("click", (event) => event.stopPropagation());
                label.addEventListener("keydown", (event) => event.stopPropagation());
                input.addEventListener("change", () => {
                    const rowIndex = rowIndexRef();
                    if (!setCell(rowIndex, colIndex, rowBoolText(input.checked))) {
                        input.checked = !input.checked; // the row is gone
                        return;
                    }
                    if (typeof colType.actionID === "string") {
                        ctx.model.dispatchAction(colType.actionID, element.id, colIndex, rowIndex, ctx.origin ?? HOST_ORIGIN);
                    }
                });
                td.appendChild(label);
            } else if (viewType === "Button") {
                const button = document.createElement("button");
                button.className = "aui-table-button";
                if (colType.dataInterpretation) {
                    button.appendChild(buildDataImageCell(value, colType.dataInterpretation, ctx.logger, "Table"));
                } else {
                    button.textContent = value;
                }
                button.addEventListener("click", (event) => {
                    event.stopPropagation(); // the cell's own tap, not row selection
                    if (typeof colType.actionID === "string") {
                        ctx.model.dispatchAction(colType.actionID, element.id, colIndex, cellContext(colType.actionContext, value, rowIndexRef(), colIndex), ctx.origin ?? HOST_ORIGIN);
                    }
                });
                td.appendChild(button);
            } else if (viewType === "Image") {
                td.appendChild(buildDataImageCell(value, colType.dataInterpretation ?? "mixed", ctx.logger, "Table"));
            } else if (viewType === "AsyncImage") {
                const img = document.createElement("img");
                img.className = "aui-data-image";
                img.loading = "lazy";
                img.src = value;
                img.alt = "";
                td.appendChild(img);
            } else { // Text and fallback
                td.textContent = value;
            }
            return td;
        };

        // A user toggle of a Toggle cell: the cell already shows the new state, so the
        // rows are updated and the <tr> stays in place. The selection is by index and
        // so stays on its row.
        const setCell = (rowIndex, column, text) => {
            if (rowIndex < 0 || rowIndex >= rows.length) return false;
            rows = rowsWithCell(rows, rowIndex, column, text);
            return true;
        };

        const buildRow = (row, rowIndex) => {
            const tr = document.createElement("tr");
            tr.setAttribute("role", "row");
            tr.tabIndex = 0; // focusable, so the row keyboard pattern can drive selection
            const rowIndexRef = () => rowIndex;
            columns.forEach((colName, colIndex) => {
                const td = buildCell(row[colIndex] ?? "", colIndex, rowIndexRef, row);
                if (stackedCards) td.dataset.label = String(colName); // the card's row label (CSS ::before)
                tr.appendChild(td);
            });
            tr.addEventListener("click", () => selectIndex(rowIndex, true));
            tr.addEventListener("dblclick", () => {
                if (typeof properties.doubleClickActionID === "string" && rowIndex === selectedIndex) {
                    ctx.model.dispatchAction(properties.doubleClickActionID, element.id, 0, rowIndex, ctx.origin ?? HOST_ORIGIN);
                }
            });
            tr.addEventListener("keydown", (event) => {
                if (event.key === "Enter" || event.key === " ") {
                    event.preventDefault();
                    selectIndex(rowIndex, true);
                    return;
                }
                // Arrow / Home / End move the selection (and focus) to the adjacent
                // row - else the key scrolls the table's scroll wrapper.
                navigateRowsOnKey(event, rowIndex, trNodes.length, (target) => {
                    selectIndex(target, true);
                    trNodes[target].focus();
                });
            });
            return tr;
        };

        // Apply a new rows array with a common-prefix diff (Helpers/RowDiff.js)
        // instead of rebuilding the whole <tbody>: an append (the rows API re-sends
        // the whole array) keeps every unchanged prefix <tr> - its cells, selection
        // styling and baked row index - in place and builds only the new tail; a
        // prepend / mid-list edit rebuilds from the first change. Column auto-fill is
        // width-based (row-count independent), so an append needs no relayout.
        const applyRows = (next) => {
            next = Array.isArray(next) ? next : [];
            const oldRows = rows;
            const keep = commonRowPrefix(rows, next);
            while (trNodes.length > keep) { trNodes[trNodes.length - 1].remove(); trNodes.pop(); }
            for (let rowIndex = keep; rowIndex < next.length; rowIndex++) {
                const tr = buildRow(next[rowIndex], rowIndex);
                trNodes.push(tr);
                tbody.appendChild(tr);
            }
            rows = next;
            // A rows change keeps the selection on its row, not on its index, silently
            // (Helpers/RowSelection.js): a row inserted above it, or an edit to another of
            // its columns, must not move it to another row.
            if (selectedIndex >= 0) {
                const selected = oldRows[selectedIndex] ?? [];
                const kept = reconciledSelection(selected, oldRows, rows);
                if (kept.length === 0) {
                    selectedIndex = -1;
                } else if (!(selectedIndex < rows.length && sameRow(rows[selectedIndex], kept))) {
                    const at = rows.indexOf(kept);
                    selectedIndex = at >= 0 ? at : rows.findIndex((row) => sameRow(row, kept));
                }
            }
            applySelectionStyles();
            refreshAccessibility(scroll);
        };

        if (element.id > 0) {
            // The rows store: set/append/clearElementRows route through here and
            // re-render the body in place (incrementally - see applyRows).
            ctx.model.bindState(element.id, {
                getState: (key) => (key === "content" ? rows : undefined),
                setState: (key, value) => { if (key === "content") applyRows(value); },
                setCell,
            });
            // The selection value: tab-joined selected row; set by value match.
            ctx.model.bind(element.id, {
                getValue: () => rowValue(),
                setValue: (value) => { // programmatic: silent
                    const target = String(value ?? "");
                    selectedIndex = target === "" ? -1 : rows.findIndex((row) => row.join("\t") === target);
                    applySelectionStyles();
                },
            });
        }

        applyWidths(); // seed the <col> widths before the frame is measured
        applyRows([]);
        // Keep the widest columns filling the frame as the frame / window resizes
        // (also performs the first fill once the wrapper has a measured width).
        if (typeof ResizeObserver !== "undefined") {
            const observer = new ResizeObserver(() => relayout({ shrink: true }));
            observer.observe(scroll);
        }
        return scroll;
    },
});

// The Button cell's action context, per columnTypes[c].actionContext.
function cellContext(actionContext, value, rowIndex, colIndex) {
    switch (actionContext) {
        case "rowIndex":       return rowIndex;
        case "columnIndex":    return colIndex;
        case "rowColumnIndex": return { row: rowIndex, column: colIndex };
        default:               return value; // "title"
    }
}

function isStringArray(value) {
    return Array.isArray(value) && value.every((entry) => typeof entry === "string");
}

function isIntArray(value) {
    return Array.isArray(value) && value.every((entry) => Number.isInteger(entry));
}
