// ChartScrolling.js - scrolls a chart (chartScrollableAxes) by wheel, touchpad and touch.
//
// The wheel and the touchpad move the window along the axes that scroll. A chart that scrolls along one axis takes only a
// scroll that is mostly along it, as a horizontal scroll view on macOS does, so a page still scrolls down past a chart that
// scrolls sideways. (The GTK and Android renderers turn a vertical wheel into a sideways scroll there.) A touch drags the
// window, the content following the finger; a drag along the other axis is the page's (touchAction in ChartInput.js). A window
// held at its end leaves the wheel to what holds the chart. The window's place is not the element's value, as
// chartScrollPosition sets only where it starts.

import { heldLeading } from "./ChartLayoutScroll.js";

const LINE_LENGTH = 16; // points in a line of a wheel that counts lines
export const TOUCH_SLOP = 10; // points a finger moves before it drags

export const scrolls = (geometry) => Boolean(geometry?.xScroll || geometry?.yScroll);

// The place { x, y } `dx` points toward the trailing edge and `dy` points down from `place`, held to the content's ends.
export function movedPlace({ xScroll, yScroll }, place, dx, dy) {
    const moved = (window, leading, distance) => (window && leading !== null && window.pointsPerUnit !== 0
        ? heldLeading(window, leading + distance / window.pointsPerUnit) : leading);
    // Down the plot are lower numbers on a rising axis (points per unit below 0), later bands and dates.
    return { x: moved(xScroll, place.x, dx), y: moved(yScroll, place.y, dy) };
}

// The points a wheel event scrolls by, { dx, dy }, none along an axis that does not scroll or that the scroll is not mostly along.
function wheelDistance({ deltaX, deltaY, deltaMode }, { plot, xScroll, yScroll }) {
    const [acrossUnit, downUnit] = { 1: [LINE_LENGTH, LINE_LENGTH], 2: [plot.width, plot.height] }[deltaMode] ?? [1, 1];
    const [dx, dy] = [deltaX * acrossUnit, deltaY * downUnit];
    if (xScroll && yScroll) return { dx, dy };
    const isSideways = Math.abs(dx) > Math.abs(dy);
    return { dx: xScroll && isSideways ? dx : 0, dy: yScroll && !isSideways ? dy : 0 };
}

// Listens on `chart.node`. `chart` has the current geometry, scroll (the place { x, y }), pointOf(event), isSelecting (a touch
// that selects does not scroll) and scrollTo(place), which returns whether the place changed.
export function takeScrolling(chart) {
    const { node } = chart;
    let drag = null; // the finger that is down: { pointer, pointerType, start, place, isScrolling }

    node.addEventListener("wheel", (event) => {
        if (!scrolls(chart.geometry) || event.ctrlKey) return; // a pinch zooms the page
        const { dx, dy } = wheelDistance(event, chart.geometry);
        if (chart.scrollTo(movedPlace(chart.geometry, chart.scroll, dx, dy))) event.preventDefault();
    }, { passive: false });

    node.addEventListener("pointerdown", (event) => {
        if (event.isPrimary && drag?.pointerType === event.pointerType) drag = null; // its end went unseen (ChartInput.js)
        if (drag || event.pointerType === "mouse" || !scrolls(chart.geometry)) return;
        drag = { pointer: event.pointerId, pointerType: event.pointerType, start: chart.pointOf(event), place: chart.scroll, isScrolling: false };
    });
    node.addEventListener("pointermove", (event) => {
        if (event.pointerId !== drag?.pointer || chart.isSelecting) return;
        const point = chart.pointOf(event);
        const [dx, dy] = [drag.start.x - point.x, drag.start.y - point.y];
        const { xScroll, yScroll } = chart.geometry;
        if (!drag.isScrolling && !((xScroll && Math.abs(dx) > TOUCH_SLOP) || (yScroll && Math.abs(dy) > TOUCH_SLOP))) return;
        if (!drag.isScrolling) {
            drag.isScrolling = true;
            node.setPointerCapture?.(event.pointerId); // a control of an annotation is not pressed by a drag
        }
        chart.scrollTo(movedPlace(chart.geometry, drag.place, dx, dy));
    });
    const release = (event) => { if (event.pointerId === drag?.pointer) drag = null; };
    node.addEventListener("pointerup", release);
    node.addEventListener("pointercancel", release);
}
