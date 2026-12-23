// ChartLayoutPlotStyle.js - a chart's plot style. The port of ChartLayout+PlotStyle.swift, after the Android library's
// ChartLayoutPlotStyle.kt.
//
// A plot style is a layer of its own, over the axes: its background hides the gridlines and any category labels on y, the marks
// draw on it, and its opacity, corner radius and clip shape take all of that together. Its border draws square around the
// layer, padding moves the plot and its axes in from the border, and a frame sets the plot's size, centered in its room.
//
// Its properties are view modifiers, read by the rules any view's are; a value that is not usable is as if absent. Shadow,
// offset and foregroundStyle are not drawn.

import { asObject, asString, looseDouble } from "./ChartJSON.js";
import { swiftMax, swiftMin } from "./ChartMath.js";
import { parseColor } from "./ChartModel.js";
import { colorInk, rectAt } from "./ChartPrimitives.js";

const SYSTEM_PADDING = 16;
const BLACK = { kind: "named", name: "black" };

export class ChartPlotStyle {
    #padding; #frame; #clips; #radius; #opacity;

    constructor(properties) {
        this.background = parseColor(properties.background);
        this.border = parseBorder(properties.border); // { width, ink } or null
        this.#padding = parsePadding(properties.padding);
        this.#frame = parseFrame(properties.frame);
        const opacity = looseDouble(properties.opacity);
        this.#opacity = opacity !== null && opacity >= 0 && opacity <= 1 ? opacity : 1;
        const cornerRadius = looseDouble(properties.cornerRadius);
        const clipRadius = parseClipShape(properties.clipShape);
        // A corner radius and a rounded clip shape both clip, so the larger shows. A corner radius of 0 clips too (measured on
        // macOS 27).
        this.#clips = cornerRadius !== null || clipRadius !== null;
        this.#radius = swiftMax(swiftMax(cornerRadius ?? 0, clipRadius ?? 0), 0);
    }

    // The size a frame sets, centered in the plot's room even when larger than it. A minimum or a maximum limits the room, and an
    // ideal size changes nothing (measured on macOS 27).
    framed(area) {
        if (!this.#frame) return area;
        const { width, height, minWidth, maxWidth, minHeight, maxHeight } = this.#frame;
        const framedWidth = framedSize(area.width, width, minWidth, maxWidth);
        const framedHeight = framedSize(area.height, height, minHeight, maxHeight);
        return rectAt(area.x + (area.width - framedWidth) / 2, area.y + (area.height - framedHeight) / 2, framedWidth, framedHeight);
    }

    padded(frame) {
        if (!this.#padding) return frame;
        const { top, leading, bottom, trailing } = this.#padding;
        // Padding past the frame leaves a point of plot, in the middle (measured on macOS 27).
        const width = swiftMax(frame.width - leading - trailing, 1);
        const height = swiftMax(frame.height - top - bottom, 1);
        return rectAt(frame.x + (frame.width - width + leading - trailing) / 2, frame.y + (frame.height - height + top - bottom) / 2, width, height);
    }

    // null when the marks need no layer, so a chart without a style draws as it always did.
    layer(frame) {
        if (!this.background && !(this.#opacity < 1) && !this.#clips) return null;
        // The largest is half the short side, however large the radius.
        return { rect: frame, radius: swiftMin(this.#radius, swiftMin(frame.width, frame.height) / 2), opacity: this.#opacity, clips: this.#clips };
    }
}

function framedSize(room, fixed, lowest, highest) {
    let size = fixed ?? room;
    if (highest !== null) size = swiftMin(size, highest);
    if (lowest !== null) size = swiftMax(size, lowest);
    return Number.isFinite(size) && size >= 0 ? size : room;
}

function parsePadding(value) {
    const all = (size) => ({ top: size, leading: size, bottom: size, trailing: size });
    const object = asObject(value);
    if (object) {
        const edges = Object.keys(all(0)).map((edge) => [edge, looseDouble(object[edge])]);
        return edges.every(([, size]) => size === null) ? null : Object.fromEntries(edges.map(([edge, size]) => [edge, size ?? 0]));
    }
    const size = looseDouble(value);
    if (size !== null) return all(size);
    return asString(value)?.toLowerCase() === "default" ? all(SYSTEM_PADDING) : null;
}

const FIXED_FRAME_KEYS = ["width", "height"];
const FLEXIBLE_FRAME_KEYS = ["minWidth", "idealWidth", "maxWidth", "minHeight", "idealHeight", "maxHeight"];

function parseFrame(value) {
    const object = asObject(value);
    if (!object) return null;
    const isGiven = (key) => object[key] !== undefined;
    if (FIXED_FRAME_KEYS.some(isGiven) && FLEXIBLE_FRAME_KEYS.some(isGiven)) return null;
    const keys = [...FIXED_FRAME_KEYS, ...FLEXIBLE_FRAME_KEYS];
    if (keys.some((key) => isGiven(key) && looseDouble(object[key]) === null)) return null;
    return Object.fromEntries(keys.map((key) => [key, looseDouble(object[key])]));
}

function parseBorder(value) {
    const object = asObject(value);
    if (!object) return null;
    const color = asString(object.color);
    const width = looseDouble(object.width);
    if ((object.color !== undefined && color === null) || (object.width !== undefined && width === null)) return null;
    return { width: width ?? 1, ink: colorInk(parseColor(color) ?? BLACK) };
}

// The corner radius a clip shape clips by, 0 for one drawn as a rectangle; null without one.
function parseClipShape(value) {
    if (["rectangle", "circle", "capsule", "ellipse"].includes(value)) return 0;
    const object = asObject(value);
    if (object?.type !== "roundedRectangle") return null;
    const radius = looseDouble(object.cornerRadius);
    if (radius !== null) return radius;
    const radiusX = looseDouble(object.cornerRadiusX);
    const radiusY = looseDouble(object.cornerRadiusY);
    return radiusX !== null && radiusY !== null ? swiftMin(radiusX, radiusY) : null;
}
