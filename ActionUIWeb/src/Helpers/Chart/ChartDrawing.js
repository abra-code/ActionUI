// ChartDrawing.js - draws the primitives of a chart layout (ChartPrimitives.js) as SVG, one unit a CSS pixel: the web's
// counterpart of the GTK drawer (ActionUIAdwaita/Sources/Elements/Chart+Adwaita.swift) and Android's ChartDrawing.kt.
//
// Colors are CSS values, the named ones the theme's variables, so a chart follows a light or dark theme without being
// drawn again; text inks take a share of the view's text color (currentColor). A mark's blur and shadow are SVG filters
// and not CSS ones, which not every browser applies inside an SVG.

import { isHollowOnALine, symbolOutline } from "./ChartSymbols.js";
import { makeStroke } from "./ChartModel.js";

const SVG_NAMESPACE = "http://www.w3.org/2000/svg";
const DEFAULT_SHADOW_COLOR = "rgba(0, 0, 0, 0.33)"; // SwiftUI's

// Counts the drawings, so that the ids of one (its clips, filters, masks and gradients) are its own in the document.
let drawings = 0;

function svgElement(tag, attributes = {}, children = []) {
    const element = document.createElementNS(SVG_NAMESPACE, tag);
    for (const [name, value] of Object.entries(attributes)) element.setAttribute(name, String(value));
    if (children.length > 0) element.append(...children);
    return element;
}

// ---- Colors ----

const NAMED = { black: "#000000", white: "#ffffff", clear: "transparent", accentcolor: "var(--aui-tint)" };
const channel = (value) => Math.round(Math.min(Math.max(value, 0), 1) * 255);

export function cssColor(color) {
    switch (color.kind) {
        case "named": return NAMED[color.name] ?? `var(--aui-color-${color.name})`;
        case "rgba": return `rgba(${channel(color.red)}, ${channel(color.green)}, ${channel(color.blue)}, ${color.alpha})`;
        default: return `color-mix(in srgb, ${cssColor(color.base)} ${color.opacity * 100}%, transparent)`;
    }
}

// The color at `at` (0 to 1) along evenly spaced colors, mixed premultiplied, as a gradient is.
function blendedColor(colors, at) {
    if (colors.length < 2) return colors.length === 1 ? cssColor(colors[0]) : "transparent";
    const place = Math.min(Math.max(at, 0), 1) * (colors.length - 1);
    const index = Math.min(Math.trunc(place), colors.length - 2);
    const share = place - index;
    return `color-mix(in srgb, ${cssColor(colors[index + 1])} ${share * 100}%, ${cssColor(colors[index])})`;
}

// An ink as { color, opacity }, the opacity null for a color that carries its own.
function paintOf(ink) {
    if (ink.kind === "text") return { color: "currentColor", opacity: ink.opacity };
    return { color: ink.kind === "blend" ? blendedColor(ink.colors, ink.at) : cssColor(ink.color), opacity: null };
}

// Through the style and not an attribute, which takes no var().
function filled(element, ink) {
    const { color, opacity } = paintOf(ink);
    element.style.fill = color;
    if (opacity !== null) element.style.fillOpacity = String(opacity);
    return element;
}

function stroked(element, ink, { lineWidth, lineCap, lineJoin, miterLimit, dash, dashPhase }) {
    const { color, opacity } = paintOf(ink);
    Object.assign(element.style, { fill: "none", stroke: color });
    if (opacity !== null) element.style.strokeOpacity = String(opacity);
    element.setAttribute("stroke-width", String(lineWidth));
    element.setAttribute("stroke-linecap", lineCap);
    element.setAttribute("stroke-linejoin", lineJoin);
    element.setAttribute("stroke-miterlimit", String(Math.max(miterLimit, 1))); // SVG takes none below 1
    const lengths = dash.map((length) => Math.max(length, 0));
    if (lengths.some((length) => length > 0)) {
        element.setAttribute("stroke-dasharray", lengths.join(" "));
        element.setAttribute("stroke-dashoffset", String(dashPhase));
    }
    return element;
}

// ---- Shapes ----

const pointText = ({ x, y }) => `${x} ${y}`;

export function pathData(elements) {
    return elements.map((element) => {
        switch (element.kind) {
            case "move": return `M${pointText(element.to)}`;
            case "line": return `L${pointText(element.to)}`;
            case "curve": return `C${pointText(element.first)} ${pointText(element.second)} ${pointText(element.end)}`;
            default: return "Z";
        }
    }).join("");
}

const rectAttributes = ({ x, y, width, height }) => ({ x, y, width: Math.max(width, 0), height: Math.max(height, 0) });

// A rectangle with its own radius at each corner, radii too large for a side scaled down together, as CSS scales them.
function roundedRectData({ x, y, width, height }, { topLeading, topTrailing, bottomTrailing, bottomLeading }) {
    const fit = Math.min(1, ...[[width, topLeading + topTrailing], [width, bottomLeading + bottomTrailing],
        [height, topLeading + bottomLeading], [height, topTrailing + bottomTrailing]].map(([side, radii]) => (radii > 0 ? side / radii : 1)));
    const [first, second, third, fourth] = [topLeading, topTrailing, bottomTrailing, bottomLeading].map((radius) => radius * fit);
    const [right, bottom] = [x + width, y + height];
    const arc = (radius, endX, endY) => (radius > 0 ? `A${radius} ${radius} 0 0 1 ${endX} ${endY}` : "");
    return `M${x + first} ${y}H${right - second}${arc(second, right, y + second)}V${bottom - third}${arc(third, right - third, bottom)}`
        + `H${x + fourth}${arc(fourth, x, bottom - fourth)}V${y + first}${arc(first, x + first, y)}Z`;
}

const isSameRect = (a, b) => a.x === b.x && a.y === b.y && a.width === b.width && a.height === b.height;

// ---- The drawing ----

// Draws `primitives` for a chart of { width, height }: the children of its <svg>. `text` is what the layout measured with
// (makeTextMeasure), `pixelRatio` the device pixels in a CSS pixel.
export function drawPrimitives(primitives, { width, height, text, pixelRatio = 1 }) {
    drawings += 1;
    const drawing = new Drawing(`aui-chart-${drawings}`, { width, height }, text, pixelRatio);
    for (const primitive of primitives) drawing.draw(primitive);
    return drawing.nodes();
}

class Drawing {
    #definitions = svgElement("defs");
    #ids = new Map();
    #root = svgElement("g");
    #open = [this.#root]; // the groups that are open, the innermost last

    constructor(prefix, size, text, pixelRatio) {
        Object.assign(this, { prefix, size, text, pixelRatio });
    }

    nodes() {
        return this.#ids.size > 0 ? [this.#definitions, this.#root] : [this.#root];
    }

    // The url() of a definition, made once for each `key`.
    #define(key, make) {
        let id = this.#ids.get(key);
        if (!id) {
            id = `${this.prefix}-${this.#ids.size}`;
            this.#ids.set(key, id);
            const definition = make();
            definition.setAttribute("id", id);
            this.#definitions.append(definition);
        }
        return `url(#${id})`;
    }

    #add(element) {
        this.#open.at(-1).append(element);
    }

    #begin(group) {
        this.#add(group);
        this.#open.push(group);
    }

    #end() {
        if (this.#open.length > 1) this.#open.pop();
    }

    // The room a mask or a filter works in: the chart and `margin` around it, in the chart's units (a line drawn straight has
    // no height for a share of its own box).
    #room(margin) {
        return { x: -margin, y: -margin, width: this.size.width + 2 * margin, height: this.size.height + 2 * margin };
    }

    draw(primitive) {
        switch (primitive.kind) {
            case "line": return this.#line(primitive);
            case "rect": return this.#add(filled(svgElement("rect", rectAttributes(primitive.rect)), primitive.ink));
            case "fill": return this.#fill(primitive.elements, primitive.ink);
            case "path": return this.#stroke(primitive.elements, primitive.ink, primitive.stroke);
            case "bar": return this.#bar(primitive);
            case "symbol": return this.#fill(symbolOutline(primitive.symbol, primitive.center, primitive.side), primitive.ink);
            case "markedLine": return this.#markedLine(primitive);
            case "text": return this.#label(primitive);
            case "turnedText": return this.#turnedLabel(primitive);
            case "beginEffect": return this.#beginEffect(primitive.effect);
            case "beginPlot": return this.#beginPlot(primitive.layer);
            case "endEffect": case "endPlot": return this.#end();
            case "roundedFill": return this.#roundedFill(primitive);
            case "border": return this.#border(primitive);
            case "gradientBar": return this.#gradientBar(primitive);
            default: return undefined;
        }
    }

    #fill(elements, ink) {
        this.#add(filled(svgElement("path", { d: pathData(elements) }), ink));
    }

    #stroke(elements, ink, stroke) {
        this.#add(stroked(svgElement("path", { d: pathData(elements) }), ink, stroke));
    }

    // A straight line along an axis sits on the device's pixels, so a thin one stays crisp.
    #line({ from, to, ink, stroke }) {
        const pixels = Math.max(Math.round(stroke.lineWidth * this.pixelRatio), 1);
        const snapped = (value) => (pixels % 2 === 1 ? Math.floor(value * this.pixelRatio) + 0.5 : Math.round(value * this.pixelRatio)) / this.pixelRatio;
        const [x1, x2] = from.x === to.x ? [snapped(from.x), snapped(to.x)] : [from.x, to.x];
        const [y1, y2] = from.y === to.y ? [snapped(from.y), snapped(to.y)] : [from.y, to.y];
        this.#add(stroked(svgElement("line", { x1, y1, x2, y2 }), ink, stroke));
    }

    #bar({ rect, shape, corners, ink }) {
        const isRounded = Object.values(corners).some((radius) => radius > 0);
        if (isSameRect(rect, shape)) {
            const element = isRounded ? svgElement("path", { d: roundedRectData(shape, corners) }) : svgElement("rect", rectAttributes(rect));
            this.#add(filled(element, ink));
            return;
        }
        const element = svgElement("rect", rectAttributes(rect));
        const data = roundedRectData(shape, corners);
        element.setAttribute("clip-path", this.#define(`clip ${data}`, () => svgElement("clipPath", {}, [svgElement("path", { d: data })])));
        this.#add(filled(element, ink));
    }

    // A line and the symbols on its points. A hollow symbol is a hole in this line alone, so another line still crosses it, and
    // an outline inside the symbol's box; a line half as wide as the box leaves no inside, and the symbol is then solid
    // (measured on macOS 27).
    #markedLine({ elements, ink, stroke, symbols }) {
        const isHollow = ({ symbol, lineWidth, side }) => isHollowOnALine(symbol) && lineWidth * 2 < side;
        const inner = ({ symbol, center, side, lineWidth }) => symbolOutline(symbol, center, side - lineWidth);
        const hollow = symbols.filter(isHollow);
        const solid = symbols.filter((symbol) => !isHollow(symbol));
        if (stroke.lineWidth > 0) {
            const line = stroked(svgElement("path", { d: pathData(elements) }), ink, stroke);
            if (hollow.length > 0) {
                const holes = pathData(hollow.flatMap(inner));
                line.setAttribute("mask", this.#define(`mask ${stroke.lineWidth} ${holes}`, () => {
                    const room = this.#room(Math.max(this.size.width, this.size.height));
                    return svgElement("mask", { maskUnits: "userSpaceOnUse", ...room },
                        [svgElement("rect", { ...room, fill: "#ffffff" }), svgElement("path", { d: holes, fill: "#000000" })]);
                }));
            }
            this.#add(line);
        }
        for (const lineWidth of [...new Set(hollow.map((symbol) => symbol.lineWidth))].sort((a, b) => a - b)) {
            if (!(lineWidth > 0)) continue; // just the hole
            const outlines = hollow.filter((symbol) => symbol.lineWidth === lineWidth).flatMap(inner);
            this.#stroke(outlines, ink, makeStroke({ lineWidth, lineCap: "round", lineJoin: "round" }));
        }
        if (solid.length > 0) this.#fill(solid.flatMap(({ symbol, center, side }) => symbolOutline(symbol, center, side)), ink);
    }

    #textElement(text, x, y, ink) {
        const element = svgElement("text", { x, y: y + this.text.ascent });
        element.textContent = text;
        return filled(element, ink);
    }

    #label({ text, position, alignment, ink }) {
        const { width, height } = this.text.size(text);
        this.#add(this.#textElement(text, position.x - width * alignment.x, position.y - height * alignment.y, ink));
    }

    #turnedLabel({ text, center, degrees, ink }) {
        const { width, height } = this.text.size(text);
        const element = this.#textElement(text, center.x - width / 2, center.y - height / 2, ink);
        element.setAttribute("transform", `rotate(${degrees} ${center.x} ${center.y})`);
        this.#add(element);
    }

    #beginEffect({ opacity, offset, blur, shadow }) {
        const group = svgElement("g");
        if (offset.x !== 0 || offset.y !== 0) group.setAttribute("transform", `translate(${offset.x} ${offset.y})`);
        if (opacity < 1) group.setAttribute("opacity", String(Math.max(opacity, 0)));
        if (blur > 0 || shadow) group.setAttribute("filter", this.#filter(Math.max(blur, 0), shadow));
        this.#begin(group);
    }

    // The shadow first, then the blur over both, SwiftUI's radius the deviation of each.
    #filter(blur, shadow) {
        const radius = Math.max(shadow?.radius ?? 0, 0);
        return this.#define(`filter ${JSON.stringify([blur, shadow])}`, () => {
            const reach = 3 * (blur + radius) + Math.max(Math.abs(shadow?.x ?? 0), Math.abs(shadow?.y ?? 0));
            const filter = svgElement("filter", { filterUnits: "userSpaceOnUse", "color-interpolation-filters": "sRGB",
                ...this.#room(reach + Math.max(this.size.width, this.size.height) / 2) });
            if (shadow) {
                const flood = svgElement("feFlood", { result: "color" });
                flood.style.floodColor = shadow.color ? cssColor(shadow.color) : DEFAULT_SHADOW_COLOR;
                filter.append(
                    svgElement("feGaussianBlur", { in: "SourceAlpha", stdDeviation: radius }),
                    svgElement("feOffset", { dx: shadow.x, dy: shadow.y, result: "shape" }),
                    flood,
                    svgElement("feComposite", { in: "color", in2: "shape", operator: "in", result: "shadow" }),
                    svgElement("feMerge", { result: "marks" }, [svgElement("feMergeNode", { in: "shadow" }), svgElement("feMergeNode", { in: "SourceGraphic" })]),
                );
            }
            if (blur > 0) filter.append(svgElement("feGaussianBlur", { in: shadow ? "marks" : "SourceGraphic", stdDeviation: blur }));
            return filter;
        });
    }

    #beginPlot({ rect, radius, opacity, clips }) {
        const group = svgElement("g");
        if (opacity < 1) group.setAttribute("opacity", String(Math.max(opacity, 0)));
        if (clips) {
            group.setAttribute("clip-path", this.#define(`plot ${JSON.stringify([rect, radius])}`,
                () => svgElement("clipPath", {}, [this.#roundedRect(rect, radius)])));
        }
        this.#begin(group);
    }

    #roundedRect(rect, radius) {
        const { width, height } = rectAttributes(rect);
        const held = Math.min(Math.max(radius, 0), width / 2, height / 2);
        return svgElement("rect", { ...rectAttributes(rect), ...(held > 0 ? { rx: held, ry: held } : {}) });
    }

    #roundedFill({ rect, radius, ink }) {
        this.#add(filled(this.#roundedRect(rect, radius), ink));
    }

    // Inside `rect`; one too wide to leave an inside fills it.
    #border({ rect, width, ink }) {
        const { x, y, width: across, height: down } = rectAttributes(rect);
        if (width * 2 >= Math.min(across, down)) {
            this.#add(filled(svgElement("rect", { x, y, width: across, height: down }), ink));
            return;
        }
        this.#add(stroked(svgElement("rect", { x: x + width / 2, y: y + width / 2, width: across - width, height: down - width }), ink,
            makeStroke({ lineWidth: width })));
    }

    #gradientBar({ rect, stops, vertical }) {
        const element = svgElement("rect", rectAttributes(rect));
        element.style.fill = this.#define(`gradient ${JSON.stringify([rect, stops, vertical])}`, () => {
            const { x, y, width, height } = rect;
            const gradient = svgElement("linearGradient", { gradientUnits: "userSpaceOnUse", x1: x, y1: y, x2: vertical ? x : x + width, y2: vertical ? y + height : y });
            for (const { color, offset } of stops) {
                const stop = svgElement("stop", { offset });
                stop.style.stopColor = cssColor(color);
                gradient.append(stop);
            }
            return gradient;
        });
        this.#add(element);
    }
}
