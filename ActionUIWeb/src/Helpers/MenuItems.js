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
import { applyAccessibility } from "./AccessibilityModifier.js";
import { makeFloatingPanel } from "./PopoverPlacement.js";
import { COLLAPSED_CLASS, markMenuItem } from "../Common/Collapse.js";

// Classifies one child by type, mirroring Android's menuItemKind.
function menuItemKind(child) {
    switch (child.type) {
        case "Button": return "action";
        case "Divider": return "divider";
        case "Section": return "section";
        case "Menu": return "submenu";
        case "Toggle": return "check";
        default: return "other";
    }
}

// The side a menu opens on, read at each placement: over its button on a phone, as iOS opens a menu, below it on a
// desktop. Used by Menu and by the toolbar overflow ("...") menu.
export function menuSide() {
    return isCompactWidth() ? "over" : "below";
}

// The rows of a menu panel: its own items and those of its sections, not those of a submenu panel inside it.
export function menuRows(panel) {
    return [...panel.children]
        .flatMap((node) => (node.classList.contains("aui-menu-section") ? [...node.children] : [node]))
        .filter((node) => node.classList.contains("aui-menu-item") && !node.classList.contains(COLLAPSED_CLASS));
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
// its header and its nested items; a Menu becomes a submenu row and its panel). `dismiss`
// closes the menu after an action. Returns the node list so the caller can append it or
// insert it at a runtime offset (the insertion API).
export function buildMenuChildNodes(child, ctx, dismiss) {
    const nodes = interpretMenuChild(child, ctx, dismiss);
    markMenuItem(nodes, child.properties); // a hidden or collapsed item is left out of the menu
    return nodes;
}

function interpretMenuChild(child, ctx, dismiss) {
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
            applyAccessibility(group, child.properties ?? {}, ctx.logger);
            return [group];
        }
        case "submenu":
            return buildSubmenu(child, ctx, dismiss);
        case "check":
            return [buildCheckItem(child, ctx, dismiss)];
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
            applyAccessibility(item, props, ctx.logger);
            return [item];
        }
    }
}

const SUBMENU_CLOSE_DELAY_MS = 250;

// A Menu inside a menu: a row with its title and a chevron, which opens a panel of its own items. On a desktop the
// panel opens beside the row, as a macOS submenu does; on a phone it opens over the row with a header row that closes it,
// and the rows under it fade, as iOS 27.2 shows one (Nav.overflow2Probe). The panel sits after the row in the DOM, inside
// the parent panel, so a press in it counts as inside the parent menu. Choosing one of its items closes every menu.
function buildSubmenu(child, ctx, dismiss) {
    const props = child.properties ?? {};
    const title = typeof props.title === "string" ? props.title : "";
    const row = document.createElement("button");
    row.type = "button";
    row.className = "aui-menu-item aui-menu-item-submenu";
    row.setAttribute("role", "menuitem");
    row.setAttribute("aria-haspopup", "menu");
    row.setAttribute("aria-expanded", "false");
    const icon = labelIcon(selectLabelIcon(props, "assetImage", "Menu item", ctx.logger), props, "Menu item", ctx.logger);
    if (icon) row.appendChild(icon);
    const text = document.createElement("span");
    text.textContent = title;
    row.appendChild(text);
    const chevron = document.createElement("span");
    chevron.className = "aui-menu-chevron";
    chevron.setAttribute("aria-hidden", "true");
    row.appendChild(chevron);
    applyAccessibility(row, props, ctx.logger);

    const panel = document.createElement("div");
    panel.className = "aui-menu-items aui-menu-submenu";
    panel.setAttribute("role", "menu");
    if (title) panel.setAttribute("aria-label", title);
    const header = document.createElement("button");
    header.type = "button";
    header.className = "aui-menu-submenu-header";
    const headerText = document.createElement("span");
    headerText.textContent = title;
    const headerChevron = document.createElement("span");
    headerChevron.className = "aui-menu-chevron";
    headerChevron.setAttribute("aria-hidden", "true");
    header.append(headerText, headerChevron);
    panel.appendChild(header);

    let parentPanel = null;
    const settle = () => {
        cancelClose();
        row.setAttribute("aria-expanded", "false");
        parentPanel?.classList.remove("aui-menu-submenu-shown");
        parentPanel?.removeEventListener("pointerover", onParentOver);
        parentPanel?.removeEventListener("toggle", onParentToggle);
        parentPanel = null;
    };
    const controller = makeFloatingPanel(panel, row, {
        containmentRoots: [row],
        side: () => (isCompactWidth() ? "submenu-over" : "submenu"),
        onAutoDismiss: settle,
    });
    const close = () => { cancelClose(); controller.close(); settle(); };
    // The pointer resting on another row of the parent menu closes the submenu, as on macOS: after a short delay, so a
    // diagonal move from the row toward the submenu that crosses another row does not close it.
    let closeTimer = null;
    const cancelClose = () => { clearTimeout(closeTimer); closeTimer = null; };
    function onParentOver(event) {
        const target = event.target;
        if (!target?.closest) return;
        if (panel.contains(target) || row.contains(target)) { cancelClose(); return; }
        if (target.closest(".aui-menu-item") && closeTimer === null) closeTimer = setTimeout(close, SUBMENU_CLOSE_DELAY_MS);
    }
    // The parent menu closing by any path closes the submenu too, so it does not reappear with it.
    function onParentToggle(event) {
        if (event.newState === "closed") close();
    }
    const open = () => {
        if (controller.open) return;
        parentPanel = row.parentNode?.closest?.(".aui-menu-items") ?? null;
        parentPanel?.classList.add("aui-menu-submenu-shown");
        parentPanel?.addEventListener("pointerover", onParentOver);
        parentPanel?.addEventListener("toggle", onParentToggle);
        row.setAttribute("aria-expanded", "true");
        markPhoneMenu(panel, menuRows(panel));
        controller.show();
    };

    // A click opens the submenu; on a phone a second tap on the row closes it. On a desktop the row keeps it open, as
    // on macOS, where the pointer resting on the row has already opened it.
    row.addEventListener("click", () => {
        if (!controller.open) open();
        else if (isCompactWidth()) close();
    });
    row.addEventListener("pointerenter", (event) => {
        if (event.pointerType === "mouse" && !isCompactWidth()) open();
    });
    header.addEventListener("click", close);

    const closeAll = () => { close(); dismiss(); };
    for (const nested of child.children()) {
        buildMenuChildNodes(nested, ctx, closeAll).forEach((node) => panel.appendChild(node));
    }
    return [row, panel];
}

// A Toggle inside a menu: a row with its title and a check mark while it is on, as on Apple, Linux and Android. Choosing
// it closes the menu, flips the value and fires its actionID with { isOn }, as a Toggle drawn as a control does. Its value
// is bound to its id, so a host reads and sets it as for any Toggle. Every row of a menu with a check item makes room
// for the mark (theme.css).
let warnedTemplateCheck = false;
function buildCheckItem(child, ctx, dismiss) {
    const props = child.properties ?? {};
    const item = document.createElement("button");
    item.type = "button";
    item.className = "aui-menu-item aui-menu-item-check";
    item.setAttribute("role", "menuitemcheckbox");
    const mark = document.createElement("span");
    mark.className = "aui-menu-check";
    mark.setAttribute("aria-hidden", "true");
    const text = document.createElement("span");
    text.textContent = typeof props.title === "string" ? props.title : "";
    item.append(mark, text);
    applyAccessibility(item, props, ctx.logger);

    // In a template row the value is a reference to a row cell, which the web reads only for a Toggle drawn as a control.
    if (ctx.templateContext && !warnedTemplateCheck) {
        warnedTemplateCheck = true;
        ctx.logger.log("A Toggle in a menu in a template row is shown off and does not change on the web", "warning");
    }
    let isOn = !ctx.templateContext && props.isOn === true;
    const show = () => item.setAttribute("aria-checked", String(isOn));
    show();
    const dispatchValueChange = () => {
        if (typeof props.valueChangeActionID === "string") {
            ctx.model.dispatchAction(props.valueChangeActionID, child.id, 0, null, ctx.origin);
        }
    };
    if (child.id > 0 && !ctx.templateContext) {
        // The id on the row lets the model find it, so removing the menu drops this binding and a reused id is refused.
        item.dataset.auiId = String(child.id);
        ctx.model.bind(child.id, {
            getValue: () => isOn,
            setValue: (value) => { isOn = Boolean(value); show(); dispatchValueChange(); },
        });
    }
    item.addEventListener("click", () => {
        dismiss();
        if (ctx.templateContext) return;
        isOn = !isOn;
        show();
        dispatchValueChange();
        if (typeof props.actionID === "string") {
            ctx.model.dispatchAction(props.actionID, child.id, 0, { isOn }, ctx.origin);
        }
    });
    return item;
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
    applyAccessibility(item, props, ctx.logger);

    item.addEventListener("click", () => {
        dismiss();
        if (typeof props.actionID === "string") {
            ctx.model.dispatchAction(props.actionID, child.id, 0, null, ctx.origin);
        }
    });
    return item;
}
