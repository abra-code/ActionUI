// AdaptiveLayout.js - one of an AdaptiveView's `layouts`, and which of them a size gets.
// Web analog of AdaptiveLayout in ActionUI/Core/Elements/AdaptiveView.swift, which describes the JSON.

const LIMITS = {
    minWidth: (limit, width) => width >= limit,
    maxWidth: (limit, width) => width <= limit,
    minHeight: (limit, _width, height) => height >= limit,
    maxHeight: (limit, _width, height) => height <= limit,
};
const ORIENTATIONS = {
    landscape: (width, height) => width > height,
    portrait: (width, height) => width <= height,
};

// The checks a condition's JSON stands for, all of which must hold, or null, with a warning, when it cannot be read in
// full: such a condition never holds, so what an older ActionUI does not know does not make a layout match more sizes
// than its author meant.
function parseCondition(raw, logger) {
    if (typeof raw !== "object" || raw === null || Array.isArray(raw)) {
        logger.log("Ignoring a condition of an AdaptiveView's layout: it is not an object", "warning");
        return null;
    }
    const checks = [];
    for (const [key, value] of Object.entries(raw)) {
        if (Object.hasOwn(LIMITS, key) && typeof value === "number" && Number.isFinite(value)) {
            checks.push((width, height) => LIMITS[key](value, width, height));
        } else if (key === "orientation" && typeof value === "string" && Object.hasOwn(ORIENTATIONS, value)) {
            checks.push(ORIENTATIONS[value]);
        } else {
            logger.log(`Ignoring a condition of an AdaptiveView's layout: '${key}' is not known or has a wrong value`, "warning");
            return null;
        }
    }
    return checks;
}

function parseConditions(raw, logger) {
    if (raw === undefined || raw === null) return null;
    if (typeof raw !== "object") {
        logger.log("Ignoring 'when' of an AdaptiveView's layout: it must be a condition or an array of them", "warning");
        return [];
    }
    return (Array.isArray(raw) ? raw : [raw]).map((one) => parseCondition(one, logger)).filter((one) => one !== null);
}

export class AdaptiveLayout {
    // `content` is null when the JSON gives none: the layout then shows nothing. `conditions` is null for a layout for
    // every size; otherwise one of them is enough.
    constructor(name, conditions, content) {
        this.name = name;
        this.conditions = conditions;
        this.content = content;
    }

    static fromObject(raw, decodeElement, logger) {
        const layout = typeof raw === "object" && raw !== null ? raw : {};
        const name = typeof layout.name === "string" ? layout.name : "";
        if (name === "") logger.log("A layout of an AdaptiveView has no name", "warning");
        const content = typeof layout.content === "object" && layout.content !== null ? decodeElement(layout.content) : null;
        return new AdaptiveLayout(name, parseConditions(layout.when, logger), content);
    }

    matches(width, height) {
        return this.conditions === null || this.conditions.some((checks) => checks.every((holds) => holds(width, height)));
    }
}

// The index of the first layout for the size, or the last one when none is. -1 when there are no layouts.
export function layoutIndex(layouts, width, height) {
    const index = layouts.findIndex((layout) => layout.matches(width, height));
    return index >= 0 ? index : layouts.length - 1;
}
