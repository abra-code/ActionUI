// Tests/Formatting/SystemLocaleWindowsTests.swift
/*
 Tests for Windows' locale settings: a BCP 47 name (what GetUserDefaultLocaleName gives) becomes ICU's
 form, and an empty one names none; Windows' first day of the week becomes Calendar's; and the user's
 overrides of single fields are read without failing.
*/

#if os(Windows)

import XCTest
@testable import ActionUI

@MainActor
final class SystemLocaleWindowsTests: XCTestCase {
    func testABCP47NameBecomesICUs() {
        XCTAssertEqual(SystemLocale.icuLocale(fromBCP47: "en-US"), "en_US")
        XCTAssertEqual(SystemLocale.icuLocale(fromBCP47: "sr-Latn-RS"), "sr_Latn_RS")
        XCTAssertEqual(SystemLocale.icuLocale(fromBCP47: "de"), "de")
    }

    func testAnEmptyNameNamesNone() {
        XCTAssertNil(SystemLocale.icuLocale(fromBCP47: ""))
    }

    func testWindowsFirstDayBecomesCalendars() {
        // LOCALE_IFIRSTDAYOFWEEK counts from Monday (0) to Sunday (6); Calendar from Sunday (1).
        XCTAssertEqual(SystemLocale.firstWeekday(fromWindowsDay: 0), 2, "Monday")
        XCTAssertEqual(SystemLocale.firstWeekday(fromWindowsDay: 5), 7, "Saturday")
        XCTAssertEqual(SystemLocale.firstWeekday(fromWindowsDay: 6), 1, "Sunday")
        XCTAssertNil(SystemLocale.firstWeekday(fromWindowsDay: 7))
    }

    func testTheUsersOverridesAreReadWithoutFailing() {
        // What the machine's settings hold is not known here: each is nil or a value, never empty.
        for category in [SystemLocale.Category.numbers, .money] {
            if let separators = SystemLocale.separatorOverrides(for: category) {
                XCTAssertFalse(separators.isEmpty)
            }
        }
        if let day = SystemLocale.firstWeekdayOverride() {
            XCTAssertTrue((1...7).contains(day))
        }
    }

    func testTheUsersLocaleIsNamed() {
        XCTAssertNotNil(SystemLocale.icuLocale(for: .time))
    }
}

#endif
