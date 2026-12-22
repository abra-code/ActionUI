package com.abracode.actionui.Helpers.Chart

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sqrt

/*
 A chart's marks, in drawing order, each under its effects, and points and rules, which are a single
 shape each. Bars, lines and areas, and sectors have files of their own. The port of
 ChartLayout+Marks.swift.

 - A value the scale's math has no answer for is not drawn, and a bar stands on 0, so a log scale
   draws no bars at all, not even the upper bar of a stack. Stacked areas draw the layers that have
   both edges. A value past a domain goes where the math puts it, on every scale type.
 - A point's size is the area of a circle in its box, 50 unless given, or the shorter side of a
   width and a height, and no symbol stretches. A rule is 2 wide unless given.
 - The modifier nearest a mark wins: its own over its Plot's.
 - Marks draw in the order of the content, over the grid, lowest zIndex first.
 - A mark's opacity, offset, shadow and blur take the mark alone, not its legend entry, and the
   nearest opacity and shadow win: a Plot's opacity does not multiply a mark's. Offsets add, and
   blurs nest. An offset moves a whole mark, past its axis too. One with a start or an end moves
   those edges of a rule along it, or of a range bar or a rectangle, start being the one nearer the
   top or leading side. A bar on 0 moves only across its axis, so it narrows.
*/

private const val defaultSymbolArea = 50.0

/** The marks that draw as one line or one area. */
private data class JoinedMarks(val kind: ChartMarkKind, val series: String)

internal fun ChartLayout.appendMarks(
    stacks: Map<Int, ChartStacked>,
    x: ChartAxisScale,
    y: ChartAxisScale,
    plot: ChartRect,
    bandLabelRow: Double,
    primitives: MutableList<ChartPrimitive>,
    annotations: MutableList<ChartAnnotationFrame>,
) {
    val angles = sectorAngles()
    val joined = LinkedHashMap<JoinedMarks, MutableList<Int>>()
    for ((index, instance) in marks.instances.withIndex()) {
        if (instance.mark.kind != ChartMarkKind.LineMark && instance.mark.kind != ChartMarkKind.AreaMark) continue
        joined.getOrPut(JoinedMarks(instance.mark.kind, instance.seriesKey)) { mutableListOf() }.add(index)
    }
    for (index in drawingOrder()) {
        val instance = marks.instances[index]
        val ink = styles.ink(instance)
        val start = primitives.size
        val annotationCount = instance.mark.modifiers.count { it is ChartMarkModifier.annotation }

        // Where the mark's annotations go (ChartAnnotations), and what "automatic" is for it.
        fun annotate(frame: ChartRect?, center: ChartPoint? = null) {
            if (annotationCount <= 0 || frame == null) return
            for (ordinal in 0 until annotationCount) {
                annotations.add(ChartAnnotationFrame(index, ordinal, frame, center))
            }
        }

        // An annotation of a line or area belongs to one of its points.
        if ((instance.mark.kind == ChartMarkKind.LineMark || instance.mark.kind == ChartMarkKind.AreaMark) && annotationCount > 0) {
            val px = position(instance, "x", x)
            val py = if (px != null) position(instance, "y", y) else null
            if (px != null && py != null) annotate(ChartRect(px, py, 0.0, 0.0))
        }
        when (instance.mark.kind) {
            ChartMarkKind.BarMark, ChartMarkKind.RectangleMark -> {
                val stack = stacks[index]
                val drawn = bar(instance, stack, x, y, plot, bandLabelRow)
                if (drawn != null) {
                    var moving = edges(instance)
                    if (stack?.vertical == true) {
                        moving = moving.copy(yStart = 0.0, yEnd = 0.0)
                    } else if (stack != null) {
                        moving = moving.copy(xStart = 0.0, xEnd = 0.0)
                    }
                    val rect = moved(drawn, moving)
                    primitives.add(rounded(rect, instance, stack, x, y, ink))
                    annotate(rect)
                }
            }
            ChartMarkKind.PointMark -> {
                val primitive = point(instance, x, y, plot, ink)
                if (primitive != null) {
                    primitives.add(primitive)
                    if (primitive is ChartPrimitive.symbol) {
                        val (_, center, side, _) = primitive
                        val half = side / 2 + ChartAnnotationPlacement.pointMargin
                        annotate(ChartRect(center.x - half, center.y - half, half * 2, half * 2))
                    }
                }
            }
            ChartMarkKind.RuleMark -> {
                val primitive = rule(instance, x, y, plot, ink)
                if (primitive != null) {
                    primitives.add(primitive)
                    if (primitive is ChartPrimitive.line) {
                        val (from, to, _, _) = primitive
                        annotate(ChartRect(swiftMin(from.x, to.x), swiftMin(from.y, to.y), abs(to.x - from.x), abs(to.y - from.y)))
                    }
                }
            }
            ChartMarkKind.LineMark -> {
                // Joined marks draw at the first one's place, zIndex included, whichever comes up first.
                val indices = joined[JoinedMarks(ChartMarkKind.LineMark, instance.seriesKey)]
                if (indices != null && indices[0] == index) line(indices, x, y, ink)?.let { primitives.add(it) }
            }
            ChartMarkKind.AreaMark -> {
                val indices = joined[JoinedMarks(ChartMarkKind.AreaMark, instance.seriesKey)]
                if (indices != null && indices[0] == index) area(indices, stacks, x, y, ink)?.let { primitives.add(it) }
            }
            ChartMarkKind.SectorMark -> {
                val angle = angles[index]
                if (angle != null) {
                    val shape = sector(instance, angle, plot)
                    val outline = ChartSectors.outline(shape)
                    if (outline.isNotEmpty()) {
                        primitives.add(ChartPrimitive.fill(outline, ink))
                        annotate(ChartAnnotationPlacement.bounds(shape), center = ChartAnnotationPlacement.overlayCenter(shape))
                    }
                }
            }
        }
        // Swift's defer: what the mark drew goes under its effect.
        if (primitives.size > start) {
            val effect = effect(instance)
            if (effect != null) {
                primitives.add(start, ChartPrimitive.beginEffect(effect))
                primitives.add(ChartPrimitive.endEffect(effect))
            }
        }
    }
}

// Lowest zIndex first, each level in the order of the content.
private fun ChartLayout.drawingOrder(): List<Int> {
    fun zIndex(instance: ChartMarkInstance): Double {
        for (modifier in instance.mark.modifiers) {
            if (modifier is ChartMarkModifier.zIndex) return modifier.value
        }
        return 0.0
    }
    // A zIndex that is no number is as if absent: with a NaN the comparison below is inconsistent, and
    // TimSort throws "Comparison method violates its general contract" (Swift's sort does not check).
    val levels = marks.instances.map { instance -> zIndex(instance).let { if (it.isNaN()) 0.0 else it } }
    if (levels.none { it != 0.0 }) return levels.indices.toList()
    // A stable sort by level keeps each level in content order, as Swift's comparison does.
    return levels.indices.sortedWith { a, b ->
        when {
            levels[a] == levels[b] -> a.compareTo(b)
            levels[a] < levels[b] -> -1
            else -> 1
        }
    }
}

// What a mark asks of its drawing, nearest modifier first; null for nothing.
private fun effect(instance: ChartMarkInstance): ChartMarkEffect? {
    var opacity = 1.0
    var offsetX = 0.0
    var offsetY = 0.0
    var blur = 0.0
    var shadow: ChartMarkShadow? = null
    for (modifier in instance.mark.modifiers.asReversed()) {
        when (modifier) {
            is ChartMarkModifier.opacity -> opacity = swiftMin(swiftMax(modifier.value, 0.0), 1.0)
            is ChartMarkModifier.blur -> {
                val added = swiftMax(modifier.radius, 0.0)
                blur = sqrt(blur * blur + added * added)
            }
            is ChartMarkModifier.shadow -> shadow = ChartMarkShadow(modifier.color, modifier.radius, modifier.x, modifier.y)
            is ChartMarkModifier.offset -> when (val offset = modifier.offset) {
                is ChartOffset.xy -> {
                    offsetX += offset.x
                    offsetY += offset.y
                }
                is ChartOffset.xYRange -> offsetX += offset.x
                is ChartOffset.xRangeY -> offsetY += offset.y
                is ChartOffset.ranges -> {}
            }
            else -> {}
        }
    }
    // Swift compares with ChartMarkEffect(): a Double compares by value there, so -0 is 0.
    if (opacity == 1.0 && offsetX == 0.0 && offsetY == 0.0 && blur == 0.0 && shadow == null) return null
    return ChartMarkEffect(opacity, ChartPoint(offsetX, offsetY), blur, shadow)
}

/** How far an offset moves a mark's edges: start nearer the top or leading side. */
private data class MarkEdges(
    val xStart: Double = 0.0,
    val xEnd: Double = 0.0,
    val yStart: Double = 0.0,
    val yEnd: Double = 0.0,
)

private fun edges(instance: ChartMarkInstance): MarkEdges {
    var xStart = 0.0
    var xEnd = 0.0
    var yStart = 0.0
    var yEnd = 0.0
    for (modifier in instance.mark.modifiers.asReversed()) {
        val offset = (modifier as? ChartMarkModifier.offset)?.offset ?: continue
        when (offset) {
            is ChartOffset.xy -> {}
            is ChartOffset.xYRange -> {
                yStart += offset.yStart
                yEnd += offset.yEnd
            }
            is ChartOffset.xRangeY -> {
                xStart += offset.xStart
                xEnd += offset.xEnd
            }
            is ChartOffset.ranges -> {
                xStart += offset.xStart
                xEnd += offset.xEnd
                yStart += offset.yStart
                yEnd += offset.yEnd
            }
        }
    }
    return MarkEdges(xStart, xEnd, yStart, yEnd)
}

private fun moved(rect: ChartRect, edges: MarkEdges): ChartRect {
    val width = rect.width + edges.xEnd - edges.xStart
    val height = rect.height + edges.yEnd - edges.yStart
    return ChartRect(rect.x + edges.xStart + swiftMin(width, 0.0), rect.y + edges.yStart + swiftMin(height, 0.0), abs(width), abs(height))
}

/** A mark's symbol, if it names one, and its box's side. */
internal fun ChartLayout.symbol(instance: ChartMarkInstance): Pair<ChartSymbol?, Double> {
    var shape: ChartSymbol? = null
    var area = defaultSymbolArea
    var size: ChartSize? = null
    // Backward, so the modifier nearest the mark is the one that stays.
    for (modifier in instance.mark.modifiers.asReversed()) {
        when (modifier) {
            is ChartMarkModifier.symbol -> shape = modifier.symbol
            is ChartMarkModifier.symbolBy -> shape = instance.symbolKey?.let { styles.symbol(it) }
            is ChartMarkModifier.symbolArea -> {
                area = swiftMax(modifier.area, 0.0)
                size = null
            }
            is ChartMarkModifier.symbolSizeBy -> {
                val given = styles.area(instance)
                if (given != null) {
                    area = swiftMax(given, 0.0)
                    size = null
                }
            }
            is ChartMarkModifier.symbolSize -> size = modifier.size
            else -> {}
        }
    }
    val given = size
    return shape to (if (given != null) swiftMax(swiftMin(given.width, given.height), 0.0) else 2 * sqrt(area / PI))
}

internal fun ChartLayout.stroke(instance: ChartMarkInstance, fallback: ChartStroke): ChartStroke {
    instance.lineStyleKey?.let { return styles.stroke(it) }
    instance.lineStyleValue?.let { return styles.stroke(it) }
    var stroke = fallback
    for (modifier in instance.mark.modifiers.asReversed()) {
        if (modifier is ChartMarkModifier.lineStyle) stroke = modifier.stroke
    }
    return stroke
}

private fun ChartLayout.point(instance: ChartMarkInstance, x: ChartAxisScale, y: ChartAxisScale, plot: ChartRect, ink: ChartInk): ChartPrimitive? {
    val centerX = coordinate(instance, "x", x, plot.x, plot.width) ?: return null
    val centerY = coordinate(instance, "y", y, plot.y, plot.height) ?: return null
    val (shape, side) = symbol(instance)
    return ChartPrimitive.symbol(shape ?: ChartSymbol.circle, ChartPoint(centerX, centerY), side, ink)
}

private fun ChartLayout.rule(instance: ChartMarkInstance, x: ChartAxisScale, y: ChartAxisScale, plot: ChartRect, ink: ChartInk): ChartPrimitive? {
    val mark = instance.mark
    val wholeX = plot.x to plot.x + plot.width
    val wholeY = plot.y to plot.y + plot.height
    val stroke = stroke(instance, ChartLayout.defaultLine)
    val atX = coordinate(instance, "x", x, plot.x, plot.width)?.let { it to it }
    val atY = coordinate(instance, "y", y, plot.y, plot.height)?.let { it to it }
    val xs: Pair<Double, Double>?
    val ys: Pair<Double, Double>?
    when (mark.form) {
        ChartMarkForm.xPoints -> {
            xs = atX
            ys = pointsSpan(instance, "yStart", "yEnd", wholeY)
        }
        ChartMarkForm.yPoints -> {
            ys = atY
            xs = pointsSpan(instance, "xStart", "xEnd", wholeX)
        }
        ChartMarkForm.xPair, ChartMarkForm.pointsPair -> {
            xs = atX
            ys = span(instance, "yStart", "yEnd", y)
        }
        ChartMarkForm.pairY, ChartMarkForm.pairPoints -> {
            ys = atY
            xs = span(instance, "xStart", "xEnd", x)
        }
        else -> return null
    }
    if (xs == null || ys == null) return null
    // Its ends are its only edges: an offset across a rule moves nothing (measured on macOS 27).
    fun ends(span: Pair<Double, Double>, start: Double, end: Double): Pair<Double, Double> =
        if (span.first <= span.second) (span.first + start) to (span.second + end) else (span.first + end) to (span.second + start)
    val edges = edges(instance)
    val isVertical = mark.form == ChartMarkForm.xPoints || mark.form == ChartMarkForm.xPair || mark.form == ChartMarkForm.pointsPair
    val alongX = if (isVertical) xs else ends(xs, edges.xStart, edges.xEnd)
    val alongY = if (isVertical) ends(ys, edges.yStart, edges.yEnd) else ys
    return ChartPrimitive.line(ChartPoint(alongX.first, alongY.first), ChartPoint(alongX.second, alongY.second), ink, stroke)
}
