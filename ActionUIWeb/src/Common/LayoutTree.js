// LayoutTree.js - the elements in an AdaptiveView's layouts, shown or not.
// Web analog of ActionUI/Core/Common/LayoutPlacement.swift.
//
// The same id in two layouts is one element drawn in two ways, and only the layout in use is built. On the web the built
// views are the elements, so what a layout switch must not lose is kept here: the value, the states and the properties
// the host or the user changed. A property needs no copy (ActionUIModel.propertyOverrides). The host can also read and set
// an element of a layout that is not shown, and insert into and remove from it: the tree has every element, and an
// insertion or a removal changes it in all the layouts, as the views are built from it again.
//
// The outermost AdaptiveView makes one tree, which the AdaptiveViews in its layouts share (ctx.layoutTree). It is found by
// its view (`auiLayoutTree`, class aui-adaptive), so it goes with the view.

import { ActionUIElement } from "./ActionUIElement.js";
import { AdaptiveLayout } from "./AdaptiveLayout.js";

// Container keys an element can be removed from (ActionUIInsertion.js); the others hold it for good.
const FLAT_KEYS = new Set(["children", "destinations"]);

// A copy of the element and its subviews, whose containers can change without changing the window's JSON.
function copyOf(element) {
    if (element === null || typeof element !== "object") return element;
    if (Array.isArray(element)) return element.map(copyOf);
    if (element instanceof AdaptiveLayout) return new AdaptiveLayout(element.name, element.conditions, copyOf(element.content));
    if (!element.subviews) return element;
    const subviews = Object.fromEntries(Object.entries(element.subviews).map(([key, value]) => [key, copyOf(value)]));
    return new ActionUIElement(element.id, element.type, element.properties, subviews);
}

export class LayoutTree {
    constructor(adaptiveView) {
        this.root = copyOf(adaptiveView);
        this.shown = new Map(); // an AdaptiveView's element -> the index of the layout it shows
        this.kept = new Map();  // id -> { valueType, value?, states: {} }
    }

    layoutsOf(adaptiveView) {
        return adaptiveView.subviews?.layouts ?? [];
    }

    // Every element of the layouts, in each of its places: { element, list, isShown }. `list` is the array it can be
    // removed from, or null; `isShown` whether the layouts it is in are in use. Not the elements of a template, which
    // are no elements of the window.
    *places(adaptiveView = this.root, isShown = true) {
        for (const [index, layout] of this.layoutsOf(adaptiveView).entries()) {
            if (layout.content) yield* this.#within(layout.content, null, isShown && this.shown.get(adaptiveView) === index);
        }
    }

    *#within(element, list, isShown) {
        yield { element, list, isShown };
        for (const [key, value] of Object.entries(element.subviews ?? {})) {
            if (key === "template") continue;
            if (key === "layouts") yield* this.places(element, isShown);
            else if (key === "rows") for (const row of value) for (const cell of row) yield* this.#within(cell, row, isShown);
            else if (Array.isArray(value)) for (const child of value) yield* this.#within(child, FLAT_KEYS.has(key) ? value : null, isShown);
            else yield* this.#within(value, null, isShown);
        }
    }

    // The ids in layout `index` of `adaptiveView`, at any depth.
    idsIn(adaptiveView, index) {
        const content = this.layoutsOf(adaptiveView)[index]?.content;
        return new Set(content ? [...this.#within(content, null, false)].map((place) => place.element.id) : []);
    }

    // The places of the element with this id, the one shown first.
    placesOf(id) {
        const places = [...this.places()].filter((place) => place.element.id === id);
        return places.sort((a, b) => Number(b.isShown) - Number(a.isShown));
    }

    ids() {
        return new Set([...this.places()].map((place) => place.element.id).filter((id) => id > 0));
    }

    // What the host or the user changed of an element, made when there is nothing yet.
    keep(id) {
        let kept = this.kept.get(id);
        if (!kept) this.kept.set(id, kept = { states: {} });
        return kept;
    }
}

// The trees under `node`, itself included.
export function layoutTreesIn(node) {
    if (!node) return [];
    return [node, ...(node.querySelectorAll?.(".aui-adaptive") ?? [])].map((one) => one.auiLayoutTree).filter(Boolean);
}
