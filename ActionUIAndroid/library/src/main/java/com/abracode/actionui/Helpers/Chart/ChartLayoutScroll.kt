package com.abracode.actionui.Helpers.Chart

/*
 A scrolling axis (chartScrollableAxes): the plot shows a window of the axis's domain, and the rest
 lies beyond its edges, drawn when the window moves there. The port of ChartLayout+Scroll.swift.
 Measured on macOS 27, in windows on screen (an offscreen render draws no marks for a scrolling
 chart):

 - Without a visible length the window is a third of the domain (0...100 shows 0 to 33).
 - A visible length is in data units on a number axis, seconds on a date axis. On a category axis
   of n categories a length L shows L * n / (n - 1) bands, and without one n / 3: Swift Charts
   counts a category axis from the first center to the last.
 - The initial position is the window's leading edge (for categories, the band's leading edge),
   held so the window stays in the domain: 95 with a length of 20 shows 80 to 100.
 - Ticks are spaced for the window: with a visible length a number axis takes as many ticks over
   its domain as 4 per window (0...100 with a length of 20 ticks every 5); without one it keeps
   the domain's own. A date axis spaces its ticks along the domain drawn at the window's scale.
 - The other axis keeps the domain of all the data.

 The window's place is kept in the axis's units (ChartScrollWindow), so new rows or a new size
 leave it where it was. Marks are clipped to the plot, and only the ticks in the window draw.
 Not done: Swift Charts lengthens a visible length that would lay out more than 100 automatic
 marks (ChartVisibleLengthLimit); here only the marks in the window are laid out, so none is.
*/

/**
 * Where a scrolling axis's window is, in the axis's units: a number, a date's seconds since the
 * reference date (2001), or a band's index (band k from k to k + 1).
 */
internal data class ChartScrollWindow(
    /** The domain, and how much of it shows. */
    val lo: Double,
    val hi: Double,
    val visible: Double,
    /** The window's leading edge: the low end on a number axis, the top on a date or band y axis. */
    val leading: Double,
    /**
     * Points per unit, as drawn: negative on an axis that runs up the plot (numbers on y), so a
     * move of the content by some points is that many points over this in units.
     */
    val pointsPerUnit: Double,
) {
    /** `leading` held so the window stays in the domain. */
    fun held(leading: Double): Double = swiftMin(swiftMax(leading, lo), swiftMax(hi - visible, lo))
}

/**
 * The window of an axis that scrolls, its ticks spaced for it, and its leading edge from
 * `leading` (the window's place so far, null the first time: then `initial`, else the domain's
 * start). null for an axis that does not scroll or shows all of its domain. Sets the axis's ticks.
 */
internal fun ChartLayout.scrollWindow(
    axis: ChartLayoutAxis,
    length: ChartVisibleLength?,
    initial: ChartScalar?,
    leading: Double?,
    plotLength: Double,
    pointsPerTick: Double,
): ChartScrollWindow? {
    val lo: Double
    val hi: Double
    val visible: Double
    when (val kind = axis.scale.kind) {
        is ChartAxisScale.Kind.none -> return null
        is ChartAxisScale.Kind.bands -> {
            val count = kind.names.size.toDouble()
            if (!(count > 1)) return null
            visible = when (length) {
                is ChartVisibleLength.categories -> length.count.toDouble() * count / (count - 1)
                is ChartVisibleLength.amount -> length.value * count / (count - 1)
                null -> count / 3
            }
            lo = 0.0
            hi = count
        }
        is ChartAxisScale.Kind.numbers -> {
            if (!(kind.hi > kind.lo)) return null
            visible = when (length) {
                is ChartVisibleLength.amount -> length.value
                is ChartVisibleLength.categories -> length.count.toDouble()
                null -> (kind.hi - kind.lo) / 3
            }
            lo = kind.lo
            hi = kind.hi
        }
        is ChartAxisScale.Kind.dates -> {
            lo = kind.lo.seconds
            hi = kind.hi.seconds
            if (!(hi > lo)) return null
            visible = when (length) {
                is ChartVisibleLength.amount -> length.value
                is ChartVisibleLength.categories -> length.count.toDouble()
                null -> (hi - lo) / 3
            }
        }
    }
    if (!(visible.isFinite() && visible > 0 && visible < hi - lo)) return null
    val share = visible / (hi - lo)
    val drawn = plotLength / share

    val kind = axis.scale.kind
    if (kind is ChartAxisScale.Kind.numbers && length != null && axis.steps != null) {
        val ideal = swiftMin(swiftRounded(ChartTicks.idealTicks.toDouble() / share), 10_000.0).toInt()
        val inside = ChartTicks.inside(kind.lo, kind.hi, ideal = maxOf(ideal, 1))
        val digits = ChartTicks.fractionDigits(inside.step)
        axis.ticks = inside.ticks.map { ChartAxisTick(ChartScalar.number(it), metrics.number(it, if (it == 0.0) 0 else digits)) }
    } else if (kind is ChartAxisScale.Kind.dates) {
        val count = maxOf(2, minOf((drawn / pointsPerTick).toInt(), swiftRounded(8 / share).toInt()))
        axis.ticks = dateTicks(kind.lo, kind.hi, count)
    }

    var start = leading ?: lo
    if (leading == null && initial != null) {
        when {
            kind is ChartAxisScale.Kind.bands && initial is ChartScalar.string -> start = kind.names[initial.value]?.toDouble() ?: lo
            kind is ChartAxisScale.Kind.numbers && initial is ChartScalar.number -> start = initial.value
            kind is ChartAxisScale.Kind.numbers && initial is ChartScalar.integer -> start = initial.value.toDouble()
            kind is ChartAxisScale.Kind.dates && initial is ChartScalar.date -> start = initial.value.seconds
            else -> {}
        }
    }
    val window = ChartScrollWindow(lo, hi, visible, leading = 0.0, pointsPerUnit = drawn / (hi - lo))
    return window.copy(leading = window.held(if (start.isFinite()) start else lo))
}

/**
 * Puts a scrolling axis on the plot: the window where place() puts an axis that does not
 * scroll (from `from` toward `to`, inside its padding or on its range in points), and the rest
 * of its domain beyond at the same scale. Returns the window with that scale.
 */
internal fun ChartLayout.placeScrolled(axis: ChartLayoutAxis, spec: ChartAxisSpec, window: ChartScrollWindow, from: Double, to: Double): ChartScrollWindow {
    val shown = axis.copy()
    shown.reversed = false
    place(shown, spec, from, to)
    val placed = window.copy(pointsPerUnit = (shown.scale.end - shown.scale.start) / window.visible)
    val low = shown.scale.start - (placed.leading - placed.lo) * placed.pointsPerUnit
    val high = low + (placed.hi - placed.lo) * placed.pointsPerUnit
    axis.scale = axis.scale.copy(start = if (axis.reversed) high else low, end = if (axis.reversed) low else high)
    return placed
}

/**
 * The axis groups with only the ticks, and band lines, that fall in the plot from `low` to
 * `high` (points).
 */
internal fun ChartLayout.ticksInView(groups: List<ChartAxisGroup>, scale: ChartAxisScale, low: Double, high: Double): List<ChartAxisGroup> =
    groups.map { group ->
        group.copy(
            inView = (low - 0.5)..(high + 0.5),
            ticks = group.ticks.filter { tick ->
                val place = scale.position(tick.value, null) ?: return@filter false
                place >= low - 0.5 && place <= high + 0.5
            },
        )
    }

/**
 * The place a chart's scrolled windows keep (each window's leading edge, null before the first layout)
 * when a description arrives with the scroll keys `described`: kept while they are the keys the place
 * was reached under (`keys`), else dropped, so the windows start again at the new description's initial
 * position. New rows alone keep the place. `described` is the scroll keys as parsed, which new rows do
 * not change. Returns the place and the keys to keep. The shared renderer's ChartLayout.keptScroll
 * (ChartLayout+Scroll.swift) and Apple's ChartScrollPositioner keep the same rule.
 */
internal fun keptScroll(
    place: Pair<Double?, Double?>,
    keys: ChartScrollSpec?,
    described: ChartScrollSpec,
): Pair<Pair<Double?, Double?>, ChartScrollSpec> =
    if (described == keys) place to described else (null to null) to described
