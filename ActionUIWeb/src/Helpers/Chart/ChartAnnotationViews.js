// ChartAnnotationViews.js - the views of a chart's annotations: each is the element in its "content", built with its mark's row
// as a template row is, and placed beside its mark over the drawing (ChartAnnotations.js says where).
//
// A view is kept while what it shows (its content and its mark's row) stays the same. Past 1000 annotations the chart draws its
// marks without them, as on Apple. A view is seen anywhere, past the chart's edges too, as Swift Charts draws it (measured on
// macOS 27); along an axis that scrolls only in the plot, where the marks stop.

import { annotationBounds, placeAnnotation } from "./ChartAnnotations.js";

const MOST_ANNOTATIONS = 1000; // Swift Charts' limit (ChartRenderCache)
const BEYOND = "-100000px"; // no clip on a side

const annotationsOf = ({ mark }) => mark.modifiers.filter(({ kind }) => kind === "annotation").map(({ spec }) => spec);

// The content as text, to compare two parses of one description. Ids given to elements without one (negative) differ.
const contentTexts = new WeakMap();
function contentText(content) {
    let text = contentTexts.get(content);
    if (text === undefined) {
        text = JSON.stringify(content, (key, value) => (key === "id" && value < 0 ? undefined : value));
        contentTexts.set(content, text);
    }
    return text;
}

export class ChartAnnotationViews {
    #views = new Map(); // what a view shows, as text -> the views that show it
    #byMark = new Map(); // "instance ordinal" -> { box, spec }
    #place = () => {};
    #observer = new ResizeObserver(() => this.#place()); // a view that changes its size (an image that loads) is placed again

    // build(content, cells, row) makes the view of an element for a row, -1 without one.
    constructor(build) {
        this.build = build;
        this.layer = document.createElement("div");
        this.layer.className = "aui-chart-annotations";
    }

    // Makes the views the instances annotate and removes the ones they no longer do. Returns the number of annotations when
    // it is past the limit, else null.
    update(instances) {
        const wanted = instances.flatMap((instance, index) => annotationsOf(instance).map((spec, ordinal) => ({ instance, index, spec, ordinal })));
        const isPastLimit = wanted.length > MOST_ANNOTATIONS;
        const unused = this.#views;
        this.#views = new Map();
        this.#byMark = new Map();
        for (const { instance, index, spec, ordinal } of isPastLimit ? [] : wanted) {
            // One that reads no row (outside a ForEach) gets none.
            const [row, cells] = spec.readsRows ? [instance.row ?? -1, instance.annotationRow] : [-1, []];
            const shown = JSON.stringify([ordinal, row, cells, contentText(spec.content)]);
            const box = unused.get(shown)?.shift() ?? this.#makeBox(spec.content, cells, row);
            this.#views.set(shown, [...(this.#views.get(shown) ?? []), box]);
            this.#byMark.set(`${index} ${ordinal}`, { box, spec });
        }
        for (const box of [...unused.values()].flat()) {
            this.#observer.unobserve(box);
            box.remove();
        }
        return isPastLimit ? wanted.length : null;
    }

    #makeBox(content, cells, row) {
        const box = document.createElement("div");
        box.className = "aui-chart-annotation";
        box.append(this.build(content, cells, row));
        this.layer.append(box);
        this.#observer.observe(box);
        return box;
    }

    // Places each view beside its mark in a layout's geometry; one whose mark is not drawn is hidden.
    place(geometry) {
        this.#place = () => this.place(geometry);
        const bounds = annotationBounds(geometry);
        const placed = new Set();
        // The sizes are read before any place is written, so the browser lays the views out once.
        const places = geometry.annotations.flatMap((annotation) => {
            const view = this.#byMark.get(`${annotation.instance} ${annotation.ordinal}`);
            if (!view) return [];
            const size = { width: view.box.offsetWidth || 0, height: view.box.offsetHeight || 0 };
            return [{ box: view.box, at: placeAnnotation(view.spec, annotation, size, bounds) }];
        });
        for (const { box, at } of places) {
            Object.assign(box.style, { left: `${at.x}px`, top: `${at.y}px`, visibility: "" });
            placed.add(box);
        }
        for (const { box } of this.#byMark.values()) if (!placed.has(box)) box.style.visibility = "hidden";
        this.layer.style.clipPath = clipOf(geometry);
        // The clip path hides the views past the window but leaves them their room, which the page would scroll to.
        this.layer.style.overflowX = geometry.xScroll ? "clip" : "";
        this.layer.style.overflowY = geometry.yScroll ? "clip" : "";
    }

    disconnect() {
        this.#observer.disconnect();
    }
}

function clipOf({ plot, chart, xScroll, yScroll }) {
    if (!xScroll && !yScroll) return "";
    const [left, right] = xScroll ? [`${plot.x}px`, `${chart.width - plot.x - plot.width}px`] : [BEYOND, BEYOND];
    const [top, bottom] = yScroll ? [`${plot.y}px`, `${chart.height - plot.y - plot.height}px`] : [BEYOND, BEYOND];
    return `inset(${top} ${right} ${bottom} ${left})`;
}
