// Chart.js - Chart element on the web: draws what the chart layout (Helpers/Chart, the port of ActionUIRendererShared/
// Sources/Chart) lays out, as SVG. Greedy in both axes, as Canvas is and as Swift Charts is. A desktop takes the look of
// Swift Charts on macOS, a phone (the compact size class) that of iOS.
//
// The model follows the Apple contract (ActionUI/Core/Elements/Chart.swift). The description is cleaned where it arrives,
// with what it drops logged; its inline "data" becomes the rows (the "content" state) at load and when
// setElementProperty(id, "chart", ...) replaces it, and a description without "data" keeps the rows. The value is the
// selection as JSON, "" when nothing is selected; marks that read "$selection" draw it, and a replaced description clears a
// selection it cannot hold.
//
// A selection by the user (Helpers/Chart/ChartInput.js) fires valueChangeActionID at once ("continuous", or a cleared
// selection) or once it has rested 150 ms ("settled", the default); a value the host sets fires nothing. A chart without an id
// has no value to hold a selection, so it selects nothing.
//
// A screen reader reads the drawing by what its marks say (their accessibilityLabel and accessibilityValue), as one name;
// the chart's own accessibilityLabel takes its place, as on Linux and Android.
//
// Controls in an annotation act with the chart's id as viewID and their mark's row as viewPartID, -1 outside a ForEach.

import { PlatformFilter } from "../Common/PlatformFilter.js";
import { register } from "../Common/ActionUIRegistry.js";
import { registerElementPropertyApplier } from "../Common/ModifierResolver.js";
import { HOST_ORIGIN } from "../Common/TrustPolicy.js";
import { isCompactWidth, onCompactWidthChange } from "../Helpers/Modality.js";
import { buildTemplateRow, rowsWithCell } from "../Helpers/TemplateHelper.js";
import { ChartAnnotationViews } from "../Helpers/Chart/ChartAnnotationViews.js";
import { calendar, refreshCalendar } from "../Helpers/Chart/ChartCalendar.js";
import { parseDescription } from "../Helpers/Chart/ChartDescription.js";
import { drawPrimitives } from "../Helpers/Chart/ChartDrawing.js";
import { takeSelection, touchAction } from "../Helpers/Chart/ChartInput.js";
import { layOutChart } from "../Helpers/Chart/ChartLayout.js";
import { keptScroll } from "../Helpers/Chart/ChartLayoutScroll.js";
import { resolveMarks } from "../Helpers/Chart/ChartMarkInstances.js";
import { makeSelectionSpec, selectsNothing } from "../Helpers/Chart/ChartModel.js";
import { rowStrings } from "../Helpers/Chart/ChartPlottables.js";
import { IOS_DEFAULTS, MACOS_DEFAULTS } from "../Helpers/Chart/ChartPrimitives.js";
import { takeScrolling } from "../Helpers/Chart/ChartScrolling.js";
import { decodeSelection, encodeSelection } from "../Helpers/Chart/ChartSelection.js";
import { makeTextMeasure, makeTextMetrics } from "../Helpers/Chart/ChartText.js";

const SVG_NAMESPACE = "http://www.w3.org/2000/svg";
const SETTLE_MILLISECONDS = 150; // Apple's ChartSelectionBinder.settleDelay

register("Chart", {
    valueType: "string",

    validateProperties: (properties) => ({ ...properties }),

    initialValue: () => "",

    initialStates: () => ({ content: [] }),

    buildView: (element, properties, ctx) => {
        const chart = new ChartView(element, properties, ctx);
        if (element.id > 0) {
            ctx.model.bind(element.id, {
                getValue: () => chart.value,
                setValue: (value) => chart.setValue(value),
            });
            ctx.model.bindState(element.id, {
                getState: (key) => (key === "content" ? chart.rows : undefined),
                setState: (key, rows) => { if (key === "content") chart.setRows(rows); },
                // A user edit of a control bound to a cell, in an annotation.
                setCell: (rowIndex, column, text) => {
                    if (rowIndex < 0 || rowIndex >= chart.rows.length) return false;
                    chart.setRows(rowsWithCell(chart.rows, rowIndex, column, text));
                    return true;
                },
            });
        }
        return chart.node;
    },
});

registerElementPropertyApplier("chart", (node, description, logger) => {
    if (node?.auiChart) node.auiChart.replaceDescription(description);
    else logger.log("setElementProperty 'chart' applies only to a Chart; ignored", "warning");
});

class ChartView {
    value = "";
    rows = [];
    scroll = { x: null, y: null }; // the leading edge of each scrolling axis's window, null before the first layout
    isSelecting = false;
    #size = { width: 0, height: 0 };
    #properties;
    #fire;
    #settling;

    constructor(element, properties, ctx) {
        this.id = element.id;
        this.logger = ctx.logger;
        this.#properties = properties;
        this.#fire = (actionID) => ctx.model.dispatchAction(actionID, element.id, 0, null, ctx.origin ?? HOST_ORIGIN);
        this.node = document.createElement("div");
        this.node.className = "aui-chart";
        this.node.auiChart = this;
        // The accessibilityLabel names the drawing (below), in front of what the marks say.
        this.node.auiSetSpokenLabel = (accessibilityLabel) => {
            this.#properties = { ...this.#properties, accessibilityLabel };
            this.#nameDrawing();
        };
        this.svg = document.createElementNS(SVG_NAMESPACE, "svg");
        this.svg.setAttribute("class", "aui-chart-drawing");
        this.annotations = new ChartAnnotationViews((content, cells, row) => buildTemplateRow(content, cells, row, element.id, ctx));
        this.node.append(this.svg, this.annotations.layer);
        // The JSON went through the platform filter when it was loaded.
        this.#takeDescription(properties.chart);
        this.#resolve();
        this.#watchSize();
        if (this.id > 0) takeSelection(this);
        takeScrolling(this);
    }

    setValue(value) {
        this.value = String(value ?? "");
        if (!this.drawsSelection) return;
        this.#resolve();
        this.draw();
    }

    // A selection by the user: change(selection) gives the next one.
    select(change) {
        const { selection } = this.spec;
        if (selectsNothing(selection)) return;
        const value = encodeSelection(change(decodeSelection(this.value, selection)), selection);
        if (value === this.value) return;
        this.setValue(value);
        const { valueChangeActionID, selectionActionTiming } = this.#properties;
        if (typeof valueChangeActionID !== "string") return;
        clearTimeout(this.#settling);
        if (selectionActionTiming === "continuous" || value === "") this.#fire(valueChangeActionID);
        else this.#settling = setTimeout(() => this.#fire(valueChangeActionID), SETTLE_MILLISECONDS);
    }

    // Moves the windows of the scrolling axes to `place`; returns whether they moved.
    scrollTo(place) {
        if (place.x === this.scroll.x && place.y === this.scroll.y) return false;
        this.scroll = place;
        this.draw();
        return true;
    }

    // Where a pointer event is in the chart, in its points: a scale effect around the chart is taken out.
    pointOf({ clientX, clientY }) {
        const box = this.node.getBoundingClientRect();
        return { x: ((clientX - box.left) * this.#size.width) / (box.width || 1), y: ((clientY - box.top) * this.#size.height) / (box.height || 1) };
    }

    setRows(rows) {
        this.rows = Array.isArray(rows) ? rows : [];
        this.#resolve();
        this.draw();
    }

    // A description set at run time.
    replaceDescription(description) {
        this.#takeDescription(PlatformFilter.WEB.withLogger(this.logger).filter(description));
        // The value never reports a selection the chart does not show.
        const { selection } = this.spec;
        if (this.value !== "") this.value = encodeSelection(decodeSelection(this.value, selection), selection);
        this.#resolve();
        this.draw();
    }

    #takeDescription(description) {
        const isObject = description !== null && typeof description === "object" && !Array.isArray(description);
        if (!isObject && description !== undefined && description !== null) {
            this.logger.log("Chart 'chart' must be an object (the chart description); ignoring", "warning");
        }
        refreshCalendar();
        const { cleaned, spec } = parseDescription(isObject ? description : {}, this.logger);
        this.scroll = keptScroll(this.scroll, this.spec?.scroll, spec.scroll);
        const { data, ...kept } = cleaned;
        if (data) this.rows = rowStrings(data);
        // Only a chart with "$selection" marks is drawn again when its selection changes.
        Object.assign(this, { description: kept, spec, calendar: calendar(), drawsSelection: JSON.stringify(kept).includes("$selection") });
        this.node.style.touchAction = touchAction(this.id > 0 ? spec : { ...spec, selection: makeSelectionSpec() });
    }

    // Reads the marks over the rows and the selection.
    #resolve() {
        refreshCalendar();
        if (this.calendar !== calendar()) {
            // The user's time zone changed: the description's dates are read in it.
            Object.assign(this, { spec: parseDescription(this.description, null).spec, calendar: calendar() });
        }
        this.marks = resolveMarks(this.spec, this.rows, decodeSelection(this.value, this.spec.selection));
        this.#reportSkippedRows();
        this.#nameDrawing();
        const tooMany = this.annotations.update(this.marks.instances);
        if (tooMany !== null && !this.reportedTooMany) {
            this.logger.log(`Chart ${this.id}: ${tooMany} annotations (more than 1000); drawing the marks without them`, "warning");
        }
        this.reportedTooMany = tooMany !== null;
    }

    // On the drawing and not the chart, whose annotations a screen reader reads on their own.
    #nameDrawing() {
        const { accessibilityLabel } = this.#properties;
        const name = typeof accessibilityLabel === "string" && accessibilityLabel !== "" ? accessibilityLabel : this.marks.accessibleName;
        for (const [attribute, value] of [["role", "img"], ["aria-label", name]]) {
            if (name === null) this.svg.removeAttribute(attribute);
            else this.svg.setAttribute(attribute, value);
        }
    }

    // Once for the same rows skipped: a selection reads the marks again at every move.
    #reportSkippedRows() {
        const { skippedRows, firstSkip } = this.marks;
        const skipped = skippedRows > 0 && firstSkip ? JSON.stringify([skippedRows, firstSkip]) : null;
        if (skipped !== null && skipped !== this.reportedSkip) {
            const place = `row ${firstSkip.row + 1}${firstSkip.inlineData ? " of a ForEach's data" : ""}`;
            this.logger.log(`Chart ${this.id}: skipped ${skippedRows} row(s) with a cell that does not parse; first: ${place}, `
                + `column ${firstSkip.column + 1} is not a ${firstSkip.type}`, "warning");
        }
        this.reportedSkip = skipped;
    }

    // Draws at each size the layout gives the node; the first observation is the first draw.
    #watchSize() {
        const observer = new ResizeObserver(([{ contentRect }]) => {
            this.#size = { width: contentRect.width ?? 0, height: contentRect.height ?? 0 };
            this.draw();
        });
        observer.observe(this.node);
        // Another size class has other defaults and text sizes. Only an AdaptiveView calls _auiDestroy (a layout left),
        // so the listener drops itself once the chart has left the document.
        let wasConnected = false;
        const stop = onCompactWidthChange(() => {
            if (this.node.isConnected === false && wasConnected) { stop(); return; }
            if (this.node.isConnected === true) wasConnected = true;
            this.draw();
        });
        this.node._auiDestroy = () => { observer.disconnect(); this.annotations.disconnect(); stop(); clearTimeout(this.#settling); };
    }

    draw() {
        const { width, height } = this.#size;
        if (!(width > 0 && height > 0)) return; // not laid out yet
        const { font, fontSize } = axisFont(this.svg);
        const text = makeTextMeasure(font, fontSize);
        const { primitives, geometry } = layOutChart(this.spec, this.marks, { width, height }, makeTextMetrics(text, this.calendar.zone),
            { scroll: this.scroll, defaults: isCompactWidth() ? IOS_DEFAULTS : MACOS_DEFAULTS });
        this.geometry = geometry;
        this.scroll = { x: geometry.xScroll?.leading ?? null, y: geometry.yScroll?.leading ?? null };
        this.svg.replaceChildren(...drawPrimitives(primitives, { width, height, text, pixelRatio: globalThis.devicePixelRatio || 1 }));
        this.annotations.place(geometry);
    }
}

// The font of the chart's text, which theme.css sets on the drawing.
function axisFont(svg) {
    const style = globalThis.getComputedStyle?.(svg);
    const fontSize = Number.parseFloat(style?.fontSize) || 10;
    return { font: `${style?.fontWeight || 400} ${fontSize}px ${style?.fontFamily || "sans-serif"}`, fontSize };
}
