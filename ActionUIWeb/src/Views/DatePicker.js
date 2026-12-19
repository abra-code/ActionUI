// DatePicker.js — DatePicker element.
// Web analog of ActionUI/Views/DatePicker.swift (and ActionUIAndroid Views/DatePicker.kt).
//
// A date/time selector, rendered as a native <input>. Apple's valueType is Date;
// the web has no Date token, so valueType is "string". The element's
// `displayedComponents` selects the mode and the value's wire format:
//   "date" (default) -> <input type="date">; value is "YYYY-MM-DD".
//   "hourAndMinute"  -> <input type="time">; value is a full ISO datetime
//                       "YYYY-MM-DDTHH:mm:ss" (today's date + the chosen time).
//   "dateAndTime"    -> <input type="datetime-local">; value is a full ISO
//                       datetime "YYYY-MM-DDTHH:mm:ss". On a phone a date and a
//                       time input beside it in its place, as iOS draws a date
//                       capsule and a time capsule (theme.css shows one or the
//                       other by the size class; the three stay in step).
// A host reads/writes the wire value with get/setString(id). The native input's
// own value formats differ (date "YYYY-MM-DD", time "HH:mm",
// datetime-local "YYYY-MM-DDTHH:mm"), so we convert in both directions.
//
// Properties (mirroring DatePicker.swift):
//   title         leading label; defaults to "Date".
//   displayedComponents  "date" | "hourAndMinute" | "dateAndTime"; default "date".
//   selectedDate  initial value (ISO 8601 string); defaults to today / now.
//                 Parsed flexibly: "YYYY-MM-DD", "HH:mm", or a full ISO datetime.
//   range         { start, end } ISO date strings; applied as min/max when both
//                 are present and start <= end (else ignored, per Apple). Only
//                 meaningful for the date-bearing modes.
//   displayStyle  "automatic" | "compact" | "graphical" | "stepperField" |
//                 "field" (the macOS set). "graphical" with a date is a month
//                 calendar (Helpers/Calendar.js), with a time field under it for
//                 dateAndTime; the others are the native control of the type.
//   valueChangeActionID  dispatched on user selection (the native `change`);
//                 programmatic setString is silent (the Apple binding setter only
//                 fires on UI interaction).

import { HOST_ORIGIN } from "../Common/TrustPolicy.js";
import { register } from "../Common/ActionUIRegistry.js";
import { markHandlesAction, refreshExpansion } from "../Common/ModifierResolver.js";
import { isCompactWidth, onCompactWidthChange } from "../Helpers/Modality.js";
import { buildCalendar } from "../Helpers/Calendar.js";

// A titled DatePicker fills the width on a phone, its title at the leading edge and the date at the trailing edge, as
// iOS 27.2 draws the compact style (the DatePicker demo); on the desktop it hugs, as on macOS. It follows a change of
// the size class, as a Stepper does.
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
        for (const wrapper of document.querySelectorAll?.(".aui-datepicker-field") ?? []) {
            if (fillWidth(wrapper) && wrapper.parentNode) parents.add(wrapper.parentNode);
        }
        for (const parent of parents) refreshExpansion(parent);
    });
}

// The macOS-valid display styles (the web's default skin is macOS-flavored).
const VALID_STYLES = ["automatic", "compact", "graphical", "stepperField", "field"];

// The displayedComponents modes and their allowed values.
const VALID_COMPONENTS = ["date", "hourAndMinute", "dateAndTime"];

register("DatePicker", {
    valueType: "string",

    // Mirrors DatePicker.swift validateProperties (warning text included verbatim;
    // the displayStyle message drops Apple's runtime OS-version string).
    validateProperties: (properties, logger) => {
        const validated = { ...properties };

        if (validated.title !== undefined && typeof validated.title !== "string") {
            logger.log("DatePicker requires 'title' as String; ignoring", "warning");
            delete validated.title;
        }

        if (typeof validated.displayStyle === "string") {
            if (!VALID_STYLES.includes(validated.displayStyle)) {
                logger.log(`DatePicker displayStyle '${validated.displayStyle}' invalid on this platform; ignoring`, "warning");
                delete validated.displayStyle;
            }
        } else if (validated.displayStyle !== undefined) {
            logger.log("DatePicker requires 'displayStyle' as String; ignoring", "warning");
            delete validated.displayStyle;
        }

        if (typeof validated.displayedComponents === "string") {
            if (!VALID_COMPONENTS.includes(validated.displayedComponents)) {
                logger.log(`DatePicker displayedComponents '${validated.displayedComponents}' invalid; ignoring`, "warning");
                delete validated.displayedComponents;
            }
        } else if (validated.displayedComponents !== undefined) {
            logger.log("DatePicker requires 'displayedComponents' as String; ignoring", "warning");
            delete validated.displayedComponents;
        }

        // range must be a { start, end } dictionary of strings; missing endpoints
        if (isStringDict(validated.range)) {
            let valid = true;
            if (validated.range.start === undefined) {
                logger.log("DatePicker range.start is not specified; ignoring range", "warning");
                valid = false;
            }
            if (validated.range.end === undefined) {
                logger.log("DatePicker range.end is not specified; ignoring range", "warning");
                valid = false;
            }
            if (!valid) delete validated.range;
        } else if (validated.range !== undefined) {
            logger.log("DatePicker requires 'range' as [String: String]; ignoring", "warning");
            delete validated.range;
        }

        if (validated.selectedDate !== undefined && typeof validated.selectedDate !== "string") {
            logger.log("DatePicker selectedDate is not a string; ignoring", "warning");
            delete validated.selectedDate;
        }

        return validated;
    },

    // Seeds the initial wire value for the mode: the selectedDate (normalized) or
    // today/now, mirroring Apple's fallback to Date().
    initialValue: (element, properties) => {
        const mode = resolveComponents(properties.displayedComponents);
        return toWireValue(properties.selectedDate, mode) || nowWireValue(mode);
    },

    buildView: (element, properties, ctx) => {
        const title = properties.title ?? "Date";
        const mode = resolveComponents(properties.displayedComponents);
        const initialWire = toWireValue(properties.selectedDate, mode) || nowWireValue(mode);
        if (properties.displayStyle === "graphical" && mode !== "hourAndMinute") {
            return buildGraphical(element, properties, ctx, title, mode, initialWire);
        }

        const input = document.createElement("input");
        input.type = inputTypeFor(mode);
        input.className = "aui-datepicker";
        input.value = wireToInput(initialWire, mode);
        if (typeof properties.displayStyle === "string") {
            input.dataset.auiDisplayStyle = properties.displayStyle;
        }
        input.dataset.auiDisplayedComponents = mode;

        // Range -> min/max, only when both endpoints parse and start <= end (the
        // native min/max for date/datetime-local follow the input's own format).
        // Range is meaningful only for the date-bearing modes.
        if (mode !== "hourAndMinute" && isStringDict(properties.range)) {
            const start = wireToInput(toWireValue(properties.range.start, mode), mode);
            const end = wireToInput(toWireValue(properties.range.end, mode), mode);
            if (start && end && start <= end) {
                input.min = start;
                input.max = end;
            }
        }

        const dispatchValueChange = () => {
            if (typeof properties.valueChangeActionID === "string") {
                ctx.model.dispatchAction(properties.valueChangeActionID, element.id, 0, null, ctx.origin ?? HOST_ORIGIN);
            }
        };

        markHandlesAction(input);
        // `change` fires when the user commits a value (the Apple binding setter).
        input.addEventListener("change", dispatchValueChange);
        const split = mode === "dateAndTime" ? buildSplit(input, title, dispatchValueChange) : null;

        if (element.id > 0) {
            ctx.model.bind(element.id, {
                // Read: convert the native input value to the wire format.
                getValue: () => inputToWire(input.value, mode),
                // Write: normalize the incoming wire value to the native format. Silent.
                setValue: (value) => {
                    input.value = wireToInput(toWireValue(value, mode), mode);
                    split?.show();
                },
            });
        }

        // Leading label (title always present, default "Date"), reusing the shared
        // labeled-field layout; hidden labels (labelsHidden) leave it as the accessible name only.
        if (ctx.labelsHidden) {
            input.setAttribute("aria-label", title);
            if (!split) return input;
            const both = document.createElement("span");
            both.className = "aui-datepicker-both";
            both.append(input, split.root);
            return both;
        }
        const wrapper = document.createElement("label");
        wrapper.className = "aui-labeled-field aui-datepicker-field";
        const label = document.createElement("span");
        label.className = "aui-field-label";
        label.textContent = title;
        wrapper.append(label, input);
        if (split) wrapper.append(split.root);
        fillWidth(wrapper);
        watchWidth();
        return wrapper;
    },
});

// The phone form of dateAndTime: a date input and a time input, as iOS 27.2 draws a date capsule and a time capsule
// (the DatePicker demo). The datetime-local input stays the value; a change in either part writes it and dispatches,
// and show() puts its value in the parts. A part cleared (the date field has a clear button in some browsers) shows
// the value again, as a DatePicker always has one.
function buildSplit(joined, title, dispatchValueChange) {
    joined.classList.add("aui-datepicker-joined");
    const root = document.createElement("span");
    root.className = "aui-datepicker-split";
    const date = document.createElement("input");
    date.type = "date";
    date.className = "aui-datepicker aui-datepicker-part";
    const time = document.createElement("input");
    time.type = "time";
    time.className = "aui-datepicker aui-datepicker-part";
    date.setAttribute("aria-label", title);
    time.setAttribute("aria-label", title);
    if (joined.min && joined.max) {
        date.min = joined.min.slice(0, 10);
        date.max = joined.max.slice(0, 10);
    }
    const show = () => {
        date.value = joined.value.slice(0, 10);
        time.value = joined.value.slice(11, 16);
    };
    const commit = () => {
        // With no value (a host set one that does not parse) the other part starts at now, or the parts could never
        // take one.
        if (!joined.value) {
            const now = nowWireValue("dateAndTime");
            if (!date.value) date.value = now.slice(0, 10);
            if (!time.value) time.value = now.slice(11, 16);
        }
        if (!date.value || !time.value) {
            show();
            return;
        }
        joined.value = `${date.value}T${time.value}`;
        dispatchValueChange();
    };
    date.addEventListener("change", commit);
    time.addEventListener("change", commit);
    joined.addEventListener("change", show);
    markHandlesAction(root);
    root.append(date, time);
    show();
    return { root, show };
}

// The graphical style: a month calendar, as macOS and iOS draw it (Helpers/Calendar.js, theme.css), with a time field
// under it for dateAndTime (macOS draws a clock face there and iOS a time row; the web uses its time field for both).
// On a desktop the title is at the leading side, centered on the calendar; iOS shows no title (theme.css hides it on a
// phone and it stays the accessible name).
function buildGraphical(element, properties, ctx, title, mode, initialWire) {
    let parts = parseParts(initialWire);
    let min = null;
    let max = null;
    if (isStringDict(properties.range)) {
        const start = parseParts(toWireValue(properties.range.start, "date"));
        const end = parseParts(toWireValue(properties.range.end, "date"));
        if (start && end && partsToWire(start, "date") <= partsToWire(end, "date")) {
            min = start;
            max = end;
        }
    }
    const dispatchValueChange = () => {
        if (typeof properties.valueChangeActionID === "string") {
            ctx.model.dispatchAction(properties.valueChangeActionID, element.id, 0, null, ctx.origin ?? HOST_ORIGIN);
        }
    };
    const calendar = buildCalendar({
        selected: parts, min, max, title,
        onPick: ({ y, mo, d }) => {
            parts = { ...parts, y, mo, d };
            dispatchValueChange();
        },
    });

    const body = document.createElement("div");
    body.className = "aui-datepicker-graphical";
    body.appendChild(calendar.root);
    let time = null;
    if (mode === "dateAndTime") {
        const row = document.createElement("label");
        row.className = "aui-labeled-field aui-calendar-time";
        const label = document.createElement("span");
        label.className = "aui-field-label";
        label.textContent = "Time";
        time = document.createElement("input");
        time.type = "time";
        time.className = "aui-datepicker";
        time.value = wireToInput(initialWire, "hourAndMinute");
        time.addEventListener("change", () => {
            const m = /^(\d{2}):(\d{2})$/.exec(time.value);
            if (!m) { // cleared: a DatePicker always has a value, so the field shows it again
                time.value = wireToInput(partsToWire(parts, mode), "hourAndMinute");
                return;
            }
            parts = { ...parts, h: +m[1], mi: +m[2], s: 0 };
            dispatchValueChange();
        });
        row.append(label, time);
        body.appendChild(row);
    }
    markHandlesAction(body);

    if (element.id > 0) {
        ctx.model.bind(element.id, {
            getValue: () => partsToWire(parts, mode),
            setValue: (value) => { // programmatic: silent
                const next = parseParts(toWireValue(value, mode));
                if (!next) return;
                parts = next;
                calendar.show(parts);
                if (time) time.value = wireToInput(partsToWire(parts, mode), "hourAndMinute");
            },
        });
    }

    if (ctx.labelsHidden) return body;
    const wrapper = document.createElement("div");
    wrapper.className = "aui-labeled-field aui-datepicker-field aui-datepicker-graphical-field";
    const label = document.createElement("span");
    label.className = "aui-field-label";
    label.textContent = title;
    wrapper.append(label, body);
    fillWidth(wrapper);
    watchWidth();
    return wrapper;
}

function isStringDict(value) {
    return value !== null && typeof value === "object" && !Array.isArray(value)
        && Object.values(value).every((entry) => typeof entry === "string");
}

// Maps the JSON displayedComponents to a known mode; unknown/absent -> "date".
function resolveComponents(raw) {
    return VALID_COMPONENTS.includes(raw) ? raw : "date";
}

// The native <input> type for a mode.
function inputTypeFor(mode) {
    if (mode === "hourAndMinute") return "time";
    if (mode === "dateAndTime") return "datetime-local";
    return "date";
}

// Parses a flexible ISO 8601 input into local { y, mo, d, h, mi, s } parts, or null.
// Accepts "YYYY-MM-DD", "HH:mm" / "HH:mm:ss", and full ISO datetime forms. A
// datetime with a zone designator ("Z", "+hh:mm") is an instant, converted to the
// browser's zone; without one it is wall-clock time (as on Apple and Android).
function parseParts(value) {
    if (typeof value !== "string" || value === "") return null;
    const trimmed = value.trim();

    // Full datetime "YYYY-MM-DDTHH:mm[:ss[.fff]]" with an optional designator.
    let m = /^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.(\d+))?)?([Zz]|[+-]\d{2}(?::?\d{2})?)?$/.exec(trimmed);
    if (m && m[8]) {
        // Rebuild it in the one format every engine's Date parser must accept
        // ("YYYY-MM-DDTHH:mm:ss.sss" + "Z" or "+hh:mm"): "z", "+hh", "+hhmm", a
        // missing seconds field and other fraction lengths are not part of it.
        const zone = m[8].toUpperCase() === "Z" ? "Z" : m[8].replace(/^([+-]\d{2}):?(\d{2})?$/, (_, h, mm) => `${h}:${mm ?? "00"}`);
        const frac = (m[7] ?? "").padEnd(3, "0").slice(0, 3);
        const dt = new Date(`${m[1]}-${m[2]}-${m[3]}T${m[4]}:${m[5]}:${m[6] ?? "00"}.${frac}${zone}`);
        if (Number.isNaN(dt.getTime())) return null;
        return {
            y: dt.getFullYear(), mo: dt.getMonth() + 1, d: dt.getDate(),
            h: dt.getHours(), mi: dt.getMinutes(), s: dt.getSeconds(),
        };
    }
    if (m) {
        return { y: +m[1], mo: +m[2], d: +m[3], h: +m[4], mi: +m[5], s: m[6] ? +m[6] : 0 };
    }
    // Date-only "YYYY-MM-DD".
    m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(trimmed);
    if (m) {
        return { y: +m[1], mo: +m[2], d: +m[3], h: 0, mi: 0, s: 0 };
    }
    // Time-only "HH:mm[:ss]" -> seed with today's date.
    m = /^(\d{2}):(\d{2})(?::(\d{2}))?$/.exec(trimmed);
    if (m) {
        const now = new Date();
        return {
            y: now.getFullYear(), mo: now.getMonth() + 1, d: now.getDate(),
            h: +m[1], mi: +m[2], s: m[3] ? +m[3] : 0,
        };
    }
    // Last resort: let the engine try.
    const dt = new Date(trimmed);
    if (!Number.isNaN(dt.getTime())) {
        return {
            y: dt.getFullYear(), mo: dt.getMonth() + 1, d: dt.getDate(),
            h: dt.getHours(), mi: dt.getMinutes(), s: dt.getSeconds(),
        };
    }
    return null;
}

const pad = (n) => String(n).padStart(2, "0");

// Builds the wire value for a mode from parsed parts:
//   "date"        -> "YYYY-MM-DD"
//   time-bearing  -> "YYYY-MM-DDTHH:mm:ss"
function partsToWire(p, mode) {
    const date = `${String(p.y).padStart(4, "0")}-${pad(p.mo)}-${pad(p.d)}`;
    if (mode === "date") return date;
    return `${date}T${pad(p.h)}:${pad(p.mi)}:${pad(p.s)}`;
}

// Normalizes any flexible input string to the mode's wire format; "" when
// unparseable. For time-bearing modes given a time-only input, today's date is
// used to form the full ISO datetime.
function toWireValue(value, mode) {
    const p = parseParts(value);
    return p ? partsToWire(p, mode) : "";
}

// The wire value for "now" in the given mode.
function nowWireValue(mode) {
    const now = new Date();
    const p = {
        y: now.getFullYear(), mo: now.getMonth() + 1, d: now.getDate(),
        h: now.getHours(), mi: now.getMinutes(), s: now.getSeconds(),
    };
    return partsToWire(p, mode);
}

// Converts a wire value to the native <input> value for the mode:
//   "date"           -> "YYYY-MM-DD"
//   "hourAndMinute"  -> "HH:mm"
//   "dateAndTime"    -> "YYYY-MM-DDTHH:mm"
function wireToInput(wire, mode) {
    const p = parseParts(wire);
    if (!p) return "";
    if (mode === "hourAndMinute") return `${pad(p.h)}:${pad(p.mi)}`;
    if (mode === "dateAndTime") {
        return `${String(p.y).padStart(4, "0")}-${pad(p.mo)}-${pad(p.d)}T${pad(p.h)}:${pad(p.mi)}`;
    }
    return `${String(p.y).padStart(4, "0")}-${pad(p.mo)}-${pad(p.d)}`;
}

// Converts a native <input> value (date / time / datetime-local format) to the
// mode's wire value.
function inputToWire(value, mode) {
    return toWireValue(value, mode);
}

// Exported for unit tests: pure value-format conversions.
export const __test__ = {
    resolveComponents, inputTypeFor, toWireValue, wireToInput, inputToWire, nowWireValue,
};
