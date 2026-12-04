package com.abracode.actionui.Helpers.Chart

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/**
 * Encodes a laid-out chart as ChartParity/expected writes it: the port of ChartParityEncoding in
 * ActionUIRendererShared/Tests/Chart/ChartParityEncoding.swift. Dates are seconds since 2001.
 */
internal object ChartParityEncoding {
    /** The geometry and primitives of `fixture` laid out with the Kotlin layout. */
    fun layout(fixture: JsonObject, cleaned: JsonObject, spec: ChartSpec, metrics: ChartTextMetrics): Pair<JsonObject, JsonArray> {
        val rows = ChartDescription.rowStrings(cleaned["data"] as? JsonArray ?: JsonArray(emptyList()))
        val selection = ChartSelectionCodec.decode(fixture["selection"].asString, spec.selection)
        val marks = ChartMarkResolver.resolve(spec, rows, selection)
        val scroll = fixture["scroll"] as? JsonObject ?: JsonObject(emptyMap())
        val width = fixture["width"].plainNumber ?: 300.0
        val height = fixture["height"].plainNumber ?: 200.0
        val (primitives, geometry) = ChartLayout.laidOut(
            spec, marks, width, height, metrics, scroll["x"].plainNumber to scroll["y"].plainNumber,
            if (fixture["defaults"].asString == "iOS") ChartLayoutDefaults.iOS else ChartLayoutDefaults.macOS,
        )
        return geometry(geometry) to JsonArray(primitives.map(::primitive))
    }

    fun number(value: Double): JsonElement {
        if (!value.isFinite()) return JsonPrimitive(if (value.isNaN()) "nan" else if (value > 0) "inf" else "-inf")
        // Past 1e15 a Double has no sixth decimal to round. -0 and 0 are one number to the corpus.
        val rounded = if (Math.abs(value) < 1e15) swiftRounded(value * 1e6) / 1e6 else value
        return JsonPrimitive(if (rounded == 0.0) 0.0 else rounded)
    }

    private fun obj(vararg pairs: Pair<String, JsonElement>): JsonObject = JsonObject(linkedMapOf(*pairs))

    fun point(point: ChartPoint): JsonElement = JsonArray(listOf(number(point.x), number(point.y)))

    fun rect(rect: ChartRect): JsonElement = JsonArray(listOf(number(rect.x), number(rect.y), number(rect.width), number(rect.height)))

    fun color(color: ColorSpec): JsonElement = when (color) {
        is ColorSpec.rgba -> obj("rgba" to JsonArray(listOf(number(color.red), number(color.green), number(color.blue), number(color.alpha))))
        is ColorSpec.named -> obj("named" to JsonPrimitive(color.name.rawValue))
        is ColorSpec.withOpacity -> obj("base" to color(color.base), "opacity" to number(color.opacity))
    }

    fun ink(ink: ChartInk): JsonElement = when (ink) {
        is ChartInk.color -> obj("color" to color(ink.color))
        is ChartInk.text -> obj("text" to number(ink.opacity))
        is ChartInk.blend -> obj("blend" to JsonArray(ink.colors.map(::color)), "at" to number(ink.at))
    }

    fun stroke(stroke: ChartStroke): JsonElement = obj(
        "width" to number(stroke.lineWidth), "cap" to JsonPrimitive(stroke.lineCap.name), "join" to JsonPrimitive(stroke.lineJoin.name),
        "miterLimit" to number(stroke.miterLimit), "dash" to JsonArray(stroke.dash.map(::number)), "dashPhase" to number(stroke.dashPhase),
    )

    fun path(elements: List<ChartPathElement>): JsonElement = JsonArray(elements.map { element ->
        when (element) {
            is ChartPathElement.move -> JsonArray(listOf(JsonPrimitive("M"), point(element.to)))
            is ChartPathElement.line -> JsonArray(listOf(JsonPrimitive("L"), point(element.to)))
            is ChartPathElement.curve -> JsonArray(listOf(JsonPrimitive("C"), point(element.first), point(element.second), point(element.end)))
            ChartPathElement.close -> JsonArray(listOf(JsonPrimitive("Z")))
        }
    })

    fun effect(effect: ChartMarkEffect): JsonElement {
        val fields = linkedMapOf("opacity" to number(effect.opacity), "offset" to point(effect.offset), "blur" to number(effect.blur))
        effect.shadow?.let { shadow ->
            val encoded = linkedMapOf("radius" to number(shadow.radius), "x" to number(shadow.x), "y" to number(shadow.y))
            shadow.color?.let { encoded["color"] = color(it) }
            fields["shadow"] = JsonObject(encoded)
        }
        return JsonObject(fields)
    }

    fun layer(layer: ChartPlotLayer): JsonElement =
        obj("rect" to rect(layer.rect), "radius" to number(layer.radius), "opacity" to number(layer.opacity), "clips" to JsonPrimitive(layer.clips))

    fun primitive(primitive: ChartPrimitive): JsonElement {
        fun kind(name: String, vararg fields: Pair<String, JsonElement>): JsonElement = obj(*fields, "kind" to JsonPrimitive(name))
        return when (primitive) {
            is ChartPrimitive.line -> kind("line", "from" to point(primitive.from), "to" to point(primitive.to), "ink" to ink(primitive.ink),
                                           "stroke" to stroke(primitive.stroke))
            is ChartPrimitive.rect -> kind("rect", "rect" to rect(primitive.rect), "ink" to ink(primitive.ink))
            is ChartPrimitive.bar -> {
                val c = primitive.corners
                kind("bar", "rect" to rect(primitive.rect), "shape" to rect(primitive.shape),
                     "corners" to JsonArray(listOf(c.topLeading, c.topTrailing, c.bottomTrailing, c.bottomLeading).map(::number)),
                     "ink" to ink(primitive.ink))
            }
            is ChartPrimitive.symbol -> kind("symbol", "symbol" to JsonPrimitive(primitive.symbol.name), "center" to point(primitive.center),
                                             "side" to number(primitive.side), "ink" to ink(primitive.ink))
            is ChartPrimitive.path -> kind("path", "path" to path(primitive.elements), "ink" to ink(primitive.ink), "stroke" to stroke(primitive.stroke))
            is ChartPrimitive.markedLine -> kind(
                "markedLine", "path" to path(primitive.elements), "ink" to ink(primitive.ink), "stroke" to stroke(primitive.stroke),
                "symbols" to JsonArray(primitive.symbols.map {
                    obj("symbol" to JsonPrimitive(it.symbol.name), "center" to point(it.center), "side" to number(it.side),
                        "lineWidth" to number(it.lineWidth))
                }),
            )
            is ChartPrimitive.fill -> kind("fill", "path" to path(primitive.elements), "ink" to ink(primitive.ink))
            is ChartPrimitive.text -> kind("text", "text" to JsonPrimitive(primitive.text), "position" to point(primitive.position),
                                           "alignment" to point(primitive.alignment), "ink" to ink(primitive.ink))
            is ChartPrimitive.turnedText -> kind("turnedText", "text" to JsonPrimitive(primitive.text), "center" to point(primitive.center),
                                                 "degrees" to number(primitive.degrees), "ink" to ink(primitive.ink))
            is ChartPrimitive.beginEffect -> kind("beginEffect", "effect" to effect(primitive.effect))
            is ChartPrimitive.endEffect -> kind("endEffect", "effect" to effect(primitive.effect))
            is ChartPrimitive.beginPlot -> kind("beginPlot", "layer" to layer(primitive.layer))
            is ChartPrimitive.endPlot -> kind("endPlot", "layer" to layer(primitive.layer))
            is ChartPrimitive.roundedFill -> kind("roundedFill", "rect" to rect(primitive.rect), "radius" to number(primitive.radius),
                                                  "ink" to ink(primitive.ink))
            is ChartPrimitive.border -> kind("border", "rect" to rect(primitive.rect), "width" to number(primitive.width), "ink" to ink(primitive.ink))
            is ChartPrimitive.gradientBar -> kind(
                "gradientBar", "rect" to rect(primitive.rect),
                "stops" to JsonArray(primitive.stops.map { obj("color" to color(it.color), "offset" to number(it.offset)) }),
                "vertical" to JsonPrimitive(primitive.vertical),
            )
        }
    }

    fun transform(transform: ChartScaleTransform): JsonElement = when (transform) {
        ChartScaleTransform.linear -> JsonPrimitive("linear")
        ChartScaleTransform.log -> JsonPrimitive("log")
        ChartScaleTransform.squareRoot -> JsonPrimitive("squareRoot")
        is ChartScaleTransform.power -> obj("power" to number(transform.exponent))
        is ChartScaleTransform.symmetricLog -> obj("symmetricLog" to number(transform.slope))
    }

    fun scale(scale: ChartAxisScale): JsonElement {
        val fields = linkedMapOf("start" to number(scale.start), "end" to number(scale.end), "transform" to transform(scale.transform))
        when (val kind = scale.kind) {
            ChartAxisScale.Kind.none -> fields["kind"] = JsonPrimitive("none")
            is ChartAxisScale.Kind.bands -> {
                // The categories in their order along the axis.
                fields["kind"] = JsonPrimitive("bands")
                fields["bands"] = JsonArray(kind.names.entries.sortedBy { it.value }.map { JsonPrimitive(it.key) })
            }
            is ChartAxisScale.Kind.numbers -> {
                fields["kind"] = JsonPrimitive("numbers")
                fields["domain"] = JsonArray(listOf(number(kind.lo), number(kind.hi)))
            }
            is ChartAxisScale.Kind.dates -> {
                fields["kind"] = JsonPrimitive("dates")
                fields["domain"] = JsonArray(listOf(number(kind.lo.seconds), number(kind.hi.seconds)))
            }
        }
        return JsonObject(fields)
    }

    fun window(window: ChartScrollWindow?): JsonElement {
        window ?: return JsonNull
        return obj("lo" to number(window.lo), "hi" to number(window.hi), "visible" to number(window.visible),
                   "leading" to number(window.leading), "pointsPerUnit" to number(window.pointsPerUnit))
    }

    fun geometry(geometry: ChartGeometry): JsonObject {
        val annotations = geometry.annotations.map { frame ->
            val fields = linkedMapOf<String, JsonElement>("instance" to JsonPrimitive(frame.instance), "ordinal" to JsonPrimitive(frame.ordinal),
                                                          "frame" to rect(frame.frame))
            frame.center?.let { fields["center"] = point(it) }
            JsonObject(fields)
        }
        return obj(
            "plot" to rect(geometry.plot), "chart" to rect(geometry.chart), "x" to scale(geometry.x), "y" to scale(geometry.y),
            "hasSectors" to JsonPrimitive(geometry.hasSectors), "xScroll" to window(geometry.xScroll), "yScroll" to window(geometry.yScroll),
            "annotations" to JsonArray(annotations),
        )
    }
}
