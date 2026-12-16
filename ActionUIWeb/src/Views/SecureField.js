// SecureField.js — SecureField element.
// Web analog of ActionUI/Views/SecureField.swift (and ActionUIAndroid Views/SecureField.kt).
//
// A masked text entry, rendered as an <input type="password">. It mirrors
// TextField but hides the typed characters; valueType is "string", so the host
// reads/writes the entry with get/setString(id).
//
// Properties (mirroring SecureField.swift):
//   title            String label, shown (Form-style) to the left when present.
//   text             initial String value (defaults to "").
//   prompt           placeholder shown inside the field when empty.
//   textContentType  one of "password" | "newPassword" | "oneTimeCode"; maps to
//                    the HTML autocomplete hint (the web analog of the Apple
//                    UITextContentType, which is ignored on macOS).
//   actionID         dispatched on submit (Enter) and on focus loss (blur after
//                    an edit), matching the documented macOS commit behavior.
//   valueChangeActionID  dispatched on every change (user or programmatic),
//                    matching TextField and the Apple binding setter.

import { HOST_ORIGIN } from "../Common/TrustPolicy.js";
import { register } from "../Common/ActionUIRegistry.js";
import { markHandlesAction } from "../Common/ModifierResolver.js";
import { AUTOCOMPLETE } from "../Helpers/TextContentType.js";
import { isCompactWidth } from "../Helpers/Modality.js";

// SecureField accepts only the masked-entry content types; their autocomplete
// tokens come from the shared TextContentType map (a subset of its full table).
const SECURE_CONTENT_TYPES = ["password", "newPassword", "oneTimeCode"];

register("SecureField", {
    valueType: "string",

    // Mirrors SecureField.swift validateProperties (warning text included verbatim).
    validateProperties: (properties, logger) => {
        const validated = { ...properties };

        if (validated.text !== undefined && typeof validated.text !== "string") {
            logger.log("SecureField text must be a String; ignoring", "warning");
            delete validated.text;
        }
        if (validated.title !== undefined && typeof validated.title !== "string") {
            logger.log("SecureField title must be a String; defaulting to empty string", "warning");
            delete validated.title;
        }
        if (validated.prompt !== undefined && typeof validated.prompt !== "string") {
            logger.log("SecureField prompt must be a String; defaulting to nil", "warning");
            delete validated.prompt;
        }
        // textContentType: only the secure set is allowed, else dropped.
        if (typeof validated.textContentType === "string"
            && SECURE_CONTENT_TYPES.includes(validated.textContentType)) {
            // keep as-is
        } else if (validated.textContentType !== undefined) {
            logger.log("SecureField textContentType must be 'password', 'newPassword', or 'oneTimeCode'; defaulting to nil", "warning");
            delete validated.textContentType;
        }

        return validated;
    },

    initialValue: (element, properties) => properties.text ?? "",

    buildView: (element, properties, ctx) => {
        const input = document.createElement("input");
        input.type = "password";
        input.className = "aui-securefield";
        input.value = properties.text ?? "";
        if (properties.prompt) input.placeholder = properties.prompt;
        if (typeof properties.textContentType === "string") {
            input.autocomplete = AUTOCOMPLETE[properties.textContentType];
        }

        const dispatchValueChange = () => {
            if (typeof properties.valueChangeActionID === "string") {
                ctx.model.dispatchAction(properties.valueChangeActionID, element.id, 0, null, ctx.origin ?? HOST_ORIGIN);
            }
        };
        const dispatchCommit = () => {
            if (typeof properties.actionID === "string") {
                ctx.model.dispatchAction(properties.actionID, element.id, 0, null, ctx.origin ?? HOST_ORIGIN);
            }
        };

        markHandlesAction(input);
        input.addEventListener("input", dispatchValueChange);
        input.addEventListener("change", dispatchCommit); // fires on blur after edit
        input.addEventListener("keydown", (event) => {
            if (event.key === "Enter") dispatchCommit();
        });

        if (element.id > 0) {
            ctx.model.bind(element.id, {
                getValue: () => input.value,
                setValue: (value) => {
                    input.value = String(value);
                    dispatchValueChange(); // programmatic changes also notify
                },
            });
        }

        // The title is a leading label only inside a Form (at any depth), as on macOS. In a Form row the label is kept
        // when empty: it still makes the Form's label column (ModifierResolver.placeFormRows). Outside a Form the title
        // shows nowhere: it is the accessible name, and the placeholder when there is no prompt. In a Form, hidden labels
        // (labelsHidden) leave the title as the accessible name only. On a phone a Form shows no title either, as on
        // iOS 27.2 (the Form demo): the field fills the row and shows its prompt, or its title when there is none. It is
        // chosen when the field is built; a later change of the size class leaves it as it is.
        const phone = isCompactWidth();
        const titleShown = ctx.inForm && !ctx.labelsHidden && !phone;
        if (!titleShown) {
            if (properties.title) input.setAttribute("aria-label", properties.title);
            if ((!ctx.inForm || phone) && !properties.prompt && properties.title) input.placeholder = properties.title;
            // A row of a phone Form draws its separator after itself, which an input cannot (it has no ::after), so a
            // field that is such a row keeps its box, with an empty label (hidden).
            if (!(phone && ctx.inForm && ctx.viewInFormRow)) return input;
        }
        if (properties.title || ctx.viewInFormRow) {
            const wrapper = document.createElement("label");
            wrapper.className = "aui-labeled-field";
            const label = document.createElement("span");
            label.className = "aui-field-label";
            label.textContent = titleShown ? properties.title : "";
            wrapper.append(label, input);
            return wrapper;
        }
        return input;
    },
});
