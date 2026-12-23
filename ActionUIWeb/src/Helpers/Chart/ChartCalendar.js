// ChartCalendar.js - calendar arithmetic for charts in the user's time zone, and the ISO 8601 dates of chart rows and
// descriptions: the port of Swift's LocalCalendar (Core/Helpers/LocalTime.swift) and of DateHelper's parsing and
// formatting (Core/Helpers/DateHelper.swift), after the Android library's ChartCalendar.kt.
//
// A date is a number here: seconds since 2001-01-01 00:00:00 GMT, the count Swift's Date keeps, so every date that
// becomes a number (a scroll window, a position) is the same number in every port.
//
// Hours and finer are elapsed time, as on Apple: an hour's bin is that hour around the date, so each of an hour seen
// twice (clocks going back) is its own bin. Days and coarser are wall-clock time in the zone, so a day around a change
// of offset is 23 or 25 hours long. A wall-clock time that is missing (clocks go forward) moves forward by the gap; one
// that is there twice is the first.
//
// Wall-clock times are counted as seconds from 1970-01-01 00:00 on the proleptic Gregorian calendar, in our own
// arithmetic: JavaScript's Date ends in the year 275760, and a stride may ask for more.

import { firstWeekday as localeFirstWeekday } from "../Calendar.js";
import { parseInteger, trimmed } from "./ChartJSON.js";
import { held } from "./ChartMath.js";

// Seconds from 1970-01-01 to 2001-01-01.
const REFERENCE_FROM_1970 = 978307200;
const DAY = 86400;

export const epochSeconds = (date) => date + REFERENCE_FROM_1970;
export const dateFromEpochSeconds = (epoch) => epoch - REFERENCE_FROM_1970;

// The last instant JavaScript's Date and Intl take, in seconds.
const LAST_DATE_SECOND = 8.64e12;
// The last year java.time and the Android port take; adding past it gives no date, as Calendar gives nil.
const LAST_YEAR = 999999999;

// Days from 1970-01-01 to a day of the proleptic Gregorian calendar, month from 1.
export function dayNumber(year, month, day) {
    const y = month <= 2 ? year - 1 : year;
    const era = Math.floor(y / 400);
    const yearOfEra = y - era * 400;
    const dayOfYear = Math.floor((153 * (month + (month > 2 ? -3 : 9)) + 2) / 5) + day - 1;
    const dayOfEra = yearOfEra * 365 + Math.floor(yearOfEra / 4) - Math.floor(yearOfEra / 100) + dayOfYear;
    return era * 146097 + dayOfEra - 719468;
}

// The { year, month, day } of a day number.
export function dayFromNumber(number) {
    const shifted = number + 719468;
    const era = Math.floor(shifted / 146097);
    const dayOfEra = shifted - era * 146097;
    const yearOfEra = Math.floor((dayOfEra - Math.floor(dayOfEra / 1460) + Math.floor(dayOfEra / 36524) - Math.floor(dayOfEra / 146096)) / 365);
    const dayOfYear = dayOfEra - (365 * yearOfEra + Math.floor(yearOfEra / 4) - Math.floor(yearOfEra / 100));
    const shiftedMonth = Math.floor((5 * dayOfYear + 2) / 153);
    const month = shiftedMonth < 10 ? shiftedMonth + 3 : shiftedMonth - 9;
    return {
        year: yearOfEra + era * 400 + (month <= 2 ? 1 : 0),
        month,
        day: dayOfYear - Math.floor((153 * shiftedMonth + 2) / 5) + 1,
    };
}

function daysInMonth(year, month) {
    if (month === 2) return year % 4 === 0 && (year % 100 !== 0 || year % 400 === 0) ? 29 : 28;
    return month === 4 || month === 6 || month === 9 || month === 11 ? 30 : 31;
}

export class ChartCalendar {
    #formatter = null;
    #offsets = new Map(); // quarter of an hour -> the zone's offset in it

    // `zone` is an IANA time zone name ("UTC", "America/New_York"); `firstWeekday` the day a week starts on, 1 for Sunday.
    constructor(zone, firstWeekday = 1) {
        this.zone = zone;
        this.firstWeekday = held(firstWeekday, 1, 7);
        if (zone !== "UTC") {
            this.#formatter = new Intl.DateTimeFormat("en-US", {
                timeZone: zone, calendar: "gregory", numberingSystem: "latn", hourCycle: "h23",
                era: "short", year: "numeric", month: "numeric", day: "numeric", hour: "numeric", minute: "numeric", second: "numeric",
            });
        }
    }

    // The zone's offset from GMT in seconds at an instant. Most zones change their offset on a quarter of an hour, so one
    // answer serves the quarter; a quarter with a change inside it (Antarctica/Casey's at 0:01, a local mean time's
    // seconds) is read by the second, which is where every change falls.
    offsetAt(epoch) {
        if (!this.#formatter || Number.isNaN(epoch)) return 0;
        const second = Math.floor(held(epoch, -LAST_DATE_SECOND, LAST_DATE_SECOND - 900));
        const quarter = Math.floor(second / 900);
        const known = this.#offsets.get(quarter);
        if (known !== undefined) return known ?? this.#offsetAtSecond(second);
        const offset = this.#offsetAtSecond(quarter * 900);
        const isUniform = this.#offsetAtSecond(quarter * 900 + 899) === offset;
        if (this.#offsets.size >= 10000) this.#offsets.clear();
        this.#offsets.set(quarter, isUniform ? offset : null);
        return isUniform ? offset : this.#offsetAtSecond(second);
    }

    #offsetAtSecond(second) {
        const parts = {};
        for (const part of this.#formatter.formatToParts(second * 1000)) parts[part.type] = part.value;
        const year = parts.era === "BC" || parts.era === "B" ? 1 - Number(parts.year) : Number(parts.year);
        const wall = dayNumber(year, Number(parts.month), Number(parts.day)) * DAY
            + Number(parts.hour) * 3600 + Number(parts.minute) * 60 + Number(parts.second);
        return wall - second;
    }

    // The wall-clock seconds an instant reads as in the zone.
    #wallClock(date) {
        const epoch = epochSeconds(date);
        return epoch + this.offsetAt(epoch);
    }

    // The instant whose wall-clock time in the zone reads as `wall`.
    dateFromWallClock(wall) {
        const before = this.offsetAt(wall - DAY);
        const after = this.offsetAt(wall + DAY);
        if (before === after || this.offsetAt(wall - before) === before) return dateFromEpochSeconds(wall - before);
        if (this.offsetAt(wall - after) === after) return dateFromEpochSeconds(wall - after);
        // Missing: the offset before the gap moves it forward by the gap.
        return dateFromEpochSeconds(wall - before);
    }

    // { year, month, day, hour, minute, second, nanosecond, weekday }, the weekday 1 for Sunday.
    dateComponents(date) {
        const epoch = epochSeconds(date);
        const whole = Math.floor(epoch);
        const nanosecond = held(Math.round((epoch - whole) * 1e9), 0, 999999999);
        const wall = whole + this.offsetAt(epoch);
        const dayCount = Math.floor(wall / DAY);
        const second = wall - dayCount * DAY;
        return {
            ...dayFromNumber(dayCount),
            hour: Math.floor(second / 3600), minute: Math.floor(second / 60) % 60, second: second % 60, nanosecond,
            weekday: (((dayCount + 4) % 7) + 7) % 7 + 1,
        };
    }

    component(unit, date) {
        const parts = this.dateComponents(date);
        switch (unit) {
            case "era": return 1;
            case "quarter": return Math.floor((parts.month - 1) / 3) + 1;
            case "weekOfYear": case "weekOfMonth": return 0;
            default: return parts[unit];
        }
    }

    // The instant of a wall-clock time in the zone, or null when there is no such day or time.
    date(year, month, day, hour = 0, minute = 0, second = 0, nanosecond = 0) {
        if (month < 1 || month > 12 || day < 1 || day > daysInMonth(year, month) || hour < 0 || hour > 23
            || minute < 0 || minute > 59 || second < 0 || second > 59) return null;
        return this.dateFromWallClock(dayNumber(year, month, day) * DAY + hour * 3600 + minute * 60 + second + nanosecond / 1e9);
    }

    startOfDay(date) {
        return this.dateFromWallClock(Math.floor(this.#wallClock(date) / DAY) * DAY);
    }

    // The interval of `unit` holding `date` as [start, end], end exclusive; null when there is none.
    dateInterval(unit, date) {
        const elapsed = { hour: 3600, minute: 60, second: 1 }[unit] ?? 0;
        if (elapsed > 0) {
            const wall = this.#wallClock(date);
            const start = date - (wall - Math.floor(wall / elapsed) * elapsed);
            return [start, start + elapsed];
        }
        const today = Math.floor(this.#wallClock(date) / DAY);
        const { year, month } = dayFromNumber(today);
        const firstOf = (monthsFromYear) => dayNumber(year + Math.floor(monthsFromYear / 12), (monthsFromYear % 12) + 1, 1);
        let first;
        let next;
        switch (unit) {
            case "day":
                [first, next] = [today, today + 1];
                break;
            case "weekOfYear": case "weekOfMonth": {
                const weekday = (((today + 4) % 7) + 7) % 7 + 1;
                first = today - ((weekday - this.firstWeekday + 7) % 7);
                next = first + 7;
                break;
            }
            case "month":
                [first, next] = [firstOf(month - 1), firstOf(month)];
                break;
            case "quarter": {
                const start = Math.floor((month - 1) / 3) * 3;
                [first, next] = [firstOf(start), firstOf(start + 3)];
                break;
            }
            case "year":
                [first, next] = [firstOf(0), firstOf(12)];
                break;
            default:
                return null;
        }
        const start = this.dateFromWallClock(first * DAY);
        const end = this.dateFromWallClock(next * DAY);
        return end >= start ? [start, end] : null;
    }

    // `date` moved by `value` of `unit`: hours and finer in elapsed time, days and coarser in wall-clock time. null when
    // there is no such date.
    dateByAdding(unit, value, date) {
        switch (unit) {
            case "hour": return date + value * 3600;
            case "minute": return date + value * 60;
            case "second": return date + value;
            case "nanosecond": return date + value / 1e9;
            default: break;
        }
        const wall = this.#wallClock(date);
        const today = Math.floor(wall / DAY);
        const time = wall - today * DAY;
        const months = { month: 1, quarter: 3, year: 12 }[unit];
        let moved;
        if (unit === "day") {
            moved = today + value;
        } else if (unit === "weekOfYear" || unit === "weekOfMonth") {
            moved = today + value * 7;
        } else if (months !== undefined) {
            const from = dayFromNumber(today);
            const index = from.year * 12 + from.month - 1 + value * months;
            const year = Math.floor(index / 12);
            const month = index - year * 12 + 1;
            moved = dayNumber(year, month, Math.min(from.day, daysInMonth(year, month)));
        } else {
            return null;
        }
        if (Math.abs(dayFromNumber(moved).year) > LAST_YEAR) return null;
        return this.dateFromWallClock(moved * DAY + time);
    }
}

let currentCalendar = null;

// The calendar charts use: the user's zone and the first day of the user's week, read once and again by
// refreshCalendar. Tests set a fixed one.
export function calendar() {
    if (!currentCalendar) refreshCalendar();
    return currentCalendar;
}

export function setCalendar(next) {
    currentCalendar = next;
}

// Reads the user's zone and week again (a computer moved to another zone); returns whether they changed.
export function refreshCalendar() {
    const zone = new Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC";
    const language = (typeof navigator !== "undefined" && navigator.language) || undefined;
    const firstWeekday = localeFirstWeekday(language ?? "en-US") + 1;
    if (currentCalendar && currentCalendar.zone === zone && currentCalendar.firstWeekday === firstWeekday) return false;
    currentCalendar = new ChartCalendar(zone, firstWeekday);
    return true;
}

const DAY_TEXT = /^([0-9]{4})-([0-9]{2})-([0-9]{2})/;
const INSTANT_TEXT = /^([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2})(?::([0-9]{2})(?:\.([0-9]{1,9}))?)?(?:([Zz])|([+-])([0-9]{2}):?([0-9]{2})?)?$/;

// DateHelper's ISO 8601 rules, in the calendar's zone; null when the text is no date:
// - "2024-07-16": a calendar day, at noon in the user's zone.
// - "2024-07-16T14:30:00Z", "...+02:00" (also "+02" and "+0200"; seconds and fractions optional): an instant.
// - "2024-07-16T14:30:00" or "...T14:30", no designator: wall-clock time in the user's zone.
// - "14:30" or "14:30:00": that wall-clock time today.
export function parseDate(raw) {
    const text = trimmed(raw);
    if (!text.includes("T")) {
        // The day style reads "yyyy-MM-dd" and ignores what follows it.
        const day = DAY_TEXT.exec(text);
        const noon = day && calendar().date(Number(day[1]), Number(day[2]), Number(day[3]), 12);
        return noon ?? parseLocalTime(text);
    }
    // "+02:" is no designator.
    const match = text.endsWith(":") ? null : INSTANT_TEXT.exec(text);
    if (!match) return null;
    const [year, month, day, hour, minute, second] = match.slice(1, 7).map((part) => Number(part ?? 0));
    if (month < 1 || month > 12 || day < 1 || day > daysInMonth(year, month) || hour > 23 || minute > 59 || second > 59) return null;
    const wall = dayNumber(year, month, day) * DAY + hour * 3600 + minute * 60 + second + Number(`0.${match[7] ?? 0}`);
    if (match[8]) return dateFromEpochSeconds(wall);
    if (match[9]) {
        const hours = Number(match[10]);
        const minutes = Number(match[11] ?? 0);
        if (hours > 23 || minutes > 59) return null;
        return dateFromEpochSeconds(wall - (match[9] === "-" ? -1 : 1) * (hours * 3600 + minutes * 60));
    }
    return calendar().dateFromWallClock(wall);
}

function parseLocalTime(text) {
    const parts = text.split(":");
    if (parts.length !== 2 && parts.length !== 3) return null;
    const [hour, minute, second] = [parts[0], parts[1], parts[2] ?? "0"].map(parseInteger);
    if (hour === null || minute === null || second === null) return null;
    const today = calendar().dateComponents(dateFromEpochSeconds(Date.now() / 1000));
    return calendar().date(today.year, today.month, today.day, hour, minute, second);
}

const padded = (number, width) => (number < 0 ? `-${String(-number).padStart(width - 1, "0")}` : String(number).padStart(width, "0"));

// "yyyy-MM-dd", the day in the user's zone.
export function formatDate(date) {
    const c = calendar().dateComponents(date);
    return `${padded(c.year, 4)}-${padded(c.month, 2)}-${padded(c.day, 2)}`;
}

// "yyyy-MM-ddTHH:mm:ss" in the user's zone.
export function formatDateTime(date) {
    const c = calendar().dateComponents(date);
    return `${formatDate(date)}T${padded(c.hour, 2)}:${padded(c.minute, 2)}:${padded(c.second, 2)}`;
}
