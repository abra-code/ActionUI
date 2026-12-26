// Add-ons/ActionUIChat/Tests/ChatDatesTests.swift
//
// Dates in a chat on Linux: in the user's time zone, and those of a program that has its own stay.

#if os(Linux)

import XCTest
import ChatView
import FoundationEssentials
import Glibc
@testable import ActionUIChatCore

@MainActor
final class ChatDatesTests: XCTestCase {
    private var zone: String?
    private var host: ChatDateHost?

    override func setUp() async throws {
        zone = getenv("TZ").map { String(cString: $0) }
        host = ChatDateHost.current
        setenv("TZ", "America/New_York", 1)
    }

    override func tearDown() async throws {
        if let zone {
            setenv("TZ", zone, 1)
        } else {
            unsetenv("TZ")
        }
        ChatDateHost.current = host
    }

    private let summer = Date(timeIntervalSince1970: 1_783_735_200)   // 2026-07-11 02:00 UTC
    private let winter = Date(timeIntervalSince1970: 1_767_232_800)   // 2026-01-01 02:00 UTC

    func testDatesAreInTheUsersZone() {
        let dates = ChatDateHost.gLib
        XCTAssertEqual(dates.secondsFromGMT(summer), -4 * 3600)
        XCTAssertEqual(dates.secondsFromGMT(winter), -5 * 3600)
        XCTAssertEqual(dates.text(summer, false, true), "22:00")
        // Compared with other dates, not with digits: a locale may write its own (fa_IR's %x is "%Oy/%Om/%Od").
        let day = dates.text(summer, true, false)
        let noonOnThe10th = Date(timeIntervalSince1970: 1_783_699_200)   // 2026-07-10 16:00 UTC, 12:00 in New York
        XCTAssertEqual(day, dates.text(noonOnThe10th, true, false), "the day before the one in UTC")
        XCTAssertNotEqual(day, dates.text(noonOnThe10th + 86_400, true, false))
        XCTAssertEqual(dates.text(summer, true, true), day + " 22:00")
    }

    func testADateGLibDoesNotHaveIsNoText() {
        for date in [Date(timeIntervalSince1970: 253_402_387_200), Date(timeIntervalSince1970: 1e15), Date(timeIntervalSince1970: .nan)] {
            XCTAssertEqual(ChatDateHost.gLib.text(date, true, true), "")
            XCTAssertEqual(ChatDateHost.gLib.secondsFromGMT(date), 0)
        }
    }

    func testTheElementBringsThemUnlessTheProgramHasItsOwn() {
        ChatDateHost.current = nil
        ActionUIChatCore.register()
        XCTAssertEqual(ChatDateHost.current?.text(summer, false, true), "22:00")
        ChatDateHost.current = ChatDateHost(text: { _, _, _ in "own" }, secondsFromGMT: { _ in 0 })
        ActionUIChatCore.register()
        XCTAssertEqual(ChatDateHost.current?.text(summer, false, true), "own")
    }
}

#endif
