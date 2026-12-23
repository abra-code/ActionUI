// Menu.js — Menu element.
// Web analog of ActionUI/Views/Menu.swift (and ActionUIAndroid Views/Menu.kt).
//
// A pull-down menu: a trigger that opens a floating list of action items. The
// item list is a native top-layer popover (the Popover API), so it overlays
// content and - crucially - escapes every ancestor overflow/clip (e.g. the
// NavigationSplitView pane's overflow:scroll), the way a SwiftUI Menu pull-down
// escapes its window. This is the web's "window-level overlay" / popover infra.
// The trigger is the `title`
// (or a custom `label` view, when present — the ellipsis-icon Menu), and the
// `children` are interpreted as menu items, not rendered as standalone views:
//   * Button  → an item showing the button's title (+ its systemImage /
//     materialName:web icon through the shared SymbolIcon seam); clicking it
//     dismisses the menu and dispatches the button's actionID.
//   * Divider → a separator line between items.
//   * Section → its `header` as a non-interactive label, then its children as
//     nested items, in one named group.
//   * anything else → a best-effort label item (warns); arbitrary view content
//     has no menu analog.
// A Menu child is a submenu (Helpers/MenuItems.js).
//
// An empty title draws no text, as on macOS 27 and iOS 27.2: a bordered trigger keeps its box and caret, and a
// plain one keeps the height of its line.
//
// With a buttonStyle, its own or one set on a view around it, the trigger is drawn as a Button of that style, as macOS 27
// and iOS 27.2 draw it (Button.linkStyleProbe): on macOS a bordered one keeps the pull-down look, a borderless one is
// its title and chevron, a plain one its title alone. A Menu in a toolbar keeps the bar look.

import { ENVIRONMENT_BUTTON_STYLES, register } from "../Common/ActionUIRegistry.js";
import { buildMenuChildNodes, markPhoneMenu, menuRows, menuSide } from "../Helpers/MenuItems.js";
import { makeFloatingPanel } from "../Helpers/PopoverPlacement.js";
import { interpretiveFlatBinding } from "../Helpers/InsertionHelper.js";
import { refreshAccessibility } from "../Helpers/AccessibilityModifier.js";
import { ContainerShape } from "../Common/ActionUIInsertion.js";

// The dropdown is a shared top-layer floating panel (Helpers/PopoverPlacement.js):
// it renders in the browser top layer (the Popover API), escaping every ancestor
// overflow/clip (e.g. the NavigationSplitView pane), and falls back to a
// class-toggled fixed panel when the Popover API is absent. The same controller
// backs the element-level `.popover` modifier — this is where that machinery was
// first written.

// The control sizes that change a Menu ("regular" is its look).
const MENU_CONTROL_SIZES = new Set(["mini", "small", "large", "extraLarge"]);

register("Menu", {
    valueType: "none",

    // `children` is a runtime-insertable flat container (Apple's
    // Menu.insertableContainers["children"]): a host can add/remove items at
    // runtime. A child is interpreted into menu item node(s) (a Section becomes
    // one group of its header and its items), so this is the interpretive insertion path.
    insertableContainers: { children: ContainerShape.FLAT },

    // Mirrors Menu.swift validateProperties (warning text verbatim).
    validateProperties: (properties, logger) => {
        const validated = { ...properties };
        if (validated.title !== undefined && typeof validated.title !== "string") {
            logger.log("Menu title must be a String; ignoring", "warning");
            delete validated.title;
        }
        return validated;
    },

    buildView: (element, properties, ctx) => {
        const menu = document.createElement("div");
        menu.className = "aui-menu";

        const trigger = document.createElement("button");
        trigger.type = "button";
        trigger.className = "aui-menu-trigger";

        // A custom `label` view replaces the title (the SF-Symbol-trigger Menu);
        // otherwise the title text, empty when there is none.
        const labelElement = element.subviews?.label;
        let titleSpan = null;
        if (labelElement) {
            trigger.appendChild(ctx.build(labelElement));
        } else {
            titleSpan = document.createElement("span");
            titleSpan.className = "aui-menu-title";
            titleSpan.textContent = properties.title ?? "";
            trigger.appendChild(titleSpan);
        }
        const caret = document.createElement("span");
        caret.className = "aui-menu-caret";
        // Drawing only: a screen reader would read the glyph out, which is all it would say for an empty title.
        caret.setAttribute("aria-hidden", "true");
        caret.textContent = "▾"; // a downward caret
        trigger.appendChild(caret);
        // ctx.buttonStyle is its own style, else one set around it (the registry resolves it); see the header.
        if (ENVIRONMENT_BUTTON_STYLES.has(ctx.buttonStyle) && ctx.toolbarItem !== element) {
            trigger.classList.add("aui-button", `aui-button-${ctx.buttonStyle}`);
            titleSpan?.classList.add("aui-button-title");
        }
        // A control size other than regular sizes the trigger as macOS 27 does, styled or not; on a phone only a styled
        // one changes, as a Button (iOS 27.2, Button.disabledLinkProbe; theme.css). Not in a toolbar.
        if (MENU_CONTROL_SIZES.has(ctx.controlSize) && ctx.toolbarItem !== element) trigger.classList.add(`aui-control-${ctx.controlSize}`);
        menu.appendChild(trigger);

        const items = document.createElement("div");
        items.className = "aui-menu-items";
        items.setAttribute("role", "menu");

        // Wire open/close before building items so each item can dismiss the menu.
        // The whole menu (trigger + items) counts as "inside" for outside-click
        // dismissal; the trigger toggles it.
        const panel = makeFloatingPanel(items, trigger, {
            containmentRoots: [menu],
            side: menuSide, // over the trigger on a phone, with the iOS menu look
        });
        trigger.addEventListener("click", () => {
            if (panel.open) { panel.close(); return; }
            markPhoneMenu(items, menuRows(items));
            panel.show();
        });
        const dismiss = () => panel.close();

        // Each child maps to one slot of one-or-more DOM nodes (a Section is one
        // group of its header and its items). The slots track child order/nodes so a runtime
        // insertElement places an item at the right offset and removeElement tears
        // its node(s) down.
        const slots = []; // [{ id, nodes: [Node, ...] }]
        for (const child of element.children()) {
            const nodes = buildMenuChildNodes(child, ctx, dismiss);
            nodes.forEach((n) => items.appendChild(n));
            slots.push({ id: child.id, nodes });
        }
        menu.appendChild(items);

        if (element.id > 0) {
            ctx.model.bindContainer(element.id, "children", interpretiveFlatBinding(
                (childEl, id, index) => {
                    const nodes = buildMenuChildNodes(childEl, ctx, dismiss);
                    if (nodes.length && id > 0) nodes[0].dataset.auiId = String(id); // so removeElement finds it
                    const ref = slots[index]?.nodes[0] ?? null;
                    nodes.forEach((n) => items.insertBefore(n, ref));
                    slots.splice(index, 0, { id, nodes });
                    refreshAccessibility(menu);
                },
                (id) => {
                    const i = slots.findIndex((slot) => slot.id === id);
                    if (i < 0) return;
                    slots[i].nodes.forEach((n) => n.remove());
                    slots.splice(i, 1);
                },
                element.children().map((child) => child.id),
            ));
        }

        return menu;
    },
});

