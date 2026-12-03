// Tests/Chart/ChartParityEncoding.swift
/*
 The ChartParity corpus's form of a laid-out chart (ChartParity/README.md at the repository root):
 primitives and geometry as JSON values, so another port of the layout (Android's, in Kotlin) can be
 checked against the same file. Every number is written rounded to 6 decimals, which is well inside
 the corpus's tolerance and keeps the files readable.
*/

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
@testable import ActionUI

enum ChartParityEncoding {
    static func number(_ value: Double) -> JSONValue {
        guard value.isFinite else { return .string(value.isNaN ? "nan" : value > 0 ? "inf" : "-inf") }
        // Past 1e15 a Double has no sixth decimal to round, and past about 1e302 the scaling would
        // overflow to an infinity, which JSON cannot hold.
        let rounded = abs(value) < 1e15 ? (value * 1e6).rounded() / 1e6 : value
        // -0 and 0 are one number to the corpus.
        return .double(rounded == 0 ? 0 : rounded)
    }

    static func point(_ point: ChartPoint) -> JSONValue {
        .array([number(point.x), number(point.y)])
    }

    static func rect(_ rect: ChartRect) -> JSONValue {
        .array([number(rect.x), number(rect.y), number(rect.width), number(rect.height)])
    }

    static func color(_ color: ColorSpec) -> JSONValue {
        switch color {
        case let .rgba(red, green, blue, alpha):
            return .object(["rgba": .array([number(red), number(green), number(blue), number(alpha)])])
        case .named(let name):
            return .object(["named": .string(name.rawValue)])
        case let .withOpacity(base, opacity):
            return .object(["base": self.color(base), "opacity": number(opacity)])
        }
    }

    static func ink(_ ink: ChartInk) -> JSONValue {
        switch ink {
        case .color(let color):
            return .object(["color": self.color(color)])
        case .text(let opacity):
            return .object(["text": number(opacity)])
        case let .blend(colors, at):
            return .object(["blend": .array(colors.map(color)), "at": number(at)])
        }
    }

    static func stroke(_ stroke: ChartStroke) -> JSONValue {
        .object([
            "width": number(stroke.lineWidth), "cap": .string(stroke.lineCap.rawValue), "join": .string(stroke.lineJoin.rawValue),
            "miterLimit": number(stroke.miterLimit), "dash": .array(stroke.dash.map(number)), "dashPhase": number(stroke.dashPhase),
        ])
    }

    static func path(_ elements: [ChartPathElement]) -> JSONValue {
        .array(elements.map { element in
            switch element {
            case .move(let to): return .array([.string("M"), point(to)])
            case .line(let to): return .array([.string("L"), point(to)])
            case let .curve(first, second, end): return .array([.string("C"), point(first), point(second), point(end)])
            case .close: return .array([.string("Z")])
            }
        })
    }

    static func effect(_ effect: ChartMarkEffect) -> JSONValue {
        var object: [String: JSONValue] = ["opacity": number(effect.opacity), "offset": point(effect.offset), "blur": number(effect.blur)]
        if let shadow = effect.shadow {
            var encoded: [String: JSONValue] = ["radius": number(shadow.radius), "x": number(shadow.x), "y": number(shadow.y)]
            if let shadowColor = shadow.color { encoded["color"] = color(shadowColor) }
            object["shadow"] = .object(encoded)
        }
        return .object(object)
    }

    static func layer(_ layer: ChartPlotLayer) -> JSONValue {
        .object(["rect": rect(layer.rect), "radius": number(layer.radius), "opacity": number(layer.opacity), "clips": .bool(layer.clips)])
    }

    static func primitive(_ primitive: ChartPrimitive) -> JSONValue {
        func kind(_ name: String, _ fields: [String: JSONValue]) -> JSONValue {
            var object = fields
            object["kind"] = .string(name)
            return .object(object)
        }
        switch primitive {
        case let .line(from, to, ink, stroke):
            return kind("line", ["from": point(from), "to": point(to), "ink": self.ink(ink), "stroke": self.stroke(stroke)])
        case let .rect(rect, ink):
            return kind("rect", ["rect": self.rect(rect), "ink": self.ink(ink)])
        case let .bar(rect, shape, corners, ink):
            let radii = [corners.topLeading, corners.topTrailing, corners.bottomTrailing, corners.bottomLeading]
            return kind("bar", ["rect": self.rect(rect), "shape": self.rect(shape), "corners": .array(radii.map(number)), "ink": self.ink(ink)])
        case let .symbol(symbol, center, side, ink):
            return kind("symbol", ["symbol": .string(symbol.rawValue), "center": point(center), "side": number(side), "ink": self.ink(ink)])
        case let .path(elements, ink, stroke):
            return kind("path", ["path": path(elements), "ink": self.ink(ink), "stroke": self.stroke(stroke)])
        case let .markedLine(elements, ink, stroke, symbols):
            let marks: [JSONValue] = symbols.map {
                .object(["symbol": .string($0.symbol.rawValue), "center": point($0.center), "side": number($0.side), "lineWidth": number($0.lineWidth)])
            }
            return kind("markedLine", ["path": path(elements), "ink": self.ink(ink), "stroke": self.stroke(stroke), "symbols": .array(marks)])
        case let .fill(elements, ink):
            return kind("fill", ["path": path(elements), "ink": self.ink(ink)])
        case let .text(text, position, alignment, ink):
            return kind("text", ["text": .string(text), "position": point(position), "alignment": point(alignment), "ink": self.ink(ink)])
        case let .turnedText(text, center, degrees, ink):
            return kind("turnedText", ["text": .string(text), "center": point(center), "degrees": number(degrees), "ink": self.ink(ink)])
        case .beginEffect(let effect):
            return kind("beginEffect", ["effect": self.effect(effect)])
        case .endEffect(let effect):
            return kind("endEffect", ["effect": self.effect(effect)])
        case .beginPlot(let layer):
            return kind("beginPlot", ["layer": self.layer(layer)])
        case .endPlot(let layer):
            return kind("endPlot", ["layer": self.layer(layer)])
        case let .roundedFill(rect, radius, ink):
            return kind("roundedFill", ["rect": self.rect(rect), "radius": number(radius), "ink": self.ink(ink)])
        case let .border(rect, width, ink):
            return kind("border", ["rect": self.rect(rect), "width": number(width), "ink": self.ink(ink)])
        case let .gradientBar(rect, stops, vertical):
            let encoded: [JSONValue] = stops.map { .object(["color": color($0.color), "offset": number($0.offset)]) }
            return kind("gradientBar", ["rect": self.rect(rect), "stops": .array(encoded), "vertical": .bool(vertical)])
        }
    }

    static func transform(_ transform: ChartScaleTransform) -> JSONValue {
        switch transform {
        case .linear: return .string("linear")
        case .log: return .string("log")
        case .squareRoot: return .string("squareRoot")
        case .power(let exponent): return .object(["power": number(exponent)])
        case .symmetricLog(let constant): return .object(["symmetricLog": number(constant)])
        }
    }

    static func scale(_ scale: ChartAxisScale) -> JSONValue {
        var object: [String: JSONValue] = ["start": number(scale.start), "end": number(scale.end), "transform": transform(scale.transform)]
        switch scale.kind {
        case .none:
            object["kind"] = .string("none")
        case .bands(let places):
            // The categories in their order along the axis.
            object["kind"] = .string("bands")
            object["bands"] = .array(places.sorted { $0.value < $1.value }.map { .string($0.key) })
        case let .numbers(lo, hi):
            object["kind"] = .string("numbers")
            object["domain"] = .array([number(lo), number(hi)])
        case let .dates(lo, hi):
            object["kind"] = .string("dates")
            object["domain"] = .array([number(lo.timeIntervalSinceReferenceDate), number(hi.timeIntervalSinceReferenceDate)])
        }
        return .object(object)
    }

    static func window(_ window: ChartScrollWindow?) -> JSONValue {
        guard let window else { return .null }
        return .object(["lo": number(window.lo), "hi": number(window.hi), "visible": number(window.visible),
                        "leading": number(window.leading), "pointsPerUnit": number(window.pointsPerUnit)])
    }

    static func geometry(_ geometry: ChartGeometry) -> JSONValue {
        let annotations: [JSONValue] = geometry.annotations.map { frame in
            var object: [String: JSONValue] = ["instance": .int(frame.instance), "ordinal": .int(frame.ordinal), "frame": rect(frame.frame)]
            if let center = frame.center { object["center"] = point(center) }
            return .object(object)
        }
        return .object([
            "plot": rect(geometry.plot), "chart": rect(geometry.chart), "x": scale(geometry.x), "y": scale(geometry.y),
            "hasSectors": .bool(geometry.hasSectors), "xScroll": window(geometry.xScroll), "yScroll": window(geometry.yScroll),
            "annotations": .array(annotations),
        ])
    }

    /// JSON text with one primitive or warning per line, so a change to the layout reads as a diff
    /// of the lines it touched.
    static func text(cleaned: JSONValue, warnings: [String], geometry: JSONValue?, primitives: [JSONValue]) throws -> String {
        func compact(_ value: JSONValue) throws -> String {
            try JSONWriter.text(of: value, sortedKeys: true, escapingSlashes: false)
        }
        func list(_ items: [JSONValue]) throws -> String {
            items.isEmpty ? "[]" : "[\n" + (try items.map { "    " + (try compact($0)) }.joined(separator: ",\n")) + "\n  ]"
        }
        var lines = ["{"]
        lines.append("  \"cleaned\": " + (try compact(cleaned)) + ",")
        lines.append("  \"geometry\": " + (try geometry.map(compact) ?? "null") + ",")
        lines.append("  \"primitives\": " + (try list(primitives)) + ",")
        lines.append("  \"warnings\": " + (try list(warnings.map(JSONValue.string))))
        lines.append("}")
        return lines.joined(separator: "\n") + "\n"
    }
}
