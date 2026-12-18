// ProgressView.js — ProgressView element.
// Web analog of ActionUI/Views/ProgressView.swift (and ActionUIAndroid Views/ProgressView.kt).
//
// A progress indicator, rendered as a native <progress>. It is **determinate**
// (a filled bar) when a valid value is supplied and value <= total, otherwise
// **indeterminate** (the browser's animated bar — the web counterpart of the
// SwiftUI/Material spinner; on a phone the iOS spinner, see buildView). valueType is "double": a host reads/writes the
// progress with get/setDouble(id); setting the value to null reverts to
// indeterminate, as a negative states["progress"] does on Apple.
//
// Properties (mirroring ProgressView.swift):
//   value    current progress, 0.0…total (Double). Omit (or supply an invalid /
//            out-of-range value) for an indeterminate indicator.
//   total    maximum (positive Double); defaults to 1.0 when value is present.
//   title    optional label shown above the indicator.
//   progressViewStyle  "automatic" | "linear" | "circular". The web has only one
//            native indicator, <progress>, and it is LINEAR in both the
//            determinate and the indeterminate state - so this port already
//            renders what "linear" asks for and the property is accepted here
//            for portability. "circular" has no native analog and is not ported:
//            it warns and stays linear, the same warn-and-fall-back the Picker
//            and Toggle ports use for a style a platform cannot honor. On a phone
//            the automatic and circular styles with no value are the iOS spinner,
//            so there it does not warn; with a value it is the bar.
//   actionID dispatched on tap/click (like Button), with no context.

import { HOST_ORIGIN } from "../Common/TrustPolicy.js";
import { register } from "../Common/ActionUIRegistry.js";
import { markHandlesAction } from "../Common/ModifierResolver.js";
import { isCompactWidth } from "../Helpers/Modality.js";

register("ProgressView", {
    valueType: "double",

    // Mirrors ProgressView.swift validateProperties (warning text included verbatim).
    validateProperties: (properties, logger) => {
        const validated = { ...properties };

        // value: a non-negative number, else dropped (⇒ indeterminate).
        if (validated.value !== undefined && !(typeof validated.value === "number" && validated.value >= 0.0)) {
            logger.log("ProgressView value must be a non-negative Double; defaulting to nil", "warning");
            delete validated.value;
        }

        // total: a positive number, else dropped.
        if (validated.total !== undefined && !(typeof validated.total === "number" && validated.total > 0.0)) {
            logger.log("ProgressView total must be a positive Double; defaulting to nil", "warning");
            delete validated.total;
        }

        // title: must be a String, else dropped.
        if (validated.title !== undefined && typeof validated.title !== "string") {
            logger.log("ProgressView title must be a String; defaulting to nil", "warning");
            delete validated.title;
        }

        // progressViewStyle: one of the three names, else dropped.
        if (validated.progressViewStyle !== undefined) {
            const validStyles = ["automatic", "linear", "circular"];
            if (typeof validated.progressViewStyle !== "string") {
                logger.log("ProgressView progressViewStyle must be a String; defaulting to nil", "warning");
                delete validated.progressViewStyle;
            } else if (!validStyles.includes(validated.progressViewStyle)) {
                logger.log(`ProgressView progressViewStyle '${validated.progressViewStyle}' must be one of ${validStyles}; defaulting to nil`, "warning");
                delete validated.progressViewStyle;
            }
        }

        return validated;
    },

    // Seeds the determinate value; absent ⇒ undefined ⇒ no seed (indeterminate).
    initialValue: (element, properties) => properties.value,

    buildView: (element, properties, ctx) => {
        // total defaults to 1.0 when a value is present — the documented behavior,
        // matching the Android port. (Apple's buildView has a latent quirk, noted
        // by its own TODO, where an absent total falls through to indeterminate;
        // we follow the documented/Android semantics.)
        const total = properties.total ?? 1.0;
        let current = (typeof properties.value === "number") ? properties.value : null;

        const isDeterminate = (value) => value !== null && Number.isFinite(value) && value >= 0 && value <= total;

        // <progress> is linear in both states, so "linear" and "automatic" are
        // already what this builds. "circular" has no native analog on the web;
        // warn and stay linear rather than silently rendering something the JSON
        // did not ask for. The style is recorded on the element either way, as
        // Picker does with data-aui-picker-style, so a stylesheet can hook it.
        const style = properties.progressViewStyle;
        if (style === "circular" && !isCompactWidth()) {
            ctx.logger.log("ProgressView progressViewStyle 'circular' is not ported on the web; using the linear indicator", "warning");
        }

        const bar = document.createElement("progress");
        bar.className = "aui-progress-bar";
        if (typeof style === "string") {
            bar.dataset.auiProgressViewStyle = style;
        }
        bar.max = total;
        // A <progress> with no value attribute renders as indeterminate; setting
        // .value makes it determinate.
        const renderValue = () => {
            if (isDeterminate(current)) {
                bar.value = current;
            } else {
                current = null;
                bar.removeAttribute("value");
            }
        };

        // On a phone an indeterminate ProgressView of the automatic or circular style is the iOS spinner, its title
        // below it in the secondary color (iOS 27.2, the ProgressView demo). The spinner is built beside the bar and
        // shown while the value is indeterminate, so a value set later shows the bar; the bar stays for assistive
        // technology, hidden from view. It is chosen when the view is built; a later change of the size class leaves it.
        const spinner = isCompactWidth() && style !== "linear" ? makeSpinner() : null;
        // The circular style is the spinner on a phone whatever its value, as iOS 27.2 draws it (the
        // ProgressView.progressViewStyle demo: "circular, determinate" spins); the bar keeps the value for assistive
        // technology.
        const alwaysSpins = spinner !== null && style === "circular";
        let root = bar;
        const markState = () => root.classList.toggle("aui-progress-indeterminate", alwaysSpins || !isDeterminate(current));
        renderValue();

        // A title wraps the bar in a column, matching ProgressView(title, …) and
        // the Android Column; otherwise the bare bar is the root. Hidden labels
        // (labelsHidden) leave the title as the bar's accessible name only, the bar the
        // size of an untitled one, as in SwiftUI (measured on macOS 27 and iOS 27). A spinner wraps the bar too.
        if (properties.title && ctx.labelsHidden) {
            bar.setAttribute("aria-label", properties.title);
        }
        if ((properties.title && !ctx.labelsHidden) || spinner) {
            root = document.createElement("div");
            root.className = "aui-progress";
            if (spinner) {
                root.classList.add("aui-progress-spinning");
                root.append(spinner);
            }
            if (properties.title && !ctx.labelsHidden) {
                const label = document.createElement("span");
                label.className = "aui-progress-title";
                label.textContent = properties.title;
                root.append(label);
            }
            root.append(bar);
        }
        if (spinner) markState();

        // actionID fires on tap/click, like Button (no context), on the root.
        if (typeof properties.actionID === "string") {
            markHandlesAction(root);
            root.addEventListener("click", () => {
                ctx.model.dispatchAction(properties.actionID, element.id, 0, null, ctx.origin ?? HOST_ORIGIN);
            });
        }

        if (element.id > 0) {
            ctx.model.bind(element.id, {
                // null when indeterminate (the host can branch on it); a number
                // otherwise.
                getValue: () => (isDeterminate(current) ? current : null),
                setValue: (value) => {
                    // A valid number ⇒ determinate; null/invalid ⇒ indeterminate
                    // (the web analog of a negative states["progress"] on Apple).
                    const n = Number(value);
                    current = (value !== null && value !== undefined && Number.isFinite(n)) ? n : null;
                    renderValue();
                    if (spinner) markState();
                },
            });
        }
        return root;
    },
});

// The iOS activity indicator: 8 rounded spokes around the center, each a span the stylesheet places and shades.
function makeSpinner() {
    const spinner = document.createElement("span");
    spinner.className = "aui-progress-spinner";
    spinner.setAttribute("aria-hidden", "true");
    for (let index = 0; index < 8; index++) spinner.append(document.createElement("span"));
    return spinner;
}
