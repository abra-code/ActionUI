@file:Suppress("ClassName")

package com.abracode.actionui.Helpers.Chart

/*
 What ChartLayout gives the renderer: a chart as drawing primitives in points, with no Compose in
 them. The port of ActionUIRendererShared/Sources/Chart/ChartPrimitive.swift.
*/

internal data class ChartPoint(val x: Double, val y: Double)

internal data class ChartRect(val x: Double, val y: Double, val width: Double, val height: Double)

internal sealed interface ChartInk {
    data class color(val color: ColorSpec) : ChartInk
    /** The view's text color at this opacity, so axes follow the theme. */
    data class text(val opacity: Double) : ChartInk
    /** A point along even stops, 0 to 1. */
    data class blend(val colors: List<ColorSpec>, val at: Double) : ChartInk
}

internal sealed interface ChartPrimitive {
    data class line(val from: ChartPoint, val to: ChartPoint, val ink: ChartInk, val stroke: ChartStroke) : ChartPrimitive
    data class rect(val rect: ChartRect, val ink: ChartInk) : ChartPrimitive
    /** A bar or a rectangle seen through `shape` with rounded corners; a stack's parts share one. */
    data class bar(val rect: ChartRect, val shape: ChartRect, val corners: ChartCorners, val ink: ChartInk) : ChartPrimitive
    /** `side` is the box of ChartSymbols. */
    data class symbol(val symbol: ChartSymbol, val center: ChartPoint, val side: Double, val ink: ChartInk) : ChartPrimitive
    data class path(val elements: List<ChartPathElement>, val ink: ChartInk, val stroke: ChartStroke) : ChartPrimitive
    /** A line with symbols on its points, which it may be too short to join. */
    data class markedLine(val elements: List<ChartPathElement>, val ink: ChartInk, val stroke: ChartStroke, val symbols: List<ChartLineSymbol>) :
        ChartPrimitive
    data class fill(val elements: List<ChartPathElement>, val ink: ChartInk) : ChartPrimitive
    /** `alignment` is the point of the text placed at `position`, as fractions of its size. */
    data class text(val text: String, val position: ChartPoint, val alignment: ChartPoint, val ink: ChartInk) : ChartPrimitive
    /** Text turned clockwise by `degrees` around its center. */
    data class turnedText(val text: String, val center: ChartPoint, val degrees: Double, val ink: ChartInk) : ChartPrimitive
    /** What follows up to `endEffect` is one mark, under these effects. */
    data class beginEffect(val effect: ChartMarkEffect) : ChartPrimitive
    data class endEffect(val effect: ChartMarkEffect) : ChartPrimitive
    /** What follows up to `endPlot` draws as one layer. */
    data class beginPlot(val layer: ChartPlotLayer) : ChartPrimitive
    data class endPlot(val layer: ChartPlotLayer) : ChartPrimitive
    data class roundedFill(val rect: ChartRect, val radius: Double, val ink: ChartInk) : ChartPrimitive
    data class border(val rect: ChartRect, val width: Double, val ink: ChartInk) : ChartPrimitive
    /** Along `rect`, across if not `vertical`, its ends past the stops in their colors. */
    data class gradientBar(val rect: ChartRect, val stops: List<ChartGradientStop>, val vertical: Boolean) : ChartPrimitive

    /**
     * Whether a drawing API that takes floats can take it: values from ActionUI JSON or rows can pass
     * what a Float holds (they would reach it as infinities), and a line needs a width.
     */
    val isDrawable: Boolean
        get() {
            fun finite(vararg values: Double): Boolean = values.all(::isFiniteAsFloat)
            fun strokeFinite(stroke: ChartStroke): Boolean =
                finite(stroke.lineWidth, stroke.miterLimit, stroke.dashPhase) && stroke.dash.all { finite(it) }
            return when (this) {
                is line -> stroke.lineWidth.toFloat() > 0f && finite(from.x, from.y, to.x, to.y) && strokeFinite(stroke)
                is rect -> finite(rect.x, rect.y, rect.width, rect.height)
                is bar -> finite(rect.x, rect.y, rect.width, rect.height, shape.x, shape.y, shape.width, shape.height,
                                 corners.topLeading, corners.topTrailing, corners.bottomTrailing, corners.bottomLeading)
                is symbol -> finite(center.x, center.y, side)
                is path -> stroke.lineWidth.toFloat() > 0f && strokeFinite(stroke) && finite(elements)
                is markedLine -> strokeFinite(stroke) && finite(elements) && symbols.all { finite(it.center.x, it.center.y, it.side) }
                is fill -> finite(elements)
                is text -> finite(position.x, position.y)
                is turnedText -> finite(center.x, center.y)
                is beginEffect -> effectFinite(effect)
                is endEffect -> effectFinite(effect)
                is beginPlot -> layerFinite(layer)
                is endPlot -> layerFinite(layer)
                is roundedFill -> finite(rect.x, rect.y, rect.width, rect.height, radius)
                is border -> width > 0 && finite(rect.x, rect.y, rect.width, rect.height, width)
                is gradientBar -> finite(rect.x, rect.y, rect.width, rect.height) && stops.all { it.offset >= 0 && it.offset <= 1 }
            }
        }

    companion object {
        private fun finite(elements: List<ChartPathElement>): Boolean {
            fun finite(point: ChartPoint): Boolean = isFiniteAsFloat(point.x) && isFiniteAsFloat(point.y)
            return elements.all { element ->
                when (element) {
                    is ChartPathElement.move -> finite(element.to)
                    is ChartPathElement.line -> finite(element.to)
                    is ChartPathElement.curve -> finite(element.first) && finite(element.second) && finite(element.end)
                    ChartPathElement.close -> true
                }
            }
        }

        private fun effectFinite(effect: ChartMarkEffect): Boolean {
            val values = listOf(effect.offset.x, effect.offset.y, effect.opacity, effect.blur)
            val shadow = effect.shadow
            return values.all(::isFiniteAsFloat) &&
                (shadow == null || listOf(shadow.radius, shadow.x, shadow.y).all(::isFiniteAsFloat))
        }

        private fun layerFinite(layer: ChartPlotLayer): Boolean =
            listOf(layer.rect.x, layer.rect.y, layer.rect.width, layer.rect.height, layer.radius, layer.opacity).all(::isFiniteAsFloat)
    }
}

internal data class ChartMarkShadow(
    /** SwiftUI's default when null. */
    val color: ColorSpec?,
    val radius: Double,
    val x: Double,
    val y: Double,
)

internal data class ChartMarkEffect(
    val opacity: Double = 1.0,
    val offset: ChartPoint = ChartPoint(0.0, 0.0),
    val blur: Double = 0.0,
    val shadow: ChartMarkShadow? = null,
)

internal data class ChartCorners(
    val topLeading: Double,
    val topTrailing: Double,
    val bottomTrailing: Double,
    val bottomLeading: Double,
)

internal data class ChartLineSymbol(
    val symbol: ChartSymbol,
    val center: ChartPoint,
    /** The box of ChartSymbols. */
    val side: Double,
    /** Its outline: the width its own mark's line style gives, not the line's. */
    val lineWidth: Double,
)

/** The layer a plot style draws the marks on. */
internal data class ChartPlotLayer(
    val rect: ChartRect,
    val radius: Double,
    val opacity: Double,
    val clips: Boolean,
)
