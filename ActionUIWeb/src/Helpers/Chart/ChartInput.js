// ChartInput.js - a chart's selection by mouse and touch (chartXSelection, chartYSelection, chartAngleSelection), as Swift
// Charts takes it on macOS and iOS and the GTK and Android renderers do:
//
// - A mouse over the plot selects a value or an angle, which goes when the pointer leaves the chart; a drag with the primary
//   button selects a range, from where it started to where it is, which goes when the button is released.
// - A touch selects the values and the angle under the finger at once, and they follow it; a range is a drag. All of them go
//   when the finger lifts, or when the browser takes the touch to scroll the page (touchAction).
// - On a chart that scrolls (ChartScrolling.js) a touch selects after a long press that has not moved, as on iOS, and then
//   keeps the drag.

import { selectsNothing } from "./ChartModel.js";
import { TOUCH_SLOP, scrolls } from "./ChartScrolling.js";
import { angleAtPoint, rangeBetweenPoints, valueAtPoint } from "./ChartSelectionHit.js";

const CONTROLS = "button, a, input, select, textarea";
const LONG_PRESS_MILLISECONDS = 500;

// The CSS touch-action of a chart: which touches the browser may take to scroll what holds the chart. A range keeps the whole
// drag; values follow the finger across the axis they are on, and leave a drag the other way to the page. So does a chart that
// scrolls along one axis.
export function touchAction({ selection, scroll }) {
    if (scroll.horizontal && scroll.vertical) return "none";
    if (scroll.horizontal || scroll.vertical) return scroll.horizontal ? "pan-y" : "pan-x";
    if (selectsNothing(selection)) return "auto";
    if (selection.x === "range" || selection.y === "range") return "none";
    return selection.y === "value" && selection.x === null && !selection.angle ? "pan-x" : "pan-y";
}

// Listens on `chart.node`. `chart` has the current { spec, marks, geometry }, pointOf(event), the place of an event in the
// chart's points, and select(change), which applies change(selection) to the selection it holds; its isSelecting is set while a
// button or a finger selects.
export function takeSelection(chart) {
    const { node } = chart;
    let press = null; // the button or finger that selects: { pointer, pointerType, start, isTouch, hasMoved }
    let longPress = null; // a finger that is down on a chart that scrolls: { pointer, pointerType, start, timer }

    const begin = ({ pointerId: pointer, pointerType }, start, isTouch) => {
        // The capture fails when the pointer is up or the chart has left the document: a long press that ended unseen.
        try {
            node.setPointerCapture?.(pointer);
        } catch {
            return;
        }
        press = { pointer, pointerType, start, isTouch, hasMoved: false };
        chart.isSelecting = true;
        if (isTouch) chart.select((selection) => withValuesAt(selection, chart, start));
    };
    const endLongPress = () => {
        clearTimeout(longPress?.timer);
        longPress = null;
    };

    node.addEventListener("pointerdown", (event) => {
        // A first finger, or the mouse pressed again, ends a gesture whose end the chart did not see: one that went on
        // outside it after it lost the pointer, or after it left the document.
        if (event.isPrimary && longPress?.pointerType === event.pointerType) endLongPress();
        if (event.isPrimary && press?.pointerType === event.pointerType) release({ pointerId: press.pointer });
        const { x, y } = chart.spec.selection;
        const isTouch = event.pointerType !== "mouse";
        const selectsRange = x === "range" || y === "range";
        if (press || longPress || event.button !== 0 || !chart.geometry || !(selectsRange || (isTouch && !selectsNothing(chart.spec.selection)))) return;
        if (event.target?.closest?.(CONTROLS)) return; // a control in an annotation
        const start = chart.pointOf(event);
        if (!isTouch || !scrolls(chart.geometry)) {
            begin(event, start, isTouch);
            return;
        }
        const timer = setTimeout(() => {
            longPress = null;
            begin(event, start, true);
        }, LONG_PRESS_MILLISECONDS);
        longPress = { pointer: event.pointerId, pointerType: event.pointerType, start, timer };
    });

    node.addEventListener("pointermove", (event) => {
        if (!chart.geometry) return;
        const point = chart.pointOf(event);
        if (longPress?.pointer === event.pointerId
            && Math.hypot(point.x - longPress.start.x, point.y - longPress.start.y) > TOUCH_SLOP) endLongPress(); // a scroll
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
        if (event.pointerId === longPress?.pointer) endLongPress();
        if (event.pointerId !== press?.pointer) return;
        const { isTouch, hasMoved } = press;
        press = null;
        chart.isSelecting = false;
        // A click that did not move selected no range: there is nothing to clear.
        if (isTouch || hasMoved) chart.select((selection) => without(selection, chart.spec.selection, isTouch ? ["range", "value"] : ["range"]));
    };
    node.addEventListener("pointerup", release);
    node.addEventListener("pointercancel", release);
    // A long press keeps the drag that its touch-action leaves to the page.
    node.addEventListener("touchmove", (event) => {
        if (press?.isTouch && scrolls(chart.geometry) && event.cancelable) event.preventDefault();
    }, { passive: false });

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
