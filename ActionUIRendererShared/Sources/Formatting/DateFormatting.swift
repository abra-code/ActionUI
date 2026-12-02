// Sources/Formatting/DateFormatting.swift
/*
 Dates as the user's locale writes them, for a DatePicker's label and a chart's axis: ICU's pattern
 for a CLDR skeleton (yMMMd: "Jul 16, 2024" in en_US, "16. Juli 2024" in de_DE; jm: a time;
 yMMMdjm: both), from the same Unicode locale data (CLDR) SwiftUI's FormatStyle uses on Apple, so
 the two agree except where their data versions differ.

 Without ICU (ICULibrary), the platform's own short date and time, from fallbackString, which each
 platform gives in a file of its own (Linux: GLib's, in the GTK renderer,
 ActionUIAdwaita/Sources/Formatting/DateFormatting+GLib.swift). An unknown time zone name is UTC on
 every path, as ICU takes it.

 With no time zone given, a date is written in the user's zone, the one LocalTime does its
 arithmetic in, so a label names the day and hour the date was built or binned in. Where full
 Foundation is linked (Apple) that is TimeZone.current's. With FoundationEssentials alone (the Linux
 and Windows renderers) TimeZone.current is GMT whatever the system's zone is, and the renderer gives
 LocalTime the system's offsets from the system's own zone data: there the formatter is given no
 zone, so it writes in the system's zone (ICU's default, and the fallback's), the same one.

 An ICU formatter is kept per locale, time zone and skeleton: a window asks for a few, often.
*/

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

@MainActor
enum DateFormatting {
    /// `date` as `locale` writes it in `timeZone`, in the form CLDR gives for `skeleton`. nil for
    /// the locale the system's settings give dates (SystemLocale: time) and for the user's zone,
    /// the zone of LocalTime's arithmetic (see the header); a time zone is an IANA name
    /// ("Europe/Warsaw").
    static func string(_ date: Date, skeleton: String, locale: String? = nil, timeZone: String? = nil) -> String {
        let timeZone = timeZone ?? (LocalTime.offset == nil ? TimeZone.current.identifier : nil)
        let key = Key(locale: locale ?? SystemLocale.icuLocale(for: .time), timeZone: timeZone, skeleton: skeleton)
        if let icu = ICULibrary.shared, let text = icuString(icu, date, key) {
            return text
        }
        return fallbackString(date, skeleton: skeleton, timeZone: timeZone)
    }

    /// The day a week starts on in `locale`, 1 for Sunday as Calendar counts; nil for the locale
    /// the system's settings give dates (SystemLocale: time), where the day the user set in place of
    /// the locale's comes first (Windows' regional format), as macOS follows its Region's. nil without
    /// ICU and without such a day.
    static func firstWeekday(locale: String? = nil) -> Int? {
        if locale == nil, let day = firstWeekdayOverrideForTesting ?? SystemLocale.firstWeekdayOverride() {
            return day
        }
        let name = locale ?? SystemLocale.icuLocale(for: .time)
        if let known = firstWeekdays[name] { return known }
        guard let icu = ICULibrary.shared else { return nil }
        var status = ICULibrary.noError
        let calendar = withOptionalCString(name) { icu.openCalendar(nil, 0, $0, ICULibrary.gregorianCalendar, &status) }
        defer { icu.closeCalendar(calendar) }
        guard calendar != nil, status <= ICULibrary.noError else {
            report("ucal_open", status, consequence: "weeks start on the calendar's default day")
            return nil
        }
        let day = Int(icu.calendarAttribute(calendar, ICULibrary.firstDayOfWeek))
        firstWeekdays[name] = day
        return day
    }

    private static var firstWeekdays: [String?: Int] = [:]
    /// The day tests set as the user's first weekday, in place of the system's override.
    static var firstWeekdayOverrideForTesting: Int?

    private struct Key: Hashable {
        var locale: String?
        var timeZone: String?
        var skeleton: String
    }

    /// ICU's UDateFormat for each key, kept for the life of the process.
    private static var formatters: [Key: OpaquePointer] = [:]
    /// Keys whose formatter ICU could not make: they go to fallbackString without asking ICU again.
    private static var failedKeys: Set<Key> = []
    private static var reportedFailure = false

    private static func icuString(_ icu: ICULibrary, _ date: Date, _ key: Key) -> String? {
        guard !failedKeys.contains(key) else { return nil }
        guard let formatter = formatters[key] ?? makeFormatter(icu, key) else {
            failedKeys.insert(key)
            return nil
        }
        formatters[key] = formatter
        // UDate: milliseconds since 1970.
        let milliseconds = date.timeIntervalSince1970 * 1000
        var capacity: Int32 = 64
        while true {
            var status = ICULibrary.noError
            var buffer = [UInt16](repeating: 0, count: Int(capacity))
            let length = icu.formatDate(formatter, milliseconds, &buffer, capacity, nil, &status)
            if length > capacity, capacity < 4096 {
                capacity = length + 1
                continue
            }
            guard status <= ICULibrary.noError, length >= 0, length <= capacity else {
                report("udat_format", status)
                return nil
            }
            return String(decoding: buffer.prefix(Int(length)), as: UTF16.self)
        }
    }

    /// A formatter for the key's locale and time zone with the locale's pattern for its skeleton.
    private static func makeFormatter(_ icu: ICULibrary, _ key: Key) -> OpaquePointer? {
        withOptionalCString(key.locale) { locale -> OpaquePointer? in
            var status = ICULibrary.noError
            guard let generator = icu.openPatternGenerator(locale, &status), status <= ICULibrary.noError else {
                report("udatpg_open", status)
                return nil
            }
            defer { icu.closePatternGenerator(generator) }
            let skeleton = Array(key.skeleton.utf16)
            var pattern = [UInt16](repeating: 0, count: 128)
            let patternLength = icu.bestPattern(generator, skeleton, Int32(skeleton.count), &pattern, Int32(pattern.count), &status)
            guard status <= ICULibrary.noError, patternLength > 0, patternLength <= pattern.count else {
                report("udatpg_getBestPattern", status)
                return nil
            }
            let zone = key.timeZone.map { Array($0.utf16) }
            let formatter = zone.withUnsafeBufferPointerIfPresent { zoneID in
                icu.openDateFormat(ICULibrary.patternStyle, ICULibrary.patternStyle, locale, zoneID?.baseAddress,
                                   Int32(zoneID?.count ?? 0), pattern, patternLength, &status)
            }
            guard let formatter, status <= ICULibrary.noError else {
                report("udat_open", status)
                return nil
            }
            return formatter
        }
    }

    /// Logs an ICU failure once (the call falls back to fallbackString).
    private static func report(_ function: String, _ status: ICULibrary.ErrorCode, consequence: String = "dates take the platform's own short form") {
        guard !reportedFailure else { return }
        reportedFailure = true
        ActionUIModel.shared.logger.log("ICU \(function) failed (status \(status)); \(consequence)", .warning)
    }

    private static func withOptionalCString<Result>(_ string: String?, _ body: (UnsafePointer<CChar>?) -> Result) -> Result {
        guard let string else { return body(nil) }
        return string.withCString(body)
    }
}

private extension Optional where Wrapped == [UInt16] {
    /// The array's buffer when there is one, else nil, for a C argument that may be NULL.
    func withUnsafeBufferPointerIfPresent<Result>(_ body: (UnsafeBufferPointer<UInt16>?) -> Result) -> Result {
        switch self {
        case .some(let array): return array.withUnsafeBufferPointer { body($0) }
        case .none: return body(nil)
        }
    }
}
