// DisclosureGroup.js — DisclosureGroup element.
// Web analog of ActionUI/Views/DisclosureGroup.swift (and ActionUIAndroid
// Views/DisclosureGroup.kt).
//
// An expand/collapse container with a clickable title header, rendered as the
// native <details>/<summary> pair. The expanded flag is **observable state**
// (not a value): it lives under the "isExpanded" key and is read/driven through
// the state side of the bridge (win.getState / win.setState) — this is the
// first web element to use it, as DisclosureGroup was on Android. One visual
// divergence on a desktop width: the native disclosure marker leads the title,
// whereas SwiftUI's chevron trails it (on a phone theme.css draws iOS's trailing
// chevron, and in a Form each child is a row of its own).
//
// Properties: title (String header label, defaults to ""), isExpanded (Boolean
// initial state, defaults to false), valueChangeActionID (dispatched on each
// user expand/collapse; programmatic setState changes are silent, as on Apple
// where only the user-interaction binding setter dispatches).

import { HOST_ORIGIN } from "../Common/TrustPolicy.js";
import { register } from "../Common/ActionUIRegistry.js";
import { COLUMN_ALIGN, StackAxis } from "../Common/StackAxis.js";
import { markExpansion } from "../Common/ModifierResolver.js";
import { templateRows } from "../Helpers/TemplateHelper.js";

register("DisclosureGroup", {
    valueType: "none",

    // Mirrors DisclosureGroup.swift validateProperties (warning text included verbatim).
    validateProperties: (properties, logger) => {
        const validated = { ...properties };
        if (validated.title !== undefined && typeof validated.title !== "string") {
            logger.log("DisclosureGroup 'title' must be String; setting to nil", "warning");
            delete validated.title;
        }
        if (validated.isExpanded !== undefined && typeof validated.isExpanded !== "boolean") {
            logger.log("DisclosureGroup 'isExpanded' must be Bool; setting to nil", "warning");
            delete validated.isExpanded;
        }
        return validated;
    },

    // Seeds states["isExpanded"], mirroring the Apple/Android initialStates, and the rows of the `template` mode.
    initialStates: (element, properties) => ({ isExpanded: properties.isExpanded ?? false, content: [] }),

    buildView: (element, properties, ctx) => {
        const details = document.createElement("details");
        details.className = "aui-disclosure";
        details.open = properties.isExpanded ?? false;

        const summary = document.createElement("summary");
        summary.className = "aui-disclosure-title";
        summary.textContent = properties.title ?? "";
        details.appendChild(summary);

        const content = document.createElement("div");
        // Default spacing as a VStack's (theme.css): 8 apart, a Spacer adding nothing (measured on macOS and iOS,
        // disclosure-vstack-spacer).
        content.className = "aui-stack aui-vstack aui-default-spacing aui-disclosure-content";
        content.dataset.auiAxis = StackAxis.Vertical;
        // A `template` takes precedence over static children; its rows are in a leading column of their own, 0 apart, as
        // in DisclosureGroup+SwiftUI.swift.
        const template = element.template();
        let rowsBinding = null;
        if (template) {
            const column = document.createElement("div");
            column.className = "aui-stack aui-vstack";
            column.dataset.auiAxis = StackAxis.Vertical;
            column.style.gap = "0px";
            column.style.alignItems = COLUMN_ALIGN.leading;
            content.appendChild(column);
            markExpansion(column); // fills the width when a row does
            rowsBinding = templateRows(column, element, template, ctx);
        } else {
            for (const child of element.children()) {
                content.appendChild(ctx.build(child));
            }
        }
        details.appendChild(content);

        // knownOpen tracks every change this code made (initial + setState), so
        // the toggle handler — which also fires, async, for those programmatic
        // .open writes — dispatches only for user expand/collapse.
        let knownOpen = details.open;
        details.addEventListener("toggle", () => {
            if (details.open === knownOpen) return; // programmatic; already recorded
            knownOpen = details.open;
            if (typeof properties.valueChangeActionID === "string") {
                ctx.model.dispatchAction(properties.valueChangeActionID, element.id, 0, null, ctx.origin ?? HOST_ORIGIN);
            }
        });

        if (element.id > 0) {
            ctx.model.bindState(element.id, {
                getState: (key) => (key === "isExpanded" ? details.open : rowsBinding?.getState(key)),
                setState: (key, value) => {
                    if (key !== "isExpanded") { // unowned keys stay in the fallback map
                        rowsBinding?.setState(key, value);
                        return;
                    }
                    knownOpen = Boolean(value);
                    details.open = knownOpen;
                },
                setCell: rowsBinding?.setCell,
            });
        }
        return details;
    },
});
