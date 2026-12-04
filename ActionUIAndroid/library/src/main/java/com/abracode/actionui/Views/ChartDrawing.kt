package com.abracode.actionui.Views

import android.graphics.BlurMaskFilter
import android.graphics.DashPathEffect
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import androidx.compose.material3.ColorScheme
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import com.abracode.actionui.Helpers.Chart.ChartCorners
import com.abracode.actionui.Helpers.Chart.ChartDate
import com.abracode.actionui.Helpers.Chart.ChartGradientStop
import com.abracode.actionui.Helpers.Chart.ChartInk
import com.abracode.actionui.Helpers.Chart.ChartLineCap
import com.abracode.actionui.Helpers.Chart.ChartLineJoin
import com.abracode.actionui.Helpers.Chart.ChartLineSymbol
import com.abracode.actionui.Helpers.Chart.ChartMarkEffect
import com.abracode.actionui.Helpers.Chart.ChartPathElement
import com.abracode.actionui.Helpers.Chart.ChartPlotLayer
import com.abracode.actionui.Helpers.Chart.ChartPoint
import com.abracode.actionui.Helpers.Chart.ChartPrimitive
import com.abracode.actionui.Helpers.Chart.ChartRect
import com.abracode.actionui.Helpers.Chart.ChartSize
import com.abracode.actionui.Helpers.Chart.ChartStroke
import com.abracode.actionui.Helpers.Chart.ChartSymbols
import com.abracode.actionui.Helpers.Chart.ChartTextMetrics
import com.abracode.actionui.Helpers.Chart.ColorName
import com.abracode.actionui.Helpers.Chart.ColorSpec
import com.abracode.actionui.Helpers.Chart.NumberFormatSpec
import com.abracode.actionui.Helpers.resolveColorOrSemantic
import java.util.Locale

/*
 Draws what ChartLayout (Helpers/Chart) lays out on Android's canvas: the Compose counterpart of
 the GTK drawer (ActionUIAdwaita/Sources/Elements/Chart+Adwaita.swift). The canvas is scaled so
 one unit is one point (dp), the layout's unit.

 Text is the system font at Swift Charts' iOS axis size, caption2 (11 points), grown by the user's
 font scale as iOS grows it with Dynamic Type; its color is the content color, which the layout's
 inks take a share of. One Paint measures and draws it, so a label is drawn at the size it was laid
 out with. Numbers and dates are written in the user's locale (android.icu), dates in the user's
 time zone.

 Mark effects: opacity and the plot's layer are layers; a blur and a shadow go on the paint of each
 primitive under the effect, as Canvas does them (Helpers/CanvasRenderer.kt), so a blur softens
 shapes and text, not what is behind them.
*/

/** Swift Charts' axis label size on iOS, caption2 at the default text size (points). */
internal const val CHART_AXIS_TEXT_SIZE = 11f

/** The text of a chart's axes, legend and titles: measured and drawn with one paint. */
internal class ChartAxisText(fontScale: Float) {
    val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        typeface = Typeface.DEFAULT
        textSize = CHART_AXIS_TEXT_SIZE * fontScale
    }
    private val metrics = paint.fontMetrics
    private val lineHeight: Double = (metrics.descent - metrics.ascent).toDouble()

    fun size(text: String): ChartSize = ChartSize(paint.measureText(text).toDouble(), lineHeight)

    /** The baseline below a line's top. */
    val ascent: Float = -metrics.ascent
}

/** The chart's text metrics: sizes from [text], numbers and dates in [locale]. */
internal fun chartTextMetrics(text: ChartAxisText, locale: Locale, zoneID: String): ChartTextMetrics {
    val numberFormats = HashMap<Pair<String, Int>, android.icu.text.NumberFormat>()
    fun decimal(minimum: Int, maximum: Int): android.icu.text.NumberFormat =
        numberFormats.getOrPut("decimal$minimum" to maximum) {
            android.icu.text.NumberFormat.getNumberInstance(locale).apply {
                minimumFractionDigits = minimum
                maximumFractionDigits = maximum
            }
        }
    fun fractions(minimum: Int?, maximum: Int?, fallback: Int): Pair<Int, Int> {
        // A fraction length is held to what a formatter takes.
        val max = (maximum ?: minimum ?: fallback).coerceIn(0, 15)
        val min = (minimum ?: if (maximum != null) 0 else max).coerceIn(0, max)
        return min to max
    }
    fun formatted(value: Double, format: NumberFormatSpec): String = when (format) {
        is NumberFormatSpec.integer -> decimal(0, 0).format(value)
        is NumberFormatSpec.decimal -> fractions(format.minFraction, format.maxFraction, 2).let { (min, max) -> decimal(min, max).format(value) }
        is NumberFormatSpec.percent -> {
            val (min, max) = fractions(format.minFraction, format.maxFraction, 0)
            numberFormats.getOrPut("percent$min" to max) {
                android.icu.text.NumberFormat.getPercentInstance(locale).apply {
                    minimumFractionDigits = min
                    maximumFractionDigits = max
                }
            }.format(value)
        }
        is NumberFormatSpec.currency -> {
            val (min, max) = fractions(format.minFraction, format.maxFraction, 2)
            val currency = runCatching { android.icu.util.Currency.getInstance(format.code) }.getOrNull()
            if (currency == null) {
                format.code + " " + decimal(min, max).format(value)
            } else {
                numberFormats.getOrPut("currency${format.code}$min" to max) {
                    android.icu.text.NumberFormat.getCurrencyInstance(locale).apply {
                        this.currency = currency
                        minimumFractionDigits = min
                        maximumFractionDigits = max
                    }
                }.format(value)
            }
        }
    }
    val zone = android.icu.util.TimeZone.getTimeZone(zoneID)
    val dateFormats = HashMap<String, android.icu.text.DateFormat>()
    fun date(value: ChartDate, skeleton: String): String {
        val epochMillis = value.epochSeconds * 1000
        if (!epochMillis.isFinite()) return ""
        val format = dateFormats.getOrPut(skeleton) {
            android.icu.text.DateFormat.getInstanceForSkeleton(skeleton, locale).apply { timeZone = zone }
        }
        return format.format(java.util.Date(epochMillis.toLong()))
    }
    return ChartTextMetrics(
        size = { text.size(it) },
        number = { value, decimals -> if (value.isFinite()) decimal(decimals.coerceIn(0, 15), decimals.coerceIn(0, 15)).format(value) else "" },
        formatted = { value, format -> if (value.isFinite()) formatted(value, format) else "" },
        date = { value, skeleton -> date(value, skeleton) },
    )
}

/** Draws the primitives of one layout on [canvas], which is in points. */
internal class ChartDrawing(
    private val canvas: android.graphics.Canvas,
    private val text: ChartAxisText,
    /** The content color, which `text` inks take a share of. */
    private val foreground: Color,
    private val colorScheme: ColorScheme,
) {
    // The paint-level effects of the mark being drawn: a blur and a shadow, innermost last.
    private data class PaintEffect(val blur: Double, val shadow: Pair<Color, ChartMarkEffect>?)
    private val effects = mutableListOf<PaintEffect>()
    // The canvas save counts of the open effects and plot layers, to restore to.
    private val saves = mutableListOf<Int>()

    fun draw(primitives: List<ChartPrimitive>) {
        val base = canvas.saveCount
        for (primitive in primitives) {
            if (primitive.isDrawable) draw(primitive)
        }
        // An effect or layer left open (a layout never leaves one) closes here.
        canvas.restoreToCount(base)
        effects.clear()
        saves.clear()
    }

    // MARK: Colors

    fun color(spec: ColorSpec): Color = when (spec) {
        is ColorSpec.rgba -> Color(spec.red.toFloat(), spec.green.toFloat(), spec.blue.toFloat(), spec.alpha.toFloat())
        is ColorSpec.named -> {
            // accentColor is the theme's accent, as "tint" is.
            val name = if (spec.name == ColorName.accentColor) "tint" else spec.name.rawValue
            resolveColorOrSemantic(name, colorScheme) ?: foreground
        }
        is ColorSpec.withOpacity -> color(spec.base).let { it.copy(alpha = it.alpha * spec.opacity.toFloat()) }
    }

    fun color(ink: ChartInk): Color = when (ink) {
        is ChartInk.color -> color(ink.color)
        is ChartInk.text -> foreground.copy(alpha = foreground.alpha * ink.opacity.toFloat())
        is ChartInk.blend -> blend(ink.colors.map(::color), ink.at.toFloat())
    }

    // Over premultiplied colors, as a gradient blends them.
    private fun blend(colors: List<Color>, share: Float): Color {
        if (colors.size < 2) return colors.firstOrNull() ?: Color.Transparent
        val place = share.coerceIn(0f, 1f) * (colors.size - 1)
        val index = minOf(place.toInt(), colors.size - 2)
        val part = place - index
        val from = colors[index]
        val to = colors[index + 1]
        val alpha = from.alpha + (to.alpha - from.alpha) * part
        if (alpha <= 0f) return Color.Transparent
        fun mixed(a: Float, b: Float): Float = ((a * from.alpha + (b * to.alpha - a * from.alpha) * part) / alpha).coerceIn(0f, 1f)
        return Color(mixed(from.red, to.red), mixed(from.green, to.green), mixed(from.blue, to.blue), alpha.coerceIn(0f, 1f))
    }

    // MARK: Paints

    private fun paint(color: Color, style: Paint.Style = Paint.Style.FILL): Paint {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.style = style
        paint.color = color.toArgb()
        applyEffects(paint)
        return paint
    }

    // A blur's radius in Android's measure: Swift's radius is the deviation, and Android's blur takes
    // a radius whose deviation is 0.57735 of it plus 0.5. Held finite: BlurMaskFilter throws on an
    // infinite radius (a deviation near Float.MAX passes isDrawable but its radius does not fit a
    // Float), and Skia blurs no wider than a deviation of 532 anyway.
    private fun blurRadius(deviation: Double): Float = ((deviation - 0.5) / 0.57735).coerceIn(0.1, 1000.0).toFloat()

    private fun applyEffects(paint: Paint) {
        val blur = effects.sumOf { it.blur }
        if (blur > 0) paint.maskFilter = BlurMaskFilter(blurRadius(blur), BlurMaskFilter.Blur.NORMAL)
        effects.lastOrNull { it.shadow != null }?.shadow?.let { (color, effect) ->
            val shadow = effect.shadow ?: return@let
            paint.setShadowLayer(blurRadius(shadow.radius), shadow.x.toFloat(), shadow.y.toFloat(), color.toArgb())
        }
    }

    private fun strokePaint(ink: ChartInk, style: ChartStroke): Paint {
        val paint = paint(color(ink), Paint.Style.STROKE)
        paint.strokeWidth = style.lineWidth.toFloat()
        paint.strokeCap = when (style.lineCap) {
            ChartLineCap.butt -> Paint.Cap.BUTT
            ChartLineCap.round -> Paint.Cap.ROUND
            ChartLineCap.square -> Paint.Cap.SQUARE
        }
        paint.strokeJoin = when (style.lineJoin) {
            ChartLineJoin.miter -> Paint.Join.MITER
            ChartLineJoin.round -> Paint.Join.ROUND
            ChartLineJoin.bevel -> Paint.Join.BEVEL
        }
        paint.strokeMiter = maxOf(style.miterLimit, 0.0).toFloat()
        val dash = style.dash.map { maxOf(it, 0.0).toFloat() }
        // Android needs an even count of lengths, all of them 0 or more and not all 0; SwiftUI
        // repeats an odd list, as the doubled one does.
        if (dash.isNotEmpty() && dash.any { it > 0f }) {
            val intervals = if (dash.size % 2 == 0) dash else dash + dash
            paint.pathEffect = DashPathEffect(intervals.toFloatArray(), style.dashPhase.toFloat())
        }
        return paint
    }

    // MARK: Paths

    private fun path(elements: List<ChartPathElement>): Path {
        val path = Path()
        path.fillType = Path.FillType.WINDING
        for (element in elements) {
            when (element) {
                is ChartPathElement.move -> path.moveTo(element.to.x.toFloat(), element.to.y.toFloat())
                is ChartPathElement.line -> path.lineTo(element.to.x.toFloat(), element.to.y.toFloat())
                is ChartPathElement.curve -> path.cubicTo(
                    element.first.x.toFloat(), element.first.y.toFloat(), element.second.x.toFloat(), element.second.y.toFloat(),
                    element.end.x.toFloat(), element.end.y.toFloat(),
                )
                ChartPathElement.close -> path.close()
            }
        }
        return path
    }

    private fun rectF(rect: ChartRect): RectF =
        RectF(rect.x.toFloat(), rect.y.toFloat(), (rect.x + rect.width).toFloat(), (rect.y + rect.height).toFloat())

    // MARK: Primitives

    private fun draw(primitive: ChartPrimitive) {
        when (primitive) {
            is ChartPrimitive.line -> line(primitive.from, primitive.to, primitive.ink, primitive.stroke)
            is ChartPrimitive.rect -> canvas.drawRect(rectF(primitive.rect), paint(color(primitive.ink)))
            is ChartPrimitive.bar -> bar(primitive.rect, primitive.shape, primitive.corners, primitive.ink)
            is ChartPrimitive.symbol -> canvas.drawPath(path(ChartSymbols.outline(primitive.symbol, primitive.center, primitive.side)),
                                                        paint(color(primitive.ink)))
            is ChartPrimitive.path -> canvas.drawPath(path(primitive.elements), strokePaint(primitive.ink, primitive.stroke))
            is ChartPrimitive.markedLine -> markedLine(primitive.elements, primitive.ink, primitive.stroke, primitive.symbols)
            is ChartPrimitive.fill -> canvas.drawPath(path(primitive.elements), paint(color(primitive.ink)))
            is ChartPrimitive.text -> label(primitive.text, primitive.position, primitive.alignment, primitive.ink)
            is ChartPrimitive.turnedText -> turnedLabel(primitive.text, primitive.center, primitive.degrees, primitive.ink)
            is ChartPrimitive.beginEffect -> beginEffect(primitive.effect)
            is ChartPrimitive.endEffect -> {
                effects.removeLastOrNull()
                saves.removeLastOrNull()?.let { canvas.restoreToCount(it) }
            }
            is ChartPrimitive.beginPlot -> beginPlot(primitive.layer)
            is ChartPrimitive.endPlot -> saves.removeLastOrNull()?.let { canvas.restoreToCount(it) }
            is ChartPrimitive.roundedFill -> {
                val radius = primitive.radius.toFloat()
                canvas.drawRoundRect(rectF(primitive.rect), radius, radius, paint(color(primitive.ink)))
            }
            is ChartPrimitive.border -> {
                // Inside the rect, as a SwiftUI border is.
                val half = primitive.width / 2
                val inset = ChartRect(primitive.rect.x + half, primitive.rect.y + half, primitive.rect.width - primitive.width,
                                      primitive.rect.height - primitive.width)
                val paint = paint(color(primitive.ink), Paint.Style.STROKE)
                paint.strokeWidth = primitive.width.toFloat()
                canvas.drawRect(rectF(inset), paint)
            }
            is ChartPrimitive.gradientBar -> gradientBar(primitive.rect, primitive.stops, primitive.vertical)
        }
    }

    private fun bar(rect: ChartRect, shape: ChartRect, corners: ChartCorners, ink: ChartInk) {
        val radii = listOf(corners.topLeading, corners.topTrailing, corners.bottomTrailing, corners.bottomLeading)
            .flatMap { listOf(it.toFloat(), it.toFloat()) }.toFloatArray()
        val outline = Path()
        outline.addRoundRect(rectF(shape), radii, Path.Direction.CW)
        // The bar is the part of its rect inside the rounded shape: one path, not a clip, so a
        // shadow on the paint falls outside it.
        val area = Path()
        area.addRect(rectF(rect), Path.Direction.CW)
        area.op(outline, Path.Op.INTERSECT)
        canvas.drawPath(area, paint(color(ink)))
    }

    // The holes of hollow symbols go in a layer over this line alone, so another line still crosses
    // them. An outline is its own mark's line width inside the symbol's box, so a width of 0 leaves
    // just the hole; one of half the box leaves no inside, and the symbol is then solid, in its box
    // however wide the line (measured on macOS 27).
    private fun markedLine(elements: List<ChartPathElement>, ink: ChartInk, style: ChartStroke, symbols: List<ChartLineSymbol>) {
        fun isHollow(mark: ChartLineSymbol) = ChartSymbols.isHollowOnALine(mark.symbol) && mark.lineWidth * 2 < mark.side
        fun inner(mark: ChartLineSymbol) = ChartSymbols.outline(mark.symbol, mark.center, mark.side - mark.lineWidth)
        val hollow = symbols.filter(::isHollow)
        val solid = symbols.filter { !isHollow(it) }
        if (style.lineWidth.toFloat() > 0f) {
            if (hollow.isNotEmpty()) {
                val layer = canvas.saveLayer(null, null)
                canvas.drawPath(path(elements), strokePaint(ink, style))
                val clear = Paint(Paint.ANTI_ALIAS_FLAG).apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.CLEAR) }
                canvas.drawPath(path(hollow.flatMap(::inner)), clear)
                canvas.restoreToCount(layer)
            } else {
                canvas.drawPath(path(elements), strokePaint(ink, style))
            }
        }
        for ((width, marks) in hollow.groupBy { it.lineWidth }.toSortedMap()) {
            if (width.toFloat() <= 0f) continue
            canvas.drawPath(path(marks.flatMap(::inner)),
                            strokePaint(ink, ChartStroke(lineWidth = width, lineCap = ChartLineCap.round, lineJoin = ChartLineJoin.round)))
        }
        if (solid.isNotEmpty()) {
            canvas.drawPath(path(solid.flatMap { ChartSymbols.outline(it.symbol, it.center, it.side) }), paint(color(ink)))
        }
    }

    private fun line(from: ChartPoint, to: ChartPoint, ink: ChartInk, style: ChartStroke) {
        val path = Path()
        path.moveTo(from.x.toFloat(), from.y.toFloat())
        path.lineTo(to.x.toFloat(), to.y.toFloat())
        canvas.drawPath(path, strokePaint(ink, style))
    }

    private fun label(string: String, position: ChartPoint, alignment: ChartPoint, ink: ChartInk) {
        val size = text.size(string)
        val left = (position.x - size.width * alignment.x).toFloat()
        val top = (position.y - size.height * alignment.y).toFloat()
        val paint = Paint(text.paint)
        paint.color = color(ink).toArgb()
        applyEffects(paint)
        canvas.drawText(string, left, top + text.ascent, paint)
    }

    private fun turnedLabel(string: String, center: ChartPoint, degrees: Double, ink: ChartInk) {
        val size = text.size(string)
        val paint = Paint(text.paint)
        paint.color = color(ink).toArgb()
        applyEffects(paint)
        canvas.save()
        canvas.translate(center.x.toFloat(), center.y.toFloat())
        canvas.rotate(degrees.toFloat())
        canvas.drawText(string, (-size.width / 2).toFloat(), (-size.height / 2).toFloat() + text.ascent, paint)
        canvas.restore()
    }

    private fun beginEffect(effect: ChartMarkEffect) {
        saves.add(canvas.save())
        canvas.translate(effect.offset.x.toFloat(), effect.offset.y.toFloat())
        if (effect.opacity < 1) canvas.saveLayerAlpha(null, (effect.opacity.coerceIn(0.0, 1.0) * 255).toInt())
        // SwiftUI's shadow without a color is black at a third.
        val shadowColor = effect.shadow?.let { shadow -> shadow.color?.let(::color) ?: Color.Black.copy(alpha = 0.33f) }
        effects.add(PaintEffect(maxOf(effect.blur, 0.0), shadowColor?.let { it to effect }))
    }

    private fun beginPlot(layer: ChartPlotLayer) {
        saves.add(canvas.save())
        if (layer.opacity < 1) canvas.saveLayerAlpha(null, (layer.opacity.coerceIn(0.0, 1.0) * 255).toInt())
        if (layer.clips) {
            val outline = Path()
            val radius = layer.radius.toFloat()
            outline.addRoundRect(rectF(layer.rect), radius, radius, Path.Direction.CW)
            canvas.clipPath(outline)
        }
    }

    private fun gradientBar(rect: ChartRect, stops: List<ChartGradientStop>, vertical: Boolean) {
        if (stops.isEmpty()) return
        val bounds = rectF(rect)
        val colors = stops.map { color(it.color).toArgb() }
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.shader = if (stops.size == 1) {
            null.also { paint.color = colors[0] }
        } else {
            LinearGradient(bounds.left, bounds.top, if (vertical) bounds.left else bounds.right, if (vertical) bounds.bottom else bounds.top,
                           colors.toIntArray(), stops.map { it.offset.toFloat() }.toFloatArray(), Shader.TileMode.CLAMP)
        }
        applyEffects(paint)
        canvas.drawRect(bounds, paint)
    }
}
