// Toggle.js — Toggle element.
// Web analog of ActionUI/Views/Toggle.swift (PoC subset).
//
// Properties: isOn (Boolean, defaults to false), title (String, defaults to
// "Toggle"), style ("switch" | "checkbox"; "button" style is out of PoC scope). With no style a Toggle takes the
// platform's default, as ActionUI's SwiftUI Toggle does: a checkbox on a desktop width, as on macOS (measured on
// macOS 27: 39 x 16 for "On", as the web's checkbox), and a switch on a compact width, as on iOS. The checkbox style
// is macOS only: elsewhere ActionUI applies no style for it (Toggle.swift), so iOS draws a switch, and here it follows
// the width as a Toggle with no style does.
// actionID fires on user change; valueChangeActionID on any change.
// Observable value: Boolean on/off state.
//
// In a data-driven template the row data is the source of truth (see
// Helpers/TemplateHelper.js): isOn is read from the row, and when it is exactly one
// column reference a user toggle writes "true" or "false" into that cell of the
// container's rows, then fires actionID with viewID = the container's id,
// viewPartID = the row index and context = the new Boolean (the Swift / Android
// convention; outside a template the context stays { isOn }). Any other isOn in a
// template is display-only. A rows change made by the host fires nothing.

import { HOST_ORIGIN } from "../Common/TrustPolicy.js";
import { register } from "../Common/ActionUIRegistry.js";
import { markHandlesAction, refreshExpansion } from "../Common/ModifierResolver.js";
import { isCompactWidth, onCompactWidthChange } from "../Helpers/Modality.js";
import { IS_ON_COLUMN_KEY, rowBoolText, warnOnce } from "../Helpers/TemplateHelper.js";

// The drawn style of a Toggle with no style of its own (aui-toggle-default): it follows the width, so a window moved
// across the compact width redraws them all.
function defaultStyle() {
    return isCompactWidth() ? "switch" : "checkbox";
}
function setDrawnStyle(wrapper, style) {
    wrapper.classList.toggle("aui-toggle-switch", style === "switch");
    wrapper.classList.toggle("aui-toggle-checkbox", style === "checkbox");
}
// On a phone a switch with a title fills the width, its title at the leading edge and the switch at the trailing one, as
// iOS draws a Toggle (theme.css); with its labels hidden it is the switch's size, and on a desktop it hugs. Returns
// whether that changed.
function fillWidth(wrapper) {
    const titled = !wrapper.classList.contains("aui-toggle-labels-hidden")
        && [...wrapper.children].some((child) => child.classList?.contains("aui-toggle-title"));
    const fills = isCompactWidth() && wrapper.classList.contains("aui-toggle-switch") && titled;
    const changed = wrapper.classList.contains("aui-expands-w") !== fills;
    wrapper.classList.toggle("aui-expands-w", fills);
    return changed;
}
let watchingWidth = false;
function watchWidth() {
    if (watchingWidth) return;
    watchingWidth = true;
    onCompactWidthChange(() => {
        const style = defaultStyle();
        const refresh = new Set();
        for (const wrapper of document.querySelectorAll?.(".aui-toggle") ?? []) {
            const byDefault = wrapper.classList.contains("aui-toggle-default");
            if (byDefault) setDrawnStyle(wrapper, style);
            // A desktop Form's rows depend on the style (a switch's title in the label column, a checkbox's gaps), and a
            // stack's shares on whether the Toggle fills.
            const container = fillWidth(wrapper) ? wrapper.parentNode : (byDefault ? wrapper.closest?.(".aui-form") : null);
            if (container) refresh.add(container);
        }
        for (const container of refresh) refreshExpansion(container);
    });
}

register("Toggle", {
    valueType: "boolean",

    // Mirrors Toggle.swift validateProperties (warning text included verbatim).
    // Valid styles follow the macOS set ("switch", "button", "checkbox"); the
    // "button" style is substituted at build time (see buildView).
    validateProperties: (properties, logger) => {
        const validated = { ...properties };
        if (validated.isOn !== undefined && typeof validated.isOn !== "boolean") {
            logger.log("Toggle isOn must be a Bool; ignoring", "warning");
            delete validated.isOn;
        }
        const validStyles = ["switch", "button", "checkbox"];
        if (typeof validated.style === "string" && !validStyles.includes(validated.style)) {
            logger.log(`Toggle style '${validated.style}' invalid; falling back to default`, "warning");
            delete validated.style;
        }
        return validated;
    },

    initialValue: (element, properties) => properties.isOn ?? false,

    buildView: (element, properties, ctx) => {
        const byDefault = properties.style === undefined || properties.style === "checkbox";
        let style = byDefault ? defaultStyle() : properties.style;
        if (style === "button") {
            // Web has no button-style toggle yet; render as a switch.
            ctx.logger.log("Toggle style 'button' is not yet supported on web; using 'switch'", "warning");
            style = "switch";
        }
        const wrapper = document.createElement("label");
        wrapper.className = `aui-toggle aui-toggle-${style}`;
        if (byDefault) wrapper.classList.add("aui-toggle-default");

        const input = document.createElement("input");
        input.type = "checkbox";
        input.checked = properties.isOn ?? false;

        const visual = document.createElement("span");
        visual.className = "aui-toggle-visual";

        const title = document.createElement("span");
        title.className = "aui-toggle-title";
        title.textContent = properties.title ?? "Toggle";

        // SwiftUI switch toggles put the label before the control;
        // checkboxes put the box first (a default Toggle is built in the checkbox order, and theme.css moves its title
        // first when it is drawn as a switch). Hidden labels (labelsHidden, here or on a view
        // around it) leave the title as the control's accessible name only, as in SwiftUI.
        // In a toolbar the title stays: iOS 27.2 draws a bar Toggle as a button with its title even with labels hidden
        // (Nav.toggleRvProbe). It is marked, and theme.css shows it only in a phone bar, where the Toggle is drawn that way.
        if (ctx.labelsHidden && ctx.toolbarItem === element) {
            input.setAttribute("aria-label", title.textContent);
            title.setAttribute("aria-hidden", "true");
            wrapper.classList.add("aui-toggle-labels-hidden");
            wrapper.append(input, visual, title);
        } else if (ctx.labelsHidden) {
            input.setAttribute("aria-label", title.textContent);
            wrapper.append(input, visual);
        } else if (style === "switch" && !byDefault) wrapper.append(title, input, visual);
        else wrapper.append(input, visual, title);
        fillWidth(wrapper);
        watchWidth();

        const dispatchValueChange = () => {
            if (typeof properties.valueChangeActionID === "string") {
                ctx.model.dispatchAction(properties.valueChangeActionID, element.id, 0, null, ctx.origin ?? HOST_ORIGIN);
            }
        };

        markHandlesAction(wrapper);
        const templateContext = ctx.templateContext;
        if (templateContext) {
            // A key on the control is the control's own, not a row selection.
            wrapper.addEventListener("keydown", (event) => event.stopPropagation());
            const column = properties[IS_ON_COLUMN_KEY];
            if (!Number.isInteger(column)) {
                warnOnce("Toggle isOn in a template must be a single column reference such as \"$1\" to keep its state; this Toggle is display-only", ctx.logger);
            }
            input.addEventListener("change", () => {
                const { parentID, rowIndex } = templateContext;
                if (!Number.isInteger(column)
                    || !ctx.model.writeRowCell(parentID, rowIndex, column, rowBoolText(input.checked))) {
                    input.checked = !input.checked; // display-only, or the row is gone
                    return;
                }
                if (typeof properties.actionID === "string") {
                    ctx.model.dispatchAction(properties.actionID, parentID, rowIndex, input.checked, ctx.origin ?? HOST_ORIGIN);
                }
            });
            return wrapper;
        }
        input.addEventListener("change", () => {
            dispatchValueChange();
            if (typeof properties.actionID === "string") {
                ctx.model.dispatchAction(properties.actionID, element.id, 0, {
                    isOn: input.checked,
                }, ctx.origin ?? HOST_ORIGIN);
            }
        });

        if (element.id > 0) {
            ctx.model.bind(element.id, {
                getValue: () => input.checked,
                setValue: (value) => {
                    input.checked = Boolean(value);
                    dispatchValueChange();
                },
            });
        }
        return wrapper;
    },
});
