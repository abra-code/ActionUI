// Tests/Chart/ChartParityTests.swift
/*
 The Swift side of the ChartParity corpus (ChartParity/README.md at the repository root): each
 fixture's chart is parsed, resolved and laid out with the fixed text metrics the README defines,
 in GMT with weeks starting on Sunday, and the result is checked against ChartParity/expected.
 With ACTIONUI_CHART_RECORD=1 in the environment it writes the expected files instead. Android's
 Kotlin port runs the same fixtures and checks against the same files.
*/

import Foundation
import XCTest
@testable import ActionUI

/// The README's fixed text metrics: no fonts and no locale, so every port gets the same numbers.
enum ChartParityMetrics {
    static let characterWidth = 6.0
    static let lineHeight = 13.0

    /// `value` with `decimals` decimals, rounded half away from zero, no grouping, "-" before a
    /// negative that does not round to zero. The rounding is of the size times 10^decimals in Double
    /// arithmetic. A value of size 1e15 or more, or one that scales to 1e18 or more (past what an
    /// Int64 holds with room), is written "big".
    static func fixed(_ value: Double, _ decimals: Int) -> String {
        let places = max(0, min(decimals, 6))
        guard value.isFinite, abs(value) < 1e15 else { return "big" }
        var scale = 1.0
        for _ in 0..<places { scale *= 10 }
        let units = (abs(value) * scale).rounded(.toNearestOrAwayFromZero)
        guard units < 1e18 else { return "big" }
        var digits = String(Int64(units))
        if places > 0 {
            if digits.count <= places { digits = String(repeating: "0", count: places - digits.count + 1) + digits }
            digits.insert(".", at: digits.index(digits.endIndex, offsetBy: -places))
        }
        return (value < 0 && units != 0 ? "-" : "") + digits
    }

    static func formatted(_ value: Double, _ format: NumberFormatSpec) -> String {
        switch format {
        case .integer:
            return fixed(value, 0)
        case let .decimal(minimum, maximum):
            return fixed(value, maximum ?? minimum ?? 2)
        case let .percent(minimum, maximum):
            return fixed(value * 100, maximum ?? minimum ?? 0) + "%"
        case let .currency(code, minimum, maximum):
            return code + " " + fixed(value, maximum ?? minimum ?? 2)
        }
    }

    /// The date in GMT as "yyyy-MM-dd HH:mm:ss" (the year padded to 4 digits, a fraction of a second
    /// dropped, as Foundation does), then "|" and the skeleton the layout asked for.
    static func date(_ date: Date, _ skeleton: String) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func padded(_ number: Int?, _ width: Int) -> String {
            let text = String(number ?? 0)
            return text.count < width ? String(repeating: "0", count: width - text.count) + text : text
        }
        func two(_ number: Int?) -> String { padded(number, 2) }
        return "\(padded(parts.year, 4))-\(two(parts.month))-\(two(parts.day)) \(two(parts.hour)):\(two(parts.minute)):\(two(parts.second))|\(skeleton)"
    }

    static var metrics: ChartTextMetrics {
        ChartTextMetrics(
        size: { ChartSize(width: Double($0.unicodeScalars.count) * characterWidth, height: lineHeight) },
        number: { fixed($0, $1) },
        formatted: { formatted($0, $1) },
        date: { date($0, $1) })
    }
}

private final class ChartParityLog: ActionUILogger, @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    func log(_ message: String, _ level: LoggerLevel) {
        lock.lock()
        defer { lock.unlock() }
        lines.append(message)
    }

    var messages: [String] {
        lock.lock()
        defer { lock.unlock() }
        return lines
    }
}

final class ChartParityTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("ChartParity")
    private static let tolerance = 0.001

    private var savedOffset: (@Sendable (Date) -> Int)?
    private var savedCalendar: LocalCalendar?

    override func setUp() {
        super.setUp()
        savedOffset = LocalTime.offset
        savedCalendar = ChartDates.calendar
        LocalTime.offset = { _ in 0 }
        var calendar = LocalTime.calendar
        calendar.firstWeekday = 1
        ChartDates.calendar = calendar
    }

    override func tearDown() {
        LocalTime.offset = savedOffset
        if let savedCalendar { ChartDates.calendar = savedCalendar }
        super.tearDown()
    }

    /// The expected file's text for a fixture.
    @MainActor
    static func laidOut(_ fixture: [String: Any]) throws -> String {
        let log = ChartParityLog()
        let description = fixture["chart"] as? [String: Any] ?? [:]
        let (cleaned, spec) = ChartDescription.parse(description, logger: log)
        let rows = ChartDescription.rowStrings(cleaned["data"] as? [Any] ?? [])
        let selection = ChartSelection.decode(fixture["selection"] as? String, spec: spec.selection)
        let marks = ChartMarkResolver.resolve(spec, rows: rows, selection: selection)
        let scroll = fixture["scroll"] as? [String: Any] ?? [:]
        let width = JSONNumber.plain(fixture["width"] as Any) ?? 300
        let height = JSONNumber.plain(fixture["height"] as Any) ?? 200
        let (primitives, geometry) = ChartLayout.laidOut(spec, marks: marks, width: width, height: height, metrics: ChartParityMetrics.metrics,
                                                         scroll: (JSONNumber.plain(scroll["x"] as Any), JSONNumber.plain(scroll["y"] as Any)),
                                                         defaults: fixture["defaults"] as? String == "iOS" ? .iOS : .macOS)
        guard let cleanedJSON = JSONValue(any: cleaned) else { throw ChartParityError("the cleaned description is not JSON") }
        return try ChartParityEncoding.text(cleaned: cleanedJSON, warnings: log.messages.sorted(),
                                            geometry: ChartParityEncoding.geometry(geometry),
                                            primitives: primitives.map(ChartParityEncoding.primitive))
    }

    @MainActor
    func testEveryFixtureLaysOutAsRecorded() throws {
        let fixtures = Self.root.appendingPathComponent("fixtures"), expected = Self.root.appendingPathComponent("expected")
        let names = try FileManager.default.contentsOfDirectory(atPath: fixtures.path).filter { $0.hasSuffix(".json") }.sorted()
        XCTAssertFalse(names.isEmpty, "no fixtures in \(fixtures.path)")
        let recording = ProcessInfo.processInfo.environment["ACTIONUI_CHART_RECORD"] == "1"
        if recording {
            try FileManager.default.createDirectory(at: expected, withIntermediateDirectories: true)
        }
        for name in names {
            let data = try Data(contentsOf: fixtures.appendingPathComponent(name))
            guard let fixture = try JSONValue(parsing: data).anyValue as? [String: Any] else {
                XCTFail("\(name): a fixture is a JSON object")
                continue
            }
            let text = try Self.laidOut(fixture)
            let file = expected.appendingPathComponent(name)
            if recording {
                try Data(text.utf8).write(to: file)
                continue
            }
            guard let recorded = try? Data(contentsOf: file) else {
                XCTFail("\(name): no expected file; record with ACTIONUI_CHART_RECORD=1")
                continue
            }
            let differences = Self.differences(try JSONValue(parsing: recorded), try JSONValue(parsing: Data(text.utf8)), at: "")
            XCTAssertTrue(differences.isEmpty, "\(name): " + differences.prefix(5).joined(separator: "; "))
        }
    }

    /// Where `actual` differs from `expected`, numbers within the tolerance counting as equal.
    static func differences(_ expected: JSONValue, _ actual: JSONValue, at path: String) -> [String] {
        func number(_ value: JSONValue) -> Double? {
            switch value {
            case .int(let integer): return Double(integer)
            case .double(let double): return double
            default: return nil
            }
        }
        if let wanted = number(expected), let got = number(actual) {
            return abs(wanted - got) <= tolerance ? [] : ["\(path): \(wanted) expected, \(got) laid out"]
        }
        switch (expected, actual) {
        case let (.array(wanted), .array(got)):
            guard wanted.count == got.count else { return ["\(path): \(wanted.count) items expected, \(got.count) laid out"] }
            return zip(wanted, got).enumerated().flatMap { differences($0.element.0, $0.element.1, at: "\(path)[\($0.offset)]") }
        case let (.object(wanted), .object(got)):
            guard Set(wanted.keys) == Set(got.keys) else { return ["\(path): keys \(wanted.keys.sorted()) expected, \(got.keys.sorted()) laid out"] }
            return wanted.keys.sorted().flatMap { differences(wanted[$0]!, got[$0]!, at: "\(path).\($0)") }
        default:
            return expected == actual ? [] : ["\(path): \(expected) expected, \(actual) laid out"]
        }
    }

    func testTheFixedMetricsRoundAndPadAsTheReadmeSays() {
        XCTAssertEqual(ChartParityMetrics.fixed(2.5, 0), "3")
        XCTAssertEqual(ChartParityMetrics.fixed(-2.5, 0), "-3")
        XCTAssertEqual(ChartParityMetrics.fixed(0.05, 2), "0.05")
        XCTAssertEqual(ChartParityMetrics.fixed(-0.0001, 2), "0.00")
        XCTAssertEqual(ChartParityMetrics.fixed(1250, 1), "1250.0")
        XCTAssertEqual(ChartParityMetrics.formatted(0.25, .percent(minFraction: nil, maxFraction: nil)), "25%")
        XCTAssertEqual(ChartParityMetrics.fixed(1.005, 2), "1.00")
        XCTAssertEqual(ChartParityMetrics.fixed(2e13, 6), "big")
        XCTAssertEqual(ChartParityMetrics.date(Date(timeIntervalSince1970: 0), "MMMd"), "1970-01-01 00:00:00|MMMd")
        XCTAssertEqual(ChartParityMetrics.date(Date(timeIntervalSinceReferenceDate: 59.75), "j"), "2001-01-01 00:00:59|j")
        XCTAssertEqual(ChartParityMetrics.date(Date(timeIntervalSince1970: -0.5), "j"), "1969-12-31 23:59:59|j")
    }
}

struct ChartParityError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
