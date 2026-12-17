// Gauge.js — Gauge element.
// Web analog of ActionUI/Views/Gauge.swift (and ActionUIAndroid Views/Gauge.kt).
//
// A read-only level indicator for a value within a range. Like Slider it is
// "double" on the value bridge, but the control is non-interactive: only the
// host moves it (setDouble re-renders the indicator; no action dispatch).
//
// Style mapping (Apple's four accessory styles + the default):
//   absent style (SwiftUI's default linearCapacity look, label shown)
//       -> a column of the title over a native <meter>, the DOM's own gauge element.
//   The accessory styles are drawn as SwiftUI draws them, measured on macOS 27 and iOS 27.2 (the iPhone 18 Pro
//   simulator, probe Gauge.accessoryProbe); the two agree except for the knob. Their color is the primary label
//   color, or the tint; foregroundStyle colors only the title of the capacity ring.
//   accessoryCircular -> a 58 x 58 open arc of three quarters, its gap at the bottom, a stroke of 5.5 with round
//       ends, and a knob at the value; the title small in the gap (11, baseline 51.75 from the top), shrunk to 80%
//       and then truncated to fit 40.
//   accessoryCircularCapacity -> a 58 x 58 ring: the track in the color at 34% (39% on a phone), filled clockwise
//       from the top; the title large in the middle (24), shrunk and wrapped to fit 38.5.
//   accessoryLinear -> an 8-tall capsule in the color with a knob at the value, its center from 4 to the width
//       less 4; the title is hidden.
//   accessoryLinearCapacity -> the title at the leading edge over a bar: on a desktop 8 tall, gray, the tint
//       ignored (macOS); on a phone 4 tall in the accent or tint over the system fill (iOS).
//   The knob of accessoryCircular and accessoryLinear: on a desktop larger than the stroke, in the color with a
//   dark outline (9.5 and 15 across); on a phone as wide as the stroke with a gap cut around it (6 with a gap of 2;
//   8 with a gap of 4).

// The rendered fill is the value's fraction of the range, clamped to 0…1 (a
// degenerate range max <= min renders empty rather than dividing by zero) —
// the Android stance; the stored value itself is kept raw for getValue.
//
// Properties: value (Double, default 0.0), title (String), style (one of the
// four accessory styles), range ({min, max}, default 0.0…1.0).

import { register } from "../Common/ActionUIRegistry.js";

const VALID_STYLES = [
    "accessoryCircular", "accessoryCircularCapacity", "accessoryLinear", "accessoryLinearCapacity",
];

// The filled fraction for value within min…max, clamped to 0…1. Mirrors the
// Android gaugeFraction helper (SwiftUI's min...max range would crash outright
// on a degenerate max <= min; rendering empty is the graceful analog).
function gaugeFraction(min, max, value) {
    if (max <= min) return 0;
    return Math.min(Math.max((value - min) / (max - min), 0), 1);
}

const SVG_NS = "http://www.w3.org/2000/svg";
// The ring: 58 across, a stroke of 5.5, so its middle line has a radius of 26.25.
const RING_CENTER = 29;
const RING_RADIUS = 26.25;
// accessoryCircular runs three quarters of a turn, from the bottom left (5/8 of a turn from the top, clockwise).
const ARC_START = 0.625;
const ARC_SWEEP = 0.75;
let ringCount = 0;

function svg(tag, attributes) {
    const node = document.createElementNS(SVG_NS, tag);
    for (const [name, value] of Object.entries(attributes)) node.setAttribute(name, String(value));
    return node;
}

// The point at [turn] of a full turn, clockwise from the top, on the middle line of the ring.
function ringPoint(turn) {
    const angle = turn * 2 * Math.PI;
    return [RING_CENTER + RING_RADIUS * Math.sin(angle), RING_CENTER - RING_RADIUS * Math.cos(angle)];
}

function setFraction(root, fraction) {
    root.style.setProperty("--aui-gauge-fill", String(fraction));
    root.setAttribute("aria-valuenow", String(fraction));
}

// The two circular styles: the root, and an update that moves the fill or the knob to a fraction.
function buildRing(open, title) {
    const root = document.createElement("div");
    root.className = `aui-gauge-circular aui-gauge-accessory ${open ? "aui-gauge-arc-style" : "aui-gauge-capacity-style"}`;
    const ring = svg("svg", { class: "aui-gauge-ring", viewBox: "0 0 58 58", "aria-hidden": "true" });
    if (open) {
        // The phone knob has a gap around it: a circle cut out of the arc by a mask.
        const id = `aui-gauge-cut-${++ringCount}`;
        const mask = svg("mask", { id, maskUnits: "userSpaceOnUse", x: -10, y: -10, width: 78, height: 78 });
        const cut = svg("circle", { class: "aui-gauge-knob-cut", r: 5, fill: "black" });
        mask.append(svg("rect", { x: -10, y: -10, width: 78, height: 78, fill: "white" }), cut);
        const [x0, y0] = ringPoint(ARC_START);
        const [x1, y1] = ringPoint(ARC_START + ARC_SWEEP);
        const arc = svg("path", {
            class: "aui-gauge-arc",
            d: `M ${x0.toFixed(3)} ${y0.toFixed(3)} A ${RING_RADIUS} ${RING_RADIUS} 0 1 1 ${x1.toFixed(3)} ${y1.toFixed(3)}`,
            mask: `url(#${id})`,
        });
        const knobs = [
            cut,
            svg("circle", { class: "aui-gauge-knob aui-gauge-knob-desktop", r: 4 }),
            svg("circle", { class: "aui-gauge-knob aui-gauge-knob-phone", r: 3 }),
        ];
        ring.append(mask, arc, knobs[1], knobs[2]);
        if (title !== null) {
            const text = svg("text", { class: "aui-gauge-ring-title", x: RING_CENTER, y: 51.75, "text-anchor": "middle" });
            text.textContent = title;
            ring.appendChild(text);
            fitWhenLaidOut(root, () => fitArcTitle(root, text, title));
        }
        root.appendChild(ring);
        const update = (fraction) => {
            setFraction(root, fraction);
            const [x, y] = ringPoint(ARC_START + ARC_SWEEP * fraction);
            for (const knob of knobs) {
                knob.setAttribute("cx", x.toFixed(3));
                knob.setAttribute("cy", y.toFixed(3));
            }
        };
        return { root, update };
    }
    const fill = svg("circle", {
        class: "aui-gauge-fill", cx: RING_CENTER, cy: RING_CENTER, r: RING_RADIUS, pathLength: 100,
        transform: `rotate(-90 ${RING_CENTER} ${RING_CENTER})`,
    });
    ring.append(svg("circle", { class: "aui-gauge-track", cx: RING_CENTER, cy: RING_CENTER, r: RING_RADIUS }), fill);
    root.appendChild(ring);
    if (title !== null) {
        const box = document.createElement("div");
        box.className = "aui-gauge-capacity-title";
        const label = document.createElement("span");
        label.textContent = title;
        box.appendChild(label);
        root.appendChild(box);
        fitWhenLaidOut(root, () => fitCapacityTitle(label));
    }
    const update = (fraction) => {
        setFraction(root, fraction);
        // An empty ring draws no fill: a dash of 0 with round ends would still draw a dot.
        fill.setAttribute("stroke-dasharray", `${(fraction * 100).toFixed(3)} 100`);
        fill.style.visibility = fraction > 0 ? "" : "hidden";
    };
    return { root, update };
}

// Fits a title once the Gauge is laid out, and again when its size or the fonts change.
function fitWhenLaidOut(root, fit) {
    if (typeof ResizeObserver === "function") new ResizeObserver(() => fit()).observe(root);
    document.fonts?.ready?.then(() => fit());
}

// The title in the gap of the arc: 11 wide, shrunk to 80% and then truncated to fit 40, as SwiftUI does.
const ARC_TITLE_SIZE = 11;
const ARC_TITLE_WIDTH = 40;
function fitArcTitle(root, text, full) {
    if (!root.isConnected || typeof text.getComputedTextLength !== "function") return;
    text.textContent = full;
    let size = ARC_TITLE_SIZE;
    text.style.fontSize = `${size}px`;
    if (text.getComputedTextLength() === 0) return; // not rendered yet
    while (size > ARC_TITLE_SIZE * 0.8 && text.getComputedTextLength() > ARC_TITLE_WIDTH) {
        size -= 0.25;
        text.style.fontSize = `${size}px`;
    }
    const ellipsis = String.fromCharCode(0x2026);
    let kept = full.length;
    while (kept > 1 && text.getComputedTextLength() > ARC_TITLE_WIDTH) {
        kept -= 1;
        text.textContent = full.slice(0, kept).trimEnd() + ellipsis;
    }
}

// The title in the capacity ring: 24, shrunk until it fits 38.5 across and down, its words wrapped.
const CAPACITY_TITLE_SIZE = 24;
const CAPACITY_TITLE_BOX = 38.5;
function fitCapacityTitle(label) {
    if (!label.isConnected) return;
    let size = CAPACITY_TITLE_SIZE;
    label.style.fontSize = `${size}px`;
    if (label.offsetWidth === 0) return; // not rendered yet
    while (size > 4 && (label.scrollWidth > CAPACITY_TITLE_BOX + 0.5 || label.offsetHeight > CAPACITY_TITLE_BOX + 0.5)) {
        size -= 0.25;
        label.style.fontSize = `${size}px`;
    }
}

register("Gauge", {
    valueType: "double",

    // Mirrors Gauge.swift validateProperties (warning text included verbatim).
    // Note the Swift quirk, kept faithfully: a non-String `style` passes
    // validation silently (only an invalid style *string* warns) and is then
    // ignored by buildView's string cast.
    validateProperties: (properties, logger) => {
        const validated = { ...properties };

        if (validated.value !== undefined && typeof validated.value !== "number") {
            logger.log("Gauge value must be a number; defaulting to 0.0", "warning");
            delete validated.value;
        }

        if (validated.title !== undefined && typeof validated.title !== "string") {
            logger.log("Gauge title must be a String; defaulting to nil", "warning");
            delete validated.title;
        }

        if (typeof validated.style === "string" && !VALID_STYLES.includes(validated.style)) {
            logger.log(`Gauge style '${validated.style}' invalid; defaulting to nil`, "warning");
            delete validated.style;
        }

        if (typeof validated.range === "object" && validated.range !== null && !Array.isArray(validated.range)) {
            const validatedRange = {};
            if (typeof validated.range.min === "number") {
                validatedRange.min = validated.range.min;
            } else {
                logger.log("Gauge range.min must be a number; defaulting to 0.0", "warning");
                validatedRange.min = 0.0;
            }
            if (typeof validated.range.max === "number") {
                validatedRange.max = validated.range.max;
            } else {
                logger.log("Gauge range.max must be a number; defaulting to 1.0", "warning");
                validatedRange.max = 1.0;
            }
            validated.range = validatedRange;
        } else if (validated.range !== undefined) {
            logger.log("Gauge range must be a dictionary with min/max; defaulting to 0.0...1.0", "warning");
            validated.range = { min: 0.0, max: 1.0 };
        }

        return validated;
    },

    initialValue: (element, properties) => properties.value ?? 0.0,

    buildView: (element, properties, ctx) => {
        const min = properties.range?.min ?? 0.0;
        const max = properties.range?.max ?? 1.0;
        const style = (typeof properties.style === "string") ? properties.style : null;
        const title = typeof properties.title === "string" ? properties.title : null;
        let current = properties.value ?? 0.0;

        let root;
        let render;
        if (style === "accessoryCircular" || style === "accessoryCircularCapacity") {
            const ring = buildRing(style === "accessoryCircular", title);
            root = ring.root;
            render = () => ring.update(gaugeFraction(min, max, current));
        } else if (style === "accessoryLinear") {
            root = document.createElement("div");
            root.className = "aui-gauge-linear aui-gauge-accessory";
            const bar = document.createElement("div");
            bar.className = "aui-gauge-linear-bar";
            const knob = document.createElement("div");
            knob.className = "aui-gauge-linear-knob";
            root.append(bar, knob);
            render = () => setFraction(root, gaugeFraction(min, max, current));
        } else if (style === "accessoryLinearCapacity") {
            root = document.createElement("div");
            root.className = "aui-gauge aui-gauge-capacity-linear aui-gauge-accessory";
            if (title !== null) {
                const label = document.createElement("span");
                label.className = "aui-gauge-title";
                label.textContent = title;
                root.appendChild(label);
            }
            const bar = document.createElement("div");
            bar.className = "aui-gauge-capacity-bar";
            const fill = document.createElement("div");
            fill.className = "aui-gauge-capacity-fill";
            bar.appendChild(fill);
            root.appendChild(bar);
            render = () => setFraction(root, gaugeFraction(min, max, current));
        } else {
            // <meter> is always rendered 0...1 with the precomputed fraction, so
            // degenerate ranges stay graceful instead of hitting the browser's
            // own min/max fixups.
            const bar = document.createElement("meter");
            bar.className = "aui-gauge-bar";
            bar.min = 0;
            bar.max = 1;
            render = () => { bar.value = gaugeFraction(min, max, current); };

            if (title !== null) {
                root = document.createElement("div");
                root.className = "aui-gauge";
                const label = document.createElement("span");
                label.className = "aui-gauge-title";
                label.textContent = title;
                root.append(label, bar);
            } else {
                root = bar;
            }
        }
        if (style !== null) {
            root.setAttribute("role", "meter");
            root.setAttribute("aria-valuemin", "0");
            root.setAttribute("aria-valuemax", "1");
            if (title !== null) root.setAttribute("aria-label", title);
        }
        render();

        if (element.id > 0) {
            ctx.model.bind(element.id, {
                getValue: () => current,
                setValue: (value) => {
                    const n = Number(value);
                    if (!Number.isFinite(n)) return;
                    current = n;
                    render();
                },
            });
        }
        return root;
    },
});
