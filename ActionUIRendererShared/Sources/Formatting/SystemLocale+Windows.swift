// Sources/Formatting/SystemLocale+Windows.swift
/*
 The system's locale on Windows: the user's locale for formats (Settings, Time & language, Language &
 region, Regional format), which Windows keeps apart from the display language, as macOS formats by its
 Region. Windows has one such locale for dates, numbers and money alike. Its BCP 47 name ("en-US",
 "sr-Latn-RS") becomes ICU's form ("en_US", "sr_Latn_RS").

 The user can also change single fields of the regional format (Change formats; Additional settings in
 Control Panel): the first day of the week, the decimal and grouping symbols of numbers and of money. ICU
 sees only the locale's name, so these are read here, each only where it differs from the locale's own
 (GetLocaleInfoEx with and without LOCALE_NOUSEROVERRIDE), as macOS follows its own Region overrides.
*/

#if os(Windows)

import WinSDK

extension SystemLocale {
    /// The ICU locale for `category`: the user's locale for formats, the same for every category; nil
    /// when Windows does not say.
    static func icuLocale(for category: Category) -> String? {
        var buffer = [WCHAR](repeating: 0, count: Int(LOCALE_NAME_MAX_LENGTH))
        let count = buffer.withUnsafeMutableBufferPointer { GetUserDefaultLocaleName($0.baseAddress, Int32($0.count)) }
        // The count includes the terminating zero.
        guard count > 1 else { return nil }
        let name = String(decoding: buffer[..<Int(count - 1)], as: UTF16.self)
        return icuLocale(fromBCP47: name)
    }

    /// ICU's name for a BCP 47 locale name: "en-US" is "en_US"; nil for an empty name.
    static func icuLocale(fromBCP47 name: String) -> String? {
        name.isEmpty ? nil : name.replacing("-", with: "_")
    }

    /// The separators the user set in place of the locale's own for numbers, or for money (a currency);
    /// nil when the user changed neither.
    static func separatorOverrides(for category: Category) -> Separators? {
        let money = category == .money
        let separators = Separators(
            decimal: overriddenInfo(money ? LOCALE_SMONDECIMALSEP : LOCALE_SDECIMAL),
            grouping: overriddenInfo(money ? LOCALE_SMONTHOUSANDSEP : LOCALE_STHOUSAND))
        return separators.isEmpty ? nil : separators
    }

    /// The day the user set weeks to start on, 1 for Sunday as Calendar counts; nil when the user kept the
    /// locale's own.
    static func firstWeekdayOverride() -> Int? {
        overriddenInfo(LOCALE_IFIRSTDAYOFWEEK).flatMap(Int.init).flatMap(firstWeekday(fromWindowsDay:))
    }

    /// Calendar's day (1 Sunday ... 7 Saturday) for Windows' LOCALE_IFIRSTDAYOFWEEK (0 Monday ... 6
    /// Sunday); nil out of that range.
    static func firstWeekday(fromWindowsDay day: Int) -> Int? {
        guard (0...6).contains(day) else { return nil }
        return (day + 1) % 7 + 1
    }

    /// The user's value of `type`, when it differs from the locale's own; nil otherwise or when Windows
    /// does not say.
    private static func overriddenInfo<T: BinaryInteger>(_ type: T) -> String? {
        let field = LCTYPE(truncatingIfNeeded: type)
        guard let user = localeInfo(field), let own = localeInfo(field | LCTYPE(truncatingIfNeeded: LOCALE_NOUSEROVERRIDE)),
              user != own else { return nil }
        return user
    }

    /// GetLocaleInfoEx of the user's locale (LOCALE_NAME_USER_DEFAULT); nil when it fails or is empty.
    private static func localeInfo(_ type: LCTYPE) -> String? {
        var buffer = [WCHAR](repeating: 0, count: 80)
        let count = buffer.withUnsafeMutableBufferPointer { GetLocaleInfoEx(nil, type, $0.baseAddress, Int32($0.count)) }
        // The count includes the terminating zero.
        guard count > 1 else { return nil }
        return String(decoding: buffer[..<Int(count - 1)], as: UTF16.self)
    }
}

#endif
