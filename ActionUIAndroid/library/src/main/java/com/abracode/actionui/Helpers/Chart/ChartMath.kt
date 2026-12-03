package com.abracode.actionui.Helpers.Chart

import kotlin.math.abs
import kotlin.math.floor

/*
 Swift's numeric behavior where Kotlin's differs, for the chart port. Port Swift code through these
 rather than Kotlin's look-alikes, or the layout drifts from the recorded corpus (ChartParity/).
*/

/** Swift's `x.rounded()`: to the nearest, a half away from zero. (Kotlin's round() takes a half to even, Math.round() up.) */
internal fun swiftRounded(x: Double): Double {
    if (!x.isFinite()) return x
    val whole = if (x < 0) -floor(-x) else floor(x)
    val fraction = abs(x - whole)
    return when {
        fraction > 0.5 -> whole + (if (x < 0) -1.0 else 1.0)
        fraction == 0.5 -> whole + (if (x < 0) -1.0 else 1.0)
        else -> whole
    }
}

/** Swift's `x.rounded(.down)`, `.up`, `.towardZero`. */
internal fun swiftRoundedDown(x: Double): Double = floor(x)
internal fun swiftRoundedUp(x: Double): Double = kotlin.math.ceil(x)
internal fun swiftRoundedTowardZero(x: Double): Double = kotlin.math.truncate(x)

/** Swift's `max(x, y)` on Doubles: `y >= x ? y : x` (with a NaN it returns `x`, where Kotlin's maxOf returns NaN). */
internal fun swiftMax(x: Double, y: Double): Double = if (y >= x) y else x

/** Swift's `min(x, y)` on Doubles: `y < x ? y : x`. */
internal fun swiftMin(x: Double, y: Double): Double = if (y < x) y else x

internal fun swiftMax(x: Double, y: Double, vararg rest: Double): Double = rest.fold(swiftMax(x, y), ::swiftMax)
internal fun swiftMin(x: Double, y: Double, vararg rest: Double): Double = rest.fold(swiftMin(x, y), ::swiftMin)

/** Swift's `Float(x).isFinite`: whether a Double survives as a finite Float (what a drawing API takes). */
internal fun isFiniteAsFloat(x: Double): Boolean = x.toFloat().isFinite()

/** Swift's `Int(x)` for a finite x in range: truncation toward zero. */
internal fun swiftInt(x: Double): Long = x.toLong()

/** Swift's `x.truncatingRemainder(dividingBy: y)`: Kotlin's `%` on Doubles. */
internal fun truncatingRemainder(x: Double, y: Double): Double = x % y

/** Swift's `x.remainder(dividingBy: y)`: the IEEE remainder. */
internal fun ieeeRemainder(x: Double, y: Double): Double = Math.IEEEremainder(x, y)
