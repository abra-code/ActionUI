// Presents a window with one Chart (id 10) for the chart element's tests, 400 by 300 points unless told otherwise.

import { installDom, makeElement, makeLogger } from "./dom-stub.mjs";

const isUnder = (node, className) => (node?.classList?.contains(className) ? node : (node?.children ?? []).map((child) => isUnder(child, className)).find(Boolean) ?? null);

// { win, logger, actions, node, chart, dom, rootOf, texts, resize, fire }. `actions` collects the actions "picked" and
// "open" as [actionID, viewID, viewPartID].
export async function presentChart(chart, properties = {}, { id = 10, width = 400, height = 300, isPhone = false } = {}) {
    const dom = installDom();
    if (isPhone) dom.setViewportWidth(390);
    const { Window, Application } = await import("../src/ActionUI.js");
    const logger = makeLogger();
    const win = Window.fromJSON({ type: "VStack", children: [{ type: "Chart", ...(id && { id }), properties: { chart, ...properties } }] }, undefined, logger);
    const host = makeElement();
    const app = new Application({ name: "Test" });
    const actions = [];
    for (const name of ["picked", "open"]) app.action(name, ({ actionID, viewID, viewPartID }) => actions.push([actionID, viewID, viewPartID]));
    app.presentWindow(win, host);
    const node = isUnder(host, "aui-chart");
    node.getBoundingClientRect = () => ({ left: 0, top: 0, width, height });
    win.model.findNode = (wanted) => (wanted === 10 ? node : null); // the stub's querySelector finds nothing
    const resize = (size) => {
        for (const observer of globalThis.ResizeObserver.instances) {
            if (observer.targets.includes(node)) observer.callback([{ target: node, contentRect: size }], observer);
        }
    };
    resize({ width, height });
    return {
        win, logger, actions, node, resize, dom, chart: node.auiChart,
        texts: () => node.querySelectorAll("text").map(({ textContent }) => textContent),
        // A pointer event at a point of the chart.
        fire: (name, { x, y }, event = {}) => node.fire(name, { clientX: x, clientY: y, pointerId: 1, pointerType: "mouse", button: 0, buttons: 0, ...event }),
    };
}

const plotted = (label, value, type) => ({ label, value, ...(type && { type }) });

// Bars of the first column's names, as high as the second's numbers.
export const bars = (rows, { mark = {}, ...extra } = {}) => ({
    columns: ["day", { name: "count", type: "number" }], data: rows,
    content: [{ type: "ForEach", content: [{ type: "BarMark", x: plotted("Day", "$day"), y: plotted("Count", "$count"), ...mark }] }], ...extra,
});

// Points from 0 to 100 along x.
export const points = (extra) => ({
    columns: [{ name: "x", type: "number" }, { name: "y", type: "number" }], data: Array.from({ length: 101 }, (_, index) => [index, index % 10]),
    content: [{ type: "ForEach", content: [{ type: "PointMark", x: plotted("X", "$x"), y: plotted("Y", "$y") }] }], ...extra,
});
