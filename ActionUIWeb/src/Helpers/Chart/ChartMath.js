// ChartMath.js - Swift's numeric behavior where JavaScript's differs, for the chart port. The port of the Android
// library's ChartMath.kt. Port Swift code through these rather than JavaScript's look-alikes, or the layout drifts
// from the recorded corpus (ChartParity/).

// Swift's x.rounded(): to the nearest, a half away from zero. (Math.round takes a half up.)
export function swiftRounded(x) {
    if (!Number.isFinite(x)) return x;
    const whole = Math.trunc(x);
    return Math.abs(x - whole) >= 0.5 ? whole + (x < 0 ? -1 : 1) : whole;
}

// Swift's max(x, y) on Doubles: y >= x ? y : x. With a NaN it returns x, where Math.max returns NaN.
export function swiftMax(first, ...rest) {
    let result = first;
    for (const y of rest) if (y >= result) result = y;
    return result;
}

// Swift's min(x, y) on Doubles: y < x ? y : x.
export function swiftMin(first, ...rest) {
    let result = first;
    for (const y of rest) if (y < result) result = y;
    return result;
}

// Swift's Float(x).isFinite: whether a Double survives as a finite Float, which is what the drawing APIs of the other
// platforms take. Kept so that the web draws and drops the same primitives.
export function isFiniteAsFloat(x) {
    return Number.isFinite(Math.fround(x));
}

// Swift's x.remainder(dividingBy: y): the IEEE remainder, x minus the multiple of y nearest to it, a tie to the even
// multiple.
export function ieeeRemainder(x, y) {
    if (Number.isNaN(x) || Number.isNaN(y) || !Number.isFinite(x) || y === 0) return NaN;
    if (!Number.isFinite(y)) return x;
    const size = Math.abs(y);
    // Within two sizes first, which keeps the quotient's parity.
    let rest = Math.abs(x) % (2 * size);
    if (rest > size / 2) {
        rest -= size;
        if (rest >= size / 2) rest -= size;
    }
    return x < 0 ? -rest : rest;
}

// Kotlin's coerceIn and Swift's min(max()): x held to low...high.
export function held(x, low, high) {
    if (x < low) return low;
    return x > high ? high : x;
}

// Swift's Sequence.max() on Doubles: a later value replaces the result only when the result is less than it (Math.max
// returns NaN on any NaN). null for no values.
export function largest(values) {
    let result = null;
    for (const value of values) if (result === null || result < value) result = value;
    return result;
}

// Swift's Sequence.min() on Doubles, by the same rule.
export function smallest(values) {
    let result = null;
    for (const value of values) if (result === null || value < result) result = value;
    return result;
}

// 10 to a whole power, exactly rounded: Math.pow may be a digit off far from 0.
export const powerOfTen = (exponent) => (Number.isInteger(exponent) ? Number(`1e${exponent}`) : 10 ** exponent);
