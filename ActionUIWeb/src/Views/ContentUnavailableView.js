// ContentUnavailableView.js — ContentUnavailableView element.
// Web analog of ActionUI/Views/ContentUnavailableView.swift and ActionUIAndroid
// Views/ContentUnavailableView.kt.
//
// The standard empty-state view: a centered hero glyph over a bold title and an
// optional secondary description - SwiftUI's ContentUnavailableView. The web
// renders real icons (the shared SymbolIcon glyph seam), where Android downgrades
// the icon to text on its asset path; the web already has the glyph path.
//
// Properties (ContentUnavailableView.swift):
//   title        String (the primary message; default "No Content")
//   systemImage  String SF Symbol (default "exclamationmark.triangle" when absent,
//                mirroring Swift's fallback Label icon)
//   materialName String - the explicit-Material-glyph escape hatch, the same seam
//                Image/Button/Label carry and the twin of Android's
//                `materialName:android`. It WINS over systemImage, because it is
//                only ever authored when the SF name has no mapping: without it an
//                unmapped hero symbol leaves the empty state with no icon at all,
//                and an empty state is exactly where the icon does the most work.
//   description  String (secondary text; omitted when absent)
//   search      Bool - the built-in search appearance (magnifyingglass +
//               "No Results"); when true, title/systemImage/description are ignored
//   query       String - the search term shown in the message
//
// Value bridge (Apple's, valueType "string"): the runtime value is the title
// (non-search) or the query (search). get/setElementValue round-trips it; a host
// setString("planets") on a search view re-renders it as "No Results for ...".

import { capContentUnavailable } from "../Common/ModifierResolver.js";
import { register } from "../Common/ActionUIRegistry.js";
import { materialNameGlyph, sfSymbolGlyph } from "../Helpers/SymbolIcon.js";

register("ContentUnavailableView", {
    valueType: "string",

    // Mirrors ContentUnavailableView.swift validateProperties (verbatim warnings).
    validateProperties: (properties, logger) => {
        const validated = { ...properties };
        if (validated.title !== undefined && typeof validated.title !== "string") {
            logger.log("ContentUnavailableView title must be a String; ignoring", "warning");
            delete validated.title;
        }
        if (validated.systemImage !== undefined && typeof validated.systemImage !== "string") {
            logger.log("ContentUnavailableView systemImage must be a String; ignoring", "warning");
            delete validated.systemImage;
        }
        if (validated.materialName !== undefined && typeof validated.materialName !== "string") {
            logger.log("ContentUnavailableView materialName must be a String; ignoring", "warning");
            delete validated.materialName;
        }
        if (validated.description !== undefined && typeof validated.description !== "string") {
            logger.log("ContentUnavailableView description must be a String; ignoring", "warning");
            delete validated.description;
        }
        if (validated.search !== undefined && typeof validated.search !== "boolean") {
            logger.log("ContentUnavailableView search must be a Boolean; ignoring", "warning");
            delete validated.search;
        }
        if (validated.query !== undefined && typeof validated.query !== "string") {
            logger.log("ContentUnavailableView query must be a String; ignoring", "warning");
            delete validated.query;
        }
        return validated;
    },

    // The runtime value: the query in search mode, otherwise the title.
    initialValue: (element, properties) => {
        if (properties.search === true) return properties.query ?? "";
        return properties.title ?? "No Content";
    },

    buildView: (element, properties, ctx) => {
        const isSearch = properties.search === true;
        const node = document.createElement("div");
        node.className = "aui-content-unavailable";
        // At most 400 wide, filling the width it is offered up to that, as SwiftUI's view is
        // (measured on macOS 27): the cap of frame(maxWidth: 400). On a phone it fills the width
        // with no cap (capContentUnavailable).
        node.classList.add("aui-cap-width");
        capContentUnavailable(node);
        // (Chart.js borrows this buildView for its placeholder and takes the cap off again.)

        const render = (value) => {
            node.replaceChildren();
            // The search variant is fixed (matching Apple, which ignores the icon
            // properties there); otherwise materialName wins over systemImage.
            const explicit = isSearch ? null
                : (typeof properties.materialName === "string" ? properties.materialName : null);
            const glyphName = isSearch ? "magnifyingglass"
                : (typeof properties.systemImage === "string" ? properties.systemImage : "exclamationmark.triangle");
            const glyph = explicit !== null
                ? materialNameGlyph(explicit, { imageScale: "large" })
                : sfSymbolGlyph(glyphName, { imageScale: "large" }, ctx.logger, (n) =>
                    `ContentUnavailableView systemImage '${n}' has no SF->Material mapping; icon omitted. `
                    + `Use 'materialName' for an explicit Material glyph.`);
            glyph.classList.add("aui-content-unavailable-icon");
            node.appendChild(glyph);

            const title = document.createElement("span");
            title.className = "aui-content-unavailable-title";
            const description = document.createElement("span");
            description.className = "aui-content-unavailable-description";

            if (isSearch) {
                const query = String(value ?? "");
                // The query goes in the title in curly quotes, as SwiftUI .search(text:) writes it on macOS 27 and iOS 27.2.
                title.textContent = query.length > 0 ? `No Results for \u201c${query}\u201d` : "No Results";
                description.textContent = "Check the spelling or try a new search.";
            } else {
                title.textContent = String(value ?? "") || "No Content";
                if (typeof properties.description === "string") {
                    description.textContent = properties.description;
                }
            }

            node.appendChild(title);
            if (description.textContent) node.appendChild(description);
        };

        const initial = isSearch ? (properties.query ?? "") : (properties.title ?? "No Content");
        let current = initial;
        render(current);

        if (element.id > 0) {
            ctx.model.bind(element.id, {
                getValue: () => current,
                setValue: (value) => { current = String(value ?? ""); render(current); },
            });
        }
        return node;
    },
});
