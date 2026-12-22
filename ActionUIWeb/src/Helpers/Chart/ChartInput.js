// ChartInput.js - a chart's selection by mouse and touch (chartXSelection, chartYSelection, chartAngleSelection), as Swift
// Charts takes it on macOS and iOS and the GTK and Android renderers do:
//
// - A mouse over the plot selects a value or an angle, which goes when the pointer leaves the chart; a drag with the primary
//   button selects a range, from where it started to where it is, which goes when the button is released.
// - A touch selects the values and the angle under the finger at once, and they follow it; a range is a drag. All of them go
//   when the finger lifts, or when the browser takes the touch to scroll the page (touchAction).

import { selectsNothing } from "./ChartModel.js";
import { angleAtPoint, rangeBetweenPoints, valueAtPoint } from "./ChartSelectionHit.js";

const CONTROLS = "button, a, input, select, textarea";

// The CSS touch-action of a chart: which touches the browser may take to scroll what holds the chart. A range keeps the whole
// drag; values follow the finger across the axis they are on, and leave a drag the other way to the page.
export function touchAction({ selection }) {
    if (selectsNothing(selection)) return "auto";
    if (selection.x === "range" || selection.y === "range") return "none";
    return selection.y === "value" && selection.x === null && !selection.angle ? "pan-x" : "pan-y";
}

// Listens on `chart.node`. `chart` has the current { spec, marks, geometry }, pointOf(event), the place of an event in the
// chart's points, and select(change), which applies change(selection) to the selection it holds.
export function takeSelection(chart) {
    const { node } = chart;
    let press = null; // the button or finger that is down: { pointer, pointerType, start, isTouch, hasMoved }

    node.addEventListener("pointerdown", (event) => {
        const { x, y } = chart.spec.selection;
        const isTouch = event.pointerType !== "mouse";
        const selectsRange = x === "range" || y === "range";
        // A first finger, or the mouse pressed again, ends a gesture whose end the chart did not see: one that went on
        // outside it after it lost the pointer, or after it left the document.
        if (event.isPrimary && press?.pointerType === event.pointerType) release({ pointerId: press.pointer });
        if (press || event.button !== 0 || !chart.geometry || !(selectsRange || (isTouch && !selectsNothing(chart.spec.selection)))) return;
        if (event.target?.closest?.(CONTROLS)) return; // a control in an annotation
        const start = chart.pointOf(event);
        press = { pointer: event.pointerId, pointerType: event.pointerType, start, isTouch, hasMoved: false };
        node.setPointerCapture?.(event.pointerId);
        if (isTouch) chart.select((selection) => withValuesAt(selection, chart, start));
    });

    node.addEventListener("pointermove", (event) => {
        if (!chart.geometry) return;
        const point = chart.pointOf(event);
        if (!press) {
            if (event.pointerType !== "touch" && event.buttons === 0) chart.select((selection) => withValuesAt(selection, chart, point));
            return;
        }
        const { pointer, start, isTouch } = press;
        if (event.pointerId !== pointer || (!press.hasMoved && point.x === start.x && point.y === start.y)) return;
        press.hasMoved = true;
        chart.select((selection) => {
            const next = withRange(selection, chart, start, point);
            return isTouch ? withValuesAt(next, chart, point) : next;
        });
    });

    const release = (event) => {
        if (event.pointerId !== press?.pointer) return;
        const { isTouch, hasMoved } = press;
        press = null;
        // A click that did not move selected no range: there is nothing to clear.
        if (isTouch || hasMoved) chart.select((selection) => without(selection, chart.spec.selection, isTouch ? ["range", "value"] : ["range"]));
    };
    node.addEventListener("pointerup", release);
    node.addEventListener("pointercancel", release);

    node.addEventListener("pointerleave", (event) => {
        if (!press && event.pointerType !== "touch") chart.select((selection) => without(selection, chart.spec.selection, ["value"]));
    });
}

// The selection with the values and the angle at `point`, none outside the plot.
function withValuesAt(selection, { spec, marks, geometry }, point) {
    const next = { ...selection };
    for (const axis of ["x", "y"]) {
        if (spec.selection[axis] !== "value") continue;
        const scalar = valueAtPoint(point, axis, spec.selection[`${axis}Type`], geometry);
        next[axis] = scalar && { kind: "value", scalar };
    }
    if (spec.selection.angle) Object.assign(next, angleAtPoint(point, marks.instances, spec.selection.angleType, geometry) ?? { angle: null, row: null });
    return next;
}

function withRange(selection, { spec, geometry }, start, end) {
    const next = { ...selection };
    for (const axis of ["x", "y"]) {
        if (spec.selection[axis] === "range") next[axis] = rangeBetweenPoints(start, end, axis, spec.selection[`${axis}Type`], geometry);
    }
    return next;
}

// The selection without its parts of `modes` ("value", which the angle is too, and "range").
function without(selection, spec, modes) {
    const next = { ...selection };
    for (const axis of ["x", "y"]) if (modes.includes(spec[axis])) next[axis] = null;
    if (spec.angle && modes.includes("value")) Object.assign(next, { angle: null, row: null });
    return next;
}
