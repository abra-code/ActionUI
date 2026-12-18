// NavigationLink.js — NavigationLink element.
// Web analog of ActionUI/Views/NavigationLink.swift (and ActionUIAndroid
// Views/NavigationLink.kt).
//
// A push trigger: a tappable title row that asks the enclosing NavigationStack
// to push a destination. SwiftUI hands the push through the environment;
// Android through a LocalNavPush CompositionLocal. The web's ambient equivalent
// is **DOM event bubbling**: a tap dispatches a bubbling `aui-nav-push` custom
// event whose `detail` is the target id, caught by the nearest enclosing
// NavigationStack (NavigationStack.js, NAV_PUSH_EVENT).
//
// Target resolution (mirrors resolveLinkTarget in NavigationLink.kt):
//   * an inline `destination` view (Form 1) — pushes that view, which the
//     enclosing NavigationStack has hoisted into its id-keyed registry by its
//     `id`. The inline destination must carry an `id` to be addressable (the
//     same constraint as Android's NavHost; SwiftUI alone needs no id).
//   * `destinationViewId` (Int, Form 2 by-reference) — pushes the parent
//     NavigationStack's `destinations[]` entry with that id.
// An inline destination wins when both are present, matching the Apple schema.
//
// Rendering mirrors Label/Button: an optional leading icon through the shared
// glyph seam (`systemImage` / `materialName:web`), the `title` (default "Link"),
// and a trailing chevron tap affordance.
//
// Where it is drawn as a row: as the content of a List row, and of a Form row on a phone (iOS 27.2 draws those with a
// chevron; macOS 27 draws a List row as plain text). Anywhere else, in a stack or a desktop Form, it is drawn as a Button
// (macOS 27: bordered; iOS 27.2: the accent title), and takes buttonStyle, its own or one set around it, as a Button does
// (macOS 27 and iOS 27.2, Button.linkStyleProbe).
//
// Outside a NavigationStack or NavigationSplitView it is disabled, as macOS 27 and iOS 27.2 draw it (the NavigationLink
// demo: a gray "Go to Detail"); a sheet or popover is outside the stack that presents it, as on Apple. A link with no
// resolvable target warns on tap.

import { ENVIRONMENT_BUTTON_STYLES, register } from "../Common/ActionUIRegistry.js";
import { selectLabelIcon, labelIcon } from "../Helpers/SymbolIcon.js";
import { markHandlesAction, refreshExpansion } from "../Common/ModifierResolver.js";
import { isCompactWidth, onCompactWidthChange } from "../Helpers/Modality.js";

// Must match NavigationStack.js. A bubbling CustomEvent whose detail is the
// target destination id.
export const NAV_PUSH_EVENT = "aui-nav-push";

// The control sizes that change a NavigationLink drawn as a Button, as they change a Button ("regular" is its look).
const LINK_CONTROL_SIZES = new Set(["mini", "small", "large", "extraLarge"]);

// Whether the link is the content of a List row: a child of the List, or of a Section or Group that gives the List its
// rows (List.js sets ctx.listRows for those). A link nested deeper, in a stack in a row, is laid out by that stack.
function inListRow(ctx) {
    if (ctx.viewParentType === "List") return true;
    return ctx.viewParentType === "Section" && typeof ctx.listRows === "function";
}

// Disables a link that no navigation container holds, once it is in the page: a window, a modal the host presents and
// content the host inserts are built and then placed in the same task, so a microtask sees where it is; a link not yet
// placed then is checked once more after the task. The content of a sheet or a popover is built with its presenter
// and placed when it opens, later: the surface calls auiCheckNavigation then (PresentationModifier.js
// inheritPresenterEnvironment). It is checked once: a link does not move between containers.
const NAVIGATION_CONTAINERS = ".aui-nav-stack, .aui-nav-split";
function disableOutsideNavigation(node) {
    if (typeof queueMicrotask !== "function") return;
    node.auiCheckNavigation = () => {
        if (!node.isConnected) return;
        delete node.auiCheckNavigation;
        if (node.closest?.(NAVIGATION_CONTAINERS)) return;
        node.disabled = true;
        node.auiDisabledOutsideNavigation = true;
    };
    queueMicrotask(() => {
        if (node.isConnected) node.auiCheckNavigation?.();
        else setTimeout(() => node.auiCheckNavigation?.(), 0);
    });
}

// Draws the link as a row or as a Button of its style (null: the default look) and control size. A Form row is a row on a phone
// only; it follows a change of the size class.
function drawLink(node) {
    const asButton = !node.auiLinkInListRow && !(node.auiLinkInFormRow && isCompactWidth());
    const changed = node.classList.contains("aui-button") !== asButton;
    const style = node.auiLinkButtonStyle;
    node.classList.toggle("aui-button", asButton);
    node.classList.toggle(`aui-button-${style ?? "bordered"}`, asButton);
    node.classList.toggle("aui-button-default", asButton && style === null);
    node.classList.toggle("aui-button-has-icon", asButton && node.classList.contains("aui-nav-link-has-icon"));
    if (node.auiLinkControlSize) node.classList.toggle(`aui-control-${node.auiLinkControlSize}`, asButton);
    node.auiLinkTitle.classList.toggle("aui-button-title", asButton);
    return changed;
}
let watchingWidth = false;
function watchWidth() {
    if (watchingWidth) return;
    watchingWidth = true;
    onCompactWidthChange(() => {
        const parents = new Set();
        for (const node of document.querySelectorAll?.(".aui-nav-link") ?? []) {
            if (node.auiLinkInFormRow && drawLink(node) && node.parentNode) parents.add(node.parentNode);
        }
        for (const parent of parents) refreshExpansion(parent);
    });
}

register("NavigationLink", {
    valueType: "none",

    // Mirrors NavigationLink.swift validateProperties (only `title` here;
    // destinationViewId is a base View property elsewhere).
    validateProperties: (properties, logger) => {
        const validated = { ...properties };
        if (validated.title !== undefined && typeof validated.title !== "string") {
            logger.log(`Invalid type for NavigationLink title: expected String, got ${typeof validated.title}, ignoring`, "warning");
            delete validated.title;
        }
        return validated;
    },

    buildView: (element, properties, ctx) => {
        const node = document.createElement("button");
        node.type = "button";
        node.className = "aui-nav-link";

        const title = typeof properties.title === "string" ? properties.title : "Link";

        // Inline destination (Form 1) wins over destinationViewId (Form 2). The
        // inline view is built by the enclosing NavigationStack, not here — this
        // link only needs its id to address the push.
        const inlineDest = element.destination();
        const target = (inlineDest && inlineDest.id > 0)
            ? inlineDest.id
            : (Number.isInteger(properties.destinationViewId) ? properties.destinationViewId : null);

        const icon = labelIcon(
            selectLabelIcon(properties, "imageName", "NavigationLink", ctx.logger),
            properties, "NavigationLink", ctx.logger,
        );
        if (icon) {
            node.classList.add("aui-nav-link-has-icon");
            node.appendChild(icon);
        }

        const titleSpan = document.createElement("span");
        titleSpan.className = "aui-nav-link-title";
        titleSpan.textContent = title;
        node.appendChild(titleSpan);

        const chevron = document.createElement("span");
        chevron.className = "aui-nav-link-chevron";
        chevron.textContent = "›"; // ›
        node.appendChild(chevron);

        // The push is the link's behavior, so opt out of the generic actionID
        // click handler (a NavigationLink's tap navigates, it does not fire an
        // action) — the same markHandlesAction stance the inputs take.
        markHandlesAction(node);
        disableOutsideNavigation(node);
        node.addEventListener("click", () => {
            if (target === null) {
                ctx.logger.log(`NavigationLink '${title}' has no destinationViewId or id-bearing inline destination`, "warning");
                return;
            }
            node.dispatchEvent(new CustomEvent(NAV_PUSH_EVENT, { detail: target, bubbles: true }));
        });

        // A row in a List or a phone Form, a Button anywhere else (see the header). Its own buttonStyle, or one set on a
        // view around it (ctx.buttonStyle), which "automatic" or an unknown own value keeps, as for a Button; the same for
        // controlSize.
        node.auiLinkTitle = titleSpan;
        node.auiLinkInListRow = inListRow(ctx);
        node.auiLinkInFormRow = ctx.viewInFormRow === true;
        node.auiLinkButtonStyle = ENVIRONMENT_BUTTON_STYLES.has(ctx.buttonStyle) ? ctx.buttonStyle : null;
        node.auiLinkControlSize = LINK_CONTROL_SIZES.has(ctx.controlSize) ? ctx.controlSize : null;
        drawLink(node);
        if (node.auiLinkInFormRow) watchWidth();

        return node;
    },
});
