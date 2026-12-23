// ChartScales.js - the arithmetic of chart axes, free of the DOM: tick steps, the scale of an axis from values to
// points, and date bins and ticks. The port of ActionUIRendererShared/Sources/Chart/ChartScales.swift, after the Android
// library's ChartScales.kt.
//
// Steps are a power of ten times 1, 2, 2.5 or 5, and an automatic domain is widened to whole steps, as Swift Charts' are
// ("0, 500, 1,000, 1,500" for values up to 1,250).

import { calendar } from "./ChartCalendar.js";
import { powerOfTen, swiftMax, swiftMin, swiftRounded } from "./ChartMath.js";

// How many number ticks an axis aims for, unless an AxisMarks gives a desiredCount.
export const IDEAL_TICKS = 4;
// The most marks a stride or a list of values may ask for (ChartAxisStrideLimit).
export const MAX_STRIDE_MARKS = 1000;

const wholeNumbers = (count) => Array.from({ length: count }, (_, index) => index);

// The step of 1, 2, 2.5 or 5 times a power of ten that gives the count of ticks closest to `ideal`, the smaller step of
// two as close. 2.5 only when the step is a whole number. Each end is counted on its own: to the whole step past it when
// it is rounded (an automatic domain), and to the last one inside when not (an explicit one). This fits all axes measured
// on macOS 27; the size of the chart plays no part.
export function tickStep(lo, hi, { roundLower, roundUpper, ideal = IDEAL_TICKS }) {
    const span = hi - lo;
    if (!(span > 0 && Number.isFinite(span))) return 1;
    const target = Math.max(ideal, 1);
    let decade = Math.floor(Math.log10(span / target)) - 1;
    let best = span;
    let bestMiss = Infinity;
    // Five decades always hold one, unless the values are at the ends of a double's range.
    for (let count = 0; count < 5; count += 1, decade += 1) {
        const power = powerOfTen(decade);
        for (const factor of [1, 2, 2.5, 5]) {
            if (factor === 2.5 && power < 10) continue;
            const step = factor * power;
            const first = roundLower ? Math.floor(lo / step) : Math.ceil(lo / step);
            const last = roundUpper ? Math.ceil(hi / step) : Math.floor(hi / step);
            const miss = Math.abs(last - first + 1 - target);
            if (miss < bestMiss) {
                best = step;
                bestMiss = miss;
            }
        }
    }
    return best;
}

// `lo` to `hi` widened to whole steps, and the ticks over it: { lo, hi, step, ticks }. An end that is not rounded stays
// where it is, without the ticks past it.
export function widenedTicks(lo, hi, { ideal = IDEAL_TICKS, roundLower = true, roundUpper = true } = {}) {
    const top = hi > lo ? hi : lo + 1;
    const step = tickStep(lo, top, { roundLower, roundUpper, ideal });
    const start = Math.floor(lo / step) * step;
    const end = Math.ceil(top / step) * step;
    const intervals = swiftRounded((end - start) / step);
    // At the ends of a double's range whole steps do not exist: the values as they are.
    if (!(Number.isFinite(intervals) && intervals >= 1)) return { lo, hi: top, step, ticks: [lo, top] };
    const ticks = wholeNumbers(intervals + 1).map((index) => start + index * step)
        .filter((tick) => (roundLower || tick >= lo) && (roundUpper || tick <= top));
    return { lo: roundLower ? start : lo, hi: roundUpper ? end : top, step, ticks };
}

// The ticks of whole steps inside `lo` to `hi`, which stays as it is: { step, ticks }.
export function insideTicks(lo, hi, ideal = IDEAL_TICKS) {
    const step = tickStep(lo, hi, { roundLower: false, roundUpper: false, ideal });
    const ticks = multiples(step, lo, hi);
    return { step, ticks: ticks.length === 0 ? [lo, hi] : ticks };
}

// The multiples of `step` inside `lo` to `hi`; none where there are none, or more than an axis draws, which a stride from
// ActionUI JSON can ask for.
export function multiples(step, lo, hi) {
    const first = Math.ceil(lo / step);
    const intervals = Math.floor(hi / step) - first;
    if (!(Number.isFinite(intervals) && intervals >= 0 && intervals <= MAX_STRIDE_MARKS)) return [];
    return wholeNumbers(intervals + 1).map((index) => (first + index) * step);
}

// How many decimals write all of `values`, so ticks ActionUI JSON chose share theirs (measured on macOS 27: 0.5 and 1.25
// show 0.50 and 1.25, 1 and 2 show none, whatever the axis's own step).
export function fractionDigitsOfValues(values) {
    let digits = 0;
    for (const value of values) {
        if (!Number.isFinite(value)) continue;
        while (digits < 15) {
            const scaled = Math.abs(value) * powerOfTen(digits);
            if (Math.abs(scaled - swiftRounded(scaled)) <= scaled * 1e-9) break;
            digits += 1;
        }
    }
    return digits;
}

// How many decimals a step's labels take, so all of an axis's show the same: 1.0, 0.5, 0.
export function fractionDigitsOfStep(step) {
    if (!(step > 0 && Number.isFinite(step))) return 0;
    return Math.min(Math.max(0, Math.ceil(-Math.log10(step) - 1e-9)), 15);
}

// The powers of ten inside `lo` to `hi`, for a log scale.
export function powersOfTen(lo, hi) {
    if (!(lo > 0 && hi >= lo && Number.isFinite(hi))) return [];
    return powersBetween(Math.ceil(Math.log10(lo)), Math.floor(Math.log10(hi)));
}

const powersBetween = (first, last) => (first <= last ? wholeNumbers(last - first + 1).map((index) => powerOfTen(first + index)) : []);

// A symmetric log scale's domain and ticks, { lo, hi, ticks }: on each side of 0 the powers of ten from 10, or from the
// decade of the near end when all of `lo` to `hi` is on that side, out to the first at or past the far end; and 0 between
// two sides that have any. An automatic domain (`widening`) grows to its outer ticks; an explicit one stays, with the
// ticks inside it (measured on macOS 27: 0...2 ticks 10, -5...5 ticks -10, 0, 10, 2...3 ticks 1, 10, and 0...1 none).
export function symmetricLogTicks(lo, hi, widening) {
    // Distances from 0, `far` the larger.
    const powers = (near, far) => {
        if (!(far > 0 && Number.isFinite(far))) return [];
        return powersBetween(near > 0 ? swiftMax(Math.floor(Math.log10(near)), -323) : 1, swiftMin(Math.ceil(Math.log10(far)), 308));
    };
    const above = powers(lo, hi);
    const below = powers(-hi, -lo);
    const ticks = [...below.reverse().map((tick) => -tick), ...(above.length === 0 || below.length === 0 ? [] : [0]), ...above];
    if (!widening) return { lo, hi, ticks: ticks.filter((tick) => tick >= lo && tick <= hi) };
    return { lo: swiftMin(ticks[0] ?? lo, lo), hi: swiftMax(ticks.at(-1) ?? hi, hi), ticks };
}

// How an axis spaces its numbers: { kind: "linear" | "log" | "squareRoot" }, { kind: "power", exponent } or
// { kind: "symmetricLog", slope }, `log1p` of the distance from 0 with this slope there, signed.
export const LINEAR = Object.freeze({ kind: "linear" });

export function transformOf(scaleType) {
    switch (scaleType?.kind) {
        case "log": case "squareRoot": return { kind: scaleType.kind };
        case "power": return { kind: "power", exponent: scaleType.exponent };
        case "symmetricLog": return { kind: "symmetricLog", slope: scaleType.slopeAtZero ?? 1 };
        default: return LINEAR;
    }
}

function applyTransform(transform, number) {
    switch (transform.kind) {
        case "log": return Math.log10(number);
        case "squareRoot": return Math.sqrt(number);
        case "power": return number ** transform.exponent;
        case "symmetricLog": {
            const distance = Math.log1p(Math.abs(number) * transform.slope);
            return number < 0 ? -distance : distance;
        }
        default: return number;
    }
}

// The number applyTransform maps onto `value`: what a place on the axis stands for.
function invertTransform(transform, value) {
    switch (transform.kind) {
        case "log": return powerOfTen(value);
        case "squareRoot": return value * value;
        case "power":
            // applyTransform gives a negative only for a negative number and an odd whole exponent, whose root the power
            // function cannot take: take it of the distance from 0.
            if (transform.exponent === 0) return value;
            return value < 0 ? -((-value) ** (1 / transform.exponent)) : value ** (1 / transform.exponent);
        case "symmetricLog": {
            const distance = Math.expm1(Math.abs(value)) / (transform.slope === 0 ? 1 : transform.slope);
            return value < 0 ? -distance : distance;
        }
        default: return value;
    }
}

const FIELD_SKELETONS = {
    "year.defaultDigits": "y", "year.twoDigits": "yy",
    "quarter.oneDigit": "Q", "quarter.twoDigits": "QQ", "quarter.abbreviated": "QQQ", "quarter.wide": "QQQQ", "quarter.narrow": "QQQQQ",
    "month.defaultDigits": "M", "month.twoDigits": "MM", "month.abbreviated": "MMM", "month.wide": "MMMM", "month.narrow": "MMMMM",
    "day.defaultDigits": "d", "day.twoDigits": "dd",
    "weekday.abbreviated": "E", "weekday.wide": "EEEE", "weekday.narrow": "EEEEE", "weekday.short": "EEEEEE",
    "hour.defaultDigits": "j", "hour.twoDigits": "jj", "minute.defaultDigits": "m", "minute.twoDigits": "mm",
    "second.defaultDigits": "s", "second.twoDigits": "ss",
};
const DATE_STYLE_SKELETONS = { omitted: "", numeric: "yMd", abbreviated: "yMMMd", long: "yMMMMd", complete: "yMMMMEEEEd" };
const TIME_STYLE_SKELETONS = { omitted: "", shortened: "jm", standard: "jms", complete: "jmsz" };

// The skeleton (letters of Unicode's date fields, "MMMd") that asks for a date format, as Date.FormatStyle's fields and
// styles ask. With both styles omitted it is a numeric date and a short time (measured on macOS 27).
export function dateSkeleton(format) {
    if (format.kind === "fields") return format.fields.map((field) => FIELD_SKELETONS[field]).join("");
    return DATE_STYLE_SKELETONS[format.date] + TIME_STYLE_SKELETONS[format.time] || "yMdjm";
}

const UNIT_SECONDS = { year: 365 * 86400, month: 30 * 86400, weekOfYear: 7 * 86400, day: 86400, hour: 3600, minute: 60 };
const strideSeconds = ({ unit, count }) => (UNIT_SECONDS[unit] ?? 1) * count;

// How a date axis marks time, every `count` of `unit`: Swift Charts' strides, finest first, as measured on macOS 27 from
// 5 seconds to 30 years. None between them: 2 or 10 seconds, 2 or 4 hours, 3 days, 3 or 4 years would each have come
// closer to the ideal count in a span where it was not taken. Past 30 years (20, 50, 100) is not measured.
const AUTOMATIC_STRIDES = Object.entries({
    second: [1, 5, 15, 30], minute: [1, 5, 15, 30], hour: [1, 3, 6, 12], day: [1, 2], weekOfYear: [1, 2], month: [1, 2, 3, 6],
    year: [1, 2, 5, 10, 20, 50, 100],
}).flatMap(([unit, counts]) => counts.map((count) => ({ unit, count })));

const LONGEST_STRIDE = { unit: "year", count: 1000 };

// The bin a date falls in as [start, end], the end exclusive: the interval of `unit` holding it, or the date itself
// without a unit.
export function dateBin(date, unit) {
    if (!unit) return [date, date];
    return calendar().dateInterval(unit, date) ?? [date, date];
}

// The first stride that draws at most `count` ticks over the span.
export function dateStride(lo, hi, count) {
    return AUTOMATIC_STRIDES.find((stride) => (hi - lo) / strideSeconds(stride) <= Math.max(count, 1)) ?? LONGEST_STRIDE;
}

// An automatic date axis's stride: the one whose ticks inside `lo` to `hi` come closest to `ideal` in number, the finer
// of two as close. Measured on macOS 27, Swift Charts picks it from the span alone, whatever the plot's length, and
// counts the ticks that fall inside: Jan 3 to Feb 8 takes 2 weeks, where weeks would draw 6 ticks (Jan 4 to Feb 8), while
// Jan 4 at noon to Feb 14 takes weeks, 5 ticks from Jan 11.
//
// Of two as close, a stride of months whose ticks cross into another year gives way to one whose ticks do not, or to
// years: Mar 10, 2026 to Jan 5, 2027 takes 3 months (Jun, Sep, Dec) over 2 months (May to Jan 2027), where Jan 5 to Nov 1
// takes 2 months, 5 ticks against 3 in both; Feb 10, 2026 to Jan 5, 2029 takes years (2027 to 2029) over 6 months. Finer
// strides keep their ties across a year: Dec 1 to Feb 21 keeps 2 weeks over months.
//
// An AxisMarks's desiredCount is the ideal (2 over 133 days gives Mar, May; 8 gives every 2 weeks).
export function axisStride(lo, hi, ideal = IDEAL_TICKS) {
    let best = null;
    for (const stride of AUTOMATIC_STRIDES) {
        // A stride far finer than the span would make hundreds of ticks; it is never the closest.
        if (!((hi - lo) / strideSeconds(stride) <= Math.max(ideal, 1) * 8)) continue;
        const found = strideDates(lo, hi, stride);
        const distance = Math.abs(found.length - ideal);
        const crosses = stride.unit === "month" && crossesAYear(found);
        if (best) {
            if (distance > best.distance) continue;
            // As close as the finer one: taken only when the finer one is of months crossing a year, and it does not
            // cross one.
            if (distance === best.distance && (!best.crosses || crosses)) continue;
        }
        best = { stride, distance, crosses };
    }
    return best?.stride ?? LONGEST_STRIDE;
}

function crossesAYear(dates) {
    if (dates.length === 0) return false;
    const year = calendar().component("year", dates[0]);
    return dates.some((date) => calendar().component("year", date) !== year);
}

// The whole strides inside `lo` to `hi`.
export function strideDates(lo, hi, stride) {
    // A domain of one instant has none (measured on macOS 27), as one number has none.
    if (!(lo < hi)) return [];
    const dates = [];
    let [date] = dateBin(lo, stride.unit);
    // The bound only guards a stride the calendar cannot step: dateStride draws far fewer.
    while (date <= hi && dates.length < 1000) {
        if (date >= lo) dates.push(date);
        const next = calendar().dateByAdding(stride.unit, stride.count, date);
        if (next === null || !(next > date)) break;
        date = next;
    }
    return dates;
}

// An axis: what it covers and the points it maps that onto (`start` is where the low end goes). `kind` is "none",
// "bands" with `names` (a Map from each category to its place), "numbers" with `lo` and `hi`, or "dates" with `lo` and
// `hi`. Not changed once made: `with` gives a changed copy.
export class ChartAxisScale {
    constructor(fields = {}) {
        this.kind = "none";
        this.names = null;
        this.lo = 0;
        this.hi = 0;
        this.start = 0;
        this.end = 0;
        this.transform = LINEAR;
        Object.assign(this, fields);
    }

    with(fields) {
        return new ChartAxisScale({ ...this, ...fields });
    }

    get isBands() {
        return this.kind === "bands";
    }

    get bandWidth() {
        return this.isBands && this.names.size > 0 ? (this.end - this.start) / this.names.size : 0;
    }

    // Any number has the place the scale's math gives it, in or past the domain (measured on macOS 27, for all scale
    // types); one the math has no answer for (0 or less on a log scale, say) comes back not finite.
    placeOfNumber(number) {
        if (this.kind !== "numbers") return this.start;
        if (this.hi === this.lo) return (this.start + this.end) / 2;
        const low = applyTransform(this.transform, this.lo);
        return this.start + ((applyTransform(this.transform, number) - low) / (applyTransform(this.transform, this.hi) - low)) * (this.end - this.start);
    }

    placeOfDate(date) {
        if (this.kind !== "dates") return this.start;
        const span = this.hi - this.lo;
        return span === 0 ? (this.start + this.end) / 2 : this.start + ((date - this.lo) / span) * (this.end - this.start);
    }

    // Where a scalar goes: a band's center, or a date with a unit in the middle of its bin, as Swift Charts places it.
    // null for a value of another type than the axis's, or one with no place.
    place({ type, value }, unit = null) {
        if (this.isBands && type === "string") {
            const index = this.names.get(value);
            return index === undefined ? null : this.start + (index + 0.5) * this.bandWidth;
        }
        if (this.kind === "numbers" && (type === "number" || type === "integer")) {
            const place = this.placeOfNumber(value);
            return Number.isFinite(value) && Number.isFinite(place) ? place : null;
        }
        if (this.kind === "dates" && type === "date") {
            if (!unit) return this.placeOfDate(value);
            const [start, end] = dateBin(value, unit);
            return (this.placeOfDate(start) + this.placeOfDate(end)) / 2;
        }
        return null;
    }

    // The scalar at `place` on the axis, as a selection reads it: the band there (the nearest at either end), or the
    // number or instant the place stands for, of the axis's `type`; an integer axis gives the nearest whole number. null
    // for an axis with no values, or a place that stands for none.
    valueAt(place, type) {
        const share = (place - this.start) / (this.end - this.start);
        switch (this.kind) {
            case "bands": {
                const width = this.bandWidth;
                if (this.names.size === 0 || width === 0 || !Number.isFinite(place)) return null;
                const index = Math.min(Math.max(Math.floor((place - this.start) / width), 0), this.names.size - 1);
                for (const [name, at] of this.names) if (at === index) return { type: "string", value: name };
                return null;
            }
            case "numbers": {
                if (this.end === this.start) return null;
                const low = applyTransform(this.transform, this.lo);
                const high = applyTransform(this.transform, this.hi);
                const number = invertTransform(this.transform, low + share * (high - low));
                if (!Number.isFinite(number)) return null;
                if (type !== "integer") return { type: "number", value: number };
                const whole = swiftRounded(number) + 0; // -0 is 0
                return Math.abs(whole) < 9e15 ? { type: "integer", value: whole } : null;
            }
            case "dates": {
                if (this.end === this.start) return { type: "date", value: this.lo };
                const seconds = share * (this.hi - this.lo);
                return Number.isFinite(seconds) ? { type: "date", value: this.lo + seconds } : null;
            }
            default:
                return null;
        }
    }

    // The room a value's bin takes on the axis: a band, or a date bin; 0 where values have none.
    binWidth({ type, value }, unit = null) {
        if (this.isBands) return Math.abs(this.bandWidth);
        if (!unit || type !== "date") return 0;
        const [start, end] = dateBin(value, unit);
        return Math.abs(this.placeOfDate(end) - this.placeOfDate(start));
    }
}
