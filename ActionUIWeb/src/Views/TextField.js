// TextField.js — TextField element.
// Web analog of ActionUI/Views/TextField.swift (PoC subset).
//
// Properties: title (String label), text (String initial value),
// prompt (String placeholder), actionID (fires on Enter and on focus loss,
// matching the documented macOS commit behavior), valueChangeActionID
// (fires on every value change, user or programmatic), textContentType (the Apple
// UITextContentType raw value; on the web it drives the HTML autocomplete token and
// the soft-keyboard inputmode through the shared TextContentType map).
// Not yet implemented on web (validation deferred, not ported): axis/lineLimit
// (multi-line), numeric format modes (format/fractionLength/currencyCode/value).
// Observable value: the field string.

import { HOST_ORIGIN } from "../Common/TrustPolicy.js";
import { register } from "../Common/ActionUIRegistry.js";
import { markHandlesAction } from "../Common/ModifierResolver.js";
import { applyTextContentType } from "../Helpers/TextContentType.js";
import { isCompactWidth } from "../Helpers/Modality.js";

register("TextField", {
    valueType: "string",

    // Mirrors the implemented subset of TextField.swift validateProperties
    // (title/text/prompt; warning text included verbatim). Validation for the
    // not-yet-implemented numeric/multi-line properties is deferred.
    validateProperties: (properties, logger) => {
        const validated = { ...properties };
        if (validated.title !== undefined && typeof validated.title !== "string") {
            logger.log("TextField title must be a String; defaulting to empty string", "warning");
            delete validated.title;
        }
        if (validated.prompt !== undefined && typeof validated.prompt !== "string") {
            logger.log("TextField prompt must be a String; defaulting to nil", "warning");
            delete validated.prompt;
        }
        if (validated.text !== undefined && typeof validated.text !== "string") {
            logger.log("TextField text must be a String; ignoring", "warning");
            delete validated.text;
        }
        // Mirrors TextField.swift: only a type check (any String passes; an unknown
        // value is a harmless no-op when mapped, as on iOS).
        if (validated.textContentType !== undefined && typeof validated.textContentType !== "string") {
            logger.log("TextField textContentType must be a String; defaulting to nil", "warning");
            delete validated.textContentType;
        }
        return validated;
    },

    initialValue: (element, properties) => properties.text ?? "",

    buildView: (element, properties, ctx) => {
        const input = document.createElement("input");
        input.type = "text";
        input.className = "aui-textfield";
        input.value = properties.text ?? "";
        if (properties.prompt) input.placeholder = properties.prompt;
        applyTextContentType(input, properties.textContentType); // autofill + soft-keyboard hints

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
