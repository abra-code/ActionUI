// TextField.js — TextField element.
// Web analog of ActionUI/Views/TextField.swift (PoC subset).
//
// Properties: title (String label), text (String initial value),
// prompt (String placeholder), actionID (fires on Enter and on focus loss,
// matching the documented macOS commit behavior), valueChangeActionID
// (fires on every value change, user or programmatic), textContentType (the Apple
// UITextContentType raw value; on the web it drives the HTML autocomplete token and
// the soft-keyboard inputmode through the shared TextContentType map).
// axis "vertical" makes a multi-line field (a <textarea>) that grows with its text, and lineLimit sets the lines
// it shows: a whole number is the most lines, {min, max} the fewest it keeps and the most (a max below the min is
// raised to it, as in TextField.swift). Bad values are ignored without a warning, as on Apple. On a desktop Return ends
// the edit (the actionID), and Option-Return or Shift-Return starts a new line, as on macOS; on a phone Return starts a
// new line, as on iOS, and the edit ends when the field loses focus.
// Not yet implemented on web (validation deferred, not ported): numeric format modes
// (format/fractionLength/currencyCode/value).
// Observable value: the field string.

import { HOST_ORIGIN } from "../Common/TrustPolicy.js";
import { register } from "../Common/ActionUIRegistry.js";
import { markHandlesAction } from "../Common/ModifierResolver.js";
import { applyTextContentType } from "../Helpers/TextContentType.js";
import { isCompactWidth } from "../Helpers/Modality.js";

// The line counts of a vertical field from lineLimit, positive whole numbers only: a number is the most lines, an
// object gives the fewest and the most. Returns {} when there is no usable limit.
export function fieldLineLimit(lineLimit) {
    const lines = (value) => (Number.isInteger(value) && value > 0 ? value : undefined);
    if (lines(lineLimit) !== undefined) return { max: lineLimit };
    if (lineLimit === null || typeof lineLimit !== "object" || Array.isArray(lineLimit)) return {};
    const min = lines(lineLimit.min);
    let max = lines(lineLimit.max);
    if (min === undefined && max === undefined) return {}; // no bound, no limit, as in TextField.swift
    if (min !== undefined && max !== undefined && max < min) max = min;
    return { min, max };
}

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
        const vertical = properties.axis === "vertical";
        const input = document.createElement(vertical ? "textarea" : "input");
        if (vertical) {
            input.rows = 1;
            input.className = "aui-textfield aui-textfield-vertical";
            const { min, max } = fieldLineLimit(properties.lineLimit);
            if (min !== undefined) input.style.setProperty("--aui-field-min-lines", String(min));
            if (max !== undefined) input.style.setProperty("--aui-field-max-lines", String(max));
        } else {
            input.type = "text";
            input.className = "aui-textfield";
        }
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

        // A vertical field grows to its text here; the theme keeps it between its fewest and most lines. Not with CSS
        // field-sizing, which sizes the width to the text too: where nothing stretches the field, a long line would
        // widen it (and a window sized to its content), which a one-line field never does. The height is set only
        // when the text needs more than the fewest lines, so the theme height stays exact.
        const fitHeight = vertical
            ? () => {
                input.style.height = "";
                if (input.scrollHeight > input.clientHeight) {
                    input.style.height = `${input.scrollHeight + input.offsetHeight - input.clientHeight}px`;
                }
            }
            : () => {};

        markHandlesAction(input);
        input.addEventListener("input", () => {
            fitHeight();
            dispatchValueChange();
        });
        input.addEventListener("change", dispatchCommit); // fires on blur after edit
        input.addEventListener("keydown", (event) => {
            // Return that ends an input method composition is its own (Safari sends it after compositionend, as 229).
            if (event.key !== "Enter" || event.isComposing || event.keyCode === 229) return;
            if (vertical) {
                // A new line on a phone, and with Option or Shift on a desktop; Return alone ends the edit on a desktop.
                if (isCompactWidth() || event.altKey || event.shiftKey) return;
                event.preventDefault();
            }
            dispatchCommit();
        });
        // The text wraps again when the width changes, and a field built hidden (an unselected tab) has no size yet:
        // fit it whenever its width changes, the first layout included.
        if (vertical && globalThis.ResizeObserver) {
            let fittedWidth = -1;
            new ResizeObserver(() => {
                if (input.clientWidth === fittedWidth) return;
                fittedWidth = input.clientWidth;
                fitHeight();
            }).observe(input);
        }

        if (element.id > 0) {
            ctx.model.bind(element.id, {
                getValue: () => input.value,
                setValue: (value) => {
                    input.value = String(value);
                    fitHeight();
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
