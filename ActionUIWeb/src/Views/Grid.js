// Grid.js — Grid element.
// Web analog of ActionUI/Views/Grid.swift (and ActionUIAndroid Views/Grid.kt).
//
// A two-dimensional grid laid out from explicit `rows` — each entry is one
// GridRow (an array of cell elements), supplied under the top-level `rows` key
// (the array-of-arrays named container, routed by ActionUIElement). Rendered as
// CSS `display:grid`; every cell is placed by explicit `grid-row`/`grid-column`
// (InsertionHelper.placeGridCells) so cells line up into columns the way
// SwiftUI's Grid aligns GridRows, even when rows have different lengths (the
// column count is the most shown cells in a row). An EmptyView takes no cell.
//
// Properties (mirroring Grid.swift):
//   alignment          9-way (topLeading … bottomTrailing) → place-items, the
//                      default cell anchor. Default center.
//   horizontalSpacing  Number - the spacing track between columns (default 8, about
//                      SwiftUI's adaptive default; 0 beside a column of Spacers).
//   verticalSpacing    Number - the spacing track between rows (default 8).

import { register } from "../Common/ActionUIRegistry.js";
import { DEFAULT_SPACING } from "../Common/StackAxis.js";
import { ContainerShape } from "../Common/ActionUIInsertion.js";
import { gridRowsBinding, placeGridCells } from "../Helpers/InsertionHelper.js";

// 9-way alignment → [align-items (block/vertical), justify-items (inline/horizontal)].
const PLACE_ITEMS = {
    topLeading: ["start", "start"], top: ["start", "center"], topTrailing: ["start", "end"],
    leading: ["center", "start"], center: ["center", "center"], trailing: ["center", "end"],
    bottomLeading: ["end", "start"], bottom: ["end", "center"], bottomTrailing: ["end", "end"],
};

register("Grid", {
    valueType: "none",
    insertableContainers: { rows: ContainerShape.ROWS },

    // Mirrors Grid.swift validateProperties
    validateProperties: (properties, logger) => {
        const validated = { ...properties };

        if (typeof validated.alignment === "string") {
            if (!Object.keys(PLACE_ITEMS).includes(validated.alignment)) {
                logger.log(`Grid alignment '${validated.alignment}' invalid; defaulting to nil`, "warning");
                delete validated.alignment;
            }
        } else if (validated.alignment !== undefined) {
            logger.log("Grid alignment must be one of 'topLeading', 'top', 'topTrailing', 'leading', 'center', 'trailing', 'bottomLeading', 'bottom', 'bottomTrailing'; ignoring", "warning");
            delete validated.alignment;
        }

        if (validated.horizontalSpacing !== undefined && typeof validated.horizontalSpacing !== "number") {
            logger.log("Grid horizontalSpacing must be a number; ignoring", "warning");
            delete validated.horizontalSpacing;
        }
        if (validated.verticalSpacing !== undefined && typeof validated.verticalSpacing !== "number") {
            logger.log("Grid verticalSpacing must be a number; ignoring", "warning");
            delete validated.verticalSpacing;
        }

        return validated;
    },

    buildView: (element, properties, ctx) => {
        const rows = element.subviews?.rows ?? [];

        const node = document.createElement("div");
        node.className = "aui-grid aui-grid-explicit";
        // The spacing is a track of its own between each two columns (rows), set by the pass with the templates
        // (ModifierResolver.markGridTracks): beside a track of only Spacers the default spacing is 0.
        node.auiGridSpacing = {
            w: { value: properties.horizontalSpacing ?? DEFAULT_SPACING, given: properties.horizontalSpacing !== undefined },
            h: { value: properties.verticalSpacing ?? DEFAULT_SPACING, given: properties.verticalSpacing !== undefined },
        };
        const [alignItems, justifyItems] = PLACE_ITEMS[properties.alignment] ?? PLACE_ITEMS.center;
        node.style.alignItems = alignItems;
        node.style.justifyItems = justifyItems;

        const cellRows = rows.map((row) => row.map((cell) => {
            const cellNode = ctx.build(cell);
            node.appendChild(cellNode);
            return cellNode;
        }));
        // The pass places the cells again each time it runs (a Group's views can change); the rows binding takes
        // this over with its own rows.
        node.auiPlaceCells = () => placeGridCells(cellRows);
        node.auiPlaceCells();
        // The column and row templates come from the stack pass (ModifierResolver.markGridTracks), which the
        // registry runs once the Grid is built and again when a cell changes.

        // The rows container for insertRow: a new row's cells are placed, the
        // explicit grid coordinates reflow, and the pass rebuilds the templates.
        if (element.id > 0) {
            const binding = gridRowsBinding(node, cellRows);
            // An inserted cell takes what the authored cells take from the Grid and the views around it: buttonStyle,
            // controlSize, labelsHidden, and whether it is in a Form.
            binding.environment = { inForm: ctx.inForm, labelsHidden: ctx.labelsHidden, buttonStyle: ctx.buttonStyle, controlSize: ctx.controlSize, layoutTree: ctx.layoutTree };
            ctx.model.bindContainer(element.id, "rows", binding);
        }
        return node;
    },
});
