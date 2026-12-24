// Button.js — Button element.
// Web analog of ActionUI/Views/Button.swift (PoC subset).
//
// Properties: title (String, defaults to ""), role ("destructive" | "cancel"),
// systemImage/assetImage/imageScale. A leading icon resolves through the shared
// glyph seam (selectLabelIcon → SymbolIcon.js), the same path as Image: an SF
// Symbol (`systemImage`) or an explicit Material glyph (`materialName:web`, which
// wins when both are present). With a title the button is icon + title; with an
// empty title it is icon-only. `assetImage` (asset-catalog) is deferred and
// warns-and-skips, mirroring Image's `assetName` and the Android Button.
// Action context carries the button title, matching the Swift implementation.
// `buttonStyle` is a View-level modifier on Apple (applied via applyViewModifiers);
// on web it is styled here pending a ModifierResolver home, so it is not part of
// this element's schema validation. `controlSize` (a View-level modifier too) is read here the same way: a size other
// than regular gives the Button a class, and the theme sizes the Button by it (macOS metrics on a desktop, iOS on a
// phone). Both are environment values: one set on a view around the Button reaches it, unless it sets its own.

import { HOST_ORIGIN } from "../Common/TrustPolicy.js";
import { ENVIRONMENT_BUTTON_STYLES, ENVIRONMENT_CONTROL_SIZES, register } from "../Common/ActionUIRegistry.js";
import { markHandlesAction, registerElementPropertyApplier } from "../Common/ModifierResolver.js";
import { selectLabelIcon, labelIcon } from "../Helpers/SymbolIcon.js";

export const BUTTON_STYLES = new Set([
    "automatic", "bordered", "borderedProminent", "borderless", "plain",
]);

// The control sizes that change a Button; "regular" is the default look.
const BUTTON_CONTROL_SIZES = new Set(["mini", "small", "large", "extraLarge"]);

register("Button", {
    valueType: "none",

    // Mirrors Button.swift validateProperties (warning text included verbatim).
    validateProperties: (properties, logger) => {
        const validated = { ...properties };
        if (validated.title !== undefined && typeof validated.title !== "string") {
            logger.log("Invalid type for Button title: expected String, ignoring", "warning");
            delete validated.title;
        }
        if (validated.systemImage !== undefined && typeof validated.systemImage !== "string") {
            logger.log("Invalid systemImage type", "warning");
            delete validated.systemImage;
        }
        if (validated.assetImage !== undefined && typeof validated.assetImage !== "string") {
            logger.log("Invalid assetImage type (expected String)", "warning");
            delete validated.assetImage;
        }
        if (validated.imageScale !== undefined && typeof validated.imageScale !== "string") {
            logger.log("Invalid imageScale type", "warning");
            delete validated.imageScale;
        }
        if (typeof validated.role === "string") {
            if (!["destructive", "cancel"].includes(validated.role)) {
                logger.log(`Invalid Button role '${validated.role}', ignoring`, "warning");
                delete validated.role;
            }
        } else if (validated.role !== undefined) {
            logger.log("Invalid type for Button role: expected String, ignoring", "warning");
            delete validated.role;
        }
        return validated;
    },

    buildView: (element, properties, ctx) => {
        const node = document.createElement("button");
        // buttonStyle: View-level styling (see header), its own or one set on a view around it (ctx.buttonStyle, the
        // environment value); "automatic" or an unknown own value keeps the one around it, as on Apple. With neither,
        // unknown values fall back to "bordered" silently rather than as a schema warning.
        const ownStyle = properties.buttonStyle;
        const chosen = ENVIRONMENT_BUTTON_STYLES.has(ownStyle) ? ownStyle : (ctx.buttonStyle ?? ownStyle);
        const style = BUTTON_STYLES.has(chosen) ? chosen : "bordered";
        node.className = `aui-button aui-button-${style}`;
        // With no style (or an unknown one) a Button is bordered on macOS but drawn as its title alone on iOS, as an
        // automatic one is; the phone rules tell it from an explicitly bordered one by this class.
        if (!BUTTON_STYLES.has(chosen)) node.classList.add("aui-button-default");
        if (properties.role === "destructive") node.classList.add("aui-button-destructive");
        // The control size, its own or one set on a view around it (ctx.controlSize); an unknown own one keeps that.
        const size = ENVIRONMENT_CONTROL_SIZES.has(properties.controlSize) ? properties.controlSize : ctx.controlSize;
        if (BUTTON_CONTROL_SIZES.has(size)) node.classList.add(`aui-control-${size}`);

        // Leading icon (systemImage / materialName:web; assetImage warns-and-skips)
        // through the shared glyph seam — the same path as Image.
        let title = "";
        let label = null;
        let icon = null;
        const setIcon = (source) => {
            icon?.remove();
            icon = labelIcon(source, properties, "Button", ctx.logger);
            node.classList.toggle("aui-button-has-icon", icon !== null);
            if (icon) node.insertBefore(icon, label);
        };
        setIcon(selectLabelIcon(properties, "assetImage", "Button", ctx.logger));
        node.auiSetIcon = setIcon;
        const setTitle = (text) => {
            title = text;
            if (!label && title) {
                label = document.createElement("span");
                label.className = "aui-button-title";
                node.appendChild(label);
            }
            if (label) label.textContent = title;
            if (label && !title) {
                label.remove(); // icon-only: no empty label beside the icon
                label = null;
            }
        };
        setTitle(properties.title ?? "");
        node.auiSetTitle = setTitle;

        if (typeof properties.actionID === "string") {
            markHandlesAction(node);
            // Inside a template row, dispatch with the owning container's id as
            // viewID and the row index as viewPartID — the Swift/Android template
            // action convention (no context; the host reads the row via the rows
            // API). Otherwise the button dispatches as itself, carrying its title.
            const templateContext = ctx.templateContext;
            node.addEventListener("click", () => {
                if (templateContext) {
                    ctx.model.dispatchAction(properties.actionID, templateContext.parentID, templateContext.rowIndex, null, ctx.origin ?? HOST_ORIGIN);
                } else {
                    ctx.model.dispatchAction(properties.actionID, element.id, 0, { title }, ctx.origin ?? HOST_ORIGIN);
                }
            });
        }
        return node;
    },
});

// setElementProperty "title": a Button's title changes at run time, as on Apple and Android.
registerElementPropertyApplier("title", (node, value, logger) => {
    if (!node.auiSetTitle) {
        logger.log("setElementProperty 'title' is supported only for a Button on web; ignored", "warning");
        return;
    }
    node.auiSetTitle(typeof value === "string" ? value : "");
});

// setElementProperty "systemImage": so does its symbol (play and pause); no name takes it away.
registerElementPropertyApplier("systemImage", (node, value, logger) => {
    if (!node.auiSetIcon) {
        logger.log("setElementProperty 'systemImage' is supported only for a Button on web; ignored", "warning");
        return;
    }
    node.auiSetIcon(typeof value === "string" && value ? { kind: "system", name: value } : null);
});
