// Calendar.js - the month calendar of a graphical DatePicker (Views/DatePicker.js).
//
// One DOM serves both size classes; theme.css draws it as macOS 27 does on a desktop and as iOS 27.2 does on a phone:
//   desktop: "Jan 2000" with back, today and forward buttons, two-letter weekday names over a separator, six rows of
//            days with the days of the months around it in gray, the selected day in a gray box;
//   phone:   "January 2000" with back and forward arrows, uppercase weekday names, the days of the month alone, the
//            selected day in a filled circle and today in the accent color.
// The calendar works in whole days ({ y, mo, d }, mo from 1); the DatePicker keeps the time of day.
// Keys: the arrows move the focus a day or a week (into the next or previous month too), Home and End to the start and
// end of the week, Page Up and Page Down a month; Enter or Space picks the focused day (the day is a button).

import { setOwnDisabled } from "../Common/ModifierResolver.js";
import { setTabStop } from "./AccessibilityModifier.js";

const MONTHS_SHOWN_ROWS = 6;

function language() {
    return (typeof navigator !== "undefined" && navigator.language) || "en-US";
}

// The first day of the week for the language (0 Sunday ... 6 Saturday), Sunday when the engine cannot tell.
export function firstWeekday(lang) {
    try {
        const locale = new Intl.Locale(lang);
        const info = typeof locale.getWeekInfo === "function" ? locale.getWeekInfo() : locale.weekInfo;
        if (info && Number.isInteger(info.firstDay)) return info.firstDay % 7;
    } catch {
        /* Sunday */
    }
    return 0;
}

// The weekday names from the first day of the week: { long, short }, short the first two letters ("Su") when they
// tell the days apart, else the narrow name (Arabic and Hebrew short names share their first two letters).
function weekdayLabels(lang, firstDay) {
    const format = (weekday) => new Intl.DateTimeFormat(lang, { weekday, timeZone: "UTC" });
    // 2000-01-02 was a Sunday.
    const dates = Array.from({ length: 7 }, (_, i) => new Date(Date.UTC(2000, 0, 2 + ((firstDay + i) % 7))));
    const long = dates.map((date) => format("short").format(date));
    let short = long.map((name) => name.slice(0, 2));
    if (new Set(short).size < 7) short = dates.map((date) => format("narrow").format(date));
    return long.map((name, i) => ({ long: name, short: short[i] }));
}

// The month titles, in the Gregorian calendar the days are laid out in (a language whose default calendar is another,
// Persian say, would name another month).
function monthTitles(lang) {
    const format = (month) => new Intl.DateTimeFormat(lang, { month, year: "numeric", timeZone: "UTC", calendar: "gregory" });
    return { long: format("long"), short: format("short") };
}

// Days are counted in UTC so that no daylight saving change moves one.
const dayNumber = (y, mo, d) => Math.floor(Date.UTC(y, mo - 1, d) / 86400000);
function fromDayNumber(n) {
    const date = new Date(n * 86400000);
    return { y: date.getUTCFullYear(), mo: date.getUTCMonth() + 1, d: date.getUTCDate() };
}
function today() {
    const now = new Date();
    return { y: now.getFullYear(), mo: now.getMonth() + 1, d: now.getDate() };
}

// Builds the calendar. `selected` is { y, mo, d } (or null); `min` and `max` are { y, mo, d } or null; `onPick` gets
// the picked { y, mo, d }. Returns { root, show(selected) }: show selects the day and shows its month, silently.
export function buildCalendar({ selected, min, max, title, onPick }) {
    const lang = language();
    const firstDay = firstWeekday(lang);
    const minDay = min ? dayNumber(min.y, min.mo, min.d) : -Infinity;
    const maxDay = max ? dayNumber(max.y, max.mo, max.d) : Infinity;
    const { long: longTitle, short: shortTitle } = monthTitles(lang);
    const fullDate = new Intl.DateTimeFormat(lang, { dateStyle: "full", timeZone: "UTC" });

    let selectedDay = selected ? dayNumber(selected.y, selected.mo, selected.d) : null;
    let view = selected ? { y: selected.y, mo: selected.mo } : (({ y, mo }) => ({ y, mo }))(today());

    const root = document.createElement("div");
    root.className = "aui-calendar";
    root.setAttribute("role", "group");
    if (title) root.setAttribute("aria-label", title);

    const header = document.createElement("div");
    header.className = "aui-calendar-header";
    const heading = document.createElement("span");
    heading.className = "aui-calendar-title";
    heading.setAttribute("aria-live", "polite");
    const headingLong = document.createElement("span");
    headingLong.className = "aui-calendar-title-long";
    const headingShort = document.createElement("span");
    headingShort.className = "aui-calendar-title-short";
    heading.append(headingLong, headingShort);
    const navigation = document.createElement("span");
    navigation.className = "aui-calendar-navigation";
    const navButton = (name, label) => {
        const button = document.createElement("button");
        button.type = "button";
        button.className = `aui-calendar-${name}`;
        button.setAttribute("aria-label", label);
        navigation.appendChild(button);
        return button;
    };
    const previous = navButton("previous", "Previous Month");
    const todayButton = navButton("today", "Today");
    const next = navButton("next", "Next Month");
    header.append(heading, navigation);

    const weekdays = document.createElement("div");
    weekdays.className = "aui-calendar-weekdays";
    weekdays.setAttribute("aria-hidden", "true");
    for (const name of weekdayLabels(lang, firstDay)) {
        const cell = document.createElement("span");
        const long = document.createElement("span");
        long.className = "aui-calendar-weekday-long";
        long.textContent = name.long;
        const short = document.createElement("span");
        short.className = "aui-calendar-weekday-short";
        short.textContent = name.short;
        cell.append(long, short);
        weekdays.appendChild(cell);
    }

    const days = document.createElement("div");
    days.className = "aui-calendar-days";
    const buttons = [];
    for (let i = 0; i < MONTHS_SHOWN_ROWS * 7; i++) {
        const button = document.createElement("button");
        button.type = "button";
        button.className = "aui-calendar-day";
        // A click on a focused day of the month around it shows that month in the same buttons: the focus follows the day.
        button.addEventListener("click", () => pick(button.auiDay, document.activeElement === button));
        days.appendChild(button);
        buttons.push(button);
    }
    root.append(header, weekdays, days);

    function pick(day, focused) {
        if (day < minDay || day > maxDay) return;
        selectedDay = day;
        const picked = fromDayNumber(day);
        view = { y: picked.y, mo: picked.mo };
        render();
        if (focused) focusDay(day);
        onPick?.(picked);
    }

    function shiftMonth(delta) {
        const index = view.y * 12 + (view.mo - 1) + delta;
        view = { y: Math.floor(index / 12), mo: (index % 12) + 1 };
    }

    // Shows the month of [day] and moves the focus to it (the keys, and a click on a focused day).
    function focusDay(day) {
        const target = fromDayNumber(day);
        if (target.y !== view.y || target.mo !== view.mo) {
            view = { y: target.y, mo: target.mo };
            render();
        }
        buttons.find((button) => button.auiDay === day && !button.classList.contains("aui-calendar-outside"))?.focus();
    }

    function render() {
        const start = dayNumber(view.y, view.mo, 1);
        const lead = (new Date(start * 86400000).getUTCDay() - firstDay + 7) % 7;
        const monthEnd = dayNumber(view.mo === 12 ? view.y + 1 : view.y, view.mo === 12 ? 1 : view.mo + 1, 1) - 1;
        const at = new Date(Date.UTC(view.y, view.mo - 1, 1));
        headingLong.textContent = longTitle.format(at);
        headingShort.textContent = shortTitle.format(at);
        // setOwnDisabled: a disabled DatePicker (or a view above it) keeps every button disabled.
        setOwnDisabled(previous, start - 1 < minDay);
        setOwnDisabled(next, monthEnd + 1 > maxDay);
        const now = today();
        const todayDay = dayNumber(now.y, now.mo, now.d);
        setOwnDisabled(todayButton, todayDay < minDay || todayDay > maxDay);
        // The day that takes the focus with Tab: the selected one in this month, else today, else the first, each only
        // when in the range (a disabled button takes no focus); none when the month is outside the range.
        const inMonth = (day) => day >= start && day <= monthEnd;
        const enabled = (day) => inMonth(day) && day >= minDay && day <= maxDay;
        const focusable = [selectedDay, todayDay, Math.max(start, minDay)].find(enabled);
        buttons.forEach((button, i) => {
            const day = start - lead + i;
            const date = fromDayNumber(day);
            button.auiDay = day;
            button.textContent = String(date.d);
            button.setAttribute("aria-label", fullDate.format(new Date(day * 86400000)));
            button.classList.toggle("aui-calendar-outside", !inMonth(day));
            button.classList.toggle("aui-calendar-selected", day === selectedDay);
            button.classList.toggle("aui-calendar-today", day === todayDay);
            button.setAttribute("aria-pressed", day === selectedDay ? "true" : "false");
            if (day === todayDay) button.setAttribute("aria-current", "date");
            else button.removeAttribute("aria-current");
            setOwnDisabled(button, day < minDay || day > maxDay);
            setTabStop(button, day === focusable ? 0 : -1);
        });
    }

    previous.addEventListener("click", () => { shiftMonth(-1); render(); });
    next.addEventListener("click", () => { shiftMonth(1); render(); });
    todayButton.addEventListener("click", () => {
        const now = today();
        view = { y: now.y, mo: now.mo };
        render();
    });
    days.addEventListener("keydown", (event) => {
        const day = event.target?.auiDay;
        if (typeof day !== "number") return;
        const date = fromDayNumber(day);
        const column = (new Date(day * 86400000).getUTCDay() - firstDay + 7) % 7;
        const rtl = typeof getComputedStyle === "function" && getComputedStyle(root).direction === "rtl";
        const steps = {
            ArrowLeft: rtl ? 1 : -1, ArrowRight: rtl ? -1 : 1, ArrowUp: -7, ArrowDown: 7,
            Home: -column, End: 6 - column,
        };
        let target;
        if (event.key in steps) target = day + steps[event.key];
        else if (event.key === "PageUp" || event.key === "PageDown") {
            const index = date.y * 12 + (date.mo - 1) + (event.key === "PageUp" ? -1 : 1);
            const y = Math.floor(index / 12);
            const mo = (index % 12) + 1;
            const last = fromDayNumber(dayNumber(mo === 12 ? y + 1 : y, mo === 12 ? 1 : mo + 1, 1) - 1).d;
            target = dayNumber(y, mo, Math.min(date.d, last));
        } else return;
        event.preventDefault?.();
        // The key is the calendar's own: a selectable List row around it would move its selection on an arrow too.
        event.stopPropagation?.();
        focusDay(Math.min(Math.max(target, minDay), maxDay));
    });

    render();
    return {
        root,
        show(day) {
            selectedDay = day ? dayNumber(day.y, day.mo, day.d) : null;
            if (day) view = { y: day.y, mo: day.mo };
            render();
        },
    };
}

export const __test__ = { firstWeekday, weekdayLabels, monthTitles, dayNumber, fromDayNumber };
