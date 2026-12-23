// Tests for the chart's SVG drawer (Helpers/Chart/ChartDrawing.js): which elements each primitive becomes.

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { installDom } from "./dom-stub.mjs";

let drawing, primitives, model;

before(async () => {
    installDom();
    drawing = await import("../src/Helpers/Chart/ChartDrawing.js");
    primitives = await import("../src/Helpers/Chart/ChartPrimitives.js");
    model = await import("../src/Helpers/Chart/ChartModel.js");
});

const text = { size: (string) => ({ width: string.length * 6, height: 12 }), ascent: 9 };
const corners = (radius) => ({ topLeading: radius, topTrailing: radius, bottomTrailing: radius, bottomLeading: radius });
const blue = { kind: "color", color: { kind: "named", name: "blue" } };
const rect = { x: 10, y: 20, width: 30, height: 40 };

// What the primitives draw: { root, definitions }, the lists of elements.
function draw(list, options = {}) {
    const nodes = drawing.drawPrimitives(list, { width: 200, height: 100, text, ...options });
    return { root: nodes.at(-1).children, definitions: nodes.length > 1 ? nodes[0].children : [] };
}
const idIn = (url) => /^url\(#(.+)\)$/.exec(url)[1];

test("colors are the theme's variables, a fraction and a blend are mixed", () => {
    assert.equal(drawing.cssColor(blue.color), "var(--aui-color-blue)");
    assert.equal(drawing.cssColor({ kind: "named", name: "accentcolor" }), "var(--aui-tint)");
    assert.equal(drawing.cssColor({ kind: "rgba", red: 1, green: 0.5, blue: 0, alpha: 0.5 }), "rgba(255, 128, 0, 0.5)");
    assert.equal(drawing.cssColor({ kind: "withOpacity", base: blue.color, opacity: 0.25 }), "color-mix(in srgb, var(--aui-color-blue) 25%, transparent)");
    const colors = ["red", "green", "blue"].map((name) => ({ kind: "named", name }));
    const { root: [mark] } = draw([{ kind: "rect", rect, ink: { kind: "blend", colors, at: 0.75 } }]);
    assert.equal(mark.style.fill, "color-mix(in srgb, var(--aui-color-blue) 50%, var(--aui-color-green))");
});

test("a line on an axis sits on the device's pixels", () => {
    const line = { kind: "line", from: { x: 10.3, y: 0 }, to: { x: 10.3, y: 50.2 }, ink: primitives.GRID_INK, stroke: model.makeStroke({ dash: [3, -1] }) };
    const { root: [once] } = draw([line]);
    assert.deepEqual([once.x1, once.y1, once.x2, once.y2], ["10.5", "0", "10.5", "50.2"]);
    assert.equal(once.style.stroke, "currentColor");
    assert.equal(once.style.strokeOpacity, "0.15");
    assert.equal(once["stroke-dasharray"], "3 0");
    const { root: [twice] } = draw([line], { pixelRatio: 2 });
    assert.equal(twice.x1, "10.5"); // 21 device pixels, an even width between pixels
});

test("a bar is a rectangle, a rounded path, or a part of a rounded shape", () => {
    const bar = (fields) => ({ kind: "bar", rect, shape: rect, corners: corners(0), ink: blue, ...fields });
    assert.equal(draw([bar()]).root[0].tagName, "RECT");
    const rounded = draw([bar({ corners: corners(4) })]).root[0];
    assert.equal(rounded.d, "M14 20H36A4 4 0 0 1 40 24V56A4 4 0 0 1 36 60H14A4 4 0 0 1 10 56V24A4 4 0 0 1 14 20Z");
    const shape = { ...rect, height: 60 };
    const part = draw([bar({ shape, corners: corners(4) }), bar({ shape, corners: corners(4) })]);
    assert.equal(part.definitions.length, 1); // one clip for both
    assert.equal(idIn(part.root[0]["clip-path"]), part.definitions[0].id);
    assert.equal(part.root[1]["clip-path"], part.root[0]["clip-path"]);
});

test("two drawings share no ids", () => {
    const layer = { kind: "beginPlot", layer: { rect, radius: 5, opacity: 1, clips: true } };
    assert.notEqual(draw([layer]).definitions[0].id, draw([layer]).definitions[0].id);
});

test("a hollow symbol is a hole in its line and an outline, a solid one is filled", () => {
    const elements = [{ kind: "move", to: { x: 0, y: 0 } }, { kind: "line", to: { x: 50, y: 50 } }];
    const symbol = (fields) => ({ symbol: "circle", center: { x: 25, y: 25 }, side: 8, lineWidth: 2, ...fields });
    const line = (symbols) => draw([{ kind: "markedLine", elements, ink: blue, stroke: primitives.DEFAULT_LINE, symbols }]);
    const hollow = line([symbol()]);
    assert.equal(hollow.root.length, 2);
    assert.equal(idIn(hollow.root[0].mask), hollow.definitions[0].id);
    assert.equal(hollow.root[1].style.fill, "none");
    const solid = line([symbol({ lineWidth: 4 })]); // half the box: no inside
    assert.equal(solid.definitions.length, 0);
    assert.equal(solid.root[1].style.fill, "var(--aui-color-blue)");
    assert.equal(line([symbol({ lineWidth: 0 })]).root.length, 1); // just the hole
});

test("text is placed by its alignment, on its baseline", () => {
    const label = { kind: "text", text: "1000", position: { x: 100, y: 50 }, alignment: { x: 1, y: 0.5 }, ink: primitives.LABEL_INK };
    const { root: [element] } = draw([label]);
    assert.deepEqual([element.x, element.y, element.textContent], ["76", "53", "1000"]);
    const turned = draw([{ kind: "turnedText", text: "1000", center: { x: 20, y: 40 }, degrees: 90, ink: primitives.LABEL_INK }]).root[0];
    assert.deepEqual([turned.x, turned.y, turned.transform], ["8", "43", "rotate(90 20 40)"]);
});

test("an effect groups its mark, with a filter for the shadow and the blur", () => {
    const effect = { opacity: 0.5, offset: { x: 3, y: 4 }, blur: 2, shadow: { color: null, radius: 5, x: 1, y: 2 } };
    const { root, definitions } = draw([{ kind: "beginEffect", effect }, { kind: "rect", rect, ink: blue }, { kind: "endEffect", effect },
        { kind: "rect", rect, ink: blue }]);
    assert.equal(root.length, 2);
    const [group] = root;
    assert.deepEqual([group.opacity, group.transform, group.children.length], ["0.5", "translate(3 4)", 1]);
    assert.equal(idIn(group.filter), definitions[0].id);
    assert.deepEqual(definitions[0].children.map(({ tagName }) => tagName),
        ["FEGAUSSIANBLUR", "FEOFFSET", "FEFLOOD", "FECOMPOSITE", "FEMERGE", "FEGAUSSIANBLUR"]);
    assert.deepEqual([definitions[0].children[0].stdDeviation, definitions[0].children[5].stdDeviation], ["5", "2"]);
    assert.equal(definitions[0].children[2].style.floodColor, "rgba(0, 0, 0, 0.33)");
});

test("a border lies inside its rectangle", () => {
    const [border] = draw([{ kind: "border", rect, width: 4, ink: blue }]).root;
    assert.deepEqual([border.x, border.y, border.width, border.height, border["stroke-width"]], ["12", "22", "26", "36", "4"]);
    const [thick] = draw([{ kind: "border", rect, width: 15, ink: blue }]).root;
    assert.deepEqual([thick.width, thick.style.fill], ["30", "var(--aui-color-blue)"]);
});

test("a gradient bar runs along its rectangle or down it", () => {
    const stops = [{ color: { kind: "named", name: "red" }, offset: 0.2 }, { color: blue.color, offset: 0.8 }];
    const { root, definitions: [gradient] } = draw([{ kind: "gradientBar", rect, stops, vertical: true }]);
    assert.equal(idIn(root[0].style.fill), gradient.id);
    assert.deepEqual([gradient.x1, gradient.y1, gradient.x2, gradient.y2], ["10", "20", "10", "60"]);
    assert.deepEqual(gradient.children.map((stop) => [stop.offset, stop.style.stopColor]), [["0.2", "var(--aui-color-red)"], ["0.8", "var(--aui-color-blue)"]]);
});
