// InsertionHelper.js — container bindings for the runtime insertion API.
// No Apple/Android analog (the web has no virtual DOM): on the web a container
// view exposes, at build time, *how* to place and remove a child in its own DOM,
// the same way a value-bearing view exposes get/setValue. The model
// (ActionUIModel.insertElement / insertRow / removeElement) builds the new
// subtree and resolves the index, then hands placement to one of these bindings.
//
// Two shapes mirror ActionUIInsertion.ContainerShape:
//   FLAT  — an ordered list of child element nodes (stacks, Form, Section, List).
//   ROWS  — a 2-D grid of cells laid out by explicit grid-row/column (Grid).

import { isEmptyView, refreshExpansion } from "../Common/ModifierResolver.js";
import { COLLAPSED_CLASS } from "../Common/Collapse.js";
import { ContainerShape } from "../Common/ActionUIInsertion.js";

// A flat-container binding over `mount`, whose tracked children are direct DOM
// children placed in order. `initialSlots` are the children already built by the
// view ([{ id, dom }] - `dom` is the node actually in `mount`, e.g. a List row
// wrapper). Options:
//   wrap(childNode, id) -> domNode  wraps a built child before insertion (List).
//   prepare(childNode)              mutates the built child in place before it
//                                   is placed (none of the stacks needs it now).
// The binding is the source of truth for child order, so before/after-sibling
// and at-index positions resolve against `childIds()` and insertions land at the
// right DOM offset even when the mount also holds non-child nodes (a Section
// header, a GroupBox title): we always insertBefore a *tracked* slot, and append
// past the last tracked slot lands at the end of the mount.
export function flatContainerBinding(mount, initialSlots, options = {}) {
    const slots = [...initialSlots]; // [{ id, dom }] in document order
    return {
        shape: ContainerShape.FLAT,
        childIds() {
            return slots.map((slot) => slot.id);
        },
        insert(childNode, id, index) {
            if (options.prepare) options.prepare(childNode);
            const dom = options.wrap ? options.wrap(childNode, id) : childNode;
            const ref = slots[index]?.dom ?? null; // null => append to end of mount
            mount.insertBefore(dom, ref);
            slots.splice(index, 0, { id, dom });
            refreshExpansion(mount);
        },
        remove(id) {
            const i = slots.findIndex((slot) => slot.id === id);
            if (i < 0) return false;
            slots[i].dom.remove();
            slots.splice(i, 1);
            refreshExpansion(mount);
            return true;
        },
    };
}

// Builds a flat container's children directly into `mount`, then registers its
// binding - the one-liner for the simple direct-child containers (the stacks,
// the lazy grids, Form, GroupBox, Section). `options` are passed through to
// flatContainerBinding (`wrap`, `prepare`). The `container` name defaults
// to "children". A `wrap` wraps the built children too, so a slot is the node in `mount` (a framed Group's frame
// box around each child).
export function buildFlatChildren(mount, element, ctx, options = {}) {
    const slots = [];
    for (const child of element.children()) {
        const childNode = ctx.build(child);
        if (options.prepare) options.prepare(childNode);
        const dom = options.wrap ? options.wrap(childNode, child.id) : childNode;
        mount.appendChild(dom);
        slots.push({ id: child.id, dom });
    }
    if (element.id > 0) {
        const binding = flatContainerBinding(mount, slots, options);
        // The type of the view an inserted child is placed in, as its siblings' contexts carry it
        // (ctx.parentType), so a Section the host inserts in a stack lays out as the built ones do.
        binding.parentType = ctx.parentType;
        // And what its siblings learn from the views above them: whether they are in a Form (a TextField's title is a
        // label there), are its rows, and have their labels hidden; and, in a Section or Group that gives a List its
        // rows, the List's row wrapper, so a Section or Group inserted there gives the List rows too (Group.js).
        binding.environment = { inForm: ctx.inForm, formRows: ctx.formRows, labelsHidden: ctx.labelsHidden, listRows: ctx.listRows, buttonStyle: ctx.buttonStyle, controlSize: ctx.controlSize, layoutTree: ctx.layoutTree };
        ctx.model.bindContainer(element.id, options.container ?? "children", binding);
    }
}

// An interpretive flat-container binding: the container synthesizes its own
// structure from the inserted *element* (a TabView tab -> strip button + panel, a
// Menu child -> an item), rather than placing a pre-built node, so the model skips
// the default build (binding.interpretive) and passes the element to `insert`. The
// view supplies the placement and removal it needs; this only tracks child-id
// order so childIds()/before-after positioning and removal resolve.
//   insertChild(element, id, index)  builds + places the view's structure for the
//                                    child at `index` (tagging its primary node
//                                    data-aui-id=id so removeElement can find it).
//   removeChild(id)                  tears that structure down.
export function interpretiveFlatBinding(insertChild, removeChild, initialIds = []) {
    const ids = [...initialIds];
    return {
        shape: ContainerShape.FLAT,
        interpretive: true,
        childIds() {
            return [...ids];
        },
        insert(_node, id, index, element) {
            insertChild(element, id, index);
            ids.splice(index, 0, id);
        },
        remove(id) {
            const i = ids.indexOf(id);
            if (i < 0) return false;
            removeChild(id);
            ids.splice(i, 1);
            return true;
        },
    };
}

// Places a Grid's cell nodes by explicit row and column, so cells line up into columns even when rows have different
// lengths (CSS auto-placement would backfill short rows). As in SwiftUI, an EmptyView (aui-empty, or aui-wraps-empty
// on the wrapper of one with a frame or padding) takes no cell, and a row of nothing but EmptyViews takes no row and
// no row spacing (measured on macOS: grid-emptyview-takes-no-cell, grid-emptyview-row-takes-no-row); each of a
// Group's views takes a cell of its own (grid-group-children-take-cells; the Group is display: contents). Cells go on
// the odd lines, 2i + 1: the even ones are the spacing between them (ModifierResolver.markGridTracks). Returns the
// column count, the most cells a row shows.
export function placeGridCells(rows) {
    let rowNumber = 0;
    let columnCount = 0;
    for (const row of rows) {
        const shown = row.flatMap(gridCellsOf)
            .filter((cell) => !isEmptyView(cell));
        if (shown.length === 0) continue;
        shown.forEach((cell, column) => {
            cell.style.gridRow = String(2 * rowNumber + 1);
            cell.style.gridColumn = String(2 * column + 1);
        });
        rowNumber += 1;
        columnCount = Math.max(columnCount, shown.length);
    }
    return columnCount;
}

// The cells a row entry stands for: a Group's views (a Group within a Group too), none for a collapsed Group, else the
// entry itself.
function gridCellsOf(cell) {
    if (cell.classList?.contains(COLLAPSED_CLASS)) return [];
    if (!cell.classList?.contains("aui-group")) return [cell];
    return [...cell.children].flatMap(gridCellsOf);
}

// A rows-container binding over a Grid `node` (display:grid). Cells are placed by
// explicit grid-row/grid-column so columns line up across uneven rows (CSS
// auto-placement would backfill short rows into the gaps); inserting/removing a
// cell therefore reflows the explicit coordinates. `initialRows` is [[cellNode]]
// in row-major order. Only whole-row insertion is supported (insertRow); single
// cells are addressable for removal (a Grid row has no synthetic id), mirroring
// the Swift note - removing a cell removes only that cell.
export function gridRowsBinding(node, initialRows) {
    const rows = initialRows.map((row) => [...row]); // [[cellNode]]
    // The Grid's pass places the cells from these rows (ModifierResolver.markGridTracks).
    node.auiPlaceCells = () => placeGridCells(rows);
    // The pass places the cells again (auiPlaceCells above), then the Grid's tracks and extent follow, and so do its
    // parents', as a flat container's do.
    const reflow = () => refreshExpansion(node);
    return {
        shape: ContainerShape.ROWS,
        rowCount() {
            return rows.length;
        },
        insertRow(cellNodes, index) {
            cellNodes.forEach((cell) => node.appendChild(cell)); // reflow sets coordinates
            rows.splice(index, 0, [...cellNodes]);
            reflow();
        },
        ownsCell(cellNode) {
            return rows.some((row) => row.includes(cellNode));
        },
        removeCell(_id, cellNode) {
            for (const row of rows) {
                const c = row.indexOf(cellNode);
                if (c >= 0) {
                    row.splice(c, 1);
                    cellNode.remove();
                    reflow();
                    return true;
                }
            }
            return false;
        },
    };
}
