// GeometryReader.js — GeometryReader element.
// Web analog of ActionUI/Views/GeometryReader.swift (and ActionUIAndroid
// Views/GeometryReader.kt).
//
// ActionUI's GeometryReader is NOT SwiftUI's closure-based proxy (a JSON child
// cannot run a closure). It is the cross-platform reinterpretation the schema
// defines (Documentation/Schemas/GeometryReader.md): a greedy container holding a
// single `content` child, aligned within the box (default topLeading), that
// reports its measured size to the host as observable state — `states["size"] =
// [width, height]`, read on demand via getElementState(id, "size"), with the same call
// on Apple, Android, and the web. No value bridge.
//
// `sizeChangeActionID` tells the host about a new size: once with the first one, then
// once a change has settled (no other for 0.15 seconds), with the context
// { width, height }. A size with no area (a hidden view) is no size, and one that comes
// back before it settles fires nothing. In a template row the action names the container
// and the row. The size sent is kept with the window's model, so a view built again at
// the same size (another layout of an AdaptiveView) fires nothing. An on-screen keyboard
// changes no size here, unless the page asks for that (interactive-widget=resizes-content
// in its viewport tag).
//
// Web specifics:
//   * Greedy fill is the .aui-shape idiom (flex-grow: var(--aui-view-grow) + align-self:stretch);
//     an explicit numeric frame dimension pins the box (flex-grow:0 inline), the
//     same discipline createShapeBox uses. CSS lays it out - no JS measure loop.
//   * The single-cell grid places the content child by `alignment` via place-self
//     (the ZStack alignment vocabulary), defaulting to topLeading like Apple.
//   * A ResizeObserver (the Canvas pattern) keeps a live border-box size that the
//     state binding returns; size is reported in CSS px (the host's coordinate
//     space), seeded [0, 0] until the first layout.
//   * On an unbounded axis (inside a vertical or horizontal ScrollView) it takes its
//     ideal length, 10, as SwiftUI does, its content overflowing from the top
//     leading corner (theme.css); give it a frame extent there for more room.

import { register } from "../Common/ActionUIRegistry.js";
import { markReaderContent } from "../Common/ModifierResolver.js";
import { HOST_ORIGIN } from "../Common/TrustPolicy.js";

// SwiftUI alignments -> CSS place-self (block/vertical + inline/horizontal),
// the same mapping ZStack uses. GeometryReader's default is topLeading (NOT
// center like most containers).
const GR_ALIGN = {
    topLeading: "start start", top: "start center", topTrailing: "start end",
    leading: "center start", center: "center center", trailing: "center end",
    bottomLeading: "end start", bottom: "end center", bottomTrailing: "end end",
};
const GR_VALID = Object.keys(GR_ALIGN);

// How long a size must stay the same before sizeChangeActionID fires, in milliseconds.
const SETTLES_AFTER = 150;

// Fires `actionID` with the sizes `changed` is told, as described above; `stop` ends it.
function sizeAction(actionID, element, node, ctx) {
    const row = ctx.templateContext;
    let sentInRow = null; // a row's elements have no ids
    let latest = null;
    let timer = null;
    const isSent = () => {
        const sent = row ? sentInRow : ctx.model.sentSizes.get(element.id);
        return sent !== undefined && sent !== null && sent[0] === latest[0] && sent[1] === latest[1];
    };
    const isFirst = () => (row ? sentInRow === null : !ctx.model.sentSizes.has(element.id));
    const send = () => {
        timer = null;
        // The window may have closed since, or the element been removed.
        if (latest === null || isSent() || node.isConnected === false) return;
        if (row) sentInRow = latest; else ctx.model.sentSizes.set(element.id, latest);
        const [viewID, viewPartID] = row ? [row.parentID, row.rowIndex] : [element.id, 0];
        ctx.model.dispatchAction(actionID, viewID, viewPartID, { width: latest[0], height: latest[1] }, ctx.origin ?? HOST_ORIGIN);
    };
    return {
        changed: (size) => {
            if (!(size[0] > 0 && size[1] > 0)) return;
            latest = [...size];
            clearTimeout(timer);
            timer = null;
            if (isFirst()) queueMicrotask(send); // after the callback that told it, with no wait
            else if (!isSent()) timer = setTimeout(send, SETTLES_AFTER);
        },
        stop: () => { clearTimeout(timer); latest = null; },
    };
}

register("GeometryReader", {
    valueType: "none",

    // Mirrors GeometryReader.swift validateProperties: an invalid alignment warns
    // and defaults to topLeading (warning text matched).
    validateProperties: (properties, logger) => {
        const validated = { ...properties };
        if (validated.alignment !== undefined) {
            if (typeof validated.alignment !== "string" || !GR_VALID.includes(validated.alignment)) {
                logger.log(`GeometryReader alignment '${validated.alignment}' invalid; defaulting to 'topLeading'`, "warning");
                validated.alignment = "topLeading";
            }
        }
        return validated;
    },

    // The documented size store (states["size"] = [width, height]); [0, 0] until
    // the first layout reports a real size.
    initialStates: () => ({ size: [0, 0] }),

    buildView: (element, properties, ctx) => {
        const node = document.createElement("div");
        node.className = "aui-geometry-reader";

        // An explicit numeric frame dimension pins the greedy box (same as
        // createShapeBox), so a frame'd reader keeps its size in a flex stack.
        const frame = properties.frame;
        if (typeof frame === "object" && frame !== null
            && (typeof frame.width === "number" || typeof frame.height === "number")) {
            node.style.flexGrow = "0";
        }

        const content = element.subviews?.content;
        if (content) {
            const child = ctx.build(content);
            node.appendChild(child);
            // SwiftUI offers the content the reader's whole size, so content that fills a way fills the reader that
            // way; fixed-size content keeps the alignment.
            markReaderContent(node, child, GR_ALIGN[properties.alignment] ?? GR_ALIGN.topLeading);
        }

        // Live measured size (border box, CSS px), returned by the state binding.
        let size = [0, 0];
        const action = typeof properties.sizeChangeActionID === "string"
            ? sizeAction(properties.sizeChangeActionID, element, node, ctx) : null;
        const observer = new ResizeObserver((entries) => {
            const box = entries[0]?.borderBoxSize?.[0];
            size = box
                ? [box.inlineSize, box.blockSize]
                : [node.clientWidth, node.clientHeight];
            action?.changed(size);
        });
        observer.observe(node);

        // states["size"] is read-only from the host (a measured quantity); a
        // setState is a no-op so setElementState never throws.
        if (element.id > 0) {
            ctx.model.bindState(element.id, {
                getState: (key) => (key === "size" ? [...size] : undefined),
                setState: () => {},
            });
        }

        node._auiDestroy = () => {
            observer.disconnect();
            action?.stop();
        };
        return node;
    },
});
