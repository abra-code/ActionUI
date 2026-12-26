// AdaptiveView.js - AdaptiveView element.
// Web analog of ActionUI/Core/Elements/AdaptiveView.swift, which describes the JSON.
//
// Shows the first of its `layouts` whose `when` holds for the space it is given, or the last one. It fills its space as a
// GeometryReader does (theme.css), so its size never depends on the layout it shows, and centers a layout of another size.
//
// A ResizeObserver tells the size after the page is laid out and before it is painted, and the layout is built then, so no
// frame shows another layout, or none. Until the first size nothing is built. The views of a layout that is left are
// removed: scroll positions and focus are lost. What the elements of several layouts share is kept by
// ActionUIModel.switchLayout.
//
// Its value is the name of the layout shown, read-only; `valueChangeActionID` fires once another one is shown.
//
// Differences from Apple: a title or a toolbar in a layout is shown with the layout, not in the bar of the screen around
// the AdaptiveView, as it is for a LoadableView's content. An on-screen keyboard changes no size here, unless the page asks
// for that (interactive-widget=resizes-content in its viewport tag).

import { buildElementView, getConstruction, register } from "../Common/ActionUIRegistry.js";
import { layoutIndex } from "../Common/AdaptiveLayout.js";
import { LayoutTree } from "../Common/LayoutTree.js";
import { markReaderContent, refreshExpansion } from "../Common/ModifierResolver.js";
import { HOST_ORIGIN } from "../Common/TrustPolicy.js";

const templateWarned = new WeakSet(); // loggers

// Elements of two types can be one element (a row of pictures in one layout and a column in another, a Table and a List),
// unless both have a value, of different kinds.
function logUnsharableTypes(element, ctx) {
    const types = new Map(); // id -> the type of its first place
    for (const { element: { id, type } } of ctx.layoutTree.places(element)) {
        if (!(id > 0)) continue;
        const first = types.get(id);
        if (first === undefined) types.set(id, type);
        else if (!canShareValue(first, type)) {
            ctx.logger.log(`Id ${id} in window ${ctx.windowUUID} is a ${first} in one layout of an AdaptiveView and a ${type} in another: their values differ in kind, so they cannot share an id`, "error");
        }
    }
}

function canShareValue(type, other) {
    const [one, two] = [type, other].map((name) => getConstruction(name)?.valueType ?? "none");
    return one === two || one === "none" || two === "none";
}

register("AdaptiveView", {
    valueType: "string",

    validateProperties: (properties) => properties,

    buildView: (given, properties, outerCtx) => {
        const node = document.createElement("div");
        if (outerCtx.templateContext) {
            // A template row's elements have no ids, so its layouts could share nothing.
            if (!templateWarned.has(outerCtx.logger)) {
                templateWarned.add(outerCtx.logger);
                outerCtx.logger.log("An AdaptiveView in a template shows nothing: put the element with the template in its layouts instead", "warning");
            }
            node.className = "aui-empty";
            return node;
        }
        node.className = "aui-geometry-reader aui-adaptive";

        const ctx = { ...outerCtx };
        let element = given;
        if (!ctx.layoutTree) {
            node.auiLayoutTree = ctx.layoutTree = new LayoutTree(given);
            element = ctx.layoutTree.root;
            ctx.model.recordLayoutOrigins(ctx.layoutTree, ctx);
            logUnsharableTypes(element, ctx);
        }
        ctx.build = (child) => buildElementView(child, ctx);
        const tree = ctx.layoutTree;
        const layouts = tree.layoutsOf(element);
        tree.shown.delete(element); // built again in another layout of an AdaptiveView around it

        const show = (index) => {
            ctx.model.switchLayout(tree, element, index, node, () => {
                const content = layouts[index].content ? ctx.build(layouts[index].content) : null;
                node.replaceChildren(...(content ? [content] : []));
                node.auiReaderPass = undefined;
                if (content) markReaderContent(node, content, "center center");
                refreshExpansion(node);
            });
            if (typeof properties.valueChangeActionID !== "string") return;
            // After the callback that told the size, and still before the page is painted.
            queueMicrotask(() => ctx.model.dispatchAction(properties.valueChangeActionID, element.id, 0, null, ctx.origin ?? HOST_ORIGIN));
        };

        const observer = new ResizeObserver((entries) => {
            const box = entries[0]?.borderBoxSize?.[0];
            const [width, height] = box ? [box.inlineSize, box.blockSize] : [node.clientWidth, node.clientHeight];
            // Out of the document or hidden, it has no size, and keeps its layout.
            if (!(width > 0 && height > 0)) return;
            const index = layoutIndex(layouts, width, height);
            if (index >= 0 && tree.shown.get(element) !== index) show(index);
        });
        observer.observe(node);
        node._auiDestroy = () => observer.disconnect();

        if (element.id > 0) {
            ctx.model.bind(element.id, {
                isReadOnly: true,
                getValue: () => layouts[tree.shown.get(element)]?.name ?? null,
                setValue: () => {},
            });
        }
        return node;
    },
});
