// MenuItems.js - interpreting menu-item child elements into menu-row DOM nodes.
// Factored out of Views/Menu.js so both the `Menu` element and the `contextMenu`
// modifier (Helpers/ContextMenuModifier.js) share one interpretation WITHOUT a module
// cycle: this helper depends only on the glyph seam (SymbolIcon.js), never on the
// registry, so ContextMenuModifier can import it even though the registry imports the
// modifier resolver that calls ContextMenuModifier.
//
// A Menu/contextMenu child is INTERPRETED (a Button is an action declaration - title /
// icon / role / actionID - shown as a menu row), not built through the registry as the
// filled control it would render standalone.

import { selectLabelIcon, labelIcon } from "./SymbolIcon.js";
import { isCompactWidth } from "./Modality.js";

// Classifies one child by type, mirroring Android's menuItemKind.
function menuItemKind(child) {
    switch (child.type) {
        case "Button": return "action";
        case "Divider": return "divider";
        case "Section": return "section";
        default: return "other";
    }
}

// The side a menu opens on, read at each placement: over its button on a phone, as iOS opens a menu, below it on a
// desktop. Used by Menu and by the toolbar overflow ("...") menu.
export function menuSide() {
    return isCompactWidth() ? "over" : "below";
}

// Marks a menu panel, before it opens, as a phone menu or not (theme.css, aui-menu-phone; iOS 27.2: Nav.menuOpenProbe,
// Nav.overflowProbe). iOS lines the titles of the rows without an icon up with the others only when more than half of
// the rows have one; counted at each opening, as rows may have been added or removed. `rows` are the row nodes.
export function markPhoneMenu(panel, rows) {
    const phone = isCompactWidth();
    panel.classList.toggle("aui-menu-phone", phone);
    if (!phone) return;
    const withIcon = rows.filter((row) => [...row.children].some((c) => c.classList.contains("aui-symbol")));
    panel.classList.toggle("aui-menu-titles-aligned", withIcon.length * 2 > rows.length);
}

// Interprets one child into its menu-item DOM node(s) (a Section becomes one group holding
// its header and its nested items - the web collapses submenus to inline items). `dismiss`
// closes the menu after an action. Returns the node list so the caller can append it or
// insert it at a runtime offset (the insertion API).
export function buildMenuChildNodes(child, ctx, dismiss) {
    switch (menuItemKind(child)) {
        case "action":
            return [buildActionItem(child, ctx, dismiss)];
        case "divider": {
            const rule = document.createElement("hr");
            rule.className = "aui-menu-divider";
            return [rule];
        }
        case "section": {
            // One group around the header and the items. It adds no box (theme.css), except in a phone menu, which draws
            // a line between a section and its neighbors and keeps the header on top when the items are reversed.
            const group = document.createElement("div");
            group.className = "aui-menu-section";
            group.setAttribute("role", "group");
            const header = child.properties?.header;
            if (typeof header === "string") {
                const heading = document.createElement("div");
                heading.className = "aui-menu-section-header";
                heading.textContent = header;
                group.appendChild(heading);
                group.setAttribute("aria-label", header);
            }
            for (const nested of child.children()) {
                buildMenuChildNodes(nested, ctx, dismiss).forEach((node) => group.appendChild(node));
            }
            return [group];
        }
        default: {
            ctx.logger.log(`Menu child '${child.type}' is not a menu item; showing a plain label`, "warning");
            const props = child.properties ?? {};
            const label = (typeof props.title === "string" && props.title)
                || (typeof props.text === "string" && props.text)
                || child.type;
            const item = document.createElement("button");
            item.type = "button";
            item.className = "aui-menu-item aui-menu-item-plain";
            item.textContent = label;
            item.addEventListener("click", dismiss);
            return [item];
        }
    }
}

// An action item: the button's title (+ icon through the shared glyph seam); a
// destructive role tints the row red; clicking dismisses the menu and dispatches the
// declared actionID (viewID = the Button's own id).
function buildActionItem(child, ctx, dismiss) {
    const props = child.properties ?? {};
    const item = document.createElement("button");
    item.type = "button";
    item.className = "aui-menu-item";
    if (props.role === "destructive") item.classList.add("aui-menu-item-destructive");
    item.setAttribute("role", "menuitem");

    const icon = labelIcon(
        selectLabelIcon(props, "assetImage", "Menu item", ctx.logger),
        props, "Menu item", ctx.logger,
    );
    if (icon) item.appendChild(icon);

    const text = document.createElement("span");
    text.textContent = typeof props.title === "string" ? props.title : "";
    item.appendChild(text);

    item.addEventListener("click", () => {
        dismiss();
        if (typeof props.actionID === "string") {
            ctx.model.dispatchAction(props.actionID, child.id, 0, null, ctx.origin);
        }
    });
    return item;
}
