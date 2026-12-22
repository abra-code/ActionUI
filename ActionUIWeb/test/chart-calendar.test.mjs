// Tests for the calendar a chart reads its dates in (Helpers/Chart/ChartCalendar.js), in zones with daylight saving time.

import { test, afterEach } from "node:test";
import assert from "node:assert/strict";
import * as calendarModule from "../src/Helpers/Chart/ChartCalendar.js";

const useZone = (zone, firstWeekday = 1) => {
    const calendar = new calendarModule.ChartCalendar(zone, firstWeekday);
    calendarModule.setCalendar(calendar);
    return calendar;
};
useZone("UTC");
afterEach(() => useZone("UTC"));

// The instant of an ISO 8601 text, as a chart keeps it.
const at = (text) => calendarModule.dateFromEpochSeconds(Date.parse(text) / 1000);

test("a day is a civil day of the calendar, before 1970 and past the end of JavaScript's Date", () => {
    for (const text of ["2024-02-29", "1969-12-31", "1600-03-01", "0001-01-01"]) {
        const [year, month, day] = text.split("-").map(Number);
        const number = calendarModule.dayNumber(year, month, day);
        assert.equal(number, Date.parse(`${text}T00:00:00Z`) / 86400000);
        assert.deepEqual(calendarModule.dayFromNumber(number), { year, month, day });
    }
    const calendar = useZone("UTC");
    const far = calendar.dateByAdding("year", 1000000, at("2024-02-29T10:00:00Z"));
    assert.deepEqual({ ...calendar.dateComponents(far) }, { year: 1002024, month: 2, day: 29, hour: 10, minute: 0, second: 0, nanosecond: 0, weekday: calendar.dateComponents(far).weekday });
    assert.equal(calendar.dateByAdding("year", 2000000000, 0), null);
});

test("a wall-clock time that is missing moves forward, and one that is there twice is the first", () => {
    const calendar = useZone("America/New_York");
    // Clocks went from 2:00 to 3:00 on 2026-03-08, and from 2:00 back to 1:00 on 2026-11-01.
    assert.equal(calendarModule.parseDate("2026-03-08T02:30"), at("2026-03-08T07:30:00Z"));
    assert.equal(calendarModule.formatDateTime(at("2026-03-08T07:30:00Z")), "2026-03-08T03:30:00");
    assert.equal(calendarModule.parseDate("2026-11-01T01:30"), at("2026-11-01T05:30:00Z"));
    // Hours are elapsed time, so the repeated hour is two bins; days are 23 or 25 hours long.
    assert.deepEqual(calendar.dateInterval("hour", at("2026-11-01T05:30:00Z")), [at("2026-11-01T05:00:00Z"), at("2026-11-01T06:00:00Z")]);
    assert.deepEqual(calendar.dateInterval("hour", at("2026-11-01T06:30:00Z")), [at("2026-11-01T06:00:00Z"), at("2026-11-01T07:00:00Z")]);
    assert.deepEqual(calendar.dateInterval("day", at("2026-03-08T12:00:00Z")), [at("2026-03-08T05:00:00Z"), at("2026-03-09T04:00:00Z")]);
    assert.equal(calendar.dateByAdding("day", 1, at("2026-03-07T15:00:00Z")), at("2026-03-08T14:00:00Z"));
    // A half-hour offset, east of Greenwich.
    useZone("Asia/Kolkata");
    assert.equal(calendarModule.parseDate("2026-06-01T00:00"), at("2026-05-31T18:30:00Z"));
});

test("an offset that changes off a quarter of an hour is read to the second", () => {
    // Liberia left GMT-0:44:30 at 00:44:30 GMT on 1972-01-07. The quarter before it is read first, so the change falls in a
    // quarter already seen.
    const calendar = useZone("Africa/Monrovia");
    const parts = (text) => {
        const { year, month, day, hour, minute, second } = calendar.dateComponents(at(text));
        return [year, month, day, hour, minute, second];
    };
    assert.deepEqual(parts("1972-01-07T00:30:00Z"), [1972, 1, 6, 23, 45, 30]);
    assert.deepEqual(parts("1972-01-07T00:44:29Z"), [1972, 1, 6, 23, 59, 59]);
    assert.deepEqual(parts("1972-01-07T00:44:45Z"), [1972, 1, 7, 0, 44, 45]);
    assert.equal(calendar.offsetAt(Date.parse("1972-01-07T00:44:30Z") / 1000), 0);
});

test("intervals follow the calendar and the first day of the week", () => {
    const wednesday = at("2026-12-23T15:20:30Z");
    const sunday = useZone("UTC", 1);
    assert.deepEqual(sunday.dateInterval("weekOfYear", wednesday), [at("2026-12-20T00:00:00Z"), at("2026-12-27T00:00:00Z")]);
    const monday = useZone("UTC", 2);
    assert.deepEqual(monday.dateInterval("weekOfYear", wednesday), [at("2026-12-21T00:00:00Z"), at("2026-12-28T00:00:00Z")]);
    assert.deepEqual(monday.dateInterval("month", wednesday), [at("2026-12-01T00:00:00Z"), at("2027-01-01T00:00:00Z")]);
    assert.deepEqual(monday.dateInterval("quarter", wednesday), [at("2026-10-01T00:00:00Z"), at("2027-01-01T00:00:00Z")]);
    assert.deepEqual(monday.dateInterval("year", wednesday), [at("2026-01-01T00:00:00Z"), at("2027-01-01T00:00:00Z")]);
    assert.equal(monday.dateByAdding("month", 1, at("2026-01-31T00:00:00Z")), at("2026-02-28T00:00:00Z"));
    assert.equal(monday.dateByAdding("month", -11, at("2026-01-31T00:00:00Z")), at("2025-02-28T00:00:00Z"));
});

test("dates are read by DateHelper's rules", () => {
    const { parseDate } = calendarModule;
    assert.equal(parseDate(" 2026-07-16 "), at("2026-07-16T12:00:00Z"));
    assert.equal(parseDate("2026-07-16 and more"), at("2026-07-16T12:00:00Z"));
    assert.equal(parseDate("2026-07-16T14:30:00.25+0230"), at("2026-07-16T12:00:00.250Z"));
    assert.equal(parseDate("2026-07-16T14:30-02"), at("2026-07-16T16:30:00Z"));
    for (const text of ["2026-02-30", "2026-07-16T24:00", "2026-07-16T14", "2026-07-16T14:30+2", "2026-07-16T14:30:00.", "25:00", "noon", ""]) {
        assert.equal(parseDate(text), null, `"${text}"`);
    }
    const parts = calendarModule.calendar().dateComponents(parseDate("14:30"));
    assert.deepEqual([parts.hour, parts.minute, parts.second], [14, 30, 0]);
});
