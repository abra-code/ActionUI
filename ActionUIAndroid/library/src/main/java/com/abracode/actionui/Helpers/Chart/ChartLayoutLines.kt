package com.abracode.actionui.Helpers.Chart

/*
 Lines and areas, which join many marks into one shape. The port of ChartLayout+Lines.swift.

 - A line or an area joins its points in data order, not by x. Marks with one series are one
   line, whatever {"by"} styles they wear, and without a series so are marks with the same ones,
   in the style of the first, drawn where that one is. A value that is
   not finite breaks it in two, and one point alone draws nothing. A line is 2 wide, an area is
   opaque, and stacked areas stack as bars do, each kind on its own. A start and end on an axis of
   categories run from edge to edge, as a bar's do.
 - On a line a symbol shows only where one is asked for, with its own mark's line width as its
   outline, its size unchanged, and it still shows on a line 0 wide. Its inside is a hole in that
   line alone, so the plot shows through and a later line crosses it; plus, cross and asterisk are
   solid. Each point has its own symbol, in the line's color, and a size {"by"} reaches it only
   where the symbol is a {"by"} too. A point on its own still has its symbol, and a line takes its
   dash but its symbols do not.
*/

// The interpolation of the first mark, nearest modifier first.
private fun interpolation(mark: ChartMarkSpec): ChartInterpolation {
    for (modifier in mark.modifiers) {
        if (modifier is ChartMarkModifier.interpolationMethod) return modifier.method
    }
    return ChartInterpolation.linear
}

/**
 * A value that has no place on its axis breaks the line (measured on macOS 27, not a number on
 * either axis), and a piece of one point draws only its symbol.
 */
internal fun ChartLayout.line(indices: List<Int>, x: ChartAxisScale, y: ChartAxisScale, ink: ChartInk): ChartPrimitive? {
    val first = marks.instances[indices[0]]
    val method = interpolation(first.mark)
    val elements = mutableListOf<ChartPathElement>()
    val piece = mutableListOf<ChartPoint>()
    val symbols = mutableListOf<ChartLineSymbol>()
    fun endPiece() {
        if (piece.size > 1) elements.addAll(ChartCurves.elements(piece.toList(), method))
        piece.clear()
    }
    for (index in indices) {
        val instance = marks.instances[index]
        val px = position(instance, "x", x)
        val py = position(instance, "y", y)
        if (px != null && py != null) {
            val center = ChartPoint(px, py)
            piece.add(center)
            val (shape, side) = symbol(instance)
            // A size a drawing API cannot take (not finite as a Float) costs this symbol, not the line.
            if (shape != null && isFiniteAsFloat(side)) {
                val lineWidth = swiftMax(stroke(instance, ChartLayout.defaultLine).lineWidth, 0.0)
                symbols.add(ChartLineSymbol(shape, center, side, lineWidth))
            }
        } else {
            endPiece()
        }
    }
    endPiece()
    val stroke = stroke(first, ChartLayout.defaultLine)
    if (symbols.isNotEmpty()) return ChartPrimitive.markedLine(elements, ink, stroke, symbols)
    return if (elements.isEmpty()) null else ChartPrimitive.path(elements, ink, stroke)
}

// Where an area's two edges are at one mark, upper then lower: null where it has no place on an axis.
private fun ChartLayout.areaEdges(instance: ChartMarkInstance, stack: ChartStacked?, x: ChartAxisScale, y: ChartAxisScale): Pair<ChartPoint, ChartPoint>? {
    if (stack != null) {
        if (stack.vertical) {
            return position(instance, "x", x)?.let { ChartPoint(it, y.position(stack.high)) to ChartPoint(it, y.position(stack.low)) }
        }
        return position(instance, "y", y)?.let { ChartPoint(x.position(stack.high), it) to ChartPoint(x.position(stack.low), it) }
    }
    val px = position(instance, "x", x)
    val ys = if (px != null) span(instance, "yStart", "yEnd", y) else null
    if (px != null && ys != null) return ChartPoint(px, ys.second) to ChartPoint(px, ys.first)
    val py = position(instance, "y", y)
    val xs = if (py != null) span(instance, "xStart", "xEnd", x) else null
    if (py != null && xs != null) return ChartPoint(xs.second, py) to ChartPoint(xs.first, py)
    return null
}

internal fun ChartLayout.area(indices: List<Int>, stacks: Map<Int, ChartStacked>, x: ChartAxisScale, y: ChartAxisScale, ink: ChartInk): ChartPrimitive? {
    val method = interpolation(marks.instances[indices[0]].mark)
    val elements = mutableListOf<ChartPathElement>()
    val upper = mutableListOf<ChartPoint>()
    val lower = mutableListOf<ChartPoint>()
    // Along the top in data order, and back along the bottom, joined by straight ends. Both
    // edges take the method going forward (measured on macOS 27), so stacked areas share theirs.
    fun endPiece() {
        if (upper.size > 1) {
            elements.addAll(ChartCurves.elements(upper.toList(), method))
            for (element in ChartCurves.elements(lower.asReversed().toList(), ChartCurves.backward(method))) {
                if (element is ChartPathElement.move) {
                    elements.add(ChartPathElement.line(element.to))
                } else {
                    elements.add(element)
                }
            }
        }
        upper.clear()
        lower.clear()
    }
    for (index in indices) {
        val edges = areaEdges(marks.instances[index], stacks[index], x, y)
        if (edges != null) {
            upper.add(edges.first)
            lower.add(edges.second)
        } else {
            endPiece()
        }
    }
    endPiece()
    return if (elements.isEmpty()) null else ChartPrimitive.fill(elements, ink)
}
