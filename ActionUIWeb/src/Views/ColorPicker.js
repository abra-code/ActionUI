// ColorPicker.js — ColorPicker element.
// Web analog of ActionUI/Core/Elements/ColorPicker.swift (and ActionUIAndroid Views/ColorPicker.kt).
//
// A color well, rendered as a native <input type="color">. Apple's valueType is
// ColorSpec; the web has no color token, so valueType is "string" and the value is a
// "#rrggbb" hex (the native input's own format). A host reads/writes it with
// get/setString(id).
//
// Properties (mirroring ColorPicker.swift):
//   title          leading label; defaults to empty.
//   selectedColor  initial color (hex "#rgb"/"#rrggbb", or a CSS/named color
//                  resolved to hex via a canvas when available); defaults to clear:
//                  the well draws clear, while the value is the native control's
//                  #000000 (the web input has no clear color).
//   actionID       dispatched on user color change (the native `input`);
//                  programmatic setString is silent (the Apple binding setter only
//                  fires on UI interaction).

import { HOST_ORIGIN } from "../Common/TrustPolicy.js";
import { register } from "../Common/ActionUIRegistry.js";
import { markHandlesAction, refreshExpansion } from "../Common/ModifierResolver.js";
import { isCompactWidth, onCompactWidthChange } from "../Helpers/Modality.js";

// A titled ColorPicker fills the width on a phone, its title at the leading edge and the round well at the trailing
// edge, as iOS 27.2 draws it (the ColorPicker demo); on the desktop it hugs, as on macOS. It follows a change of the
// size class, as a Stepper and a DatePicker do.
function fillWidth(wrapper) {
    const fills = isCompactWidth();
    const changed = wrapper.classList.contains("aui-expands-w") !== fills;
    wrapper.classList.toggle("aui-expands-w", fills);
    return changed;
}
let watchingWidth = false;
function watchWidth() {
    if (watchingWidth) return;
    watchingWidth = true;
    onCompactWidthChange(() => {
        const parents = new Set();
        for (const wrapper of document.querySelectorAll?.(".aui-colorpicker-field") ?? []) {
            if (fillWidth(wrapper) && wrapper.parentNode) parents.add(wrapper.parentNode);
        }
        for (const parent of parents) refreshExpansion(parent);
    });
}

register("ColorPicker", {
    valueType: "string",

    // Mirrors ColorPicker.swift validateProperties (the dynamic Swift type name in
    // each message is replaced by the JS typeof).
    validateProperties: (properties, logger) => {
        const validated = { ...properties };

        if (validated.title !== undefined && typeof validated.title !== "string") {
            logger.log(`Invalid type for ColorPicker title: expected String, got ${typeof validated.title}, ignoring`, "warning");
            delete validated.title;
        }
        if (validated.selectedColor !== undefined && typeof validated.selectedColor !== "string") {
            logger.log(`Invalid type for ColorPicker selectedColor: expected String, got ${typeof validated.selectedColor}, ignoring`, "warning");
            delete validated.selectedColor;
        }
        if (validated.actionID !== undefined && typeof validated.actionID !== "string") {
            logger.log(`Invalid type for ColorPicker actionID: expected String, got ${typeof validated.actionID}, ignoring`, "warning");
            delete validated.actionID;
        }

        return validated;
    },

    // Seeds the resolved hex when selectedColor is given; absent/unresolvable ⇒
    // undefined (no seed), and the native control shows its default #000000.
    initialValue: (element, properties) => toHexColor(properties.selectedColor) || undefined,

    buildView: (element, properties, ctx) => {
        const title = properties.title ?? "";
        const initial = toHexColor(properties.selectedColor);

        const input = document.createElement("input");
        input.type = "color";
        input.className = "aui-colorpicker";
        if (initial) input.value = initial;
        // With no color the well draws clear, as SwiftUI does (theme.css), until a color is picked or set.
        else input.classList.add("aui-colorpicker-clear");

        const dispatchChange = () => {
            input.classList.remove("aui-colorpicker-clear");
            if (typeof properties.actionID === "string") {
                ctx.model.dispatchAction(properties.actionID, element.id, 0, null, ctx.origin ?? HOST_ORIGIN);
            }
        };

        markHandlesAction(input);
        // `input` fires live as the color changes (the Apple binding setter).
        input.addEventListener("input", dispatchChange);

        if (element.id > 0) {
            ctx.model.bind(element.id, {
                getValue: () => input.value,
                setValue: (value) => { // programmatic: silent
                    const hex = toHexColor(value);
                    if (hex) {
                        input.value = hex;
                        input.classList.remove("aui-colorpicker-clear");
                    }
                },
            });
        }

        // Leading label, shown only when a title is present (default is empty),
        // reusing the shared labeled-field layout.
        // In a Form row the label is kept when empty: on macOS it still makes the Form's label column
        // (ModifierResolver.placeFormRows). Hidden labels (labelsHidden) leave the title as the accessible name only.
        if (ctx.labelsHidden) {
            if (title) input.setAttribute("aria-label", title);
            return input;
        }
        if (title || ctx.viewInFormRow) {
            const wrapper = document.createElement("label");
            wrapper.className = "aui-labeled-field";
            const label = document.createElement("span");
            label.className = "aui-field-label";
            label.textContent = title;
            wrapper.append(label, input);
            if (title) {
                wrapper.classList.add("aui-colorpicker-field");
                fillWidth(wrapper);
                watchWidth();
            }
            return wrapper;
        }
        return input;
    },
});

// Normalizes a CSS color string to the <input type="color"> format "#rrggbb".
// Handles #rgb / #rrggbb directly; for named/other CSS colors it uses a canvas to
// resolve (browser only) and returns "" when unavailable or unresolvable.
function toHexColor(value) {
    if (typeof value !== "string") return "";
    const v = value.trim();
    if (/^#[0-9a-f]{6}$/i.test(v)) return v.toLowerCase();
    if (/^#[0-9a-f]{3}$/i.test(v)) {
        return "#" + v.slice(1).split("").map((c) => c + c).join("").toLowerCase();
    }
    if (v === "") return "";
    if (typeof document !== "undefined" && typeof document.createElement === "function") {
        try {
            const context = document.createElement("canvas").getContext?.("2d");
            if (context) {
                context.fillStyle = "#000000";
                context.fillStyle = v; // the canvas normalizes any valid CSS color
                if (/^#[0-9a-f]{6}$/i.test(context.fillStyle)) return context.fillStyle.toLowerCase();
            }
        } catch {
            /* fall through to "" */
        }
    }
    return "";
}
