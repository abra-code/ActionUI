// Tests/Chart/ChartLayoutTests.swift
/*
 Tests for the chart geometry: ticks, marks read over rows, stacking, bands, orientation, the
 forms of bars, points and rules, and series colors. Text is a fake of 6 points per character and
 10 points of height, so every position is a number to check, and no display is needed.
*/

import XCTest
@testable import ActionUI

@MainActor
final class ChartLayoutTests: XCTestCase {
    private let metrics = ChartTextMetrics(
        size: { ChartSize(width: Double($0.count) * 6, height: 10) },
        number: { value, _ in abs(value) < 1e15 && value == value.rounded() ? String(Int(value)) : String(value) },
        formatted: { value, format in "\(format): \(value)" },
        date: { _, skeleton in skeleton })

    private let columns: [Any] = ["day", ["name": "high", "type": "number"], "team"]

    private func value(_ label: String, _ value: Any) -> [String: Any] { ["label": label, "value": value] }

    private func chart(_ marks: [[String: Any]], _ extra: [String: Any] = [:]) -> [String: Any] {
        var description: [String: Any] = ["columns": columns, "content": [["type": "ForEach", "content": marks]]]
        description.merge(extra) { $1 }
        return description
    }

    private var bar: [String: Any] { ["type": "BarMark", "x": value("Day", "$day"), "y": value("High", "$high")] }

    private func layout(_ description: [String: Any], rows: [[String]] = [], width: Double = 306, height: Double = 220) -> [ChartPrimitive] {
        let spec = ChartDescription.parse(description, logger: nil).spec
        return ChartLayout.primitives(spec, marks: ChartMarkResolver.resolve(spec, rows: rows), width: width, height: height, metrics: metrics)
    }

    private func rects(_ primitives: [ChartPrimitive]) -> [ChartRect] {
        primitives.compactMap { primitive in
            switch primitive {
            case .rect(let rect, _), .bar(let rect, _, _, _): return rect
            default: return nil
            }
        }
    }

    private func inks(_ primitives: [ChartPrimitive]) -> [ChartInk] {
        primitives.compactMap { primitive in
            switch primitive {
            case .rect(_, let ink), .bar(_, _, _, let ink): return ink
            default: return nil
            }
        }
    }

    private func texts(_ primitives: [ChartPrimitive]) -> [String] {
        primitives.compactMap { primitive in
            if case .text(let text, _, _, _) = primitive { return text } else { return nil }
        }
    }

    private func labelY(_ label: String, in primitives: [ChartPrimitive]) -> Double? {
        primitives.lazy.compactMap { primitive -> Double? in
            if case .text(label, let position, _, _) = primitive { return position.y } else { return nil }
        }.first
    }

    private func lines(_ primitives: [ChartPrimitive], ink wanted: ChartInk) -> [(from: ChartPoint, to: ChartPoint, stroke: ChartStroke)] {
        primitives.compactMap { primitive in
            if case .line(let from, let to, let ink, let stroke) = primitive, ink == wanted { return (from, to, stroke) }
            return nil
        }
    }

    private func symbols(_ primitives: [ChartPrimitive]) -> [(shape: ChartSymbol, side: Double, ink: ChartInk)] {
        primitives.compactMap { primitive in
            if case .symbol(let shape, _, let side, let ink) = primitive { return (shape, side, ink) } else { return nil }
        }
    }

    // A date column and a number, over one ForEach.
    private func dated(_ marks: [[String: Any]], _ extra: [String: Any] = [:]) -> [String: Any] {
        var description: [String: Any] = ["columns": [["name": "when", "type": "date"], ["name": "high", "type": "number"], "team"],
                                          "content": [["type": "ForEach", "content": marks]]]
        description.merge(extra) { $1 }
        return description
    }

    private func assertRect(_ rect: ChartRect?, x: Double, y: Double, width: Double, height: Double, file: StaticString = #filePath, line: UInt = #line) {
        guard let rect else { return XCTFail("no rect", file: file, line: line) }
        XCTAssertEqual(rect.x, x, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(rect.y, y, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(rect.width, width, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(rect.height, height, accuracy: 0.001, file: file, line: line)
    }

    // MARK: - Ticks

    func testAnAutomaticDomainsStepIsSwiftChartsForEveryMaximumMeasured() {
        let measured: [(Double, Double)] = [
            (0.1, 0.05), (0.25, 0.1), (0.75, 0.2), (0.9, 0.5), (1, 0.5), (2.5, 1), (3, 1), (4, 1), (5, 2), (6, 2), (7, 2), (8, 2), (9, 5), (10, 5),
            (12, 5), (16, 5), (25, 10), (30, 10), (40, 10), (50, 20), (60, 20), (75, 25), (80, 20), (90, 25), (95, 25), (100, 25), (200, 50),
            (250, 100), (1250, 500), (75_000, 25_000), (1_000_000, 250_000),
        ]
        for (maximum, step) in measured {
            XCTAssertEqual(ChartTicks.step(0, maximum, widening: true), step, accuracy: step * 1e-9, "up to \(maximum)")
        }
    }

    // Predicted from the rule first, then measured on macOS 27: all twelve held.
    func testTheRuleHoldsForMaximumsItWasNotFoundFrom() {
        let measured: [(Double, Double)] = [(3, 1), (12, 5), (15, 5), (20, 5), (35, 10), (45, 20), (70, 25), (90, 25), (150, 50), (300, 100), (600, 200), (700, 250)]
        for (maximum, step) in measured {
            XCTAssertEqual(ChartTicks.step(0, maximum, widening: true), step, "up to \(maximum)")
        }
    }

    func testAnExactDomainsStepCountsOnlyTheTicksInsideIt() {
        let measured: [(Double, Double, Double)] = [
            (0, 9, 2), (0, 7, 2), (0, 10, 5), (0, 1, 0.5), (0, 100, 25), (0, 1000, 250), (3, 47, 10), (15, 37, 5), (100, 160, 20), (4, 100, 25),
            (5, 100, 25), (20, 100, 25), (1, 100, 25), (10, 90, 20), (4, 1000, 250), (0, 50, 20), (2, 10, 2), (1, 9, 2), (11, 29, 5), (40, 200, 50),
            (0, 80, 25), (0, 90, 25), (10, 100, 25), (0, 75, 20), (0, 800, 250), (30, 70, 10), (0, 40, 10), (50, 250, 50), (0, 3, 1), (0, 250, 100),
            (7, 93, 20), (0, 4, 1),
        ]
        for (lo, hi, step) in measured {
            XCTAssertEqual(ChartTicks.step(lo, hi, widening: false), step, accuracy: step * 1e-9, "\(lo)...\(hi)")
        }
        XCTAssertEqual(ChartTicks.inside(3, 47).ticks, [10, 20, 30, 40])
        XCTAssertEqual(ChartTicks.inside(15, 37).ticks, [15, 20, 25, 30, 35])
    }

    func testAWidenedDomainEndsOnWholeSteps() {
        XCTAssertEqual(ChartTicks.widened(0, 1250).ticks, [0, 500, 1000, 1500])
        XCTAssertEqual(ChartTicks.widened(0, 5).ticks, [0, 2, 4, 6])
        XCTAssertEqual(ChartTicks.widened(10, 30).ticks, [10, 15, 20, 25, 30])
        XCTAssertEqual(ChartTicks.widened(120, 180).ticks, [120, 140, 160, 180])
        XCTAssertEqual(ChartTicks.widened(-100, 25).ticks, [-100, -50, 0, 50], "as a normalized stack with negatives")
        XCTAssertEqual(ChartTicks.widened(-30, 70).ticks, [-50, 0, 50, 100])
    }

    func testALabelsDecimalsComeFromTheStep() {
        XCTAssertEqual(ChartTicks.fractionDigits(0.5), 1)
        XCTAssertEqual(ChartTicks.fractionDigits(0.05), 2)
        XCTAssertEqual(ChartTicks.fractionDigits(0.00002), 5)
        XCTAssertEqual(ChartTicks.fractionDigits(1), 0)
        XCTAssertEqual(ChartTicks.fractionDigits(250), 0)
    }

    func testAllLabelsOfAnAxisShareTheirDecimalsButZero() {
        var digits: [Double: Int] = [:]
        var recording = metrics
        recording.number = { value, count in
            digits[value] = count
            return String(value)
        }
        let spec = ChartDescription.parse(chart([bar]), logger: nil).spec
        _ = ChartLayout.primitives(spec, marks: ChartMarkResolver.resolve(spec, rows: [["Mon", "0.1"]]), width: 300, height: 200, metrics: recording)
        XCTAssertEqual(digits[0.05], 2)
        XCTAssertEqual(digits[0.1], 2)
        XCTAssertEqual(digits[0], 0)
    }

    func testADomainWithoutARangeStillHasOne() {
        let domain = ChartTicks.widened(0, 0)
        XCTAssertLessThan(domain.lo, domain.hi)
    }

    func testADomainAtTheEndsOfDoubleStaysFinite() {
        for (lo, hi) in [(0, 1.7e308), (-1.7e308, 1.7e308), (0, 1e-323)] {
            let domain = ChartTicks.widened(lo, hi)
            XCTAssertLessThan(domain.lo, domain.hi)
            XCTAssertTrue(domain.hi.isFinite)
            XCTAssertGreaterThanOrEqual(domain.ticks.count, 2)
        }
    }

    func testNumberTicksDoNotDependOnTheSize() {
        let rows = [["Mon", "1250"]]
        // Swift Charts' ticks are the same from 60 to 700 points tall.
        for height in [60.0, 220, 700] {
            XCTAssertEqual(texts(layout(chart([bar]), rows: rows, height: height)).filter { $0 != "Mon" }, ["0", "500", "1000", "1500"], "\(height)")
        }
    }

    // MARK: - Reading marks

    func testARowWithACellThatDoesNotParseIsSkippedWhole() {
        let spec = ChartDescription.parse(chart([bar]), logger: nil).spec
        let marks = ChartMarkResolver.resolve(spec, rows: [["Mon", "1"], ["Tue", "x"], ["Wed", "3"]])
        XCTAssertEqual(marks.instances.count, 2)
        XCTAssertEqual(marks.skippedRows, 1)
        XCTAssertEqual(marks.firstSkip?.row, 1)
        XCTAssertEqual(marks.firstSkip?.column, 1)
        XCTAssertEqual(marks.firstSkip?.inlineData, false)
    }

    func testAForEachWithItsOwnDataDrawsOverThoseRows() {
        let own: [String: Any] = ["type": "ForEach", "data": [["Mon", 5], ["Tue", "x"]] as [Any], "content": [bar]]
        let spec = ChartDescription.parse(["columns": columns, "content": [own]], logger: nil).spec
        let marks = ChartMarkResolver.resolve(spec, rows: [["ignored", "1"], ["ignored", "2"], ["ignored", "3"]])
        XCTAssertEqual(marks.instances.count, 1)
        XCTAssertEqual(marks.firstSkip?.inlineData, true)
    }

    func testAMarkThatReadsTheSelectionIsNotDrawn() {
        let rule: [String: Any] = ["type": "RuleMark", "x": value("Day", "$selection")]
        let description: [String: Any] = ["columns": columns, "chartXSelection": "value",
                                          "content": [["type": "ForEach", "content": [bar]], rule]]
        let spec = ChartDescription.parse(description, logger: nil).spec
        let marks = ChartMarkResolver.resolve(spec, rows: [["Mon", "1"]])
        XCTAssertEqual(marks.instances.count, 1)
        XCTAssertEqual(marks.skippedRows, 0)
    }

    // MARK: - Bars

    func testBandsAreInOrderOfUseAndABarTakesPartOfOne() {
        // 306 wide less the widest label ("4", 6) and its gap (4) leaves 296, so bands of 98.67.
        let found = rects(layout(chart([bar]), rows: [["Mon", "2"], ["Tue", "4"], ["Wed", "1"]]))
        XCTAssertEqual(found.count, 3)
        let band = 296.0 / 3
        XCTAssertEqual(found[0].x + found[0].width / 2, band * 0.5, accuracy: 0.001)
        XCTAssertEqual(found[1].x + found[1].width / 2, band * 1.5, accuracy: 0.001)
        XCTAssertEqual(found[0].width, band * 0.7, accuracy: 0.001)
        XCTAssertEqual(found[1].height, found[0].height * 2, accuracy: 0.001)
        XCTAssertEqual(found[0].y + found[0].height, found[1].y + found[1].height, accuracy: 0.001, "on one baseline")
    }

    func testBarsStackInRowOrderAndBelowZeroDownward() {
        let found = rects(layout(chart([bar]), rows: [["Mon", "2"], ["Mon", "3"], ["Mon", "-1"], ["Mon", "-2"]]))
        XCTAssertEqual(found.count, 4)
        // Two up from zero, the second on the first; two down, the second under the first.
        XCTAssertEqual(found[0].y, found[1].y + found[1].height, accuracy: 0.001)
        XCTAssertEqual(found[2].y, found[0].y + found[0].height, accuracy: 0.001)
        XCTAssertEqual(found[3].y, found[2].y + found[2].height, accuracy: 0.001)
    }

    func testAnUnstackedBarStartsAtZero() {
        var mark = bar
        mark["stacking"] = "unstacked"
        let found = rects(layout(chart([mark]), rows: [["Mon", "2"], ["Mon", "3"]]))
        XCTAssertEqual(found[0].y + found[0].height, found[1].y + found[1].height, accuracy: 0.001)
    }

    func testANormalizedStackFillsTheAxisAndItsTicksArePercents() {
        var mark = bar
        mark["stacking"] = "normalized"
        let primitives = layout(chart([mark]), rows: [["Mon", "1"], ["Mon", "3"], ["Tue", "10"]])
        let found = rects(primitives)
        XCTAssertEqual(found[0].height / found[1].height, 1.0 / 3, accuracy: 0.001)
        XCTAssertEqual(found[0].height + found[1].height, found[2].height, accuracy: 0.001)
        XCTAssertEqual(texts(primitives).filter { $0 != "Mon" && $0 != "Tue" }, ["0", "25", "50", "75", "100"], "as Swift Charts labels it")
    }

    func testANormalizedStackWithNegativesDividesByTheLongerSide() throws {
        var mark = bar
        mark["stacking"] = "normalized"
        // As Swift Charts draws them: 1 and -4 are 25% up and 100% down.
        let primitives = layout(chart([mark]), rows: [["Mon", "1"], ["Mon", "-4"]])
        let found = rects(primitives)
        let zero = try XCTUnwrap(labelY("0", in: primitives))
        XCTAssertEqual(found[0].height / found[1].height, 0.25, accuracy: 0.001)
        XCTAssertEqual(found[0].y + found[0].height, zero, accuracy: 0.001)
        XCTAssertEqual(found[1].y, zero, accuracy: 0.001)
    }

    func testANormalizedStackEndsAtOneExactly() {
        var mark = bar
        mark["stacking"] = "normalized"
        // Fractions added one by one reach 1.0000000000000002 here, which widens the axis to a 125 tick.
        for rows in [[9.57, 73], [49, 79.71], [90, 38.95]] as [[Double]] {
            let primitives = layout(chart([mark]), rows: rows.map { ["Mon", String($0)] })
            XCTAssertEqual(texts(primitives).filter { $0 != "Mon" }.last, "100", "\(rows)")
        }
    }

    func testACenteredStackIsBalancedAroundZero() throws {
        var mark = bar
        mark["stacking"] = "center"
        let primitives = layout(chart([mark]), rows: [["Mon", "1"], ["Mon", "3"]])
        let found = rects(primitives)
        XCTAssertEqual(found[0].height / found[1].height, 1.0 / 3, accuracy: 0.001)
        let zero = try XCTUnwrap(labelY("0", in: primitives))
        XCTAssertEqual(zero - found[1].y, found[0].y + found[0].height - zero, accuracy: 0.001)
    }

    func testACenteredStackWithNegativesIsTheStandardStackMoved() throws {
        var mark = bar
        mark["stacking"] = "center"
        // As Swift Charts draws 3, -1, 2: -1 from -3 to -2, 3 from -2 to 1, 2 from 1 to 3.
        let primitives = layout(chart([mark]), rows: [["Mon", "3"], ["Mon", "-1"], ["Mon", "2"]])
        let found = rects(primitives)
        let unit = found[0].height / 3
        let zero = try XCTUnwrap(labelY("0", in: primitives))
        XCTAssertEqual(found[1].height, unit, accuracy: 0.001)
        XCTAssertEqual(found[2].height, unit * 2, accuracy: 0.001)
        XCTAssertEqual(found[0].y, zero - unit, accuracy: 0.001, "the 3 tops out at 1")
        XCTAssertEqual(found[0].y + found[0].height, found[1].y, accuracy: 0.001, "the -1 hangs under it")
        XCTAssertEqual(found[2].y + found[2].height, found[0].y, accuracy: 0.001, "the 2 sits on it")
    }

    func testBarsInOneDateBinStackTogether() {
        let mark: [String: Any] = ["type": "BarMark", "x": ["label": "When", "value": "$when", "unit": "year"], "y": value("High", "$high")]
        let rows = [["2026-06-10T10:00:00Z", "1"], ["2026-07-15T15:00:00Z", "2"], ["2027-06-10T10:00:00Z", "4"]]
        let found = rects(layout(dated([mark]), rows: rows))
        XCTAssertEqual(found[0].x, found[1].x, accuracy: 0.001)
        XCTAssertEqual(found[0].y, found[1].y + found[1].height, accuracy: 0.001, "the second sits on the first")
        XCTAssertEqual(found[1].y, found[2].y + found[2].height / 4, accuracy: 0.001, "1 and 2 reach 3 of the next year's 4")
    }

    func testAnIntegerAndANumberAtOnePositionStackTogether() {
        let number: [String: Any] = ["type": "BarMark", "x": value("X", 2.5 - 0.5), "y": value("Y", 1)]
        let integer: [String: Any] = ["type": "BarMark", "x": value("X", 2), "y": value("Y", 3)]
        let found = rects(layout(["columns": columns, "content": [number, integer]]))
        XCTAssertEqual(found[0].y, found[1].y + found[1].height, accuracy: 0.001)
    }

    func testANumberOnXAndACategoryOnYIsAHorizontalBar() {
        let mark: [String: Any] = ["type": "BarMark", "x": value("High", "$high"), "y": value("Day", "$day")]
        let found = rects(layout(chart([mark]), rows: [["Mon", "2"], ["Tue", "4"]]))
        XCTAssertEqual(found[0].x, 0, accuracy: 0.001)
        XCTAssertLessThan(found[0].y, found[1].y, "bands read from the top")
        XCTAssertLessThan(found[0].width, found[1].width)
        XCTAssertEqual(found[0].height, found[1].height, accuracy: 0.001)
    }

    func testABarDimensionSetsItsWidth() {
        // Labels of one digit: 300 wide less 6 and 4 is a plot of 290, so bands of 96.67.
        let band = 290.0 / 3
        for (dimension, expected) in [(20 as Any, 20.0), (["ratio": 0.5] as Any, band / 2), (["inset": 10] as Any, band - 20)] {
            var mark = bar
            mark["width"] = dimension
            let found = rects(layout(chart([mark]), rows: [["Mon", "5"], ["Tue", "5"], ["Wed", "5"]], width: 300))
            XCTAssertEqual(found.first?.width ?? 0, expected, accuracy: 0.001, "\(dimension)")
        }
    }

    func testARangeBarSpansItsTwoValues() {
        let mark: [String: Any] = ["type": "BarMark", "x": value("Day", "$day"), "yStart": value("Low", 10), "yEnd": value("High", 30)]
        let found = rects(layout(chart([mark]), rows: [["Mon", "1"]]))
        let whole = rects(layout(chart([bar]), rows: [["Mon", "30"]]))
        XCTAssertEqual(found[0].y, whole[0].y, accuracy: 0.001, "the top is at 30")
        XCTAssertEqual(found[0].height / whole[0].height, 2.0 / 3, accuracy: 0.001)
    }

    func testABarWithPointsFillsThePlotAcrossUnlessGiven() {
        let mark: [String: Any] = ["type": "BarMark", "x": value("High", "$high"), "yStart": 10, "yEnd": 30]
        let found = rects(layout(chart([mark]), rows: [["Mon", "4"]]))
        XCTAssertEqual(found[0].x, 0, accuracy: 0.001)
        XCTAssertEqual(found[0].height, 20, accuracy: 0.001)
    }

    func testABarAtANumberOrADateWithoutAUnitIsEightWide() {
        let number: [String: Any] = ["type": "BarMark", "x": value("X", "$high"), "y": value("Y", "$high")]
        for rows in [[["Mon", "1"], ["Tue", "2"], ["Wed", "4"]], [["Mon", "3"]]] {
            XCTAssertEqual(rects(layout(chart([number]), rows: rows)).map(\.width), rows.map { _ in 8 })
        }
        let date: [String: Any] = ["type": "BarMark", "x": value("When", "$when"), "y": value("High", "$high")]
        XCTAssertEqual(rects(layout(dated([date]), rows: [["2026-01-03T12:00:00Z", "1"], ["2026-01-05T12:00:00Z", "2"]])).map(\.width), [8, 8])
    }

    func testARatioOfNoBinDrawsNoWidth() {
        var mark: [String: Any] = ["type": "BarMark", "x": value("X", "$high"), "y": value("Y", "$high")]
        mark["width"] = ["ratio": 0.5]
        XCTAssertEqual(rects(layout(chart([mark]), rows: [["Mon", "1"]])).first?.width, 0)
    }

    func testABarWithoutANumberIsABlockWhereItsValuesMeet() throws {
        let mark: [String: Any] = ["type": "BarMark", "x": value("Day", "$day"), "y": value("Team", "$team")]
        let rows = [["Mon", "1", "A"], ["Tue", "1", "B"]]
        let found = rects(layout(chart([mark]), rows: rows, width: 306, height: 220))
        XCTAssertEqual(found.count, 2)
        XCTAssertLessThan(found[0].x + found[0].width, found[1].x)
        XCTAssertLessThan(found[0].y + found[0].height, found[1].y)
        let date: [String: Any] = ["type": "BarMark", "x": value("Day", "$team"), "y": value("When", "$when")]
        let thin = try XCTUnwrap(rects(layout(dated([date]), rows: [["2026-01-03T12:00:00Z", "1", "A"], ["2026-01-05T12:00:00Z", "1", "B"]])).first)
        XCTAssertEqual(thin.height, 8, accuracy: 0.001)
    }

    func testAStartAndEndOfCategoriesCoverBothBands() throws {
        let span: [String: Any] = ["type": "BarMark", "xStart": value("A", "Mon"), "xEnd": value("B", "Tue"), "y": value("N", 1), "height": 10, "foregroundStyle": "red"]
        let description: [String: Any] = ["columns": columns, "content": [["type": "ForEach", "content": [bar]], span], "chartYAxis": "hidden"]
        let primitives = layout(description, rows: [["Mon", "2"], ["Tue", "2"], ["Wed", "2"]], width: 300)
        let found = try XCTUnwrap(zip(rects(primitives), inks(primitives)).first { $0.1 == .color(.named(.red)) }?.0)
        assertRect(found, x: 0, y: found.y, width: 200, height: 10)
    }

    func testAStartAndEndWithAUnitGoInTheMiddleOfTheirBins() throws {
        let mark: [String: Any] = ["type": "BarMark", "xStart": ["label": "A", "value": "$when", "unit": "month"],
                                   "xEnd": ["label": "B", "value": "2026-06-02T12:00:00Z", "type": "date", "unit": "month"], "y": value("Y", "a")]
        // Near the start of March and of June, in an axis of 122 days from March 1 to the end of June.
        let found = try XCTUnwrap(rects(layout(dated([mark], ["chartYAxis": "hidden"]), rows: [["2026-03-02T12:00:00Z", "1", "A"]], width: 306)).first)
        XCTAssertEqual(found.x / 306, 15.5 / 122, accuracy: 0.01)
        XCTAssertEqual((found.x + found.width) / 306, 107.0 / 122, accuracy: 0.01)
    }

    func testADateAxisCoversEachValuesOwnBin() throws {
        // A rule without a unit before bars with one: the bars' bin still sets the axis.
        let rule: [String: Any] = ["type": "RuleMark", "x": ["label": "T", "value": "2026-03-10T12:00:00Z", "type": "date"]]
        let mark: [String: Any] = ["type": "BarMark", "x": ["label": "When", "value": "$when", "unit": "year"], "y": value("High", "$high")]
        let description: [String: Any] = ["columns": [["name": "when", "type": "date"], ["name": "high", "type": "number"]],
                                          "content": [rule, ["type": "ForEach", "content": [mark]]], "chartYAxis": "hidden"]
        let found = try XCTUnwrap(rects(layout(description, rows: [["2026-06-10T10:00:00Z", "1"]], width: 306)).first)
        assertRect(found, x: 306 * 0.15, y: found.y, width: 306 * 0.7, height: found.height)
    }

    // MARK: - Colors

    func testSeriesTakeTheColorsInOrderOfUse() {
        var mark = bar
        mark["foregroundStyle"] = ["by": value("Team", "$team")]
        let found = inks(layout(chart([mark]), rows: [["Mon", "1", "B"], ["Mon", "1", "A"], ["Tue", "1", "B"]]))
        XCTAssertEqual(found, [.color(.named(.blue)), .color(.named(.green)), .color(.named(.blue))])
    }

    func testAScaleSetsTheOrderAndTheColors() {
        var mark = bar
        mark["foregroundStyle"] = ["by": value("Team", "$team")]
        let scale: [String: Any] = ["chartForegroundStyleScale": ["domain": ["A", "B"], "range": ["red", "#00ff00"]]]
        let found = inks(layout(chart([mark], scale), rows: [["Mon", "1", "B"], ["Mon", "1", "A"]]))
        XCTAssertEqual(found.first, .color(ColorSpec.parse("#00ff00")!))
        XCTAssertEqual(found.last, .color(.named(.red)))
    }

    func testAMarkWithoutAStyleIsTheFirstSeriesColor() {
        XCTAssertEqual(inks(layout(chart([bar]), rows: [["Mon", "1"]])), [.color(.named(.blue))])
        var mark = bar
        mark["foregroundStyle"] = "orange"
        XCTAssertEqual(inks(layout(chart([mark]), rows: [["Mon", "1"]])), [.color(.named(.orange))])
    }

    func testAMarksOwnStyleWinsOverItsPlots() {
        var red = bar
        red["foregroundStyle"] = "red"
        let plot: [String: Any] = ["type": "Plot", "foregroundStyle": "blue", "content": [["type": "ForEach", "content": [red]]]]
        let description: [String: Any] = ["columns": columns, "content": [plot]]
        XCTAssertEqual(inks(layout(description, rows: [["Mon", "1"]])), [.color(.named(.red))])

        var series = bar
        series["foregroundStyle"] = ["by": value("Team", "$team")]
        let inner: [String: Any] = ["type": "Plot", "foregroundStyle": "red", "content": [["type": "ForEach", "content": [series]]]]
        XCTAssertEqual(inks(layout(["columns": columns, "content": [inner]], rows: [["Mon", "1", "A"], ["Mon", "1", "B"]])),
                       [.color(.named(.blue)), .color(.named(.green))])
    }

    func testAMarksOwnSymbolAndStrokeWinOverItsPlots() {
        let point: [String: Any] = ["type": "PointMark", "x": value("Day", "$day"), "y": value("High", "$high"), "symbol": "diamond", "symbolSize": 100]
        let points: [String: Any] = ["type": "Plot", "symbol": "square", "symbolSize": 400, "content": [["type": "ForEach", "content": [point]]]]
        let found = symbols(layout(["columns": columns, "content": [points]], rows: [["Mon", "1"]]))
        XCTAssertEqual(found.first?.shape, .diamond)
        XCTAssertEqual(found.first?.side ?? 0, 11.28, accuracy: 0.01)

        let rule: [String: Any] = ["type": "RuleMark", "y": value("Y", 1), "lineStyle": ["lineWidth": 1], "foregroundStyle": "red"]
        let rules: [String: Any] = ["type": "Plot", "lineStyle": ["lineWidth": 6], "content": [rule]]
        XCTAssertEqual(lines(layout(["columns": columns, "content": [rules]]), ink: .color(.named(.red))).first?.stroke.lineWidth, 1)
    }

    // MARK: - Points and rules

    func testASymbolsSizeIsItsArea() throws {
        // As measured on Swift Charts: a default circle is 8 across, and one of 100 is 11.3.
        func sized(_ extra: [String: Any]) throws -> Double {
            var mark: [String: Any] = ["type": "PointMark", "x": value("Day", "$day"), "y": value("High", "$high")]
            mark.merge(extra) { $1 }
            return try XCTUnwrap(symbols(layout(chart([mark]), rows: [["Mon", "1"]])).first?.side)
        }
        XCTAssertEqual(try sized([:]), 7.98, accuracy: 0.01)
        XCTAssertEqual(try sized(["symbolSize": 100]), 11.28, accuracy: 0.01)
        XCTAssertEqual(try sized(["symbolSize": 100, "symbol": "square"]), 11.28, accuracy: 0.01, "every shape shares the box")
        XCTAssertEqual(try sized(["symbolSize": ["width": 36, "height": 12]]), 12, "a symbol does not stretch")
    }

    func testARuleWithoutAStyleIsTwoWide() {
        let rule: [String: Any] = ["type": "RuleMark", "y": value("Y", 1), "foregroundStyle": "red"]
        let stroke = lines(layout(["columns": columns, "content": [rule]]), ink: .color(.named(.red))).first?.stroke
        XCTAssertEqual(stroke?.lineWidth, 2)
        XCTAssertEqual(stroke?.lineCap, .round, "as a line's")
    }

    func testAPointGoesAtItsValuesWithItsSymbolAndArea() throws {
        var mark: [String: Any] = ["type": "PointMark", "x": value("Day", "$day"), "y": value("High", "$high")]
        mark["symbol"] = "diamond"
        mark["symbolSize"] = 100
        let primitives = layout(chart([mark]), rows: [["Mon", "1"]])
        let symbol = symbols(primitives).first
        XCTAssertEqual(symbol?.shape, .diamond)
        XCTAssertEqual(symbol?.side ?? 0, 11.28, accuracy: 0.01)
    }

    func testLabelRoomIsTheGapAndTheLabelRoundedUpToAWholePoint() {
        // Fractional text, as a real font gives: lines of 13.33 (iOS's 11 pt) and digits 5.8 wide. The x row is
        // 4 + 14 and the y column 4 + 6 (measured on macOS 27.2 and iOS 27.2: 4 + ceil of the label's frame).
        let fractional = ChartTextMetrics(
            size: { ChartSize(width: Double($0.count) * 5.8, height: 13.33) },
            number: metrics.number, formatted: metrics.formatted, date: metrics.date)
        let spec = ChartDescription.parse(chart([bar]), logger: nil).spec
        let geometry = ChartLayout.laidOut(spec, marks: ChartMarkResolver.resolve(spec, rows: [["Mon", "2"], ["Tue", "4"]]),
                                           width: 300, height: 200, metrics: fractional).geometry
        XCTAssertEqual(geometry.plot.height, 200 - 18, accuracy: 0.001, "the x row: 4 and 13.33 rounded up")
        XCTAssertEqual(geometry.plot.width, 300 - 10, accuracy: 0.001, "the y column: 4 and 5.8 rounded up")
    }

    func testAPointWithoutOneCoordinateIsInTheMiddleOfThePlot() {
        let mark: [String: Any] = ["type": "PointMark", "x": value("Day", "$day")]
        let center = layout(chart([mark]), rows: [["Mon"]], width: 300, height: 200).compactMap { primitive -> ChartPoint? in
            if case .symbol(_, let center, _, _) = primitive { return center } else { return nil }
        }.first
        XCTAssertEqual(center?.y ?? 0, 93, accuracy: 0.001, "the middle of a plot of 186 above the labels")
    }

    func testARuleAtAValueRunsAcrossThePlotInItsStroke() throws {
        let top: [String: Any] = ["type": "RuleMark", "y": value("Goal", 3), "lineStyle": ["lineWidth": 2, "dash": [4, 2]], "foregroundStyle": "gray"]
        let description: [String: Any] = ["columns": columns, "content": [["type": "ForEach", "content": [bar]], top]]
        let line = layout(description, rows: [["Mon", "6"]]).compactMap { primitive -> (ChartPoint, ChartPoint, ChartInk, ChartStroke)? in
            if case .line(let from, let to, let ink, let stroke) = primitive, ink == .color(.named(.gray)) { return (from, to, ink, stroke) }
            return nil
        }.first
        let found = try XCTUnwrap(line)
        XCTAssertEqual(found.0.x, 0, accuracy: 0.001)
        XCTAssertEqual(found.0.y, found.1.y, accuracy: 0.001)
        XCTAssertGreaterThan(found.1.x, 250)
        XCTAssertEqual(found.3, ChartStroke(lineWidth: 2, dash: [4, 2]))
    }

    func testARuleWithPointsRunsThatFar() throws {
        let mark: [String: Any] = ["type": "RuleMark", "x": value("Day", "$day"), "yStart": 10, "yEnd": 30, "foregroundStyle": "red"]
        let line = layout(chart([mark]), rows: [["Mon"]]).compactMap { primitive -> (ChartPoint, ChartPoint)? in
            if case .line(let from, let to, .color(.named(.red)), _) = primitive { return (from, to) }
            return nil
        }.first
        let found = try XCTUnwrap(line)
        XCTAssertEqual(found.1.y - found.0.y, 20, accuracy: 0.001)
    }

    // MARK: - Lines and areas

    private func paths(_ primitives: [ChartPrimitive]) -> [(elements: [ChartPathElement], ink: ChartInk, stroke: ChartStroke)] {
        primitives.compactMap { primitive in
            switch primitive {
            case .path(let elements, let ink, let stroke), .markedLine(let elements, let ink, let stroke, _): return (elements, ink, stroke)
            default: return nil
            }
        }
    }

    private func fills(_ primitives: [ChartPrimitive]) -> [[ChartPathElement]] {
        primitives.compactMap { primitive in
            if case .fill(let elements, _) = primitive { return elements } else { return nil }
        }
    }

    private func points(_ elements: [ChartPathElement]) -> [ChartPoint] {
        elements.compactMap { element in
            switch element {
            case .move(let point), .line(let point): return point
            case .curve(_, _, let end): return end
            case .close: return nil
            }
        }
    }

    private let numberColumns: [Any] = [["name": "x", "type": "number"], ["name": "y", "type": "number"], "team", ["name": "z", "type": "number"]]
    private var line: [String: Any] { ["type": "LineMark", "x": value("X", "$x"), "y": value("Y", "$y")] }

    private func numbers(_ marks: [[String: Any]]) -> [String: Any] {
        ["columns": numberColumns, "content": [["type": "ForEach", "content": marks]]]
    }

    func testALineJoinsItsPointsInDataOrderTwoWide() throws {
        let found = paths(layout(numbers([line]), rows: [["30", "5"], ["10", "2"], ["20", "8"]]))
        XCTAssertEqual(found.count, 1)
        let joined = points(try XCTUnwrap(found.first).elements)
        XCTAssertGreaterThan(joined[0].x, joined[2].x)
        XCTAssertGreaterThan(joined[2].x, joined[1].x, "30, then 10, then 20")
        XCTAssertEqual(found.first?.stroke.lineWidth, 2)
        XCTAssertEqual(found.first?.ink, .color(.named(.blue)))
    }

    func testASeriesOrAByStyleMakesALinePerValue() {
        var bySeries = line
        bySeries["series"] = value("Team", "$team")
        var byStyle = line
        byStyle["foregroundStyle"] = ["by": value("Team", "$team")]
        let rows = [["1", "1", "A"], ["1", "2", "B"], ["2", "3", "A"], ["2", "4", "B"]]
        XCTAssertEqual(paths(layout(numbers([bySeries]), rows: rows)).count, 2)
        let styled = paths(layout(numbers([byStyle]), rows: rows))
        XCTAssertEqual(styled.map(\.ink), [.color(.named(.blue)), .color(.named(.green))])
    }

    func testTwoLinesWithoutASeriesAreOneInTheStyleOfTheFirst() throws {
        var first = line
        first["foregroundStyle"] = "red"
        var second: [String: Any] = ["type": "LineMark", "x": value("X", "$x"), "y": value("Z", "$z")]
        second["foregroundStyle"] = "blue"
        let found = paths(layout(numbers([first, second]), rows: [["1", "2", "A", "6"], ["2", "8", "A", "1"]]))
        XCTAssertEqual(found.count, 1, "joined across marks, as Swift Charts joins them")
        XCTAssertEqual(found.first?.ink, .color(.named(.red)))
        XCTAssertEqual(points(try XCTUnwrap(found.first).elements).count, 4)
    }

    func testALineOfOnePointDrawsNothing() {
        XCTAssertEqual(paths(layout(numbers([line]), rows: [["1", "1"]])).count, 0)
    }

    private func moves(_ elements: [ChartPathElement]) -> Int {
        elements.filter { if case .move = $0 { return true } else { return false } }.count
    }

    func testAPointThatIsNotFiniteBreaksTheLine() throws {
        let rows = [["1", "1"], ["2", "4"], ["3", "nan"], ["4", "2"], ["5", "5"]]
        let found = try XCTUnwrap(paths(layout(numbers([line]), rows: rows)).first)
        XCTAssertEqual(moves(found.elements), 2, "two pieces")
        XCTAssertEqual(points(found.elements).count, 4)
        let onX = try XCTUnwrap(paths(layout(numbers([line]), rows: [["1", "1"], ["2", "4"], ["nan", "3"], ["4", "2"], ["5", "5"]])).first)
        XCTAssertEqual(moves(onX.elements), 2, "on either axis")
    }

    func testAPieceOfOnePointDrawsNothing() throws {
        let rows = [["1", "1"], ["2", "nan"], ["3", "3"], ["4", "nan"], ["5", "5"], ["6", "2"]]
        let found = try XCTUnwrap(paths(layout(numbers([line]), rows: rows)).first)
        XCTAssertEqual(moves(found.elements), 1)
        XCTAssertEqual(points(found.elements).count, 2)
    }

    func testAPointThatIsNotFiniteBreaksAnArea() throws {
        let area: [String: Any] = ["type": "AreaMark", "x": value("X", "$x"), "y": value("Y", "$y")]
        let found = try XCTUnwrap(fills(layout(numbers([area]), rows: [["1", "1"], ["2", "4"], ["3", "nan"], ["4", "2"], ["5", "5"]])).first)
        XCTAssertEqual(moves(found), 2)
        XCTAssertEqual(points(found).count, 8, "each piece along its top and back")
    }

    func testAByStyleASmallerOneReplacesDoesNotSplitALine() {
        let rows = [["1", "1", "A"], ["1", "2", "B"], ["2", "3", "A"], ["2", "4", "B"]]
        let by = ["by": value("Team", "$team")]
        func plot(_ key: String, over mark: [String: Any]) -> [String: Any] {
            ["columns": numberColumns, "content": [["type": "ForEach", "content": [["type": "Plot", key: by, "content": [mark]]]]]]
        }
        var colored = line
        colored["foregroundStyle"] = "red"
        XCTAssertEqual(paths(layout(plot("foregroundStyle", over: colored), rows: rows)).count, 1)
        var styled = line
        styled["lineStyle"] = ["lineWidth": 2]
        XCTAssertEqual(paths(layout(plot("lineStyle", over: styled), rows: rows)).count, 1)
        var shaped = line
        shaped["symbol"] = "square"
        XCTAssertEqual(paths(layout(plot("symbol", over: shaped), rows: rows)).count, 1)
    }

    func testOnlyColorLineStyleAndSymbolSplitALine() {
        let rows = [["1", "1", "A"], ["1", "2", "B"], ["2", "3", "A"], ["2", "4", "B"]]
        let by = ["by": value("Team", "$team")]
        for (key, count) in [("lineStyle", 2), ("symbol", 2), ("symbolSize", 1)] {
            var mark = line
            mark[key] = by
            XCTAssertEqual(paths(layout(numbers([mark]), rows: rows)).count, count, key)
        }
        var placed = line
        placed["position"] = by
        XCTAssertEqual(paths(layout(numbers([placed]), rows: rows)).count, 1, "position")
    }

    func testALineTakesItsStyleAndInterpolation() throws {
        var mark = line
        mark["lineStyle"] = ["lineWidth": 3]
        mark["interpolationMethod"] = "stepEnd"
        let found = try XCTUnwrap(paths(layout(numbers([mark]), rows: [["1", "1"], ["2", "4"]])).first)
        XCTAssertEqual(found.stroke, ChartStroke(lineWidth: 3))
        XCTAssertEqual(found.elements.count, 3, "move, across, up")
    }

    func testALineOnBandsGoesThroughTheirCenters() throws {
        let mark: [String: Any] = ["type": "LineMark", "x": value("Day", "$day"), "y": value("High", "$high")]
        let found = try XCTUnwrap(paths(layout(chart([mark]), rows: [["Mon", "1"], ["Tue", "2"]])).first)
        let joined = points(found.elements)
        XCTAssertEqual(joined[1].x, joined[0].x * 3, accuracy: 0.001, "centers of two equal bands")
    }

    func testAnAreaRunsDownToZeroAndClosesAlongIt() throws {
        let area: [String: Any] = ["type": "AreaMark", "x": value("X", "$x"), "y": value("Y", "$y")]
        let found = points(try XCTUnwrap(fills(layout(numbers([area]), rows: [["10", "4"], ["20", "8"]])).first))
        XCTAssertEqual(found.count, 4)
        XCTAssertEqual(found[2].x, found[1].x, "down at the last point")
        XCTAssertEqual(found[3].x, found[0].x, "back to the first")
        XCTAssertEqual(found[2].y, found[3].y, "along the baseline")
        XCTAssertGreaterThan(found[2].y, found[0].y)
    }

    func testAreasStackInRowOrderOfTheirSeries() throws {
        var area: [String: Any] = ["type": "AreaMark", "x": value("X", "$x"), "y": value("Y", "$y")]
        area["foregroundStyle"] = ["by": value("Team", "$team")]
        let rows = [["1", "2", "A"], ["2", "4", "A"], ["1", "1", "B"], ["2", "2", "B"]]
        let found = fills(layout(numbers([area]), rows: rows)).map(points)
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(found[1][3].y, found[0][0].y, accuracy: 0.001, "B starts where A ends")
        XCTAssertLessThan(found[1][0].y, found[0][0].y, "B is above A")
    }

    func testSteppedAreasShareTheirEdge() throws {
        for method in ["stepStart", "stepEnd", "stepCenter", "monotone"] {
            var area: [String: Any] = ["type": "AreaMark", "x": value("X", "$x"), "y": value("Y", "$y")]
            area["foregroundStyle"] = ["by": value("Team", "$team")]
            area["interpolationMethod"] = method
            let rows = [["1", "1", "A"], ["2", "3", "A"], ["3", "2", "A"], ["1", "2", "B"], ["2", "1", "B"], ["3", "3", "B"]]
            let found = fills(layout(numbers([area]), rows: rows))
            XCTAssertEqual(found.count, 2)
            // A's top is the first half of its path; B's bottom is the second half of its own, backward.
            let top = points(Array(found[0].prefix(found[0].count / 2)))
            let bottom = points(Array(found[1].suffix(found[1].count / 2)))
            XCTAssertEqual(top.count, bottom.count, method)
            for (a, b) in zip(top, bottom.reversed()) {
                XCTAssertEqual(a.x, b.x, accuracy: 0.001, method)
                XCTAssertEqual(a.y, b.y, accuracy: 0.001, method)
            }
        }
    }

    func testABarAndAnAreaAtOnePlaceDoNotStack() throws {
        let area: [String: Any] = ["type": "AreaMark", "x": value("Day", "$day"), "y": value("High", "$high")]
        let primitives = layout(chart([bar, area]), rows: [["Mon", "2"], ["Tue", "4"]])
        XCTAssertTrue(texts(primitives).contains("4"))
        XCTAssertFalse(texts(primitives).contains("8"), "the axis is not a stack of the two")
        let found = points(try XCTUnwrap(fills(primitives).first))
        XCTAssertEqual(found[2].y, found[3].y, accuracy: 0.001, "down to the baseline at both ends")
    }

    func testARangeOfCategoriesRunsFromEdgeToEdge() throws {
        let area: [String: Any] = ["type": "AreaMark", "x": value("High", "$high"), "yStart": value("A", "$day"), "yEnd": value("B", "$team")]
        let found = points(try XCTUnwrap(fills(layout(chart([area]), rows: [["Mon", "1", "Tue"], ["Mon", "2", "Tue"]])).first))
        // The plot runs from the chart's top to 206, above the 14 of x labels.
        XCTAssertEqual(found[3].y, 0, accuracy: 0.001, "the top of the first band")
        XCTAssertEqual(found[0].y, 206, accuracy: 0.001, "the bottom of the last band")
    }

    func testARangeAreaFillsBetweenItsTwoValues() throws {
        let area: [String: Any] = ["type": "AreaMark", "x": value("X", "$x"), "yStart": value("L", 2), "yEnd": value("H", "$y")]
        let found = points(try XCTUnwrap(fills(layout(numbers([area]), rows: [["1", "6"], ["2", "8"]])).first))
        XCTAssertLessThan(found[0].y, found[3].y, "the top is the end value")
        XCTAssertEqual(found[2].y, found[3].y, accuracy: 0.001, "the bottom is level at 2")
    }

    func testANormalizedAxisIsPlainNumbersUpToAHundred() {
        var stack = bar
        stack["stacking"] = "normalized"
        let rule: [String: Any] = ["type": "RuleMark", "y": value("Goal", 40), "foregroundStyle": "red"]
        let description: [String: Any] = ["columns": columns, "content": [["type": "ForEach", "content": [stack]], rule]]
        let primitives = layout(description, rows: [["Mon", "2"], ["Mon", "3"]])
        let y0 = labelY("0", in: primitives), y100 = labelY("100", in: primitives)
        let goal = primitives.compactMap { primitive -> Double? in
            if case .line(let from, _, .color(.named(.red)), _) = primitive { return from.y }
            return nil
        }.first
        XCTAssertEqual(try XCTUnwrap(goal), try XCTUnwrap(y0) + (try XCTUnwrap(y100) - XCTUnwrap(y0)) * 0.4, accuracy: 0.001, "a rule at 40 sits at 40 of 100")
    }

    func testANormalizedAxisStretchedByAnotherMarkKeepsFewTicks() {
        var stack = bar
        stack["stacking"] = "normalized"
        for far in [10_000_000.0, 1e19, 1e300] {
            let rule: [String: Any] = ["type": "RuleMark", "y": value("Far", far)]
            let description: [String: Any] = ["columns": columns, "content": [["type": "ForEach", "content": [stack]], rule]]
            XCTAssertLessThan(texts(layout(description, rows: [["Mon", "2"], ["Mon", "3"]])).count, 10, "\(far)")
        }
    }

    func testAStrokeNarrowerThanAFloatHoldsIsNotDrawn() {
        let hairline = ChartStroke(lineWidth: 1e-50)
        let points = [ChartPathElement.move(ChartPoint(x: 0, y: 0)), .line(ChartPoint(x: 1, y: 1))]
        XCTAssertFalse(ChartPrimitive.path(points, ink: .text(opacity: 1), stroke: hairline).isDrawable)
        XCTAssertFalse(ChartPrimitive.line(from: ChartPoint(x: 0, y: 0), to: ChartPoint(x: 1, y: 1), ink: .text(opacity: 1), stroke: hairline).isDrawable)
    }

    // MARK: - Scales

    private var point: [String: Any] { ["type": "PointMark", "x": value("X", "$x"), "y": value("Y", "$y")] }

    private func centers(_ primitives: [ChartPrimitive]) -> [ChartPoint] {
        primitives.compactMap { primitive in
            if case .symbol(_, let center, _, _) = primitive { return center } else { return nil }
        }
    }

    private func scaled(_ extra: [String: Any], rows: [[String]]) -> [ChartPrimitive] {
        var description = numbers([point])
        description.merge(extra) { $1 }
        return layout(description, rows: rows)
    }

    func testAnAutomaticDomainCanLeaveZeroOut() {
        let found = texts(scaled(["chartYScale": ["domain": ["automatic": ["includesZero": false]]]], rows: [["1", "120"], ["2", "180"]]))
        XCTAssertEqual(Array(found.prefix(4)), ["120", "140", "160", "180"], "the y labels come first")
        XCTAssertEqual(found[4], "0", "and the x axis still holds 0")
    }

    func testAnExplicitDomainIsExactAndAMarkPastItStillDraws() throws {
        let primitives = scaled(["chartYScale": ["domain": [100, 160]]], rows: [["1", "130"], ["2", "200"]])
        XCTAssertEqual(Array(texts(primitives).prefix(4)), ["100", "120", "140", "160"])
        let found = centers(primitives)
        let top = try XCTUnwrap(labelY("160", in: primitives)), bottom = try XCTUnwrap(labelY("100", in: primitives))
        XCTAssertEqual(found[0].y, (top + bottom) / 2, accuracy: 0.001)
        XCTAssertLessThan(found[1].y, top, "past the top of the domain")
    }

    func testADomainOfNamesSetsTheBandsAndOthersAreNotDrawn() {
        let mark: [String: Any] = ["type": "PointMark", "x": value("Day", "$day"), "y": value("High", "$high")]
        let primitives = layout(chart([mark], ["chartXScale": ["domain": ["Wed", "Mon", "Extra"]]]), rows: [["Mon", "3"], ["Tue", "8"], ["Wed", "5"]])
        XCTAssertEqual(texts(primitives).filter { $0.first?.isLetter == true }, ["Wed", "Mon", "Extra"])
        let found = centers(primitives)
        XCTAssertEqual(found.count, 2, "Tue has no band")
        XCTAssertLessThan(found[1].x, found[0].x, "Wed comes first")
    }

    func testAReversedDomainPutsZeroAtTheTop() {
        let bars: [String: Any] = ["type": "BarMark", "x": value("Day", "$day"), "y": value("High", "$high")]
        let found = rects(layout(chart([bars], ["chartYScale": ["domain": ["automatic": ["reversed": true]]]]), rows: [["Mon", "4"], ["Tue", "2"]]))
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(found[1].y, 0, accuracy: 0.001, "the shorter bar hangs from the plot's top, the chart's")
        XCTAssertEqual(found[1].height, found[0].height / 2, accuracy: 0.001)
    }

    func testRangePaddingInsetsTheScale() throws {
        let plain = centers(scaled(["chartXScale": ["domain": [0, 10]]], rows: [["0", "1"], ["10", "1"]]))
        let padded = centers(scaled(["chartXScale": ["domain": [0, 10], "range": ["startPadding": 40, "endPadding": 20]]], rows: [["0", "1"], ["10", "1"]]))
        XCTAssertEqual(padded[0].x, plain[0].x + 40, accuracy: 0.001)
        XCTAssertEqual(padded[1].x, plain[1].x - 20, accuracy: 0.001)
    }

    func testARangeInPointsCountsFromThePlotsCorner() {
        let found = centers(scaled(["chartXScale": ["domain": [0, 10], "range": [50, 150]]], rows: [["0", "1"], ["10", "1"]]))
        XCTAssertEqual(found[0].x, 50, accuracy: 0.001)
        XCTAssertEqual(found[1].x, 150, accuracy: 0.001)
    }

    func testALogScaleTicksAtPowersOfTenEvenlySpaced() throws {
        let primitives = scaled(["chartYScale": ["domain": [1, 1000], "type": "log"]], rows: [["1", "10"]])
        let labels = ["1", "10", "100", "1000"]
        XCTAssertEqual(texts(primitives).filter { labels.contains($0) }, labels)
        let ys = try labels.map { try XCTUnwrap(labelY($0, in: primitives)) }
        XCTAssertEqual(ys[0] - ys[1], ys[1] - ys[2], accuracy: 0.001)
        XCTAssertEqual(centers(primitives)[0].y, ys[1], accuracy: 0.001)
    }

    func testABarStandsOnZeroSoAScaleWithoutZeroDrawsNone() {
        let bars: [String: Any] = ["type": "BarMark", "x": value("Day", "$day"), "y": value("High", "$high")]
        let types: [Any] = ["log", ["power": ["exponent": -1]]]
        for type in types {
            let found = rects(layout(chart([bars], ["chartYScale": ["domain": [1, 1000], "type": type]]), rows: [["Mon", "10"], ["Mon", "90"], ["Tue", "50"]]))
            XCTAssertEqual(found.count, 0, "as measured, not even the upper bar of a stack")
        }
    }

    func testABarWithItsOwnEndsDrawsOnALogScale() {
        let columns: [Any] = ["day", ["name": "low", "type": "number"], ["name": "high", "type": "number"]]
        let mark: [String: Any] = ["type": "BarMark", "x": value("Day", "$day"), "yStart": value("Low", "$low"), "yEnd": value("High", "$high")]
        let description: [String: Any] = ["columns": columns, "content": [["type": "ForEach", "content": [mark]]], "chartYScale": ["domain": [1, 1000], "type": "log"]]
        XCTAssertEqual(rects(layout(description, rows: [["Mon", "10", "100"], ["Tue", "0", "100"]])).count, 1, "and one that starts at 0 does not")
    }

    func testABarGoesPastADomainOnASquareRootScale() throws {
        let bars: [String: Any] = ["type": "BarMark", "x": value("Day", "$day"), "y": value("High", "$high")]
        let primitives = layout(chart([bars], ["chartYScale": ["domain": [4, 100], "type": "squareRoot"]]), rows: [["Mon", "16"]])
        let rect = try XCTUnwrap(rects(primitives).first)
        let top = try XCTUnwrap(labelY("100", in: primitives)), low = try XCTUnwrap(labelY("25", in: primitives))
        let length = (low - top) / (1 - 0.375)
        XCTAssertEqual(rect.height, length * 4 / 8, accuracy: 0.001, "from 0 to 16 is 4 of the 8 from 2 to 10")
    }

    func testSquareRootAndPowerSpaceTheirTicksAsMeasured() throws {
        let root = scaled(["chartYScale": ["domain": [0, 100], "type": "squareRoot"]], rows: [["1", "1"]])
        let y0 = try XCTUnwrap(labelY("0", in: root)), y100 = try XCTUnwrap(labelY("100", in: root))
        XCTAssertEqual((y0 - (try XCTUnwrap(labelY("25", in: root)))) / (y0 - y100), 0.5, accuracy: 0.001)
        let power = scaled(["chartYScale": ["domain": [0, 100], "type": ["power": ["exponent": 2]]]], rows: [["1", "1"]])
        let p0 = try XCTUnwrap(labelY("0", in: power)), p100 = try XCTUnwrap(labelY("100", in: power))
        XCTAssertEqual((p0 - (try XCTUnwrap(labelY("25", in: power)))) / (p0 - p100), 0.0625, accuracy: 0.001)
    }

    func testASymmetricLogScaleTicksAroundZero() throws {
        let primitives = scaled(["chartYScale": ["type": "symmetricLog"]], rows: [["1", "-100"], ["2", "0"], ["3", "100"]])
        XCTAssertEqual(Array(texts(primitives).prefix(5)), ["-100", "-10", "0", "10", "100"])
        let top = try XCTUnwrap(labelY("100", in: primitives)), zero = try XCTUnwrap(labelY("0", in: primitives))
        XCTAssertEqual((zero - (try XCTUnwrap(labelY("10", in: primitives)))) / (zero - top), 0.52, accuracy: 0.01, "as measured")
    }

    func testAnAxisWithADomainDrawsWithoutMarks() {
        let found = texts(layout(["columns": columns, "chartYScale": ["domain": [0, 10]]]))
        XCTAssertTrue(found.contains("10"), "\(found)")
    }

    // The y labels of a chart whose x axis is categories, so no other label is a number.
    private func yLabels(_ scale: [String: Any], values: [String]) -> [String] {
        let mark: [String: Any] = ["type": "PointMark", "x": value("Day", "$day"), "y": value("High", "$high")]
        let rows = values.enumerated().map { ["d\($0)", $1] }
        let found = layout(chart([mark], ["chartYScale": scale]), rows: rows)
        return found.compactMap { primitive in
            if case .text(let text, _, let alignment, _) = primitive, alignment.y == 0.5 { return text } else { return nil }
        }
    }

    func testASymmetricLogAxisTicksAsMeasuredAndGrowsToThem() {
        let measured: [(Double, Double, [String])] = [
            (0, 0.5, []), (0, 1, []), (0, 2, ["10"]), (0, 5, ["10"]), (0, 10, ["10"]), (0, 11, ["10", "100"]), (0, 150, ["10", "100", "1000"]),
            (0, 12345, ["10", "100", "1000", "10000", "100000"]), (-5, 5, ["-10", "0", "10"]), (-0.5, 5, ["10"]), (-0.5, 0, []),
            (-1000, 5, ["-1000", "-100", "-10", "0", "10"]), (-7, 150, ["-10", "0", "10", "100", "1000"]),
        ]
        for (lo, hi, labels) in measured {
            XCTAssertEqual(yLabels(["type": "symmetricLog"], values: [String(lo), String(hi)]), labels, "\(lo)...\(hi)")
        }
        let found = centers(scaled(["chartYScale": ["type": "symmetricLog"]], rows: [["1", "0"], ["2", "2"], ["3", "10"]]))
        XCTAssertEqual((found[0].y - found[1].y) / (found[0].y - found[2].y), log1p(2) / log1p(10), accuracy: 0.001, "2 sits on a domain grown to 10")
    }

    func testASymmetricLogAxisWithoutZeroGrowsToTheDecadesAround() {
        let noZero: [String: Any] = ["type": "symmetricLog", "domain": ["automatic": ["includesZero": false]]]
        for (lo, hi, labels) in [("20", "30", ["10", "100"]), ("2", "3", ["1", "10"]), ("-30", "-20", ["-100", "-10"]), ("0.2", "0.3", ["0.1", "1"])] {
            XCTAssertEqual(yLabels(noZero, values: [lo, hi]), labels, "\(lo)...\(hi)")
        }
    }

    func testASymmetricLogAxisWithADomainTicksOnlyInsideIt() {
        let measured: [(Double, Double, [String])] = [
            (0, 5, []), (-5, 5, ["0"]), (0, 1, []), (2, 8, []), (1, 1000, ["1", "10", "100", "1000"]), (-20, 150, ["-10", "0", "10", "100"]),
            (50, 150, ["100"]), (0, 1000, ["10", "100", "1000"]),
        ]
        for (lo, hi, labels) in measured {
            XCTAssertEqual(yLabels(["type": "symmetricLog", "domain": [lo, hi]], values: ["3"]), labels, "\(lo)...\(hi)")
        }
    }

    func testAFractionalLogScaleKeepsTheDecimalsOfItsSmallestTick() {
        var digits: [Double: Int] = [:]
        var recording = metrics
        recording.number = { value, count in
            digits[value] = count
            return String(value)
        }
        let mark: [String: Any] = ["type": "PointMark", "x": value("Day", "$day"), "y": value("High", "$high")]
        let spec = ChartDescription.parse(chart([mark], ["chartYScale": ["domain": [0.01, 100], "type": "log"]]), logger: nil).spec
        _ = ChartLayout.primitives(spec, marks: ChartMarkResolver.resolve(spec, rows: [["Mon", "1"]]), width: 300, height: 200, metrics: recording)
        XCTAssertEqual(digits, [0.01: 2, 0.1: 2, 1: 2, 10: 2, 100: 2])
    }

    func testALogScaleWithoutAPowerOfTenInsideHasNoTicks() {
        XCTAssertEqual(yLabels(["domain": [2, 8], "type": "log"], values: ["3"]), [])
        XCTAssertEqual(yLabels(["domain": [5, 50], "type": "log"], values: ["7"]), ["10"])
    }

    func testAValueBelowADomainGoesWhereTheScaleSays() throws {
        let log = scaled(["chartYScale": ["domain": [10, 100], "type": "log"]], rows: [["1", "5"], ["2", "50"]])
        let bottom = try XCTUnwrap(labelY("10", in: log)), top = try XCTUnwrap(labelY("100", in: log))
        XCTAssertEqual((bottom - centers(log)[0].y) / (bottom - top), log10(5) - 1, accuracy: 0.001, "past the bottom, not at it")
        let root = scaled(["chartYScale": ["domain": [4, 100], "type": "squareRoot"]], rows: [["1", "1"], ["2", "100"]])
        let found = centers(root), y25 = try XCTUnwrap(labelY("25", in: root))
        let length = (y25 - found[1].y) / (1 - 0.375)
        XCTAssertEqual(found[0].y, y25 + length * (0.375 + 0.125), accuracy: 0.001, "1 is 1/8 of the length under the low end, 25 is 3/8 over it")
    }

    func testAPowerIsThePlainPowerOfANegative() throws {
        let primitives = scaled(["chartYScale": ["domain": [1, 10], "type": ["power": ["exponent": 2]]]], rows: [["1", "-3"], ["2", "3"]])
        let found = centers(primitives)
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(found[0].y, found[1].y, accuracy: 0.001)
    }

    func testAValueWithNoPlaceOnItsScaleIsNotDrawn() {
        XCTAssertEqual(centers(scaled(["chartYScale": ["domain": [1, 1000], "type": "log"]], rows: [["1", "100"], ["2", "0"], ["3", "-5"]])).count, 1)
        XCTAssertEqual(centers(scaled(["chartYScale": ["domain": [0, 100], "type": "squareRoot"]], rows: [["1", "25"], ["2", "-4"], ["3", "4"]])).count, 2)
        XCTAssertEqual(centers(scaled(["chartYScale": ["domain": [1, 10], "type": ["power": ["exponent": -1]]]], rows: [["1", "2"], ["2", "0"]])).count, 1)
    }

    func testAValueWithNoPlaceOnItsScaleBreaksALine() {
        let mark: [String: Any] = ["type": "LineMark", "x": value("Day", "$day"), "y": value("High", "$high")]
        let primitives = layout(chart([mark], ["chartYScale": ["domain": [1, 1000], "type": "log"]]), rows: [["a", "100"], ["b", "0"], ["c", "10"], ["d", "50"]])
        let moves = primitives.flatMap { primitive -> [ChartPoint] in
            guard case .path(let elements, _, _) = primitive else { return [] }
            return elements.compactMap { element in
                if case .move(let point) = element { return point } else { return nil }
            }
        }
        XCTAssertEqual(moves.count, 1, "the piece from c to d, and a alone draws nothing")
    }

    func testAStackedAreaDrawsOnlyTheLayersWithAPlaceOnAScaleWithoutZero() {
        let mark: [String: Any] = ["type": "AreaMark", "x": value("Day", "$day"), "y": value("High", "$high"), "foregroundStyle": ["by": value("Team", "$team")]]
        let primitives = layout(chart([mark], ["chartYScale": ["domain": [1, 1000], "type": "log"]]), rows: [["a", "10", "p"], ["a", "90", "q"], ["b", "20", "p"], ["b", "80", "q"]])
        let fills = primitives.filter { primitive in
            if case .fill = primitive { return true } else { return false }
        }
        XCTAssertEqual(fills.count, 1, "the upper layer, which stands on the lower")
    }

    func testAReversedXAxisEndsEachLabelAtItsTick() throws {
        let primitives = scaled(["chartXScale": ["domain": ["automatic": ["reversed": true]]]], rows: [["0", "1"], ["10", "1"]])
        let labels = primitives.compactMap { primitive -> (text: String, x: Double)? in
            if case .text(let text, let position, let alignment, _) = primitive, alignment.y == 0 { return (text, position.x) } else { return nil }
        }
        XCTAssertEqual(labels.map(\.text), ["0", "5"], "10 would pass the plot's edge")
        let found = centers(primitives)
        XCTAssertEqual(labels[0].x + 6, found[0].x - 4, accuracy: 0.001, "6 wide, 4 before the tick")
        XCTAssertEqual(labels[1].x + 6, (found[0].x + found[1].x) / 2 - 4, accuracy: 0.001)
    }

    func testADomainOfOneValueHasNoTicksAndPutsMarksInTheMiddle() {
        XCTAssertEqual(yLabels(["domain": [5, 5]], values: ["5", "6"]), [])
        XCTAssertEqual(yLabels(["domain": [5.5, 5.5]], values: ["5"]), [])
        XCTAssertEqual(yLabels(["domain": ["automatic": ["includesZero": false]]], values: ["50", "50"]), [])
        XCTAssertEqual(yLabels([:], values: ["0", "0"]), [])
        XCTAssertEqual(yLabels(["type": "symmetricLog"], values: ["0", "0"]), [])
        let found = centers(scaled(["chartYScale": ["domain": [5, 5]]], rows: [["1", "5"], ["2", "6"]]))
        XCTAssertEqual(found[0].y, found[1].y, accuracy: 0.001)
    }

    func testADateAxisOfOneInstantHasNoTicks() {
        let columns: [Any] = [["name": "when", "type": "date"], ["name": "high", "type": "number"]]
        let mark: [String: Any] = ["type": "PointMark", "x": value("When", "$when"), "y": value("High", "$high")]
        let description: [String: Any] = ["columns": columns, "content": [["type": "ForEach", "content": [mark]]]]
        let found = layout(description, rows: [["2026-02-10", "1"]]).compactMap { primitive -> String? in
            if case .text(let text, _, let alignment, _) = primitive, alignment.y == 0 { return text } else { return nil }
        }
        XCTAssertEqual(found, [])
    }

    func testABandAxisOfNoWidthDoesNotStopTheApp() {
        let scales: [[String: Any]] = [["range": [0, 1e-300]], ["range": [5, 5]], ["range": [0, 1e308]]]
        for scale in scales {
            _ = layout(chart([bar], ["chartXScale": scale]), rows: [["Mon", "3"], ["Tue", "4"]])
            let across: [String: Any] = ["type": "BarMark", "y": value("Day", "$day"), "x": value("High", "$high")]
            _ = layout(chart([across], ["chartYScale": scale]), rows: [["Mon", "3"], ["Tue", "4"]])
        }
    }

    // MARK: - Axis marks

    private func axisMarks(_ y: [String: Any]? = nil, x: [String: Any]? = nil, rows: [[String]] = [["10", "120"], ["90", "180"]]) -> [ChartPrimitive] {
        var extra: [String: Any] = [:]
        if let y { extra["chartYAxis"] = [y.merging(["type": "AxisMarks"]) { $1 }] }
        if let x { extra["chartXAxis"] = [x.merging(["type": "AxisMarks"]) { $1 }] }
        var description = numbers([point])
        description.merge(extra) { $1 }
        return layout(description, rows: rows)
    }

    private func lines(_ primitives: [ChartPrimitive]) -> [(from: ChartPoint, to: ChartPoint, ink: ChartInk, stroke: ChartStroke)] {
        primitives.compactMap { primitive in
            if case .line(let from, let to, let ink, let stroke) = primitive { return (from, to, ink, stroke) } else { return nil }
        }
    }

    func testDefaultMarksDrawAsAnAxisWithoutAnyAxisMarks() {
        XCTAssertEqual(axisMarks(), axisMarks(["preset": "automatic"]), "an AxisMarks that says nothing changes nothing")
    }

    func testExplicitValuesChooseTheTicksAndLeaveTheDomain() throws {
        let plain = axisMarks()
        let chosen = axisMarks(["values": [0, 50, 200, 5000]])
        XCTAssertEqual(Array(texts(chosen).prefix(3)), ["0", "50", "200"], "and 5000 is past the domain")
        XCTAssertEqual(centers(chosen), centers(plain).map { ChartPoint(x: $0.x, y: $0.y) }, "the marks stay where they were")
    }

    func testAStrideTakesTheMultiplesInTheDomain() {
        XCTAssertEqual(Array(texts(axisMarks(x: ["values": ["stride": ["by": 25]]])).suffix(4)), ["0", "25", "50", "75"], "and 100 passes the plot's end")
    }

    func testADesiredCountIsTheTicksAnAxisAimsFor() {
        // Measured: up to 180, eight ticks aimed for is every 25.
        XCTAssertEqual(ChartTicks.step(0, 180, widening: true, ideal: 8), 25)
        XCTAssertEqual(ChartTicks.step(0, 90, widening: true, ideal: 2), 100)
        let found = texts(axisMarks(["values": ["automatic": ["desiredCount": 8]]]))
        XCTAssertEqual(Array(found.prefix(3)), ["0", "25", "50"])
    }

    func testAPositionMovesLabelsAndTheirRoom() throws {
        let plain = axisMarks()
        let leading = axisMarks(["position": "leading"])
        XCTAssertLessThan(centers(plain)[0].x, centers(leading)[0].x, "labels on the leading side push the plot in")
        let top = axisMarks(x: ["position": "top"])
        XCTAssertGreaterThan(centers(top)[0].y, centers(plain)[0].y, "and on top push it down")
    }

    func testAFormatWritesTheLabels() {
        let found = texts(axisMarks(["format": "percent"]))
        XCTAssertTrue(found.contains { $0.hasPrefix("percent") }, "\(found)")
    }

    func testAStrokeAppliesToGridlines() {
        let dashed = ["lineWidth": 1, "dash": [4, 2]] as [String: Any]
        let found = lines(axisMarks(["stroke": dashed]))
        XCTAssertTrue(found.contains { $0.stroke == ChartStroke(dash: [4, 2]) })
    }

    func testMarksWithContentDrawOnlyThat() {
        let labelsOnly = axisMarks(["content": [["type": "AxisValueLabel"]]])
        XCTAssertFalse(lines(labelsOnly).contains { $0.from.y == $0.to.y }, "no gridlines")
        XCTAssertTrue(texts(labelsOnly).contains("200"))
        let linesOnly = axisMarks(["content": [["type": "AxisGridLine"]]])
        XCTAssertFalse(texts(linesOnly).contains("200"), "no labels")
    }

    func testEmptyContentDrawsNothingAndTakesNoRoom() {
        let plain = axisMarks()
        let none = axisMarks(["content": [Any]()])
        XCTAssertFalse(texts(none).contains("200"))
        XCTAssertGreaterThan(centers(none)[0].x, centers(plain)[0].x, "the plot takes the labels' room")
    }

    func testAnItemsStyleIsItsOwn() {
        let mark: [String: Any] = ["type": "BarMark", "x": value("Day", "$day"), "y": value("High", "$high")]
        let axis: [String: Any] = ["type": "AxisMarks", "content": [
            ["type": "AxisGridLine", "stroke": ["lineWidth": 2], "foregroundStyle": "orange"],
            ["type": "AxisTick", "length": 12, "foregroundStyle": "green"],
            ["type": "AxisValueLabel", "foregroundStyle": "red"],
        ]]
        let primitives = layout(chart([mark], ["chartXAxis": [axis]]), rows: [["Mon", "1"], ["Tue", "2"]])
        let found = lines(primitives)
        XCTAssertEqual(found.filter { $0.ink == .color(.named(.orange)) }.count, 3, "at the edges of two bands")
        let ticks = found.filter { $0.ink == .color(.named(.green)) }
        XCTAssertEqual(ticks.count, 3)
        XCTAssertEqual(ticks.first.map { $0.to.y - $0.from.y }, 12)
        let inks = primitives.compactMap { primitive -> ChartInk? in
            if case .text("Mon", _, _, let ink) = primitive { return ink } else { return nil }
        }
        XCTAssertEqual(inks, [.color(.named(.red))])
    }

    func testAnAnchorPlacesALabelInItsBand() throws {
        let mark: [String: Any] = ["type": "BarMark", "x": value("Day", "$day"), "y": value("High", "$high")]
        func labelX(_ anchor: String?) -> Double? {
            var label: [String: Any] = ["type": "AxisValueLabel"]
            label["anchor"] = anchor
            let primitives = layout(chart([mark], ["chartXAxis": [["type": "AxisMarks", "content": [label]]]]), rows: [["Mon", "1"], ["Tue", "2"]])
            return primitives.compactMap { primitive -> Double? in
                if case .text("Mon", let position, let alignment, _) = primitive { return position.x - alignment.x * 18 } else { return nil }
            }.first
        }
        let center = try XCTUnwrap(labelX(nil)), trailing = try XCTUnwrap(labelX("topTrailing")), leading = try XCTUnwrap(labelX("topLeading"))
        XCTAssertEqual(leading, center, "measured on macOS 27: only the trailing corners move it")
        XCTAssertLessThan(center, trailing)
    }

    func testDateFormatsBecomeSkeletons() {
        XCTAssertEqual(ChartDateFormat.fields([.monthAbbreviated, .dayDefaultDigits]).skeleton, "MMMd")
        XCTAssertEqual(ChartDateFormat.styles(date: .long, time: .shortened).skeleton, "yMMMMdjm")
        XCTAssertEqual(ChartDateFormat.styles(date: .omitted, time: .standard).skeleton, "jms")
    }

    func testChosenValuesShareTheDecimalsTheyNeed() {
        XCTAssertEqual(ChartTicks.fractionDigits(of: [0.5, 1.25]), 2, "they show 0.50 and 1.25")
        XCTAssertEqual(ChartTicks.fractionDigits(of: [1, 2]), 0)
        XCTAssertEqual(ChartTicks.fractionDigits(of: [0, 0.25, 0.5]), 2)
        XCTAssertEqual(ChartTicks.fractionDigits(of: [0.1 + 0.2]), 1, "a step's sum is not 17 decimals long")
        XCTAssertEqual(ChartTicks.fractionDigits(of: [1e-30]), 15)
        var digits: [Double: Int] = [:]
        var recording = metrics
        recording.number = { value, places in
            digits[value] = places
            return String(value)
        }
        var description = numbers([point])
        description["chartYScale"] = ["domain": [0, 1]]
        description["chartYAxis"] = [["type": "AxisMarks", "values": ["stride": ["by": 0.25]]]]
        let spec = ChartDescription.parse(description, logger: nil).spec
        _ = ChartLayout.primitives(spec, marks: ChartMarkResolver.resolve(spec, rows: [["1", "0.5"]]), width: 306, height: 220, metrics: recording)
        XCTAssertEqual(digits[0.75], 2, "0.75, where the step's own decimals would write 0.8")
    }

    func testAStrideWithNoMultiplesInTheDomainHasNoTicks() {
        XCTAssertEqual(ChartTicks.multiples(of: 1000, 120, 180), [])
        let found = scaled(["chartYScale": ["domain": [120, 180]], "chartYAxis": [["type": "AxisMarks", "values": ["stride": ["by": 1000]]]]],
                           rows: [["10", "120"], ["90", "180"]])
        XCTAssertEqual(found.compactMap { primitive -> String? in
            if case .text(let text, _, let alignment, _) = primitive, alignment.y == 0.5 { return text } else { return nil }
        }, [], "not the ends of the domain")
    }

    func testAStridePastTheLimitIsAutomatic() {
        // Int(intervals) would stop the app here.
        XCTAssertEqual(ChartTicks.multiples(of: 1e-300, 0, 180), [])
        XCTAssertEqual(ChartTicks.multiples(of: 1e-7, 0, 900), [])
        XCTAssertEqual(ChartTicks.multiples(of: 1, 0, 1000).count, 1001)
        XCTAssertEqual(ChartTicks.multiples(of: 1, 0, 1001), [], "the limit, as Swift Charts' own")
        let tiny = texts(axisMarks(["values": ["stride": ["by": 1e-300]]]))
        XCTAssertEqual(tiny, texts(axisMarks()))
        XCTAssertEqual(texts(axisMarks(["values": ["stride": ["by": 0.01]]])), texts(axisMarks()), "18,000 marks")
        XCTAssertEqual(texts(axisMarks(["values": (0...2000).map { Double($0) * 0.1 }])), texts(axisMarks()), "a list of 2,000 in the domain")
        XCTAssertEqual(Array(texts(axisMarks(["values": (0...1000).map { Double($0) * 100 }])).prefix(3)), ["0", "100", "200"], "2,000 past it are not ticks")
    }

    func testAOneValueDomainHasNoTicksForACountOrAStride() {
        let domain: [String: Any] = ["chartYScale": ["domain": [5, 5]]]
        func yLabels(_ axis: [String: Any]) -> [String] {
            let description = numbers([point]).merging(domain) { $1 }.merging(["chartYAxis": [axis]]) { $1 }
            return layout(description, rows: [["1", "5"]]).compactMap { primitive -> String? in
                if case .text(let text, _, let alignment, _) = primitive, alignment.y == 0.5 { return text } else { return nil }
            }
        }
        XCTAssertEqual(yLabels(["type": "AxisMarks", "values": ["automatic": ["desiredCount": 8]]]), [])
        XCTAssertEqual(yLabels(["type": "AxisMarks", "values": ["stride": ["by": 1]]]), [])
    }

    func testACountOfTicksMeansNothingOnALogScale() {
        let logScale: [String: Any] = ["chartYScale": ["type": "log", "domain": [1, 1000]]]
        func labels(_ extra: [String: Any]) -> [String] {
            texts(layout(numbers([point]).merging(logScale) { $1 }.merging(extra) { $1 }, rows: [["1", "2"], ["2", "900"]]))
        }
        XCTAssertEqual(labels(["chartYAxis": [["type": "AxisMarks", "values": ["automatic": ["desiredCount": 3]]]]]), labels([:]))
    }

    func testAListIsInTheAxissOrder() {
        // Written out of order, 0 would be left out as passing the label before it.
        XCTAssertEqual(Array(texts(axisMarks(x: ["values": [50, 0, 75]])).suffix(3)), ["0", "50", "75"])
    }

    func testTheDomainHoldsEveryAutomaticAxisMarks() throws {
        // Measured: over values to 90, four ticks reach 100 and eight stop at 90, in either order.
        func axis(_ marks: [[String: Any]]) -> [ChartPrimitive] {
            var description = numbers([point])
            description["chartYAxis"] = marks
            return layout(description, rows: [["10", "20"], ["50", "90"]])
        }
        let plain: [String: Any] = ["type": "AxisMarks"]
        let eight: [String: Any] = ["type": "AxisMarks", "values": ["automatic": ["desiredCount": 8]], "position": "leading"]
        let found = texts(axis([plain, eight]))
        XCTAssertEqual(Array(found.prefix(5)), ["0", "25", "50", "75", "100"], "as a plain axis ticks")
        XCTAssertEqual(Array(found.dropFirst(5).prefix(10)), ["0", "10", "20", "30", "40", "50", "60", "70", "80", "90"], "on its own steps")
        XCTAssertEqual(centers(axis([plain, eight]))[1].y, centers(axis([eight, plain]))[1].y, accuracy: 0.001)
        let alone = texts(axis([eight]))
        XCTAssertTrue(alone.contains("90"))
        XCTAssertFalse(alone.contains("100"))
        XCTAssertLessThan(centers(axis([eight]))[1].y, centers(axis([plain]))[1].y, "alone it stops at 90, so that point is higher")
    }

    func testAnEndThatIsNotRoundedStays() {
        // Measured: 125...178 steps by 25 and 20, and by 20 with both ends rounded.
        XCTAssertEqual(ChartTicks.widened(125, 178).ticks, [120, 140, 160, 180])
        let lower = ChartTicks.widened(125, 178, roundLower: false)
        XCTAssertEqual(lower.ticks, [125, 150, 175, 200])
        XCTAssertEqual(lower.lo, 125)
        XCTAssertEqual(lower.hi, 200)
        let upper = ChartTicks.widened(125, 178, roundUpper: false)
        XCTAssertEqual(upper.ticks, [120, 140, 160])
        XCTAssertEqual(upper.lo, 120)
        XCTAssertEqual(upper.hi, 178)
        XCTAssertEqual(ChartTicks.widened(0, 180, roundLower: false, roundUpper: false).ticks, [0, 50, 100, 150])
    }

    func testAnEndThatIsNotRoundedReachesThePlot() throws {
        let found = centers(axisMarks(["values": ["automatic": ["roundUpperBound": false]]]))
        let plain = centers(axisMarks())
        XCTAssertLessThan(try XCTUnwrap(found.map(\.y).min()), try XCTUnwrap(plain.map(\.y).min()), "180 is the top now, not 200")
    }

    func testANameListOnBandsChangesNothing() {
        let mark: [String: Any] = ["type": "BarMark", "x": value("Day", "$day"), "y": value("High", "$high")]
        let rows = [["Mon", "1"], ["Tue", "2"], ["Wed", "3"]]
        let named = layout(chart([mark], ["chartXAxis": [["type": "AxisMarks", "values": ["Tue"]]]]), rows: rows)
        XCTAssertEqual(named, layout(chart([mark]), rows: rows), "measured on macOS 27")
    }

    func testLinesOnBandsStayAtTheEdgesWhenCentered() {
        let mark: [String: Any] = ["type": "BarMark", "x": value("Day", "$day"), "y": value("High", "$high")]
        func positions(_ centered: Bool?) -> [Double] {
            var line: [String: Any] = ["type": "AxisGridLine", "foregroundStyle": "orange"]
            line["centered"] = centered
            let primitives = layout(chart([mark], ["chartXAxis": [["type": "AxisMarks", "content": [line]]]]), rows: [["Mon", "1"], ["Tue", "2"]])
            return lines(primitives).filter { $0.ink == .color(.named(.orange)) }.map(\.from.x)
        }
        XCTAssertEqual(positions(true), positions(nil))
        XCTAssertEqual(positions(false), positions(nil))
    }

    func testCustomLinesAreDashedOnXAndOnBandsAndPlainOnANumberY() {
        let dash = ChartStroke(lineWidth: 1, dash: [3, 3])
        let x = axisMarks(x: ["content": [["type": "AxisGridLine", "foregroundStyle": "orange"], ["type": "AxisTick", "foregroundStyle": "orange"]]])
        XCTAssertTrue(lines(x).filter { $0.ink == .color(.named(.orange)) }.allSatisfy { $0.stroke == dash })
        let y = axisMarks(["content": [["type": "AxisGridLine", "foregroundStyle": "orange"], ["type": "AxisTick", "foregroundStyle": "orange"]]])
        XCTAssertTrue(lines(y).filter { $0.ink == .color(.named(.orange)) }.allSatisfy { $0.stroke == ChartStroke() })
    }

    func testEveryEntryOfAnAxisMarksDraws() {
        let found = texts(axisMarks(["content": [["type": "AxisValueLabel", "format": "percent"], ["type": "AxisValueLabel", "format": "integer"]]]))
        XCTAssertTrue(found.contains { $0.hasPrefix("percent") }, "\(found)")
        XCTAssertTrue(found.contains { $0.hasPrefix("integer") }, "\(found)")
    }

    func testATicksGivenLengthAddsToTheRoomAndMovesNoLabel() throws {
        func marks(_ x: [Any]) -> [ChartPrimitive] { axisMarks(x: ["content": x]) }
        let label: [String: Any] = ["type": "AxisValueLabel"], tick: [String: Any] = ["type": "AxisTick", "length": 12]
        let plain = marks([label]), ticked = marks([tick, label])
        let plainY = try XCTUnwrap(labelY("25", in: plain)), tickedY = try XCTUnwrap(labelY("25", in: ticked))
        XCTAssertEqual(plainY - tickedY, 12, accuracy: 0.001, "the plot ends 12 sooner and the label keeps its place under it")
        XCTAssertLessThanOrEqual(try XCTUnwrap(lines(marks([tick])).map(\.to.y).max()), 220, "a tick alone stays on the chart")
        let onY = axisMarks(["content": [tick]])
        XCTAssertLessThanOrEqual(try XCTUnwrap(lines(onY).map { max($0.from.x, $0.to.x) }.max()), 306)
    }

    func testAnAutomaticTickOnYTakesRoom() throws {
        let tick: [String: Any] = ["type": "AxisTick"], label: [String: Any] = ["type": "AxisValueLabel"]
        let plain = axisMarks(["content": [label]]), ticked = axisMarks(["content": [tick, label]])
        XCTAssertEqual(try XCTUnwrap(centers(plain).first?.x) - (try XCTUnwrap(centers(ticked).first?.x)), 4 * 0.1, accuracy: 0.001, "the marks move as the plot narrows by 4")
    }

    func testATicksLabelLengthCrossesTheLabels() throws {
        let tick: [String: Any] = ["type": "AxisTick", "length": "longestLabel", "foregroundStyle": "orange"]
        let found = lines(axisMarks(["content": [tick, ["type": "AxisValueLabel"]]])).filter { $0.ink == .color(.named(.orange)) }
        let first = try XCTUnwrap(found.first)
        XCTAssertEqual(first.to.x - first.from.x, 18 + 4, accuracy: 0.001, "the width of 200 and the gap, on a y axis")
    }

    func testAnAnchorPlacesANumbersLabel() throws {
        func place(_ axis: [String: Any], _ text: String) -> (position: ChartPoint, alignment: ChartPoint)? {
            let description: [String: Any] = ["chartXAxis": "hidden", "chartYAxis": [axis.merging(["type": "AxisMarks"]) { $1 }]]
            return scaled(description, rows: [["10", "120"], ["90", "180"]]).lazy.compactMap { primitive -> (position: ChartPoint, alignment: ChartPoint)? in
                if case .text(text, let position, let alignment, _) = primitive { return (position, alignment) } else { return nil }
            }.first
        }
        func anchored(_ anchor: String, position: String? = nil) -> [String: Any] {
            var axis: [String: Any] = ["content": [["type": "AxisValueLabel", "anchor": anchor]]]
            axis["position"] = position
            return axis
        }
        let plain = try XCTUnwrap(place(["content": [["type": "AxisValueLabel"]]], "100"))
        let top = try XCTUnwrap(place(anchored("top"), "100"))
        XCTAssertEqual(top.position.y, plain.position.y + 4, accuracy: 0.001)
        XCTAssertEqual(top.alignment.y, 0)
        XCTAssertNil(place(anchored("top"), "0"), "it would pass the plot's bottom")
        XCTAssertNil(place(anchored("bottom"), "200"), "and this its top")
        let inside = try XCTUnwrap(place(anchored("trailing"), "100"))
        XCTAssertEqual(inside.position.x, plain.position.x - 8, accuracy: 0.001, "the other side of the plot's edge")
        XCTAssertEqual(inside.alignment.x, 1)
        XCTAssertEqual(try XCTUnwrap(place(anchored("leading"), "100")).position.x, plain.position.x, "the side away from the plot does nothing")
        let leading = try XCTUnwrap(place(anchored("leading", position: "leading"), "100"))
        XCTAssertEqual(leading.alignment.x, 0, "on the leading edge it is this side that goes in")
    }

    func testAnAnchorOnXMovesOnlyTheCorners() throws {
        func place(_ anchor: String?, _ text: String) -> (position: ChartPoint, alignment: ChartPoint)? {
            var label: [String: Any] = ["type": "AxisValueLabel"]
            label["anchor"] = anchor
            return axisMarks(x: ["content": [label]]).lazy.compactMap { primitive -> (position: ChartPoint, alignment: ChartPoint)? in
                if case .text(text, let position, let alignment, _) = primitive { return (position, alignment) } else { return nil }
            }.first
        }
        let plain = try XCTUnwrap(place(nil, "25"))
        for anchor in ["leading", "top", "center", "trailing", "bottom", "topLeading"] {
            XCTAssertEqual(try XCTUnwrap(place(anchor, "25")).position, plain.position, anchor)
        }
        let trailing = try XCTUnwrap(place("topTrailing", "25"))
        XCTAssertEqual(trailing.position.x, plain.position.x - 8 - 12, accuracy: 0.001, "it ends before its tick")
        let inside = try XCTUnwrap(place("bottomLeading", "25"))
        XCTAssertEqual(inside.position.x, plain.position.x, accuracy: 0.001)
        XCTAssertEqual(inside.position.y, plain.position.y - 8, accuracy: 0.001, "inside the plot")
        XCTAssertEqual(inside.alignment.y, 1)
    }

    func testACenteredLabelSitsBetweenItsTicks() throws {
        func starts(_ centered: Bool) -> [String: Double] {
            let label: [String: Any] = ["type": "AxisValueLabel", "centered": centered]
            let primitives = axisMarks(x: ["values": [0, 10, 60], "content": [label]])
            return Dictionary(primitives.compactMap { primitive -> (String, Double)? in
                if case .text(let text, let position, let alignment, _) = primitive, alignment.y == 0 { return (text, position.x) } else { return nil }
            }, uniquingKeysWith: { first, _ in first })
        }
        let plain = starts(false), centered = starts(true)
        let zero = try XCTUnwrap(plain["0"]), ten = try XCTUnwrap(plain["10"])
        let sixty = try XCTUnwrap(plain["60"])
        XCTAssertEqual(try XCTUnwrap(centered["0"]) + 3, (zero - 4 + ten - 4) / 2, accuracy: 0.001, "the middle of 0 and 10")
        XCTAssertEqual(try XCTUnwrap(centered["10"]) + 6, (ten - 4 + sixty - 4) / 2, accuracy: 0.001, "the middle of 10 and 60")
        XCTAssertEqual(centered["60"], plain["60"], "the last has no next tick")
    }

    func testBothDateStylesOmittedIsANumericDateAndAShortTime() {
        XCTAssertEqual(ChartDateFormat.styles(date: .omitted, time: .omitted).skeleton, "yMdjm")
    }

    func testACalendarStrideTicksOnItsUnit() {
        let dates: [String: Any] = ["columns": [["name": "d", "type": "date"], ["name": "y", "type": "number"]],
                                    "chartXAxis": [["type": "AxisMarks", "values": ["stride": ["by": "weekOfYear", "count": 2]],
                                                    "format": ["dateTime": ["month": "abbreviated", "day": "defaultDigits"]]]],
                                    "content": [["type": "ForEach", "content": [["type": "PointMark", "x": value("D", "$d"), "y": value("Y", "$y")]]]]]
        let found = texts(layout(dates, rows: [["2026-08-03", "3"], ["2026-09-14", "5"]]))
        XCTAssertGreaterThanOrEqual(found.filter { $0 == "dMMM" }.count, 2, "\(found)")
    }

    // MARK: - Weeks

    func testAWeekStartsOnTheCalendarsFirstDay() throws {
        let saved = ChartDates.calendar
        defer { ChartDates.calendar = saved }
        let wednesday = try XCTUnwrap(saved.date(from: DateComponents(year: 2026, month: 8, day: 5, hour: 12)))
        ChartDates.calendar.firstWeekday = 1
        XCTAssertEqual(saved.component(.day, from: ChartDates.bin(wednesday, .weekOfYear).start), 2, "Sunday, August 2")
        ChartDates.calendar.firstWeekday = 2
        XCTAssertEqual(saved.component(.day, from: ChartDates.bin(wednesday, .weekOfYear).start), 3, "Monday, August 3")
    }

    // MARK: - Axes

    func testAHiddenAxisDrawsNoLabels() {
        let primitives = layout(chart([bar], ["chartXAxis": "hidden", "chartYAxis": "hidden"]), rows: [["Mon", "1"]])
        XCTAssertEqual(texts(primitives), [])
        XCTAssertEqual(rects(primitives).count, 1)
    }

    func testCategoryLabelsTooWideForTheirBandShowEveryFew() {
        let rows = (0..<20).map { ["Category \($0)", "1"] }
        let shown = texts(layout(chart([bar]), rows: rows)).filter { $0.hasPrefix("Category") }
        XCTAssertGreaterThan(shown.count, 1)
        XCTAssertLessThan(shown.count, 20)
    }

    // MARK: - Categories on y

    private var sideways: [String: Any] { ["type": "BarMark", "x": value("High", "$high"), "y": value("Day", "$day")] }

    private func textPosition(_ label: String, in primitives: [ChartPrimitive]) -> ChartPoint? {
        primitives.compactMap { primitive -> ChartPoint? in
            if case .text(label, let position, _, _) = primitive { return position } else { return nil }
        }.first
    }

    func testCategoryLabelsOnYTakeNoRoomAndSitOnTheirBandsTopLine() throws {
        let primitives = layout(chart([sideways]), rows: [["Mon", "1"], ["Tue", "2"]], height: 114)
        let found = rects(primitives)
        XCTAssertEqual(found[1].x + found[1].width, 306, accuracy: 0.001, "the plot takes the whole width: 2 is the top of 0...2")
        let mon = try XCTUnwrap(textPosition("Mon", in: primitives)), tue = try XCTUnwrap(textPosition("Tue", in: primitives))
        XCTAssertEqual(mon.x, 4, accuracy: 0.001, "inside the plot")
        let band = tue.y - mon.y
        XCTAssertEqual(band, 50, accuracy: 0.001, "100 of plot in two bands: 14 below it, none above")
        XCTAssertEqual(mon.y, 0, accuracy: 0.001, "on the top line, the chart's top")
    }

    func testAPositionOnYMovesCategoryLabelsAndTakesNoRoom() throws {
        let axis: [String: Any] = ["chartYAxis": [["type": "AxisMarks", "position": "trailing"]]]
        let primitives = layout(chart([sideways], axis), rows: [["Mon", "1"], ["Tue", "2"]])
        XCTAssertEqual(try XCTUnwrap(textPosition("Mon", in: primitives)).x, 310, accuracy: 0.001, "past the plot, clipped by the chart")
        let leading: [String: Any] = ["chartYAxis": [["type": "AxisMarks", "position": "leading"]]]
        XCTAssertEqual(layout(chart([sideways], leading), rows: [["Mon", "1"]]), layout(chart([sideways]), rows: [["Mon", "1"]]), "leading is the default")
    }

    func testABarOnYSitsBelowItsLabelsRow() throws {
        // Measured with labels of 14: bands of 37.3 give a bar of 13.5, 27.6 down its band. The row
        // is a label and its gap, here 14.
        let found = rects(layout(chart([sideways]), rows: [["Mon", "1"], ["Tue", "2"], ["Wed", "3"]], height: 126))
        let band = (126 - 14.0) / 3
        XCTAssertEqual(found[0].height, (band - 14) * 0.7, accuracy: 0.001)
        XCTAssertEqual(found[0].y + found[0].height / 2, 14 + (band - 14) / 2, accuracy: 0.001)
    }

    func testABarOnATightYAxisHasTheSizeOfTheMissingRoomAndRunsPastItsBand() {
        // Measured with a row of 18: bands of 12 give a bar of 4, 15 down; of 16 a bar of 1, 17 down.
        let rows = ["A", "B", "C", "D", "E", "F"].map { [$0, "1"] }
        let found = rects(layout(chart([sideways]), rows: rows, height: 86))
        let band = (86 - 14.0) / 6
        XCTAssertEqual(found[0].height, (14 - band) * 0.7, accuracy: 0.001)
        XCTAssertEqual(found[0].y + found[0].height / 2, 14 + (band - 14) / 2, accuracy: 0.001)
    }

    func testABarWithNoRoomAtAllHasTheSizeOfOneWithNoBand() {
        // Measured: a band as wide as the row gives the 8 of a bar on a plain axis.
        let found = rects(layout(chart([sideways], ["chartYScale": ["range": [0, 28]]]), rows: [["Mon", "1"], ["Tue", "2"]]))
        XCTAssertEqual(found[0].height, 8, accuracy: 0.001)
    }

    func testAnotherMarkStaysAtTheBandsCenter() {
        let mark: [String: Any] = ["type": "PointMark", "x": value("High", "$high"), "y": value("Day", "$day")]
        let found = centers(layout(chart([mark]), rows: [["Mon", "1"], ["Tue", "2"]], height: 114))
        XCTAssertEqual(found[0].y, 50 / 2, accuracy: 0.001)
    }

    func testABarOfAnyHeightTakesWhatTheRowLeaves() {
        func first(_ height: Any) -> ChartRect {
            var mark = sideways
            mark["height"] = height
            return rects(layout(chart([mark]), rows: [["Mon", "1"], ["Tue", "2"]], height: 114))[0]
        }
        let room = 50 - 14.0, middle = 14 + room / 2
        let fixed = first(10), ratio = first(["ratio": 0.5]), inset = first(["inset": 2])
        XCTAssertEqual(fixed.height, 10)
        XCTAssertEqual(ratio.height, room / 2, accuracy: 0.001)
        XCTAssertEqual(inset.height, room - 4, accuracy: 0.001)
        for rect in [fixed, ratio, inset] {
            XCTAssertEqual(rect.y + rect.height / 2, middle, accuracy: 0.001, "centered in what is left, whatever its size")
        }
    }

    func testAnInsetPastATightBandsRoomCountsByItsSize() {
        // Measured with a row of 18: an inset of 2 on bands of 12 gives a bar of 10, and on bands of 20 one of 2.
        var mark = sideways
        mark["height"] = ["inset": 2]
        let found = rects(layout(chart([mark], ["chartYScale": ["range": [0, 16]]]), rows: [["Mon", "1"], ["Tue", "2"]]))
        XCTAssertEqual(found[0].height, 10, accuracy: 0.001, "6 less than the row of 14, and 4 of inset")
    }

    func testNoLabelsOnYBandsMeansNoRow() {
        let rows = [["Mon", "1"], ["Tue", "2"]]
        let hidden = rects(layout(chart([sideways], ["chartYAxis": "hidden"]), rows: rows, height: 114))
        XCTAssertEqual(hidden[0].height, 50 * 0.7, accuracy: 0.001)
        XCTAssertEqual(hidden[0].y + hidden[0].height / 2, 25, accuracy: 0.001)
        let lines: [String: Any] = ["chartYAxis": [["type": "AxisMarks", "content": [["type": "AxisGridLine"]]]]]
        let plain = rects(layout(chart([sideways], lines), rows: rows, height: 114))
        XCTAssertEqual(plain[0].height, 50 * 0.7, accuracy: 0.001, "no labels, so no row either")
        let onlyLabels: [String: Any] = ["chartYAxis": [["type": "AxisMarks", "content": [["type": "AxisValueLabel"]]]]]
        let labeled = rects(layout(chart([sideways], onlyLabels), rows: rows, height: 114))
        XCTAssertEqual(labeled[0].height, (50 - 14) * 0.7, accuracy: 0.001)
    }

    func testAnAnchorMovesACategoryLabelOnY() throws {
        func place(_ anchor: String, position: String = "automatic") throws -> ChartPoint {
            let label: [String: Any] = ["type": "AxisValueLabel", "anchor": anchor]
            let axis: [String: Any] = ["chartYAxis": [["type": "AxisMarks", "position": position, "content": [label]]]]
            return try XCTUnwrap(textPosition("Tue", in: layout(chart([sideways], axis), rows: [["Mon", "1"], ["Tue", "2"]], height: 114)))
        }
        let line = 50.0
        XCTAssertEqual(try place("top").x, 4, accuracy: 0.001)
        XCTAssertEqual(try place("top").y, line + 4, accuracy: 0.001, "under the line")
        XCTAssertEqual(try place("bottom").y, line - 4, accuracy: 0.001, "over the line")
        XCTAssertEqual(try place("leading").x, 4, accuracy: 0.001)
        XCTAssertEqual(try place("trailing").x, -4, accuracy: 0.001, "ending before the plot")
        XCTAssertEqual(try place("leading", position: "trailing").x, 310, accuracy: 0.001)
        XCTAssertEqual(try place("trailing", position: "trailing").x, 302, accuracy: 0.001, "ending inside the plot")
    }

    func testAnAnchorOnYBandsLeavesOutALabelPastThePlot() {
        let label: [String: Any] = ["type": "AxisValueLabel", "anchor": "bottom"]
        let axis: [String: Any] = ["chartYAxis": [["type": "AxisMarks", "content": [label]]]]
        let found = texts(layout(chart([sideways], axis), rows: [["Mon", "1"], ["Tue", "2"]], height: 118))
        XCTAssertFalse(found.contains("Mon"), "over the plot's top line, as on macOS 27")
        XCTAssertTrue(found.contains("Tue"))
    }

    func testTopAndBottomOnYBandsArePastTheTrailingEdge() throws {
        for position in ["top", "bottom"] {
            let axis: [String: Any] = ["chartYAxis": [["type": "AxisMarks", "position": position]]]
            XCTAssertEqual(try XCTUnwrap(textPosition("Mon", in: layout(chart([sideways], axis), rows: [["Mon", "1"]]))).x, 310, accuracy: 0.001)
        }
    }

    func testATickOnYBandsTakesRoomAtTheLeadingEdgeAndRunsIntoThePlot() {
        let axis: [String: Any] = ["chartYAxis": [["type": "AxisMarks", "content": [["type": "AxisTick"]]]]]
        let primitives = layout(chart([sideways], axis), rows: [["Mon", "1"], ["Tue", "2"]])
        let ticks = lines(primitives).filter { $0.from.y == $0.to.y }
        XCTAssertEqual(ticks.count, 3)
        XCTAssertTrue(ticks.allSatisfy { $0.from.x == 4 && $0.to.x == 8 && $0.stroke == ChartStroke() })
        XCTAssertEqual(rects(primitives)[0].x, 4, accuracy: 0.001)
        let trailing: [String: Any] = ["chartYAxis": [["type": "AxisMarks", "position": "trailing", "content": [["type": "AxisTick", "length": 10]]]]]
        let far = lines(layout(chart([sideways], trailing), rows: [["Mon", "1"], ["Tue", "2"]])).filter { $0.from.y == $0.to.y }
        XCTAssertTrue(far.allSatisfy { $0.from.x == 296 && $0.to.x == 286 }, "the plot ends 10 early and the tick runs back in")
    }

    func testAllCategoryLabelsOnYDrawHoweverTight() {
        let rows = (0..<20).map { ["Category \($0)", "1"] }
        XCTAssertEqual(texts(layout(chart([sideways]), rows: rows, height: 118)).filter { $0.hasPrefix("Category") }.count, 20, "Swift Charts lets them overlap")
    }

    func testGridlinesOnYBandsArePlainAndStopAtThePlot() {
        let primitives = layout(chart([sideways]), rows: [["Mon", "1"], ["Tue", "2"]])
        let across = lines(primitives).filter { $0.from.y == $0.to.y && $0.ink == ChartLayout.gridInk }
        XCTAssertEqual(across.count, 3)
        XCTAssertTrue(across.allSatisfy { $0.stroke == ChartStroke() })
        XCTAssertTrue(across.allSatisfy { $0.to.x == 306 })
    }

    func testThousandsOfBandsOnYThin() {
        let rows = (0..<5000).map { ["c\($0)", "1"] }
        let found = lines(layout(chart([sideways]), rows: rows, height: 120)).filter { $0.from.y == $0.to.y }
        XCTAssertLessThan(found.count, 200, "bands under a point apart")
    }

    // MARK: - Legend

    private var seriesBar: [String: Any] {
        ["type": "BarMark", "x": value("Day", "$day"), "y": value("High", "$high"), "foregroundStyle": ["by": value("Day", "$day")]]
    }

    private func legend(_ extra: [String: Any] = [:], names: [String] = ["Mon", "Tue"], width: Double = 306, height: Double = 220) -> [ChartPrimitive] {
        layout(chart([seriesBar], extra), rows: names.map { [$0, "2"] }, width: width, height: height)
    }

    private func dots(_ primitives: [ChartPrimitive]) -> [(center: ChartPoint, ink: ChartInk)] {
        primitives.compactMap { primitive in
            if case .symbol(_, let center, _, let ink) = primitive { return (center, ink) } else { return nil }
        }
    }

    /// The right end of the horizontal gridlines.
    private func plotEnd(_ primitives: [ChartPrimitive]) -> Double {
        primitives.compactMap { primitive -> Double? in
            if case .line(let from, let to, _, _) = primitive, from.y == to.y { return max(from.x, to.x) } else { return nil }
        }.max() ?? 0
    }

    /// Where each legend name starts: it is the text right of a dot.
    private func starts(_ primitives: [ChartPrimitive]) -> [String: ChartPoint] {
        var result: [String: ChartPoint] = [:]
        for primitive in primitives {
            if case .text(let text, let position, let alignment, _) = primitive, alignment == ChartPoint(x: 0, y: 0.5) {
                result[text] = position
            }
        }
        return result
    }

    func testASeriesGetsADotAndANameBelowTheChartInItsColor() {
        let primitives = legend()
        let dots = dots(primitives)
        XCTAssertEqual(dots.map(\.ink), [.color(ChartLayout.seriesColors[0]), .color(ChartLayout.seriesColors[1])])
        XCTAssertEqual(dots[0].center.x, 4, accuracy: 0.001, "it starts at the chart's edge")
        XCTAssertEqual(dots[0].center.y, 215, accuracy: 0.001, "and ends at the bottom")
        XCTAssertEqual(dots[1].center.x, 4 + 13 + 18 + 8, accuracy: 0.001, "a dot, its gap, a name of 18, a gap, a dot")
        XCTAssertEqual(starts(primitives)["Mon"]?.x ?? 0, 13, accuracy: 0.001)
    }

    func testALegendTakesItsRowAndGapFromThePlot() {
        func plotBottom(_ primitives: [ChartPrimitive]) -> Double {
            rects(primitives).map { $0.y + $0.height }.max() ?? 0
        }
        let hidden = legend(["chartLegend": "hidden"])
        XCTAssertEqual(plotBottom(hidden) - plotBottom(legend()), 14, accuracy: 0.001, "a row of 10 and 4 off")
    }

    func testAHiddenLegendAndOneWithNoSeriesDrawNothing() {
        XCTAssertTrue(dots(legend(["chartLegend": "hidden"])).isEmpty)
        let plain = layout(chart([bar], ["chartLegend": "visible"]), rows: [["Mon", "2"]])
        XCTAssertTrue(dots(plain).isEmpty, "marks without a series or a domain have no names to show")
        XCTAssertEqual(plain, layout(chart([bar]), rows: [["Mon", "2"]]))
    }

    func testADomainAloneGetsALegendOverMarksOfAFixedColor() {
        let fixed = ["type": "BarMark", "x": value("Day", "$day"), "y": value("High", "$high"), "foregroundStyle": "green"] as [String: Any]
        let scale: [String: Any] = ["domain": ["Up", "Down"], "range": ["red", "blue"]]
        let primitives = layout(chart([fixed], ["chartForegroundStyleScale": scale]), rows: [["Mon", "2"]])
        XCTAssertEqual(dots(primitives).map(\.ink), [.color(.named(.red)), .color(.named(.blue))])
        XCTAssertEqual(inks(primitives).first, .color(.named(.green)), "the marks keep theirs")
        XCTAssertNotNil(starts(primitives)["Up"])
        let named = layout(chart([fixed], ["chartForegroundStyleScale": ["domain": ["Up"]]]), rows: [["Mon", "2"]])
        XCTAssertEqual(dots(named).map(\.ink), [.color(ChartLayout.seriesColors[0])], "without a range the series colors")
        let hidden = layout(chart([fixed], ["chartForegroundStyleScale": scale, "chartLegend": "hidden"]), rows: [["Mon", "2"]])
        XCTAssertTrue(dots(hidden).isEmpty)
    }

    func testARangeAloneHasNoNamesToShow() {
        let fixed = ["type": "BarMark", "x": value("Day", "$day"), "y": value("High", "$high"), "foregroundStyle": "green"] as [String: Any]
        XCTAssertTrue(dots(layout(chart([fixed], ["chartForegroundStyleScale": ["range": ["red", "blue"]]]), rows: [["Mon", "2"]])).isEmpty)
    }

    func testOneSeriesStillGetsALegend() {
        XCTAssertEqual(dots(legend(names: ["Mon"])).count, 1)
    }

    func testTheScaleSetsTheOrderTheColorsAndNamesNotInTheRows() {
        let scale: [String: Any] = ["chartForegroundStyleScale": ["domain": ["Tue", "Wed", "Mon"], "range": ["red", "green", "blue"]]]
        let primitives = legend(scale)
        XCTAssertEqual(dots(primitives).map(\.ink), [.color(.named(.red)), .color(.named(.green)), .color(.named(.blue))])
        let starts = starts(primitives)
        XCTAssertLessThan(starts["Tue"]?.x ?? 0, starts["Wed"]?.x ?? 0)
        XCTAssertLessThan(starts["Wed"]?.x ?? 0, starts["Mon"]?.x ?? 0)
    }

    func testATopLegendSitsOutsideATitle() {
        let primitives = legend(["chartLegend": ["position": "top"], "chartXAxisLabel": ["text": "Title", "position": "top"]])
        XCTAssertEqual(dots(primitives)[0].center.y, 5, accuracy: 0.001)
        XCTAssertEqual(rects(primitives).map(\.y).min() ?? 0, 14 + 10 + 8, accuracy: 0.001, "the legend, the title and its spacing are above the plot")
    }

    func testABottomLegendSitsOutsideATitle() {
        let primitives = legend(["chartXAxisLabel": "Title"])
        XCTAssertLessThan(labelY("Title", in: primitives) ?? .infinity, dots(primitives)[0].center.y)
    }

    func testASideLegendTakesItsWidthAndStartsAtTheTop() {
        let hidden = legend(["chartLegend": "hidden"])
        let plain = rects(hidden)
        let trailing = legend(["chartLegend": ["position": "trailing"]])
        XCTAssertEqual(dots(trailing)[0].center.x, 306 - 31 + 4, accuracy: 0.001, "as wide as an entry, at the edge")
        XCTAssertEqual(dots(trailing)[0].center.y, 5, accuracy: 0.001)
        XCTAssertEqual(dots(trailing)[1].center.y, 5 + 18, accuracy: 0.001, "a row and its gap on")
        XCTAssertEqual(plotEnd(hidden) - plotEnd(trailing), 31 + 8, accuracy: 0.001, "an entry's width and a gap")
        let leading = legend(["chartLegend": ["position": "leading"]])
        XCTAssertEqual(dots(leading)[0].center.x, 4, accuracy: 0.001)
        XCTAssertGreaterThan(rects(leading)[0].x, plain[0].x, "the plot moved over")
    }

    func testASideLegendWiderThanTheChartStartsPastThePlotAndKeepsItsDots() {
        let name = "A name far longer than this chart is wide, or anything like it"
        let primitives = legend(["chartLegend": ["position": "trailing"]], names: [name], width: 120)
        let dot = dots(primitives)[0].center.x
        XCTAssertGreaterThan(dot, 0)
        XCTAssertGreaterThan(dot, plotEnd(primitives), "it runs off the far side, as on Apple")
    }

    func testAcrossTheEntriesWrapInColumnsThatLineUp() {
        // Entries are 13 + 6 per letter: 49, 31, 25, 67 with a gap of 8.
        let primitives = legend(names: ["Longer", "Sun", "ab", "Longest..."], width: 130)
        let starts = starts(primitives)
        XCTAssertEqual(starts["Longer"]?.y, starts["Sun"]?.y, "two fit a row")
        XCTAssertEqual(starts["Longer"]?.x, starts["ab"]?.x, "the columns line up")
        XCTAssertEqual(starts["Sun"]?.x, starts["Longest..."]?.x)
    }

    func testAColumnsWidthKeepsTheGridInsideTheChart() {
        // On their own, A and B fit one row, but a long name under A would push B past the edge.
        let primitives = legend(names: ["A", "B", "A long name here"], width: 60)
        XCTAssertEqual(starts(primitives)["A"]?.x, starts(primitives)["B"]?.x, "one column")
    }

    func testANameLongerThanTheChartKeepsItsRow() {
        XCTAssertEqual(dots(legend(names: ["A name longer than this chart is wide"], width: 60)).count, 1)
    }

    func testAtASideTheEntriesWrapByTheChartsHeight() {
        // Rows of 10 with 8 between: 3 fit 50, and a fourth needs 64.
        let primitives = legend(["chartLegend": ["position": "trailing"]], names: ["A", "B", "C", "D"], height: 50)
        let starts = starts(primitives)
        XCTAssertEqual(starts["A"]?.x, starts["C"]?.x)
        XCTAssertEqual(starts["D"]?.y, starts["A"]?.y, "the next column starts at the top")
        XCTAssertGreaterThan(starts["D"]?.x ?? 0, starts["A"]?.x ?? 0)
    }

    func testTheOverlayPositionsSitOnThePlotAndTakeNoRoom() throws {
        let plain = legend(["chartLegend": "hidden"])
        let hidden = try XCTUnwrap(rects(plain).first)
        let overlay = legend(["chartLegend": ["position": "overlay"]])
        XCTAssertEqual(rects(overlay).first, hidden, "no room")
        XCTAssertEqual(starts(overlay)["Tue"]?.x ?? 0, plotEnd(plain) - 8 - 18, accuracy: 0.001, "its last name ends 8 inside the plot")
        for corner in ["topLeading", "topTrailing", "bottomLeading", "bottomTrailing"] {
            let primitives = legend(["chartLegend": ["position": corner]])
            XCTAssertEqual(dots(primitives)[0].center.x, 12, accuracy: 0.001, corner)
            XCTAssertEqual(rects(primitives).first, hidden, corner)
        }
    }

    func testALegendDrawsOverTheMarks() throws {
        let primitives = legend(["chartLegend": ["position": "overlay"]])
        let lastBar = try XCTUnwrap(primitives.lastIndex { if case .bar = $0 { return true } else { return false } })
        let firstDot = try XCTUnwrap(primitives.firstIndex { if case .symbol = $0 { return true } else { return false } })
        XCTAssertLessThan(lastBar, firstDot)
    }

    func testASeriesOutsideADomainIsNotListed() {
        let primitives = legend(["chartForegroundStyleScale": ["domain": ["Tue"]]])
        XCTAssertEqual(dots(primitives).count, 1)
        XCTAssertNotNil(starts(primitives)["Tue"])
        XCTAssertNil(starts(primitives)["Mon"])
        XCTAssertEqual(rects(primitives).count, 2, "its marks still draw")
        let ranged = legend(["chartForegroundStyleScale": ["domain": ["Tue"], "range": ["red", "green"]]])
        XCTAssertEqual(inks(ranged), [.color(ChartLayout.seriesColors[0]), .color(.named(.red))], "Mon in the default color, not the range's next")
    }

    func testALegendTooHighForTheChartRunsPastTheBottomNotOverTheAxes() {
        let primitives = legend(names: ["Mon", "Tue", "Wed", "Thu"], width: 40, height: 60)
        let plotBottom = rects(primitives).map { $0.y + $0.height }.max() ?? 0
        let rows = dots(primitives).map(\.center.y)
        XCTAssertEqual(rows.min() ?? 0, plotBottom + 14 + 4 + 5, accuracy: 0.001, "the x labels' row and the gap come first")
        XCTAssertGreaterThan(rows.max() ?? 0, 60)
    }

    func testAPlotFrameTakesTheLegendAlong() {
        func plotStart(_ primitives: [ChartPrimitive]) -> Double {
            primitives.compactMap { primitive -> Double? in
                if case .line(let from, let to, _, _) = primitive, from.y == to.y { return min(from.x, to.x) } else { return nil }
            }.min() ?? 0
        }
        func plotTop(_ primitives: [ChartPrimitive]) -> Double {
            rects(primitives).map(\.y).min() ?? 0
        }
        func plotBottom(_ primitives: [ChartPrimitive]) -> Double {
            rects(primitives).map { $0.y + $0.height }.max() ?? 0
        }
        func styled(_ frame: [String: Any], _ position: String) -> [ChartPrimitive] {
            legend(["chartPlotStyle": ["frame": frame], "chartLegend": ["position": position]])
        }
        let narrow = styled(["width": 100], "bottom")
        XCTAssertGreaterThan(plotStart(narrow), 0)
        XCTAssertEqual(dots(narrow)[0].center.x - 4, plotStart(narrow), accuracy: 0.001, "it starts with the plot")
        let trailing = legend(["chartLegend": ["position": "trailing"]]), narrowTrailing = styled(["width": 100], "trailing")
        XCTAssertEqual(dots(narrowTrailing)[0].center.x - plotEnd(narrowTrailing), dots(trailing)[0].center.x - plotEnd(trailing), accuracy: 0.001, "and stays beside it")
        let low = styled(["height": 40], "bottom"), plain = legend()
        XCTAssertEqual(dots(low)[0].center.y - plotBottom(low), dots(plain)[0].center.y - plotBottom(plain), accuracy: 0.001, "or under it")
        let lowTop = styled(["height": 40], "top"), top = legend(["chartLegend": ["position": "top"]])
        XCTAssertEqual(plotTop(lowTop) - dots(lowTop)[0].center.y, plotTop(top) - dots(top)[0].center.y, accuracy: 0.001, "or over it")
        let lowSide = styled(["height": 40], "trailing")
        XCTAssertEqual(plotTop(lowSide) - dots(lowSide)[0].center.y, plotTop(trailing) - dots(trailing)[0].center.y, accuracy: 0.001, "and at a side level with it")
    }

    func testAnOverlayWrapsInsideThePlot() {
        // Two entries of 31 with a gap of 8 need 70, and 8 stay free at each end.
        func overlay(_ width: Double) -> [String: ChartPoint] {
            starts(legend(["chartLegend": ["position": "overlay"], "chartPlotStyle": ["frame": ["width": width]]]))
        }
        XCTAssertEqual(overlay(86)["Mon"]?.y, overlay(86)["Tue"]?.y, "they fit")
        XCTAssertEqual(overlay(85)["Mon"]?.x, overlay(85)["Tue"]?.x, "one more point and they do not")
    }

    func testAnOverlayCountsFromThePlotsFrameNotItsPadding() {
        for position in ["overlay", "topLeading"] {
            let plain = legend(["chartLegend": ["position": position]])
            let padded = legend(["chartLegend": ["position": position], "chartPlotStyle": ["padding": 20]])
            XCTAssertEqual(dots(padded).map(\.center), dots(plain).map(\.center), position)
        }
    }

    func testAYTitleStaysInsideASideLegend() {
        let primitives = legend(["chartLegend": ["position": "trailing"], "chartYAxisLabel": "Title"])
        guard let title = primitives.lazy.compactMap({ primitive -> ChartPoint? in
            if case .text("Title", let position, _, _) = primitive { return position } else { return nil }
        }).first else { return XCTFail("no title") }
        XCTAssertEqual(title.x, 306 - 31 - 8, accuracy: 0.001, "it ends where the legend's room starts")
    }

    // MARK: - Style scales

    private func styled(_ marks: [[String: Any]], _ extra: [String: Any] = [:]) -> [String: Any] {
        var description = numbers(marks)
        description.merge(extra) { $1 }
        return description
    }

    private var plotted: [String: Any] { ["type": "PointMark", "x": value("X", "$x"), "y": value("Y", "$y")] }
    private var team: [String: Any] { ["by": value("Team", "$team")] }
    private var hidden: [String: Any] { ["chartLegend": "hidden"] }

    private func wearing(_ mark: [String: Any], _ key: String, _ style: Any = ["by": ["label": "Team", "value": "$team"]]) -> [String: Any] {
        var worn = mark
        worn[key] = style
        return worn
    }

    // One row per name, or two for a line.
    private func rows(_ names: [String], perName: Int = 1) -> [[String]] {
        names.enumerated().flatMap { index, name in (0..<perName).map { [String($0), String(index + 1), name] } }
    }

    private func letters(_ count: Int) -> [String] {
        (0..<count).map { String(UnicodeScalar(UInt8(65 + $0))) }
    }

    /// The legend's names: axis labels start the same way, but are numbers here.
    private func listed(_ primitives: [ChartPrimitive]) -> [String] {
        starts(primitives).keys.filter { Double($0) == nil }.sorted()
    }

    private func markedLines(_ primitives: [ChartPrimitive]) -> [(shape: ChartSymbol, side: Double, at: [ChartPoint])] {
        primitives.compactMap { primitive in
            if case .markedLine(_, _, _, let symbols) = primitive, let first = symbols.first { return (first.symbol, first.side, symbols.map(\.center)) } else { return nil }
        }
    }

    private func samples(_ primitives: [ChartPrimitive]) -> [(from: ChartPoint, to: ChartPoint, stroke: ChartStroke)] {
        lines(primitives, ink: .color(ChartLayout.seriesColors[0]))
    }

    func testPointsTakeSymbolsInSwiftChartsOrderAndStartAgain() {
        let found = symbols(layout(styled([wearing(plotted, "symbol")], hidden), rows: rows(letters(8))))
        XCTAssertEqual(found.map(\.shape), [.circle, .cross, .triangle, .plus, .square, .asterisk, .diamond, .circle])
    }

    func testALineWearingASymbolChangesTheOrderForEveryMark() {
        let names = letters(6)
        XCTAssertEqual(markedLines(layout(styled([wearing(line, "symbol")], hidden), rows: rows(names, perName: 2))).map(\.shape),
                       [.circle, .square, .triangle, .diamond, .pentagon, .circle])

        let both = layout(styled([wearing(line, "symbol"), wearing(plotted, "symbol")], hidden), rows: rows(names))
        XCTAssertEqual(Array(symbols(both).map(\.shape).prefix(6)), [.circle, .square, .triangle, .diamond, .pentagon, .circle],
                       "a point takes a line's order too")

        let fixed: [[String: Any]] = [wearing(line, "symbol", "circle"), wearing(plotted, "symbol")]
        XCTAssertEqual(symbols(layout(styled(fixed, hidden), rows: rows(letters(2)))).map(\.shape)[1], .square, "a fixed symbol is enough")

        var bare = line
        bare["series"] = value("Team", "$team")
        let plain = symbols(layout(styled([bare, wearing(plotted, "symbol")], hidden), rows: rows(letters(2))))
        XCTAssertEqual(plain.map(\.shape), [.circle, .cross], "a line without a symbol changes nothing")
    }

    func testASymbolDomainIsTheWholeListAndOutsideItIsACircle() {
        let scale: [String: Any] = ["chartSymbolScale": ["domain": ["A", "B"], "range": ["square", "diamond"]], "chartLegend": "hidden"]
        XCTAssertEqual(symbols(layout(styled([wearing(plotted, "symbol")], scale), rows: rows(letters(3)))).map(\.shape), [.square, .diamond, .circle])
        let listed = layout(styled([wearing(plotted, "symbol")], ["chartSymbolScale": ["domain": ["A", "B"]]]), rows: rows(letters(3)))
        XCTAssertEqual(self.listed(listed), ["A", "B"])
    }

    func testASymbolRangeRepeats() {
        let scale: [String: Any] = ["chartSymbolScale": ["range": ["square", "plus"]], "chartLegend": "hidden"]
        XCTAssertEqual(symbols(layout(styled([wearing(plotted, "symbol")], scale), rows: rows(letters(3)))).map(\.shape), [.square, .plus, .square])
    }

    func testLineStylesComeInOrderAndStartAgain() {
        let found = paths(layout(styled([wearing(line, "lineStyle")], hidden), rows: rows(letters(6), perName: 2)))
        XCTAssertEqual(found.map(\.stroke.dash), [[], [4, 4], [8, 4], [8, 4, 2, 4], [0, 3], []])
        XCTAssertTrue(found.allSatisfy { $0.stroke.lineWidth == 2 && $0.stroke.lineCap == .round })
    }

    func testALineStyleDomainIsTheWholeListAndOutsideItIsSolid() {
        let scale: [String: Any] = ["chartLineStyleScale": ["domain": ["A", "B"], "range": [["lineWidth": 4], ["lineWidth": 1, "dash": [6, 2]]]], "chartLegend": "hidden"]
        let found = paths(layout(styled([wearing(line, "lineStyle")], scale), rows: rows(letters(3), perName: 2)))
        XCTAssertEqual(found.map(\.stroke), [ChartStroke(lineWidth: 4), ChartStroke(lineWidth: 1, dash: [6, 2]), ChartLayout.defaultLine])
    }

    func testARuleTakesALineStylesScale() {
        let rule: [String: Any] = ["type": "RuleMark", "x": value("X", "$x"), "lineStyle": team]
        let primitives = layout(styled([rule]), rows: rows(letters(2)))
        XCTAssertEqual(listed(primitives), ["A", "B"])
        XCTAssertEqual(lines(primitives, ink: .color(ChartLayout.seriesColors[0])).first { $0.from.x == $0.to.x }?.stroke.lineWidth, 2)
    }

    func testAMarkThatCannotWearAStyleLeavesItsScaleOut() {
        let rule: [String: Any] = ["type": "RuleMark", "x": value("X", "$x")]
        let area: [String: Any] = ["type": "AreaMark", "x": value("X", "$x"), "y": value("Y", "$y")]
        let bar: [String: Any] = ["type": "BarMark", "x": value("X", "$team"), "y": value("Y", "$y")]
        for mark in [bar, area, rule] {
            XCTAssertEqual(listed(layout(styled([wearing(mark, "symbol")]), rows: rows(letters(2)))), [])
        }
        for mark in [bar, area, plotted] {
            XCTAssertEqual(listed(layout(styled([wearing(mark, "lineStyle")]), rows: rows(letters(2)))), [])
        }
    }

    func testAnAreaIsSplitByColorAloneOfItsStyles() {
        let area: [String: Any] = ["type": "AreaMark", "x": value("X", "$x"), "y": value("Y", "$y"), "stacking": "unstacked"]
        let data = rows(letters(2), perName: 2)
        XCTAssertEqual(fills(layout(styled([wearing(area, "foregroundStyle")], hidden), rows: data)).count, 2)
        XCTAssertEqual(fills(layout(styled([wearing(area, "lineStyle")]), rows: data)).count, 1)
        XCTAssertEqual(fills(layout(styled([wearing(area, "symbol")]), rows: data)).count, 1)
    }

    func testOnlyAColorDomainDrawsALegendWithoutItsBy() {
        let data = rows(letters(2))
        XCTAssertEqual(listed(layout(styled([plotted], ["chartForegroundStyleScale": ["domain": ["P", "Q"]]]), rows: data)), ["P", "Q"])
        XCTAssertEqual(listed(layout(styled([plotted], ["chartSymbolScale": ["domain": ["P", "Q"]]]), rows: data)), [])
        XCTAssertEqual(listed(layout(styled([line], ["chartLineStyleScale": ["domain": ["P", "Q"]]]), rows: data)), [])
    }

    func testARangeWithoutItsByChangesNothing() {
        var bare = line
        bare["series"] = value("Team", "$team")
        let data = rows(letters(2), perName: 2)
        let extra: [String: Any] = ["chartSymbolScale": ["range": ["square"]], "chartLineStyleScale": ["range": [["lineWidth": 3]]]]
        XCTAssertEqual(layout(styled([bare], extra), rows: data), layout(styled([bare]), rows: data))
    }

    func testALegendShowsSymbolsInTheFirstColorOverAFixedOne() {
        let primitives = layout(styled([wearing(wearing(plotted, "symbol"), "foregroundStyle", "red")]), rows: rows(letters(2)))
        let found = symbols(primitives)
        XCTAssertEqual(found.map(\.shape), [.circle, .cross, .circle, .cross], "the points, then their entries")
        XCTAssertEqual(found.map(\.ink), [.color(.named(.red)), .color(.named(.red)), .color(ChartLayout.seriesColors[0]), .color(ChartLayout.seriesColors[0])])
        XCTAssertEqual(found[2].side, 8)
    }

    func testAColorAndASymbolOverOneListShareTheirEntries() {
        let mark = wearing(wearing(plotted, "symbol"), "foregroundStyle")
        let entries = symbols(layout(styled([mark]), rows: rows(letters(2)))).suffix(2)
        XCTAssertEqual(entries.map(\.shape), [.circle, .cross])
        XCTAssertEqual(entries.map(\.ink), [.color(ChartLayout.seriesColors[0]), .color(ChartLayout.seriesColors[1])])
    }

    func testScalesOverTheSameNamesFromTwoColumnsShareTheirEntries() {
        let columns: [Any] = [["name": "x", "type": "number"], ["name": "y", "type": "number"], "a", "b"]
        var mark = plotted
        mark["foregroundStyle"] = ["by": value("A", "$a")]
        mark["symbol"] = ["by": value("B", "$b")]
        let primitives = layout(["columns": columns, "content": [["type": "ForEach", "content": [mark]]]],
                                rows: [["1", "1", "P", "Q"], ["2", "2", "Q", "P"]])
        let entries = symbols(primitives).suffix(2)
        XCTAssertEqual(listed(primitives), ["P", "Q"], "not four")
        XCTAssertEqual(entries.map(\.shape), [.cross, .circle], "P is the second symbol's name, in the colors' order")
        XCTAssertEqual(entries.map(\.ink), [.color(ChartLayout.seriesColors[0]), .color(ChartLayout.seriesColors[1])])
    }

    func testDifferentListsFollowInTheOrderColorSymbolLineStyle() {
        let columns: [Any] = [["name": "x", "type": "number"], ["name": "y", "type": "number"], "a", "b", "c"]
        var mark = line
        mark["lineStyle"] = ["by": value("C", "$c")]
        mark["symbol"] = ["by": value("B", "$b")]
        mark["foregroundStyle"] = ["by": value("A", "$a")]
        let primitives = layout(["columns": columns, "content": [["type": "ForEach", "content": [mark]]]], rows: [["1", "1", "P", "Q", "R"]])
        let found = starts(primitives)
        XCTAssertEqual(listed(primitives), ["P", "Q", "R"])
        XCTAssertLessThan(found["P"]?.x ?? .infinity, found["Q"]?.x ?? 0)
        XCTAssertLessThan(found["Q"]?.x ?? .infinity, found["R"]?.x ?? 0)
    }

    func testALineStyleEntryIsASampleOfTheLine() throws {
        let scale: [String: Any] = ["chartLineStyleScale": ["range": [["lineWidth": 4, "dash": [6, 2]]]]]
        let primitives = layout(styled([wearing(line, "lineStyle")], scale), rows: rows(letters(1), perName: 2))
        let sample = try XCTUnwrap(samples(primitives).first)
        XCTAssertEqual(sample.stroke, ChartStroke(lineWidth: 4, dash: [6, 2]))
        XCTAssertEqual(sample.from.x, 0, accuracy: 0.001, "the whole of its room of 16, whatever its caps add")
        XCTAssertEqual(sample.to.x, 16, accuracy: 0.001)
        XCTAssertEqual(starts(primitives)["A"]?.x ?? 0, 21, accuracy: 0.001, "its room and a gap of 5")
        XCTAssertEqual(symbols(primitives).count, 0, "and no dot")
    }

    func testALineStyleAndASymbolOverOneListShowBothInOneEntry() throws {
        let mark = wearing(wearing(line, "lineStyle"), "symbol")
        let primitives = layout(styled([mark]), rows: rows(letters(1), perName: 2))
        XCTAssertEqual(samples(primitives).count, 1)
        XCTAssertEqual(symbols(primitives).map(\.side), [8], "solid, not an outline")
        let center = try XCTUnwrap(dots(primitives).first?.center)
        XCTAssertEqual(center.x, 8, accuracy: 0.001, "in the middle of the sample")
    }

    func testAnEntryColumnFitsItsSample() {
        let primitives = layout(styled([wearing(line, "lineStyle")]), rows: rows(letters(2), perName: 2))
        let found = starts(primitives)
        XCTAssertEqual((found["B"]?.x ?? 0) - (found["A"]?.x ?? 0), 16 + 5 + 6 + 8, accuracy: 0.001, "a sample, its gap, a name of 6, and the column gap")
    }

    func testAMarkedLinePutsASymbolOnEveryPlacedPoint() throws {
        let primitives = layout(styled([wearing(line, "symbol", "square")]), rows: [["1", "1"], ["2", "2"], ["nan", "3"], ["4", "4"]])
        let found = try XCTUnwrap(markedLines(primitives).first)
        XCTAssertEqual(found.at.count, 3)
        XCTAssertEqual(found.shape, .square)
        XCTAssertEqual(found.side, 2 * (50 / Double.pi).squareRoot(), accuracy: 0.001)
    }

    func testAPointAloneOnALineKeepsItsSymbol() throws {
        let found = try XCTUnwrap(markedLines(layout(styled([wearing(line, "symbol", "circle")]), rows: [["1", "1"]])).first)
        XCTAssertEqual(found.at.count, 1)
        XCTAssertEqual(paths(layout(styled([wearing(line, "symbol", "circle")]), rows: [["1", "1"]])).first?.elements, [])
    }

    func testASizeAloneDrawsNoSymbolOnALineAndADataSizeChangesNone() {
        let data = [["1", "1", "A", "10"], ["2", "2", "A", "20"]]
        XCTAssertEqual(markedLines(layout(styled([wearing(line, "symbolSize", 100)]), rows: data)).count, 0)
        var sized = wearing(line, "symbol", "circle")
        sized["symbolSize"] = 900
        XCTAssertEqual(markedLines(layout(styled([sized]), rows: data)).first?.side ?? 0, 33.85, accuracy: 0.01)
        sized["symbolSize"] = ["by": value("Z", "$z")]
        XCTAssertEqual(markedLines(layout(styled([sized], hidden), rows: data)).first?.side ?? 0, 7.98, accuracy: 0.01)
    }

    func testASizeThatGSKRefusesDrawsNoSymbol() {
        var huge = plotted
        huge["symbolSize"] = 1e300
        XCTAssertTrue(symbols(layout(styled([huge]), rows: [["1", "1"]])).isEmpty)
        var negative = plotted
        negative["symbolSize"] = ["width": -5, "height": 5]
        XCTAssertEqual(symbols(layout(styled([negative]), rows: [["1", "1"]])).first?.side, 0)
    }

    // MARK: - Number scales

    private var byNumber: [String: Any] { ["by": value("Z", "$z")] }
    private let firstColor = ChartLayout.seriesColors[0]
    private var defaultGradient: [ColorSpec] { [.withOpacity(firstColor, 0.2), firstColor] }

    private func numbered(_ values: [Any]) -> [[String]] {
        values.enumerated().map { [String($0), "1", "A", "\($1)"] }
    }

    private func bars(_ primitives: [ChartPrimitive]) -> [(rect: ChartRect, stops: [ChartGradientStop], vertical: Bool)] {
        primitives.compactMap { primitive in
            if case .gradientBar(let rect, let stops, let vertical) = primitive { return (rect, stops, vertical) } else { return nil }
        }
    }

    private func sides(_ mark: [String: Any], _ data: [[String]], _ extra: [String: Any] = ["chartLegend": "hidden"]) -> [Double] {
        symbols(layout(styled([mark], extra), rows: data)).map(\.side)
    }

    private func side(ofArea area: Double) -> Double { 2 * (area / Double.pi).squareRoot() }

    func testANumberColorRunsAlongAGradientOverTheDatasOwnEnds() {
        let found = symbols(layout(styled([wearing(plotted, "foregroundStyle", byNumber)], hidden), rows: numbered([10, 28, 46])))
        XCTAssertEqual(found.map(\.ink), [.blend(defaultGradient, at: 0), .blend(defaultGradient, at: 0.5), .blend(defaultGradient, at: 1)])
    }

    func testAColorDomainSetsTheGradientsEndsAndValuesStopAtThem() {
        let scale: [String: Any] = ["chartForegroundStyleScale": ["domain": [0, 100]], "chartLegend": "hidden"]
        let found = symbols(layout(styled([wearing(plotted, "foregroundStyle", byNumber)], scale), rows: numbered([25, 200, -5])))
        XCTAssertEqual(found.map(\.ink), [.blend(defaultGradient, at: 0.25), .blend(defaultGradient, at: 1), .blend(defaultGradient, at: 0)])
    }

    func testAGradientRangeReplacesTheColors() {
        let scale: [String: Any] = ["chartForegroundStyleScale": ["range": ["gradient": ["red", "yellow", "green"]]], "chartLegend": "hidden"]
        let found = symbols(layout(styled([wearing(plotted, "foregroundStyle", byNumber)], scale), rows: numbered([0, 10])))
        XCTAssertEqual(found.first?.ink, .blend([.named(.red), .named(.yellow), .named(.green)], at: 0))
    }

    func testAListOfColorsOnNumbersMakesBinsOfOneWidthAndNoLegend() {
        let scale: [String: Any] = ["chartForegroundStyleScale": ["range": ["red", "green", "blue"]]]
        let primitives = layout(styled([wearing(plotted, "foregroundStyle", byNumber)], scale), rows: numbered([0, 8, 30, 12, 20]))
        XCTAssertEqual(symbols(primitives).map(\.ink), [.named(.red), .named(.red), .named(.blue), .named(.green), .named(.blue)].map { ChartInk.color($0) },
                       "bins of 10, not of equal counts, and the top in the last")
        XCTAssertTrue(bars(primitives).isEmpty)
    }

    func testASingleColorValueIsHalfwayWithNoBar() {
        let primitives = layout(styled([wearing(plotted, "foregroundStyle", byNumber)]), rows: numbered([7, 7]))
        XCTAssertEqual(symbols(primitives).map(\.ink), [.blend(defaultGradient, at: 0.5), .blend(defaultGradient, at: 0.5)])
        XCTAssertTrue(bars(primitives).isEmpty)
    }

    func testANumberColorSplitsALineSoItDrawsNothing() {
        let primitives = layout(styled([wearing(line, "foregroundStyle", byNumber)]), rows: numbered([1, 2, 3]))
        XCTAssertEqual(paths(primitives).count, 0)
        XCTAssertEqual(bars(primitives).count, 1, "and the legend stays")
    }

    func testTheBarRunsOverTheAxisAndTheGradientStopsShortOfIt() throws {
        let primitives = layout(styled([wearing(plotted, "foregroundStyle", byNumber)]), rows: numbered([10, 46]))
        let bar = try XCTUnwrap(bars(primitives).first)
        XCTAssertEqual(bar.rect, ChartRect(x: 3, y: 220 - 28, width: 120, height: 12), "half the first label in, at the bottom of 12, ticks of 4, a gap of 2 and a line")
        XCTAssertFalse(bar.vertical)
        XCTAssertEqual(bar.stops.map(\.offset)[0], 10.0 / 60, accuracy: 0.0001)
        XCTAssertEqual(bar.stops.map(\.offset)[1], 46.0 / 60, accuracy: 0.0001)
        XCTAssertEqual(bar.stops.map(\.color), defaultGradient)
        let labels = barLabels(primitives)
        XCTAssertEqual(labels.map(\.0), ["0", "20", "40", "60"])
        XCTAssertEqual(labels.map(\.1), [3, 43, 83, 123])
    }

    func testAColorDomainIsWidenedToWholeStepsOnTheBar() throws {
        let scale: [String: Any] = ["chartForegroundStyleScale": ["domain": [10, 50]]]
        let bar = try XCTUnwrap(bars(layout(styled([wearing(plotted, "foregroundStyle", byNumber)], scale), rows: numbered([20]))).first)
        XCTAssertEqual(bar.stops[0].offset, 10.0 / 60, accuracy: 0.0001, "whole steps past the domain's ends, 0...60 as measured")
        XCTAssertEqual(bar.stops[1].offset, 50.0 / 60, accuracy: 0.0001)
    }

    func testTheBarAddsNoZeroToTheDatasOwnSpan() throws {
        // Measured on macOS 27, each span with its labels.
        for (values, ticks) in [([30, 46], ["30", "35", "40", "45", "50"]), ([100, 110], ["100", "105", "110"]), ([-30, -10], ["-30", "-25", "-20", "-15", "-10"]),
                                ([-46, -30], ["-50", "-45", "-40", "-35", "-30"]), ([5, 9], ["4", "6", "8", "10"])] as [([Int], [String])] {
            let primitives = layout(styled([wearing(plotted, "foregroundStyle", byNumber)]), rows: numbered(values))
            XCTAssertEqual(barLabels(primitives).map(\.0), ticks)
            XCTAssertEqual(barLabels(primitives).first?.1, 3 * Double(ticks[0].count), "half the first label in, \(values)")
        }
    }

    // A bar's labels below the plot, in order along it.
    private func barLabels(_ primitives: [ChartPrimitive]) -> [(String, Double)] {
        primitives.compactMap { primitive -> (String, Double)? in
            if case .text(let text, let position, let alignment, _) = primitive, alignment == ChartPoint(x: 0.5, y: 0), position.y > 200 { return (text, position.x) } else { return nil }
        }
    }

    func testTheBarGoesDownASideFromItsLowestValue() throws {
        let scale: [String: Any] = ["chartLegend": ["position": "trailing"]]
        let primitives = layout(styled([wearing(plotted, "foregroundStyle", byNumber)], scale), rows: numbered([0, 20]))
        let bar = try XCTUnwrap(bars(primitives).first)
        XCTAssertTrue(bar.vertical)
        XCTAssertEqual(bar.rect, ChartRect(x: 306 - 12 - 18, y: 5, width: 12, height: 120), "past it ticks, a gap and labels of 12, half a line down")
        XCTAssertEqual(starts(primitives)["0"]?.y ?? 0, 5, accuracy: 0.001, "the lowest at the top")
    }

    func testTheBarSitsOverThePlotAtAnOverlay() throws {
        let scale: [String: Any] = ["chartLegend": ["position": "overlay"]]
        let primitives = layout(styled([wearing(plotted, "foregroundStyle", byNumber)], scale), rows: numbered([0, 20]))
        let bar = try XCTUnwrap(bars(primitives).first)
        XCTAssertEqual(bar.rect.y, 8, accuracy: 0.001, "8 inside the plot, which starts at the chart's top")
        XCTAssertEqual(bar.rect.x + 120 + 6 + 8, plotEnd(primitives), accuracy: 0.001, "8 in, past half its last label of 12")
    }

    func testADateColorHasABarOverItsOwnSpan() throws {
        let description: [String: Any] = dated([["type": "PointMark", "x": value("High", "$high"), "y": value("High", "$high"), "foregroundStyle": ["by": value("When", "$when")]]])
        let primitives = layout(description, rows: [["2026-01-01", "1", "A"], ["2026-07-01", "2", "A"]])
        let bar = try XCTUnwrap(bars(primitives).first)
        XCTAssertEqual(bar.stops.map(\.offset), [0, 1], "no 0 and no widening")
        let ends = primitives.filter { primitive in
            if case .line(let from, let to, _, _) = primitive { return from.x == to.x && from.y >= bar.rect.y + 12 } else { return false }
        }
        XCTAssertEqual(ends.count, 2, "a tick at each end")
    }

    func testTheBarComesAfterEveryOtherEntry() throws {
        let columns: [Any] = [["name": "x", "type": "number"], ["name": "y", "type": "number"], "team", ["name": "z", "type": "number"]]
        let mark = wearing(wearing(plotted, "foregroundStyle", byNumber), "symbol")
        let primitives = layout(["columns": columns, "content": [["type": "ForEach", "content": [mark]]]],
                                rows: [["1", "1", "A", "0"], ["2", "2", "B", "20"]], width: 306, height: 220)
        let bar = try XCTUnwrap(bars(primitives).first)
        let names = starts(primitives)
        XCTAssertEqual(names["A"]?.x ?? 0, 13, accuracy: 0.001, "the names first")
        XCTAssertGreaterThan(bar.rect.x, names["B"]?.x ?? .infinity, "then the bar, in the row it fits")
        XCTAssertEqual(names["A"]?.y ?? 0, bar.rect.y + 14, accuracy: 0.001, "and they share the middle of a row of 28")
    }

    func testASizeIsAnAreaInLineWithTheValueOverZeroAndTheHighest() {
        let found = sides(wearing(plotted, "symbolSize", byNumber), numbered([10, 46, 0]))
        XCTAssertEqual(found[0], side(ofArea: 1200.0 * 10 / 46), accuracy: 0.001)
        XCTAssertEqual(found[1], side(ofArea: 1200), accuracy: 0.001)
        XCTAssertEqual(found[2], 0)
    }

    func testASizeStartsAtTheLowestWhenThatIsBelowZero() {
        let found = sides(wearing(plotted, "symbolSize", byNumber), numbered([-12, 0, 24]))
        XCTAssertEqual(found[0], 0)
        XCTAssertEqual(found[1], side(ofArea: 400), accuracy: 0.001)
        XCTAssertEqual(found[2], side(ofArea: 1200), accuracy: 0.001)
    }

    func testASizeScalesDomainAndRangeAreExactAndNoEndStopsThem() {
        let scale: [String: Any] = ["chartSymbolSizeScale": ["domain": [10, 50], "range": [20, 200]], "chartLegend": "hidden"]
        let found = sides(wearing(plotted, "symbolSize", byNumber), numbered([10, 30, 60]), scale)
        XCTAssertEqual(found[0], side(ofArea: 20), accuracy: 0.001)
        XCTAssertEqual(found[1], side(ofArea: 110), accuracy: 0.001)
        XCTAssertEqual(found[2], side(ofArea: 245), accuracy: 0.001)
    }

    func testACategorySizeTakesItsPlaceAmongTheNames() {
        let found = sides(wearing(plotted, "symbolSize"), rows(letters(3)))
        XCTAssertEqual(found[0], 0)
        XCTAssertEqual(found[1], side(ofArea: 600), accuracy: 0.001)
        XCTAssertEqual(found[2], side(ofArea: 1200), accuracy: 0.001)
        XCTAssertEqual(sides(wearing(plotted, "symbolSize"), rows(["A"]))[0], side(ofArea: 600), accuracy: 0.001, "one name is halfway")
    }

    func testACategoryOutsideASizeDomainIsTheDefaultSize() {
        let scale: [String: Any] = ["chartSymbolSizeScale": ["domain": ["B", "C"]], "chartLegend": "hidden"]
        XCTAssertEqual(sides(wearing(plotted, "symbolSize"), rows(letters(3)), scale)[0], side(ofArea: 50), accuracy: 0.001)
    }

    func testASizeLegendDrawsTheAxissTicksThatHaveAnArea() {
        let plain = layout(styled([wearing(plotted, "symbolSize", byNumber)]), rows: numbered([10, 46]))
        XCTAssertEqual(listedNumbers(plain), ["20", "40", "60"], "0 has no area, and a tick past the highest is just larger")
        XCTAssertEqual(symbols(plain).suffix(1).first?.side ?? 0, side(ofArea: 1200.0 * 60 / 46), accuracy: 0.001)
        let ranged: [String: Any] = ["chartSymbolSizeScale": ["range": [10, 400]]]
        let withZero = layout(styled([wearing(plotted, "symbolSize", byNumber)], ranged), rows: numbered([0, 18]))
        XCTAssertEqual(listedNumbers(withZero), ["0", "5", "10", "15", "20"], "a range that starts above 0 shows it")
    }

    // Names in a size legend are numbers too: those that sit right of a bubble, below the plot.
    private func listedNumbers(_ primitives: [ChartPrimitive]) -> [String] {
        primitives.compactMap { primitive -> (String, Double)? in
            if case .text(let text, let position, let alignment, _) = primitive, alignment == ChartPoint(x: 0, y: 0.5), position.x < 250 { return (text, position.x) } else { return nil }
        }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    func testAnEntryTakesItsCirclesWidthAndItsRowItsHeight() throws {
        let primitives = layout(styled([wearing(plotted, "symbolSize")]), rows: rows(letters(3)))
        let found = starts(primitives)
        XCTAssertEqual(found["A"]?.x ?? 0, 5, accuracy: 0.001, "a name of no area has no circle, but still its gap")
        let biggest = side(ofArea: 1200)
        XCTAssertEqual(found["C"]?.y ?? 0, 220 - biggest / 2, accuracy: 0.001, "the row is as high as the largest, and text is in its middle")
    }

    func testASizeChangesNothingOnALineButALineListsIt() {
        let data = [["1", "1", "A", "10"], ["2", "2", "A", "20"]]
        var sized = wearing(line, "symbol", "circle")
        sized["symbolSize"] = byNumber
        let primitives = layout(styled([sized]), rows: data)
        XCTAssertEqual(markedLines(primitives).first?.side ?? 0, 7.98, accuracy: 0.01)
        XCTAssertGreaterThan(symbols(primitives).count, 0, "the legend's circles")
    }

    func testABarTakesNoSizeScale() {
        let bar: [String: Any] = ["type": "BarMark", "x": value("X", "$team"), "y": value("Y", "$y"), "symbolSize": ["by": value("Z", "$z")]]
        XCTAssertEqual(symbols(layout(styled([bar]), rows: numbered([1, 2]))).count, 0)
    }

    func testAColorSymbolAndSizeOverOneListShareTheirEntries() {
        let mark = wearing(wearing(wearing(plotted, "symbolSize"), "symbol"), "foregroundStyle")
        let found = symbols(layout(styled([mark]), rows: rows(letters(3))))
        let entries = Array(found.suffix(2))
        XCTAssertEqual(entries.map(\.shape), [.cross, .triangle], "A has no area, so no symbol")
        XCTAssertEqual(entries[1].side, side(ofArea: 1200), accuracy: 0.001)
        XCTAssertEqual(entries[1].ink, .color(ChartLayout.seriesColors[2]))
    }

    func testASizeOverALinesOwnStyleNamesWidensItsSample() throws {
        var mark = wearing(line, "lineStyle")
        mark["symbolSize"] = ["by": value("Team", "$team")]
        let primitives = layout(styled([mark]), rows: rows(letters(3), perName: 2))
        let found = starts(primitives)
        XCTAssertEqual(found["A"]?.x ?? 0, 10 + 5, accuracy: 0.001, "no symbol, and a short sample")
        XCTAssertEqual(found["B"]?.x ?? 0, 21 + 8 + side(ofArea: 600) + 10 + 5, accuracy: 0.001, "the next column, past a sample of the circle and 10")
        let circle = try XCTUnwrap(symbols(primitives).last)
        XCTAssertEqual(circle.shape, .circle)
        XCTAssertEqual(circle.side, side(ofArea: 1200), accuracy: 0.001)
    }

    func testASizeFollowsALineStyleInTheLegend() {
        let columns: [Any] = [["name": "x", "type": "number"], ["name": "y", "type": "number"], "a", "b"]
        var mark = line
        mark["lineStyle"] = ["by": value("A", "$a")]
        mark["symbolSize"] = ["by": value("B", "$b")]
        let found = starts(layout(["columns": columns, "content": [["type": "ForEach", "content": [mark]]]], rows: [["1", "1", "P", "Q"], ["2", "2", "P", "R"]]))
        XCTAssertLessThan(found["P"]?.x ?? .infinity, found["Q"]?.x ?? 0)
    }

    func testASymbolByANumberIsACirclePointAndNoLineSymbolAndNoLegend() {
        let points = layout(styled([wearing(plotted, "symbol", byNumber)]), rows: numbered([1, 2, 3]))
        XCTAssertEqual(symbols(points).map(\.shape), [.circle, .circle, .circle])
        XCTAssertEqual(listed(points), [])
        let lines = layout(styled([wearing(line, "symbol", byNumber)]), rows: [["1", "1", "A", "1"], ["2", "2", "A", "1"], ["1", "3", "A", "2"], ["2", "4", "A", "2"]])
        XCTAssertEqual(markedLines(lines).count, 0)
        XCTAssertEqual(paths(lines).count, 2, "it still splits the line")
    }

    func testALineStyleByANumberIsAWidthFromNothingToFive() {
        // Over the data's own ends, so numbers far from 0 and below it draw the same.
        for (low, middle, high) in [(0, 4, 8), (30, 38, 46), (-30, -20, -10)] {
            let data = [[low, 1], [low, 2], [middle, 3], [middle, 4], [high, 5], [high, 6]].enumerated().map { [String($0.offset % 2 + 1), String($0.element[1]), "A", String($0.element[0])] }
            let primitives = layout(styled([wearing(line, "lineStyle", byNumber)]), rows: data)
            XCTAssertEqual(paths(primitives).map(\.stroke.lineWidth), [2.5, 5], "the lowest is 0 wide and draws nothing")
            XCTAssertEqual(listed(primitives), [])
        }
    }

    func testASingleLineWidthIsHalfway() {
        let primitives = layout(styled([wearing(line, "lineStyle", byNumber)]), rows: [["1", "1", "A", "7"], ["2", "2", "A", "7"]])
        XCTAssertEqual(paths(primitives).map(\.stroke.lineWidth), [2.5])
    }

    func testASingleSizeValueHasNoLegend() {
        let plain = layout(styled([wearing(plotted, "symbolSize", byNumber)]), rows: numbered([0, 0]))
        XCTAssertEqual(symbols(plain).map(\.side), [side(ofArea: 600), side(ofArea: 600)], "halfway, and no circles below")
        let scale: [String: Any] = ["chartSymbolSizeScale": ["domain": [7, 7]]]
        XCTAssertEqual(symbols(layout(styled([wearing(plotted, "symbolSize", byNumber)], scale), rows: numbered([7]))).count, 1)
    }

    func testValuesPastAnyScaleStayDrawable() {
        for values in [[1e308, -1e308], ["nan", 1], ["inf", 1], [0, 0], [1e-320, 2e-320], [0, "5e-324"], ["-5e-324", "5e-324"], ["1.5e-323", "2e-323"]] as [[Any]] {
            for key in ["foregroundStyle", "symbolSize", "lineStyle"] {
                for mark in [plotted, line] {
                    let primitives = layout(styled([wearing(mark, key, byNumber)]), rows: numbered(values))
                    XCTAssertTrue(primitives.allSatisfy(\.isDrawable), "\(key) \(values)")
                }
            }
        }
    }

    func testValuesAtTheEndsOfDoublesKeepTheBarAndSafeInks() throws {
        let primitives = layout(styled([wearing(plotted, "foregroundStyle", byNumber)]), rows: numbered([1e308, -1e308]))
        XCTAssertEqual(try XCTUnwrap(bars(primitives).first).stops.map(\.offset), [0, 1], "a primitive it cannot draw would be gone")
        for range in [["red", "green"] as Any, ["gradient": ["red", "green"]]] {
            for values in [[0, "5e-324"], ["-5e-324", "5e-324"]] as [[Any]] {
                let scale: [String: Any] = ["chartForegroundStyleScale": ["range": range], "chartLegend": "hidden"]
                for found in symbols(layout(styled([wearing(plotted, "foregroundStyle", byNumber)], scale), rows: numbered(values))) {
                    if case .blend(_, let share) = found.ink { XCTAssertEqual(share, 0.5) }
                }
            }
        }
    }

    func testRoundingCannotPushTheBarsStopsPastItsAxis() throws {
        // The domain's upper end, worked out again, comes to a hair past the axis's own.
        let scale: [String: Any] = ["chartForegroundStyleScale": ["domain": [-4.2, -3.9]]]
        let bar = try XCTUnwrap(bars(layout(styled([wearing(plotted, "foregroundStyle", byNumber)], scale), rows: numbered([-4, -4.1]))).first)
        XCTAssertEqual(bar.stops.last?.offset, 1)
        let many: [String: Any] = ["chartForegroundStyleScale": ["domain": [1e15, 1e15 + 1], "range": ["gradient": ["red", "yellow", "green", "blue", "cyan", "orange", "purple"]]]]
        let stops = try XCTUnwrap(bars(layout(styled([wearing(plotted, "foregroundStyle", byNumber)], many), rows: numbered([1e15]))).first).stops.map(\.offset)
        XCTAssertEqual(stops, stops.sorted(), "GSK takes them only in order")
    }

    func testASideLegendTakesTheRowsEveryColumnHolds() {
        // Measured on macOS 27 at 100 and 110 tall: at 100 three rows fit the first column and not
        // the second, of 150 and 200.
        func positions(_ height: Double) -> [String: ChartPoint] {
            let scale: [String: Any] = ["chartSymbolSizeScale": ["range": [10, 2000]], "chartLegend": ["position": "trailing"]]
            return starts(layout(styled([wearing(plotted, "symbolSize", byNumber)], scale), rows: numbered([0, 50, 100, 150, 200]), height: height))
        }
        let two = positions(100)
        XCTAssertEqual(two["50"]?.y, two["150"]?.y, "two rows: 50 and 150 are second in their columns")
        let three = positions(110)
        XCTAssertEqual(three["50"]?.y, three["200"]?.y, "three rows: 50 and 200 are")
    }

    func testABarTooTallForAColumnPutsALegendInOneRow() {
        let scale: [String: Any] = ["chartLegend": ["position": "trailing"]]
        let columns: [Any] = [["name": "x", "type": "number"], ["name": "y", "type": "number"], "team", ["name": "z", "type": "number"]]
        let mark = wearing(wearing(plotted, "foregroundStyle", byNumber), "symbol")
        var description: [String: Any] = ["columns": columns, "content": [["type": "ForEach", "content": [mark]]]]
        description.merge(scale) { $1 }
        let found = starts(layout(description, rows: [["1", "1", "A", "0"], ["2", "2", "B", "20"]], height: 100))
        XCTAssertEqual(found["A"]?.y, found["B"]?.y, "measured on macOS 27: names side by side, and the bar past them")
        XCTAssertLessThan(found["A"]?.x ?? .infinity, found["B"]?.x ?? 0)
    }

    func testASideLegendFillsItsColumnByHeight() {
        let scale: [String: Any] = ["chartLegend": ["position": "trailing"]]
        let primitives = layout(styled([wearing(plotted, "symbolSize")], scale), rows: rows(letters(6)), height: 120)
        let columns = Set(starts(primitives).filter { Double($0.key) == nil }.values.map { ($0.x * 100).rounded() })
        XCTAssertGreaterThan(columns.count, 1, "circles too tall for one column of 120")
    }

    // MARK: - Series and symbols per point

    private func withSeries(_ mark: [String: Any], _ column: String) -> [String: Any] {
        wearing(mark, "series", value("Series", column))
    }

    private let seriesColumns: [Any] = [["name": "x", "type": "number"], ["name": "y", "type": "number"], "s", "t", ["name": "z", "type": "number"]]
    private let seriesRows = [["0", "1", "A", "P", "1"], ["1", "2", "A", "Q", "3"], ["0", "4", "B", "P", "5"], ["1", "5", "B", "Q", "7"]]

    private func seriesChart(_ mark: [String: Any]) -> [ChartPrimitive] {
        layout(["columns": seriesColumns, "chartLegend": "hidden", "content": [["type": "ForEach", "content": [mark]]]], rows: seriesRows)
    }

    private var byT: [String: Any] { ["by": value("T", "$t")] }

    func testASeriesAloneDecidesWhatIsOneLine() {
        let mark = withSeries(line, "$s")
        for key in ["foregroundStyle", "symbol", "lineStyle"] {
            XCTAssertEqual(paths(seriesChart(wearing(mark, key, byT))).count, 2, key)
        }
        XCTAssertEqual(paths(seriesChart(wearing(line, "foregroundStyle", byT))).count, 2, "without one a by splits, here into P and Q")
    }

    func testALineWithASeriesTakesItsFirstRowsStyle() {
        let found = paths(seriesChart(wearing(withSeries(line, "$s"), "foregroundStyle", byT)))
        XCTAssertEqual(found.map(\.ink), [.color(ChartLayout.seriesColors[0]), .color(ChartLayout.seriesColors[0])], "both start at P")
        XCTAssertEqual(found[0].elements.count, 2, "and each joins its two points")
    }

    func testAnAreaWithASeriesIsNotSplitByColorEither() {
        let area: [String: Any] = ["type": "AreaMark", "x": value("X", "$x"), "y": value("Y", "$y"), "stacking": "unstacked"]
        XCTAssertEqual(fills(seriesChart(wearing(withSeries(area, "$s"), "foregroundStyle", byT))).count, 2)
    }

    func testALinesSymbolsArePerPoint() throws {
        let found = try XCTUnwrap(seriesLines(wearing(withSeries(line, "$s"), "symbol", byT)).first)
        XCTAssertEqual(found.map(\.symbol), [.circle, .square])
    }

    func testASizeChangesALinesSymbolsWhereTheyAreABy() throws {
        var mark = wearing(withSeries(line, "$s"), "symbol", byT)
        mark["symbolSize"] = byNumber
        let found = try XCTUnwrap(seriesLines(mark).first)
        XCTAssertEqual(found[0].side, side(ofArea: 1200.0 / 7), accuracy: 0.001)
        XCTAssertEqual(found[1].side, side(ofArea: 3600.0 / 7), accuracy: 0.001)
    }

    func testASymbolsOutlineIsItsOwnMarksWidthEvenOnALineOfNone() throws {
        let mark = wearing(wearing(withSeries(line, "$s"), "symbol", "circle"), "lineStyle", byNumber)
        let found = seriesLines(mark)
        XCTAssertEqual(found.count, 2, "a first row at the lowest width leaves a line 0 wide, with its symbols")
        for (width, expected) in zip(found[0].map(\.lineWidth), [0, 5.0 / 3]) {
            XCTAssertEqual(width, expected, accuracy: 0.001)
        }
    }

    func testASymbolGSKRefusesCostsOnlyItself() throws {
        var mark = wearing(withSeries(line, "$s"), "symbol", byT)
        mark["symbolSize"] = byNumber
        let huge = layout(["columns": seriesColumns, "chartLegend": "hidden", "chartSymbolSizeScale": ["domain": [0, 1]], "content": [["type": "ForEach", "content": [mark]]]],
                          rows: [["0", "1", "A", "P", "1"], ["1", "2", "A", "Q", "1e300"]])
        XCTAssertEqual(try XCTUnwrap(paths(huge).first).elements.count, 2, "the line stays")
        XCTAssertEqual(markedLines(huge).first?.at.count, 1, "and so does the other symbol")
    }

    private func seriesLines(_ mark: [String: Any]) -> [[ChartLineSymbol]] {
        seriesChart(mark).compactMap { primitive in
            if case .markedLine(_, _, _, let symbols) = primitive { return symbols } else { return nil }
        }
    }

    // MARK: - Rectangles and corners

    private var rectangle: [String: Any] { ["type": "RectangleMark", "x": value("Day", "$day"), "y": value("High", "$high")] }

    private func cornered(_ primitives: [ChartPrimitive]) -> [ChartCorners] {
        primitives.compactMap { primitive in
            if case .bar(_, _, let corners, _) = primitive { return corners } else { return nil }
        }
    }

    private func spanned(_ extra: [String: Any]) -> [String: Any] {
        var mark: [String: Any] = ["type": "RectangleMark"]
        mark.merge(extra) { $1 }
        return mark
    }

    private var tenByTen: [String: Any] { ["chartXScale": ["domain": [0.0, 10.0]], "chartYScale": ["domain": [0.0, 10.0]]] }

    func testARectangleOnABandTakesPartOfItAndIsEightHighAtANumber() throws {
        let found = try XCTUnwrap(rects(layout(chart([rectangle]), rows: [["Mon", "1"], ["Tue", "2"]])).first)
        XCTAssertEqual(found.height, 8, accuracy: 0.001)
        let band = rects(layout(chart([bar]), rows: [["Mon", "1"], ["Tue", "2"]]))[0].width
        XCTAssertEqual(found.width, band, accuracy: 0.001, "as wide as a bar")
    }

    func testARectangleAtTwoNumbersIsEightSquare() throws {
        let mark = spanned(["x": value("X", "$x"), "y": value("Y", "$y")])
        let found = try XCTUnwrap(rects(layout(styled([mark]), rows: [["1", "1"]])).first)
        XCTAssertEqual(found.width, 8, accuracy: 0.001)
        XCTAssertEqual(found.height, 8, accuracy: 0.001)
    }

    func testARectangleTakesItsGivenSize() throws {
        var mark = spanned(["x": value("X", "$x"), "y": value("Y", "$y")])
        mark["width"] = 30
        mark["height"] = 12
        let found = try XCTUnwrap(rects(layout(styled([mark]), rows: [["1", "1"]])).first)
        XCTAssertEqual(found.width, 30)
        XCTAssertEqual(found.height, 12)
    }

    func testARectangleRunsFromStartToEndOnBothAxes() throws {
        let mark = spanned(["xStart": value("S", 1), "xEnd": value("E", 3), "yStart": value("S", 2), "yEnd": value("E", 6)])
        let primitives = layout(styled([mark], tenByTen), rows: [["1", "1"]])
        let found = try XCTUnwrap(rects(primitives).first)
        let plot = plotEnd(primitives)
        XCTAssertEqual(found.width, plot * 0.2, accuracy: 0.001)
        XCTAssertEqual(found.x, plot * 0.1, accuracy: 0.001)
    }

    func testARectangleInPointsCountsFromThePlotsCorner() throws {
        let mark = spanned(["xStart": 20, "xEnd": 70, "yStart": 10, "yEnd": 40])
        let found = try XCTUnwrap(rects(layout(styled([mark], tenByTen), rows: [["1", "1"]])).first)
        XCTAssertEqual(found.x, 20, accuracy: 0.001)
        XCTAssertEqual(found.width, 50, accuracy: 0.001)
        XCTAssertEqual(found.height, 30, accuracy: 0.001)
    }

    func testARectangleOnYBandsSitsBelowItsLabelsRow() {
        let mark: [String: Any] = ["type": "RectangleMark", "x": value("High", "$high"), "y": value("Day", "$day")]
        let horizontal: [String: Any] = ["type": "BarMark", "x": value("High", "$high"), "y": value("Day", "$day")]
        let rows = [["Mon", "1"], ["Tue", "2"]]
        XCTAssertEqual(rects(layout(chart([mark]), rows: rows)).map(\.height), rects(layout(chart([horizontal]), rows: rows)).map(\.height))
    }

    func testARectangleHasNoCornerUnlessGiven() {
        XCTAssertEqual(cornered(layout(chart([rectangle]), rows: [["Mon", "1"]])).count, 0)
        var rounded = rectangle
        rounded["cornerRadius"] = 2
        XCTAssertEqual(cornered(layout(chart([rounded]), rows: [["Mon", "1"]])), [ChartCorners(topLeading: 2, topTrailing: 2, bottomTrailing: 2, bottomLeading: 2)], "all four")
    }

    func testABarsDefaultCornerIsItsTipAlone() {
        XCTAssertEqual(cornered(layout(chart([bar]), rows: [["Mon", "1"]])), [ChartCorners(topLeading: 2, topTrailing: 2, bottomTrailing: 0, bottomLeading: 0)])
    }

    func testACornerOfNothingIsSquare() {
        var square = bar
        square["cornerRadius"] = 0
        let primitives = layout(chart([square]), rows: [["Mon", "1"]])
        XCTAssertEqual(cornered(primitives).count, 0)
        XCTAssertEqual(rects(primitives).count, 1)
    }

    func testATipFacesItsBarsOwnDirection() {
        var rounded = bar
        rounded["cornerRadius"] = 4
        XCTAssertEqual(cornered(layout(chart([rounded]), rows: [["Mon", "-1"]])), [ChartCorners(topLeading: 0, topTrailing: 0, bottomTrailing: 4, bottomLeading: 4)], "down")
        var sideways: [String: Any] = ["type": "BarMark", "x": value("High", "$high"), "y": value("Day", "$day"), "cornerRadius": 4]
        XCTAssertEqual(cornered(layout(chart([sideways]), rows: [["Mon", "1"]])), [ChartCorners(topLeading: 0, topTrailing: 4, bottomTrailing: 4, bottomLeading: 0)], "right")
        sideways["cornerRadius"] = 3
        XCTAssertEqual(cornered(layout(chart([sideways]), rows: [["Mon", "-1"]])), [ChartCorners(topLeading: 3, topTrailing: 0, bottomTrailing: 0, bottomLeading: 3)], "left")
    }

    func testAStackRoundsOnlyItsOutermostEndOnEachSideOfZero() {
        var rounded = bar
        rounded["cornerRadius"] = 4
        let primitives = layout(chart([rounded]), rows: [["Mon", "1"], ["Mon", "2"], ["Mon", "-1"], ["Mon", "-2"]])
        XCTAssertEqual(rects(primitives).count, 4)
        XCTAssertEqual(cornered(primitives), [ChartCorners(topLeading: 4, topTrailing: 4, bottomTrailing: 0, bottomLeading: 0), ChartCorners(topLeading: 0, topTrailing: 0, bottomTrailing: 4, bottomLeading: 4)])
    }

    func testAZeroLastInAStackLeavesTheTipOnThePartBelow() {
        var rounded = bar
        rounded["cornerRadius"] = 4
        XCTAssertEqual(cornered(layout(chart([rounded]), rows: [["Mon", "3"], ["Mon", "0"]])).first, ChartCorners(topLeading: 4, topTrailing: 4, bottomTrailing: 0, bottomLeading: 0))
    }

    func testAnUnstackedBarDoesNotTakeAStacksTip() {
        var stacked = bar
        stacked["cornerRadius"] = 4
        var alone = stacked
        alone["stacking"] = "unstacked"
        let primitives = layout(chart([stacked, alone]), rows: [["Mon", "2"], ["Mon", "3"]])
        let tip = ChartCorners(topLeading: 4, topTrailing: 4, bottomTrailing: 0, bottomLeading: 0)
        XCTAssertEqual(cornered(primitives), [tip, tip, tip], "the stack's top part and each unstacked bar")
    }

    func testACenteredStackRoundsBothEndsOfItsWhole() {
        var rounded = bar
        rounded["cornerRadius"] = 4
        rounded["stacking"] = "center"
        let primitives = layout(chart([rounded]), rows: [["Mon", "2"], ["Mon", "3"], ["Mon", "2"]])
        XCTAssertEqual(cornered(primitives), [ChartCorners(topLeading: 0, topTrailing: 0, bottomTrailing: 4, bottomLeading: 4), ChartCorners(topLeading: 4, topTrailing: 4, bottomTrailing: 0, bottomLeading: 0)])
        XCTAssertEqual(cornered(layout(chart([rounded]), rows: [["Mon", "2"]])), [ChartCorners(topLeading: 4, topTrailing: 4, bottomTrailing: 4, bottomLeading: 4)], "one part has all four")
    }

    func testAStacksCornerCutsThePartsUnderIt() throws {
        var rounded = bar
        rounded["cornerRadius"] = 20
        let primitives = layout(chart([rounded]), rows: [["Mon", "5"], ["Mon", "0.2"]])
        XCTAssertEqual(cornered(primitives).count, 2, "the short tip and the part below it")
        XCTAssertEqual(cornered(primitives).first?.topLeading, 20)
        let shapes = primitives.compactMap { primitive -> ChartRect? in
            if case .bar(_, let shape, _, _) = primitive { return shape } else { return nil }
        }
        XCTAssertEqual(shapes[0], shapes[1], "one shape")
        let parts = rects(primitives)
        XCTAssertEqual(shapes[0].height, parts[0].height + parts[1].height, accuracy: 0.001)
    }

    func testTwoRoundedEndsShareTheLength() {
        var rounded = bar
        rounded["cornerRadius"] = 40
        let primitives = layout(chart([rounded]), rows: [["Mon", "0.1"], ["Mon", "-0.1"], ["Tue", "10"]])
        let parts = rects(primitives)
        XCTAssertEqual(cornered(primitives).first?.topLeading ?? 0, parts[0].height, accuracy: 0.001, "half of the two parts")
    }

    func testAnUnstackedBarRoundsItsOwnTip() {
        var rounded = bar
        rounded["cornerRadius"] = 4
        rounded["stacking"] = "unstacked"
        XCTAssertEqual(cornered(layout(chart([rounded]), rows: [["Mon", "1"], ["Mon", "2"]])).count, 2)
    }

    func testARangeBarRoundsAllFourCorners() {
        let range: [String: Any] = ["type": "BarMark", "x": value("Day", "$day"), "yStart": value("S", 1), "yEnd": value("E", 3)]
        XCTAssertEqual(cornered(layout(chart([range]), rows: [["Mon"]])), [ChartCorners(topLeading: 2, topTrailing: 2, bottomTrailing: 2, bottomLeading: 2)])
    }

    func testARadiusStopsAtHalfTheShortSideOrATipsWholeLength() {
        var round = spanned(["x": value("X", "$x"), "y": value("Y", "$y")])
        round["width"] = 24
        round["height"] = 24
        round["cornerRadius"] = 40
        XCTAssertEqual(cornered(layout(styled([round]), rows: [["1", "1"]])).first?.topLeading, 12, "a circle")
        var pill = bar
        pill["width"] = 20
        pill["cornerRadius"] = 16
        XCTAssertEqual(cornered(layout(chart([pill]), rows: [["Mon", "1"]])).first?.topLeading, 10, "half across")
        var short = bar
        short["cornerRadius"] = 20
        let found = layout(chart([short]), rows: [["Mon", "0.1"], ["Tue", "10"]])
        let first = rects(found)[0]
        XCTAssertEqual(cornered(found).first?.topLeading ?? 0, first.height, accuracy: 0.001, "a tip has the whole of a short bar to round over")
    }

    func testABarThinnerThanAPointHasNoCorner() {
        var thin = bar
        thin["width"] = 0.8
        thin["cornerRadius"] = 10
        let primitives = layout(chart([thin]), rows: [["Mon", "1"]])
        XCTAssertEqual(cornered(primitives).count, 0)
        XCTAssertEqual(rects(primitives).count, 1)
        thin["width"] = 1
        XCTAssertEqual(cornered(layout(chart([thin]), rows: [["Mon", "1"]])).count, 1)
    }

    func testValuesPastGSKNeverReachARoundedBar() {
        for radius in [1e300, -5, "inf"] as [Any] {
            var extreme = bar
            extreme["cornerRadius"] = radius
            XCTAssertTrue(layout(chart([extreme]), rows: [["Mon", "1"], ["Tue", "1e308"]]).allSatisfy(\.isDrawable), "\(radius)")
        }
    }

    // MARK: - Mark effects

    private func effects(_ primitives: [ChartPrimitive]) -> [ChartMarkEffect] {
        primitives.compactMap { primitive in
            if case .beginEffect(let effect) = primitive { return effect } else { return nil }
        }
    }

    func testAMarkWithoutEffectsDrawsNone() {
        XCTAssertEqual(effects(layout(chart([bar]), rows: [["Mon", "1"]])).count, 0)
    }

    func testOpacityWrapsItsMarkAlone() throws {
        var faded = bar
        faded["opacity"] = 0.4
        let primitives = layout(chart([faded]), rows: [["Mon", "1"]])
        XCTAssertEqual(effects(primitives).map(\.opacity), [0.4])
        let begin = try XCTUnwrap(primitives.firstIndex { if case .beginEffect = $0 { return true } else { return false } })
        let end = try XCTUnwrap(primitives.firstIndex { if case .endEffect = $0 { return true } else { return false } })
        XCTAssertEqual(end, begin + 2, "just the bar")
    }

    func testAMarksOpacityWinsOverItsPlotsAndDoesNotMultiply() {
        var faded = bar
        faded["opacity"] = 0.5
        let plot: [String: Any] = ["type": "Plot", "opacity": 0.2, "content": [["type": "ForEach", "content": [faded]]]]
        XCTAssertEqual(effects(layout(["columns": columns, "content": [plot]], rows: [["Mon", "1"]])).map(\.opacity), [0.5])
    }

    func testOpacityStaysBetweenNothingAndWhole() {
        var over = bar
        over["opacity"] = 3
        XCTAssertEqual(effects(layout(chart([over]), rows: [["Mon", "1"]])).count, 0, "1 or more is no fade")
        over["opacity"] = -1
        XCTAssertEqual(effects(layout(chart([over]), rows: [["Mon", "1"]])).map(\.opacity), [0])
    }

    func testAnOffsetMovesAWholeMark() {
        var moved = bar
        moved["offset"] = ["x": 8, "y": -4]
        XCTAssertEqual(effects(layout(chart([moved]), rows: [["Mon", "1"]])).map(\.offset), [ChartPoint(x: 8, y: -4)])
    }

    func testARangeOffsetMovesTheEdgesOfARuleRangeBarAndRectangle() throws {
        let rule: [String: Any] = ["type": "RuleMark", "x": value("X", 5), "offset": ["x": 20, "yStart": 10, "yEnd": -30], "foregroundStyle": "red"]
        let plain: [String: Any] = ["type": "RuleMark", "x": value("X", 5), "foregroundStyle": "red"]
        let moved = try XCTUnwrap(lines(layout(styled([rule], tenByTen), rows: [["1", "1"]]), ink: .color(.named(.red))).first)
        let whole = try XCTUnwrap(lines(layout(styled([plain], tenByTen), rows: [["1", "1"]]), ink: .color(.named(.red))).first)
        XCTAssertEqual(moved.from.y, min(whole.from.y, whole.to.y) + 10, accuracy: 0.001, "Start is the edge nearer the top")
        XCTAssertEqual(moved.to.y, max(whole.from.y, whole.to.y) - 30, accuracy: 0.001)

        let rectangle = spanned(["xStart": value("S", 1), "xEnd": value("E", 3), "yStart": value("S", 2), "yEnd": value("E", 6), "offset": ["xStart": 4, "xEnd": -6, "yStart": 2, "yEnd": -3]])
        let untouched = spanned(["xStart": value("S", 1), "xEnd": value("E", 3), "yStart": value("S", 2), "yEnd": value("E", 6)])
        let trimmed = try XCTUnwrap(rects(layout(styled([rectangle], tenByTen), rows: [["1", "1"]])).first)
        let full = try XCTUnwrap(rects(layout(styled([untouched], tenByTen), rows: [["1", "1"]])).first)
        XCTAssertEqual(trimmed, ChartRect(x: full.x + 4, y: full.y + 2, width: full.width - 10, height: full.height - 5))
    }

    func testARangeOffsetAcrossARuleMovesNothing() throws {
        let plain: [String: Any] = ["type": "RuleMark", "x": value("X", 5), "foregroundStyle": "red"]
        var across = plain
        across["offset"] = ["xStart": 10, "xEnd": 30]
        let whole = try XCTUnwrap(lines(layout(styled([plain], tenByTen), rows: [["1", "1"]]), ink: .color(.named(.red))).first)
        let moved = try XCTUnwrap(lines(layout(styled([across], tenByTen), rows: [["1", "1"]]), ink: .color(.named(.red))).first)
        XCTAssertEqual(moved.from, whole.from)
        XCTAssertEqual(moved.to, whole.to)
    }

    func testARangeOffsetKeepsTheEndARuleStartsFrom() throws {
        let plain: [String: Any] = ["type": "RuleMark", "x": value("X", 5), "yStart": value("S", 2), "yEnd": value("E", 8), "foregroundStyle": "red"]
        var trimmed = plain
        trimmed["offset"] = ["yStart": 10, "yEnd": -30]
        let whole = try XCTUnwrap(lines(layout(styled([plain], tenByTen), rows: [["1", "1"]]), ink: .color(.named(.red))).first)
        let moved = try XCTUnwrap(lines(layout(styled([trimmed], tenByTen), rows: [["1", "1"]]), ink: .color(.named(.red))).first)
        XCTAssertGreaterThan(whole.from.y, whole.to.y, "yStart is the lower end of a rising axis")
        XCTAssertEqual(moved.from.y, whole.from.y - 30, accuracy: 0.001)
        XCTAssertEqual(moved.to.y, whole.to.y + 10, accuracy: 0.001)
    }

    func testARangeOffsetLeavesABarOnZeroAlone() {
        var ranged = bar
        ranged["offset"] = ["yStart": 10, "yEnd": -10]
        XCTAssertEqual(rects(layout(chart([ranged]), rows: [["Mon", "1"]])), rects(layout(chart([bar]), rows: [["Mon", "1"]])))
    }

    func testARangeOffsetNarrowsAStackedBarAcrossIt() throws {
        var narrowed = bar
        narrowed["offset"] = ["xStart": 6, "xEnd": -6]
        let found = try XCTUnwrap(rects(layout(chart([narrowed]), rows: [["Mon", "1"]])).first)
        let plain = try XCTUnwrap(rects(layout(chart([bar]), rows: [["Mon", "1"]])).first)
        XCTAssertEqual(found.x, plain.x + 6, accuracy: 0.001)
        XCTAssertEqual(found.width, plain.width - 12, accuracy: 0.001)
        XCTAssertEqual(found.height, plain.height, accuracy: 0.001)
    }

    func testAPlotsOffsetAddsToAMarksAndItsBlurNests() throws {
        var mark = bar
        mark["offset"] = ["x": 10]
        mark["blur"] = 4
        let plot: [String: Any] = ["type": "Plot", "offset": ["x": 20, "yStart": 0, "yEnd": 0], "blur": 3, "content": [["type": "ForEach", "content": [mark]]]]
        let found = try XCTUnwrap(effects(layout(["columns": columns, "content": [plot]], rows: [["Mon", "1"]])).first)
        XCTAssertEqual(found.offset.x, 30, accuracy: 0.001)
        XCTAssertEqual(found.blur, 5, accuracy: 0.001, "two blurs make the square root of their squares")
    }

    func testABarsRoundedShapeFollowsAnOffsetsEdges() {
        var ranged: [String: Any] = ["type": "BarMark", "x": value("Day", "$day"), "yStart": value("S", 1), "yEnd": value("E", 3)]
        ranged["offset"] = ["yStart": 10, "yEnd": -10]
        let primitives = layout(chart([ranged]), rows: [["Mon"]])
        for primitive in primitives {
            if case .bar(let rect, let shape, _, _) = primitive { XCTAssertEqual(rect, shape) }
        }
    }

    func testZIndexOrdersMarksAndKeepsTheirOrderOtherwise() throws {
        var under: [String: Any] = ["type": "RuleMark", "y": value("Y", 1), "foregroundStyle": "red", "zIndex": -1]
        var over: [String: Any] = ["type": "RuleMark", "y": value("Y", 2), "foregroundStyle": "green", "zIndex": 1]
        let primitives = layout(chart([over, bar, under]), rows: [["Mon", "3"]])
        func place(_ wanted: ColorName) -> Int? {
            primitives.firstIndex { primitive in
                if case .line(_, _, .color(.named(wanted)), _) = primitive { return true } else { return false }
            }
        }
        let barPlace = try XCTUnwrap(primitives.firstIndex { if case .bar = $0 { return true } else { return false } })
        XCTAssertLessThan(try XCTUnwrap(place(.red)), barPlace)
        XCTAssertGreaterThan(try XCTUnwrap(place(.green)), barPlace)
        under["zIndex"] = 0
        over["zIndex"] = 0
        let plain = layout(chart([over, bar, under]), rows: [["Mon", "3"]])
        XCTAssertEqual(effects(plain).count, 0, "a zIndex is no effect")
    }

    func testAJoinedLineTakesItsFirstMarksEffect() {
        var faded = line
        faded["opacity"] = 0.4
        XCTAssertEqual(effects(layout(styled([faded]), rows: [["1", "1"], ["2", "2"]])).map(\.opacity), [0.4])
    }

    func testJoinedMarksDrawAtTheirFirstMarksZIndexInItsStyle() throws {
        var first = line
        first["series"] = value("S", "s")
        first["foregroundStyle"] = "red"
        first["zIndex"] = 1
        first["opacity"] = 0.4
        var second = line
        second["series"] = value("S", "s")
        second["foregroundStyle"] = "green"
        second["zIndex"] = -1
        let rule: [String: Any] = ["type": "RuleMark", "y": value("Y", 1), "foregroundStyle": "blue"]
        let primitives = layout(styled([first, rule, second]), rows: [["1", "1"], ["2", "2"]])
        XCTAssertEqual(primitives.filter { if case .path = $0 { return true } else { return false } }.count, 1)
        let drawn = try XCTUnwrap(primitives.firstIndex { if case .path = $0 { return true } else { return false } })
        let under = try XCTUnwrap(primitives.firstIndex { if case .line(_, _, .color(.named(.blue)), _) = $0 { return true } else { return false } })
        XCTAssertGreaterThan(drawn, under, "over the rule, at the first mark's level")
        XCTAssertEqual(effects(primitives).map(\.opacity), [0.4])
        guard case .path(_, let ink, _) = primitives[drawn] else { return XCTFail("a line") }
        XCTAssertEqual(ink, .color(.named(.red)))
    }

    func testAShadowAndABlurAreCarried() throws {
        var soft = bar
        soft["shadow"] = ["radius": 4, "x": 6, "y": -6, "color": "red"]
        soft["blur"] = 2
        let found = try XCTUnwrap(effects(layout(chart([soft]), rows: [["Mon", "1"]])).first)
        XCTAssertEqual(found.shadow, ChartMarkShadow(color: .named(.red), radius: 4, x: 6, y: -6))
        XCTAssertEqual(found.blur, 2)
    }

    func testALegendEntryKeepsItsColorUnderAFade() {
        var faded = bar
        faded["opacity"] = 0.4
        faded["foregroundStyle"] = ["by": value("Team", "$team")]
        let primitives = layout(chart([faded]), rows: [["Mon", "1", "A"]])
        XCTAssertEqual(effects(primitives).count, 1, "the bar, and no entry")
    }

    func testEffectValuesPastGSKStayDrawable() {
        for huge in [1e300, -1e300] {
            var extreme = bar
            extreme["offset"] = ["x": huge, "y": huge]
            extreme["blur"] = abs(huge)
            extreme["shadow"] = ["radius": abs(huge), "x": huge, "y": huge]
            let primitives = layout(chart([extreme]), rows: [["Mon", "1"]])
            XCTAssertTrue(primitives.allSatisfy(\.isDrawable))
            XCTAssertEqual(primitives.filter { if case .beginEffect = $0 { return true } else { return false } }.count,
                           primitives.filter { if case .endEffect = $0 { return true } else { return false } }.count)
        }
    }

    // MARK: - Grouped marks

    private var byTeam: [String: Any] { ["by": value("Team", "$team")] }
    private var grouped: [String: Any] { wearing(wearing(bar, "position", byTeam), "foregroundStyle", byTeam) }
    private let groupRows = [["Mon", "3", "A"], ["Mon", "2", "B"], ["Mon", "4", "C"], ["Tue", "5", "A"], ["Tue", "1", "B"]]

    // One of the two bands of the grouped chart: the labels of another axis would change its plot.
    private func band() -> Double {
        plotEnd(layout(chart([grouped], ["chartLegend": "hidden"]), rows: groupRows)) / 2
    }

    func testEachNameHasASlotAcrossSevenTenthsOfTheBand() {
        let found = rects(layout(chart([grouped], ["chartLegend": "hidden"]), rows: groupRows))
        let room = band() * 0.7, slot = room / 3
        XCTAssertEqual(found[0].width, slot * 0.7, accuracy: 0.001, "a bar takes 0.7 of its slot")
        XCTAssertEqual(found[1].x - found[0].x, slot, accuracy: 0.001)
        XCTAssertEqual((found[0].x + found[2].x + found[2].width) / 2, band() / 2, accuracy: 0.001, "centered on the band")
    }

    func testABandWithoutANameLeavesItsSlotEmpty() {
        let found = rects(layout(chart([grouped], ["chartLegend": "hidden"]), rows: groupRows))
        XCTAssertEqual(found.count, 5)
        XCTAssertEqual(found[4].x - found[3].x, found[1].x - found[0].x, accuracy: 0.001, "B next to A, and no room closed up for C")
        XCTAssertEqual(found[3].x, found[0].x + band(), accuracy: 0.001)
    }

    func testStacksArePerSlot() {
        let rows = groupRows + [["Mon", "2", "A"]]
        let found = rects(layout(chart([grouped], ["chartLegend": "hidden"]), rows: rows))
        XCTAssertEqual(found[5].x, found[0].x, accuracy: 0.001, "A again stacks on A")
        XCTAssertEqual(found[5].y + found[5].height, found[0].y, accuracy: 0.001)
        XCTAssertNotEqual(found[1].y + found[1].height, found[0].y, "B does not stack on it")
    }

    func testAnAxisFollowsTheTallestSlotNotTheBand() {
        XCTAssertFalse(texts(layout(chart([grouped], ["chartLegend": "hidden"]), rows: groupRows)).contains("8"), "9 is the band's sum, and 5 its tallest slot")
    }

    func testASpanIsTheRoomTheSlotsShare() {
        func width(_ span: Any) -> Double {
            var mark = grouped
            mark["position"] = ["by": value("Team", "$team"), "span": span]
            return rects(layout(chart([mark], ["chartLegend": "hidden"]), rows: groupRows))[0].width
        }
        let whole = band()
        XCTAssertEqual(width(["ratio": 0.5]), whole * 0.5 / 3 * 0.7, accuracy: 0.001)
        XCTAssertEqual(width(12), 12.0 / 3 * 0.7, accuracy: 0.001)
        XCTAssertEqual(width(["inset": 4]), (whole - 8) / 3 * 0.7, accuracy: 0.001)
    }

    func testABarsOwnWidthIsOfItsSlot() {
        var mark = grouped
        mark["width"] = ["ratio": 1]
        let found = rects(layout(chart([mark], ["chartLegend": "hidden"]), rows: groupRows))
        XCTAssertEqual(found[0].x + found[0].width, found[1].x, accuracy: 0.001, "they touch")
    }

    func testAPointSitsAtItsSlotsCenter() {
        let point: [String: Any] = wearing(["type": "PointMark", "x": value("Day", "$day"), "y": value("High", "$high")], "position", byTeam)
        let found = dots(layout(chart([point], ["chartLegend": "hidden"]), rows: groupRows))
        let bars = rects(layout(chart([grouped], ["chartLegend": "hidden"]), rows: groupRows))
        XCTAssertEqual(found[0].center.x, bars[0].x + bars[0].width / 2, accuracy: 0.001)
        XCTAssertEqual(found[1].center.x, bars[1].x + bars[1].width / 2, accuracy: 0.001)
    }

    func testAPositionDoesNotSplitALineAndItJoinsThroughSlots() throws {
        let mark: [String: Any] = wearing(["type": "LineMark", "x": value("Day", "$day"), "y": value("High", "$high"), "series": value("S", "same")], "position", byTeam)
        let found = try XCTUnwrap(paths(layout(chart([mark], ["chartLegend": "hidden"]), rows: groupRows)).first)
        let placed = points(found.elements)
        XCTAssertEqual(placed.count, 5)
        XCTAssertLessThan(placed[0].x, placed[1].x, "A and B on one band are apart")
    }

    func testOnANumberAxisTheSlotsShareEightPoints() {
        let mark = wearing(wearing(["type": "BarMark", "x": value("X", "$x"), "y": value("Y", "$y")], "position", byTeam), "foregroundStyle", byTeam)
        let found = rects(layout(styled([mark], hidden), rows: [["1", "3", "A"], ["1", "2", "B"]]))
        XCTAssertEqual(found[0].width, 4 * 0.7, accuracy: 0.001)
        XCTAssertEqual(found[1].x - found[0].x, 4, accuracy: 0.001)
    }

    func testOnYBandsBarsShareWhatTheLabelLeavesAndPointsTheWholeBand() {
        let horizontal: [String: Any] = wearing(["type": "BarMark", "x": value("High", "$high"), "y": value("Day", "$day")], "position", byTeam)
        let plain: [String: Any] = ["type": "BarMark", "x": value("High", "$high"), "y": value("Day", "$day")]
        let rows = [["Mon", "3", "A"], ["Mon", "2", "B"]]
        let bars = rects(layout(chart([horizontal], hidden), rows: rows))
        let single = rects(layout(chart([plain], hidden), rows: [["Mon", "3", "A"]]))
        XCTAssertEqual(bars[0].height, single[0].height / 2 * 0.7, accuracy: 0.001, "0.7 of half of the 0.7 a plain bar takes")
        XCTAssertEqual((bars[0].y + bars[1].y + bars[1].height) / 2, single[0].y + single[0].height / 2, accuracy: 0.001, "centered where a plain bar is")
    }

    func testAnAxisCanBeNamed() {
        var mark = bar
        mark["position"] = ["by": value("Team", "$team"), "axis": "vertical"]
        let found = rects(layout(chart([mark], hidden), rows: [["Mon", "1", "A"], ["Mon", "1", "B"]]))
        XCTAssertEqual(found[0].x, found[1].x, accuracy: 0.001, "not across x")
    }

    func testGroupsOfExtremeSizesStayDrawable() {
        for span in [1e300, -5, 0] as [Any] {
            var mark = grouped
            mark["position"] = ["by": value("Team", "$team"), "span": span]
            XCTAssertTrue(layout(chart([mark]), rows: groupRows).allSatisfy(\.isDrawable), "\(span)")
        }
    }

    func testOnlyBarsAndRectanglesHaveEightPointsWithNoBand() {
        func xs(_ kind: String, _ span: Any? = nil) -> [Double] {
            var position = byTeam
            if let span { position["span"] = span }
            let mark: [String: Any] = ["type": kind, "x": value("X", "$x"), "y": value("Y", "$y"), "position": position]
            let drawn = layout(styled([mark], hidden), rows: [["1", "3", "A"], ["1", "2", "B"]])
            return kind == "PointMark" ? dots(drawn).map(\.center.x) : rects(drawn).map { $0.x + $0.width / 2 }
        }
        XCTAssertEqual(xs("RectangleMark")[1] - xs("RectangleMark")[0], 4, accuracy: 0.001)
        XCTAssertEqual(xs("PointMark")[1], xs("PointMark")[0], "automatic gives a point no room")
        XCTAssertEqual(xs("PointMark", 20)[1] - xs("PointMark", 20)[0], 10, accuracy: 0.001)
        XCTAssertEqual(xs("PointMark", ["inset": 3])[0] - xs("PointMark", ["inset": 3])[1], 3, accuracy: 0.001, "twice the inset, reversed")
    }

    func testADateBinIsRoomForBarsAlone() {
        func place(_ kind: String) -> [ChartPrimitive] {
            let mark: [String: Any] = ["type": kind, "x": ["label": "When", "value": "$when", "unit": "month"], "y": value("High", "$high"), "position": byTeam]
            return layout(dated([mark], hidden), rows: [["2026-01-15", "3", "A"], ["2026-01-15", "2", "B"], ["2026-02-15", "1", "A"]])
        }
        XCTAssertEqual(dots(place("PointMark"))[0].center.x, dots(place("PointMark"))[1].center.x)
        XCTAssertLessThan(rects(place("BarMark"))[0].x, rects(place("BarMark"))[1].x)
    }

    func testANamedAxisAgainstTheMarksOwnChangesNothing() {
        var mark = bar
        mark["position"] = ["by": value("Team", "$team"), "axis": "vertical", "span": 30]
        let found = rects(layout(chart([mark], hidden), rows: [["Mon", "1", "A"], ["Mon", "2", "B"]]))
        let plain = rects(layout(chart([bar], hidden), rows: [["Mon", "1", "A"], ["Mon", "2", "B"]]))
        for (rect, same) in zip(found, plain) {
            assertRect(rect, x: same.x, y: same.y, width: same.width, height: same.height)
        }
        let bandsOnBoth: [String: Any] = ["type": "PointMark", "x": value("Day", "$day"), "y": value("Team", "$team"),
                                          "position": ["by": value("Team", "$team"), "axis": "vertical", "span": 30]]
        var unmoved = bandsOnBoth
        unmoved["position"] = nil
        let rows = [["Mon", "1", "A"], ["Mon", "1", "B"]]
        XCTAssertEqual(dots(layout(chart([bandsOnBoth], hidden), rows: rows)).map(\.center.y), dots(layout(chart([unmoved], hidden), rows: rows)).map(\.center.y))
    }

    func testANearerPositionThatDoesNotApplyLeavesAPlots() {
        var mark = bar
        mark["position"] = ["by": value("Team", "$team"), "axis": "vertical"]
        let plot: [String: Any] = ["type": "Plot", "position": ["by": value("Day", "$team")], "content": [mark]]
        let found = rects(layout(chart([plot], hidden), rows: [["Mon", "1", "A"], ["Mon", "2", "B"]]))
        XCTAssertNotEqual(found[0].x, found[1].x)
    }

    func testAMarkOnOneAxisHasASlotOnlyOnXBands() {
        let onY: [String: Any] = ["type": "PointMark", "y": value("Day", "$day"), "position": ["by": value("Team", "$team"), "span": 30]]
        let drawn = dots(layout(chart([onY], hidden), rows: [["Mon", "1", "A"], ["Mon", "1", "B"]]))
        XCTAssertEqual(drawn[0].center.y, drawn[1].center.y, "a point on y alone stays")
        let onX: [String: Any] = ["type": "PointMark", "x": value("X", "$x"), "position": ["by": value("Team", "$team"), "span": 30]]
        let alongX = dots(layout(styled([onX], hidden), rows: [["1", "3", "A"], ["1", "2", "B"]]))
        XCTAssertEqual(alongX[0].center.x, alongX[1].center.x, "so does one on a number alone")
        let rule: [String: Any] = ["type": "RuleMark", "x": value("Day", "$day"), "position": byTeam]
        let lined = lines(layout(chart([rule], hidden), rows: [["Mon", "1", "A"], ["Mon", "1", "B"]]), ink: .color(ChartLayout.seriesColors[0]))
        XCTAssertEqual(lined.map(\.from.x).count, 2)
        XCTAssertNotEqual(lined[0].from.x, lined[1].from.x, "on x bands it moves")
    }

    func testAStartAndEndOfNumbersOrDatesFindTheAxisAndCategoriesMove() {
        let dayPair: [String: Any] = ["type": "BarMark", "xStart": value("A", "$day"), "xEnd": value("B", "Wed"), "y": value("High", "$high"), "position": byTeam]
        let rows = [["Mon", "1", "A"], ["Mon", "2", "B"], ["Wed", "3", "C"]]
        let plainPair = rects(layout(chart([wearing(dayPair, "position", ["by": value("N", "one")])], hidden), rows: rows))
        let moved = rects(layout(chart([dayPair], hidden), rows: rows))
        XCTAssertEqual(moved[1].x - moved[0].x, plainPair[0].width / 2 * 0.7 / 3, accuracy: 0.001, "a slot apart")
        XCTAssertEqual(moved[0].width, plainPair[0].width, accuracy: 0.001, "as long as it was")

        let yPair: [String: Any] = ["type": "BarMark", "x": value("High", "$high"), "yStart": value("A", "$day"), "yEnd": value("B", "Wed"), "position": byTeam]
        let upright = rects(layout(chart([yPair], hidden), rows: rows))
        XCTAssertEqual(upright[0].width, 8, accuracy: 0.001, "the axis is y, where the categories are")
        XCTAssertNotEqual(upright[0].y, upright[1].y)
    }

    func testAnInsetPastTheRoomReversesTheSlots() {
        var mark = grouped
        mark["position"] = ["by": value("Team", "$team"), "span": ["inset": 1000]]
        let found = rects(layout(chart([mark], hidden), rows: groupRows))
        XCTAssertGreaterThan(found[0].x, found[2].x)
        XCTAssertEqual(found[0].width, (2000 - band()) / 3 * 0.7, accuracy: 0.001)
    }

    func testABarsOwnInsetCountsByItsSize() {
        var mark = grouped
        mark["position"] = ["by": value("Team", "$team"), "span": 30]
        mark["width"] = ["inset": 8]
        XCTAssertEqual(rects(layout(chart([mark], hidden), rows: groupRows))[0].width, 6, accuracy: 0.001)
    }

    func testABarWithoutAPositionTakesTheFirstSlotAndARectangleTheRoom() {
        let plain = wearing(bar, "foregroundStyle", "gray")
        let found = rects(layout(chart([grouped, plain], hidden), rows: groupRows))
        XCTAssertEqual(found[3].x, found[0].x, accuracy: 0.001, "the second row's plain bar, at the first name's place")
        XCTAssertEqual(found[3].width, found[0].width, accuracy: 0.001)
        XCTAssertEqual(found[3].y + found[3].height, found[1].y, accuracy: 0.001, "they stack among themselves")

        var spanned = grouped
        spanned["position"] = ["by": value("Team", "$team"), "span": 30]
        let rectangle: [String: Any] = ["type": "RectangleMark", "x": value("Day", "$day"), "y": value("High", "$high")]
        let drawn = layout(chart([spanned, rectangle], hidden), rows: groupRows)
        XCTAssertEqual(rects(drawn)[1].width, 21, accuracy: 0.001, "0.7 of the first position's span")
        XCTAssertEqual(rects(drawn)[1].x + rects(drawn)[1].width / 2, plotEnd(drawn) / 4, accuracy: 0.001, "at the band's middle")
    }

    func testANumberFallsAlongTheRoomAndABarTakesAllOfIt() {
        let columns: [Any] = ["day", ["name": "high", "type": "number"], ["name": "level", "type": "number"]]
        let mark: [String: Any] = wearing(bar, "position", ["by": value("Level", "$level")])
        let description: [String: Any] = ["columns": columns, "content": [["type": "ForEach", "content": [mark]]], "chartLegend": "hidden"]
        let found = rects(layout(description, rows: [["Mon", "1", "10"], ["Mon", "1", "15"], ["Mon", "1", "20"]]))
        let whole = plotEnd(layout(description, rows: [["Mon", "1", "10"]])) * 0.7
        XCTAssertEqual(found[0].width, whole * 0.7, accuracy: 0.001)
        XCTAssertEqual(found[0].x + found[0].width / 2, whole / 0.7 / 2, accuracy: 0.001, "the lowest at the band's middle")
        XCTAssertEqual(found[1].x - found[0].x, whole / 2, accuracy: 0.001, "halfway")
        XCTAssertEqual(found[2].x - found[0].x, whole, accuracy: 0.001)
        let one = rects(layout(description, rows: [["Mon", "1", "10"]]))
        XCTAssertEqual(one[0].x + one[0].width / 2, whole / 0.7 / 2 + whole / 2, accuracy: 0.001, "one value is halfway")
    }

    func testDatesInOneBinStackAndFallAtItsStart() {
        let columns: [Any] = ["day", ["name": "high", "type": "number"], ["name": "when", "type": "date"]]
        let mark: [String: Any] = wearing(bar, "position", ["by": ["label": "When", "value": "$when", "unit": "month"]])
        let description: [String: Any] = ["columns": columns, "content": [["type": "ForEach", "content": [mark]]], "chartLegend": "hidden"]
        let found = rects(layout(description, rows: [["Mon", "1", "2026-01-15"], ["Mon", "2", "2026-02-15"], ["Mon", "4", "2026-02-20"]]))
        XCTAssertEqual(found[1].x, found[2].x, accuracy: 0.001)
        XCTAssertEqual(found[2].y + found[2].height, found[1].y, accuracy: 0.001, "the same bin stacks")
        XCTAssertEqual((found[1].x - found[0].x) / found[0].width * 0.7, 31.0 / 59, accuracy: 0.001, "January's 31 days of the 59 to March")
    }

    // MARK: - Dates on y

    private let yDateColumns: [Any] = [["name": "x", "type": "number"], ["name": "when", "type": "date"]]
    private let yDateRows = [["1", "2026-01-15"], ["2", "2026-04-15"]]

    private func yDates(_ mark: [String: Any], _ extra: [String: Any] = [:]) -> [ChartPrimitive] {
        var description: [String: Any] = ["columns": yDateColumns, "content": [["type": "ForEach", "content": [mark]]]]
        description.merge(extra) { $1 }
        return layout(description, rows: yDateRows)
    }

    private var yDatePoint: [String: Any] { ["type": "PointMark", "x": value("X", "$x"), "y": value("When", "$when")] }

    func testDatesReadDownTheYAxis() {
        let found = dots(yDates(yDatePoint))
        XCTAssertLessThan(found[0].center.y, found[1].center.y, "the earlier is higher")
    }

    func testAReversedDateAxisReadsUp() {
        let found = dots(yDates(yDatePoint, ["chartYScale": ["domain": ["automatic": ["reversed": true]]]]))
        XCTAssertGreaterThan(found[0].center.y, found[1].center.y)
    }

    func testAnExplicitDateDomainReadsDownToo() {
        let found = dots(yDates(yDatePoint, ["chartYScale": ["domain": ["2026-01-01", "2026-06-01"]]]))
        XCTAssertLessThan(found[0].center.y, found[1].center.y)
    }

    func testDatesOnYHaveTicksCloserThanOnX() {
        let tall = yDates(yDatePoint)
        let rules = lines(tall, ink: ChartLayout.gridInk).filter { $0.from.y == $0.to.y }
        XCTAssertGreaterThanOrEqual(rules.count, 3, "3 months in 220 points, where 80 points a tick would give 2")
    }

    private let binRows = [["1", "2026-01-15", "A"], ["2", "2026-01-15", "B"]]

    private func inABin(_ marks: [[String: Any]], reversed: Bool) -> [ChartPrimitive] {
        var description: [String: Any] = ["columns": [["name": "x", "type": "number"], ["name": "when", "type": "date"], "team"],
                                          "content": [["type": "ForEach", "content": marks]]]
        if reversed { description["chartYScale"] = ["domain": ["automatic": ["reversed": true]]] }
        return layout(description, rows: binRows)
    }

    private func placed(_ kind: String, unit: String?, by: [String: Any]? = nil) -> [String: Any] {
        var when = value("When", "$when")
        when["unit"] = unit
        return ["type": kind, "x": value("X", "$x"), "y": when, "position": by ?? ["by": value("Team", "$team"), "span": 30]]
    }

    func testABarsSlotsRunWithABinThatRunsBackward() {
        for kind in ["BarMark", "RectangleMark"] {
            let down = rects(inABin([placed(kind, unit: "month")], reversed: false))
            XCTAssertLessThan(down[0].y, down[1].y, kind)
            let up = rects(inABin([placed(kind, unit: "month")], reversed: true))
            XCTAssertGreaterThan(up[0].y, up[1].y, kind)
        }
    }

    func testANumberPositionRunsWithABinThatRunsBackward() {
        let mark = placed("BarMark", unit: "month", by: ["by": value("X", "$x"), "span": 30])
        let down = rects(inABin([mark], reversed: false)), up = rects(inABin([mark], reversed: true))
        XCTAssertLessThan(down[0].y, down[1].y)
        XCTAssertGreaterThan(up[0].y, up[1].y)
    }

    func testThePlainBarsFirstSlotRunsWithABinThatRunsBackward() {
        let plain: [String: Any] = ["type": "BarMark", "x": value("X", 3), "y": ["label": "When", "value": "$when", "unit": "month"]]
        let down = rects(inABin([placed("BarMark", unit: "month"), plain], reversed: false))
        let up = rects(inABin([placed("BarMark", unit: "month"), plain], reversed: true))
        XCTAssertEqual(down.count, 4)
        XCTAssertEqual(up.count, 4)
        XCTAssertLessThan(down[1].y, down[2].y, "the plain bar over B")
        XCTAssertGreaterThan(up[1].y, up[2].y, "the plain bar under B")
    }

    func testBinsRunBackwardOnXToo() {
        var when = value("When", "$when")
        when["unit"] = "month"
        let mark: [String: Any] = ["type": "BarMark", "x": when, "y": value("X", "$x"), "position": ["by": value("Team", "$team"), "span": 30]]
        func chart(_ extra: [String: Any]) -> [ChartRect] {
            var description: [String: Any] = ["columns": [["name": "x", "type": "number"], ["name": "when", "type": "date"], "team"],
                                              "content": [["type": "ForEach", "content": [mark]]]]
            description.merge(extra) { $1 }
            return rects(layout(description, rows: binRows))
        }
        let forward = chart([:]), backward = chart(["chartXScale": ["domain": ["automatic": ["reversed": true]]]])
        XCTAssertLessThan(forward[0].x, forward[1].x)
        XCTAssertGreaterThan(backward[0].x, backward[1].x)
    }

    func testOtherMarksAndDatesWithoutAUnitKeepTheirSlotsOnAnAxisThatRunsBackward() {
        let points = dots(inABin([placed("PointMark", unit: "month")], reversed: true))
        XCTAssertLessThan(points[0].center.y, points[1].center.y, "a point has no bin to run with")
        for kind in ["BarMark", "RectangleMark"] {
            let found = rects(inABin([placed(kind, unit: nil)], reversed: true))
            XCTAssertLessThan(found[0].y, found[1].y, kind)
        }
    }

    // MARK: - Accessibility

    private func spoken(_ mark: [String: Any], rows: [[String]]) -> String? {
        let spec = ChartDescription.parse(chart([mark]), logger: nil).spec
        return ChartMarkResolver.resolve(spec, rows: rows).accessibleName
    }

    func testAChartWhoseMarksSayNothingHasNoName() {
        XCTAssertNil(spoken(bar, rows: [["Mon", "1"]]))
    }

    func testEachMarkSaysItsLabelAndValueWithItsRow() {
        var mark = bar
        mark["accessibilityLabel"] = "$day"
        mark["accessibilityValue"] = "$high users"
        XCTAssertEqual(spoken(mark, rows: [["Mon", "1"], ["Tue", "2"]]), "Mon, 1 users; Tue, 2 users")
    }

    func testALabelOrAValueAloneIsSaid() {
        var label = bar
        label["accessibilityLabel"] = "Total"
        XCTAssertEqual(spoken(label, rows: [["Mon", "1"]]), "Total")
        var value = bar
        value["accessibilityValue"] = "$high"
        XCTAssertEqual(spoken(value, rows: [["Mon", "1"]]), "1")
    }

    func testAHiddenMarkSaysNothing() {
        var mark = bar
        mark["accessibilityLabel"] = "Total"
        mark["accessibilityHidden"] = true
        XCTAssertNil(spoken(mark, rows: [["Mon", "1"]]))
    }

    func testTheModifierNearestAMarkIsSaid() {
        var mark = bar
        mark["accessibilityLabel"] = "Own"
        let plot: [String: Any] = ["type": "Plot", "accessibilityLabel": "Plot", "content": [["type": "ForEach", "content": [mark]]]]
        let spec = ChartDescription.parse(["columns": columns, "content": [plot]], logger: nil).spec
        XCTAssertEqual(ChartMarkResolver.resolve(spec, rows: [["Mon", "1"]]).accessibleName, "Own")
    }

    func testAnEmptyTextSaysNothing() {
        var mark = bar
        mark["accessibilityLabel"] = ""
        XCTAssertNil(spoken(mark, rows: [["Mon", "1"]]))
    }

    func testAMarkOutsideAForEachSaysItsText() {
        var rule: [String: Any] = ["type": "RuleMark", "y": value("Goal", 5)]
        rule["accessibilityLabel"] = "Goal"
        let spec = ChartDescription.parse(["columns": columns, "content": [rule]], logger: nil).spec
        XCTAssertEqual(ChartMarkResolver.resolve(spec, rows: []).accessibleName, "Goal")
    }

    func testANameStopsAtAHundredMarks() {
        var mark = bar
        mark["accessibilityLabel"] = "$day"
        let name = spoken(mark, rows: (0..<500).map { ["D\($0)", "1"] })
        XCTAssertEqual(name?.components(separatedBy: "; ").count, 100)
    }

    func testMarksPastAFullNameReadNoText() {
        var mark = bar
        mark["accessibilityLabel"] = "$day"
        let spec = ChartDescription.parse(chart([mark, mark, mark]), logger: nil).spec
        let marks = ChartMarkResolver.resolve(spec, rows: [["Skipped", "x"]] + (0..<500).map { ["D\($0)", "1"] })
        XCTAssertNil(marks.instances.last?.accessibleText)
        let said = marks.accessibleName?.components(separatedBy: "; ")
        XCTAssertEqual(said?.count, 100, "three to a row run past 100, and the name still stops there")
        XCTAssertEqual(said?.first, "D0", "a skipped row says nothing")
    }

    func testAForEachWithItsOwnColumnsSaysItsOwnRows() {
        var chartMark = bar
        chartMark["accessibilityLabel"] = "$day"
        let own: [String: Any] = ["type": "ForEach", "columns": ["who", ["name": "goal", "type": "number"], "day"], "data": [["Ann", 1, "Sun"]],
                                  "content": [["type": "RuleMark", "y": value("Goal", "$goal"), "accessibilityLabel": "$who $day"]]]
        let chartRows: [String: Any] = ["type": "ForEach", "content": [chartMark]]
        let spec = ChartDescription.parse(["columns": columns, "content": [own, chartRows]], logger: nil).spec
        XCTAssertEqual(ChartMarkResolver.resolve(spec, rows: [["Mon", "1"]]).accessibleName, "Ann Sun; Mon")
    }

    // MARK: - Sectors

    private let sectorColumns: [Any] = ["kind", ["name": "n", "type": "number"]]
    private var slice: [String: Any] { ["type": "SectorMark", "angle": value("N", "$n"), "foregroundStyle": ["by": value("Kind", "$kind")]] }

    private func pie(_ mark: [String: Any], rows: [[String]], _ extra: [String: Any] = ["chartLegend": "hidden"], width: Double = 300, height: Double = 200) -> [ChartPrimitive] {
        var description: [String: Any] = ["columns": sectorColumns, "content": [["type": "ForEach", "content": [mark]]]]
        description.merge(extra) { $1 }
        return layout(description, rows: rows, width: width, height: height)
    }

    private func reach(_ elements: [ChartPathElement]) -> (x: ClosedRange<Double>, y: ClosedRange<Double>) {
        let found = points(elements)
        let xs = found.map(\.x), ys = found.map(\.y)
        return (xs.min()!...xs.max()!, ys.min()!...ys.max()!)
    }

    private let shares = [["A", "40"], ["B", "30"], ["C", "20"], ["D", "10"]]

    func testASectorPerRowInItsColor() {
        let primitives = pie(slice, rows: shares)
        XCTAssertEqual(fills(primitives).count, 4)
        let found = primitives.compactMap { primitive -> ChartInk? in
            if case .fill(_, let ink) = primitive { return ink } else { return nil }
        }
        XCTAssertEqual(found, ChartLayout.seriesColors.prefix(4).map { .color($0) })
    }

    func testAPieIsCenteredAndAsWideAsTheShortSide() {
        let primitives = pie(slice, rows: [["A", "1"]])
        let found = reach(fills(primitives)[0])
        XCTAssertEqual(found.y.upperBound - found.y.lowerBound, 200, accuracy: 0.05)
        XCTAssertEqual((found.x.upperBound + found.x.lowerBound) / 2, 150, accuracy: 0.05)
    }

    func testASectorIsItsShareOfTheCircle() {
        // Two equal sectors: the first ends at the bottom, on the middle line.
        let primitives = pie(slice, rows: [["A", "5"], ["B", "5"]])
        let first = reach(fills(primitives)[0])
        XCTAssertEqual(first.x.lowerBound, 150, accuracy: 0.05, "the right half")
    }

    func testAPieHasNoAxesAskedOrNot() {
        for extra in [["chartLegend": "hidden"], ["chartLegend": "hidden", "chartXAxis": "visible", "chartYAxis": "visible"]] as [[String: Any]] {
            let primitives = pie(slice, rows: shares, extra)
            XCTAssertEqual(lines(primitives, ink: ChartLayout.gridInk).count, 0)
            XCTAssertEqual(texts(primitives), [])
        }
    }

    func testAMarkBesideASectorHasNoAxesEither() {
        let point: [String: Any] = ["type": "PointMark", "x": value("X", 5), "y": value("Y", 5)]
        let primitives = pie(point, rows: [["A", "1"]], ["chartLegend": "hidden", "content": [["type": "ForEach", "content": [slice, point]]]])
        XCTAssertEqual(fills(primitives).count, 1)
        XCTAssertEqual(symbols(primitives).count, 1)
        XCTAssertEqual(texts(primitives), [])
    }

    func testAZeroKeepsItsColorPlaceAndLegendEntryAndDrawsNothing() {
        let primitives = pie(slice, rows: [["A", "5"], ["B", "0"], ["C", "5"]], [:])
        let found = primitives.compactMap { primitive -> ChartInk? in
            if case .fill(_, let ink) = primitive { return ink } else { return nil }
        }
        XCTAssertEqual(found, [.color(ChartLayout.seriesColors[0]), .color(ChartLayout.seriesColors[2])])
        XCTAssertEqual(listed(primitives), ["A", "B", "C"])
    }

    func testRadiiCountFromThePlotAndInnerFromOuter() {
        var ratio = slice
        ratio["outerRadius"] = ["ratio": 0.5]
        ratio["innerRadius"] = ["ratio": 0.5]
        let halved = reach(fills(pie(ratio, rows: [["A", "1"]]))[0])
        XCTAssertEqual(halved.y.upperBound - halved.y.lowerBound, 100, accuracy: 0.05, "half of the 100 radius")
        var hole = fills(pie(ratio, rows: [["A", "1"]]))[0]
        hole.removeFirst(hole.firstIndex(of: .close) ?? 0)
        hole.removeFirst()
        let inner = reach(hole)
        XCTAssertEqual(inner.y.upperBound - inner.y.lowerBound, 50, accuracy: 0.05, "half of that outer radius")
    }

    func testRadiiInPointsAndInsets() {
        var fixed = slice
        fixed["outerRadius"] = 50
        let small = reach(fills(pie(fixed, rows: [["A", "1"]]))[0])
        XCTAssertEqual(small.y.upperBound - small.y.lowerBound, 100, accuracy: 0.05)
        var inset = slice
        inset["outerRadius"] = ["inset": 10]
        let less = reach(fills(pie(inset, rows: [["A", "1"]]))[0])
        XCTAssertEqual(less.y.upperBound - less.y.lowerBound, 180, accuracy: 0.05)
    }

    func testAnOuterRadiusStopsAtThePlotsAndInnerRadiiCountFromThere() {
        var plain = slice
        plain["innerRadius"] = ["ratio": 0.5]
        let expected = fills(pie(plain, rows: shares))
        for radius in [300, ["ratio": 2], ["inset": -50]] as [Any] {
            var big = plain
            big["outerRadius"] = radius
            XCTAssertEqual(fills(pie(big, rows: shares)), expected, "\(radius)")
        }
    }

    func testAnAngularInsetReachesTheOutline() {
        var inset = slice
        inset["angularInset"] = 3
        XCTAssertNotEqual(fills(pie(inset, rows: shares))[0], fills(pie(slice, rows: shares))[0])
    }

    func testACornerRadiusReachesTheOutlineAndHasNoDefault() {
        var rounded = slice
        rounded["cornerRadius"] = 6
        XCTAssertNotEqual(fills(pie(rounded, rows: shares))[0], fills(pie(slice, rows: shares))[0])
        XCTAssertEqual(reach(fills(pie(slice, rows: shares))[3]).x.upperBound, 150, accuracy: 0.05, "plain, a slice has its point at the center")
    }

    func testAPlotStylesPaddingShrinksThePie() {
        let found = reach(fills(pie(slice, rows: [["A", "1"]], ["chartLegend": "hidden", "chartPlotStyle": ["padding": 20]]))[0])
        XCTAssertEqual(found.y.upperBound - found.y.lowerBound, 160, accuracy: 0.05)
    }

    func testALegendTakesItsRoomFromThePie() {
        let found = reach(fills(pie(slice, rows: [["A", "1"]], [:]))[0])
        XCTAssertEqual(found.y.upperBound - found.y.lowerBound, 200 - 14, accuracy: 0.05, "a row of 10 and 4 off")
    }

    func testANumberColorDrawsAGradientPie() {
        let mark: [String: Any] = ["type": "SectorMark", "angle": value("N", "$n"), "foregroundStyle": ["by": value("N", "$n")]]
        let primitives = pie(mark, rows: shares, [:])
        XCTAssertEqual(bars(primitives).count, 1)
    }

    func testEffectsTakeEachSector() {
        var faded = slice
        faded["opacity"] = 0.5
        XCTAssertEqual(effects(pie(faded, rows: shares)).count, 4)
    }

    func testNegativesComeFirstTheLastOfThemFirst() {
        let primitives = pie(slice, rows: [["A", "40"], ["B", "-20"], ["C", "30"], ["D", "-10"]])
        let starts = fills(primitives).map { points($0)[0] }
        func angle(_ point: ChartPoint) -> Double {
            let turn = atan2(point.x - 150, 100 - point.y) / (2 * .pi)
            return turn < -1e-9 ? turn + 1 : turn
        }
        XCTAssertEqual(angle(starts[3]), 0, accuracy: 1e-6, "D, the last negative, at the top")
        XCTAssertEqual(angle(starts[1]), 0.1, accuracy: 1e-6, "then B")
        XCTAssertEqual(angle(starts[0]), 0.3, accuracy: 1e-6, "then the positives, in order")
        XCTAssertEqual(angle(starts[2]), 0.7, accuracy: 1e-6)
    }

    func testAllNegativesMakeAWholeCircle() {
        let primitives = pie(slice, rows: [["A", "-1"]])
        let found = reach(fills(primitives)[0])
        XCTAssertEqual(found.y.upperBound - found.y.lowerBound, 200, accuracy: 0.05)
    }

    func testAnUnreadableValueDrawsNothingAndCountsForNothing() {
        let primitives = pie(slice, rows: [["B", "nan"], ["C", "5"]])
        XCTAssertEqual(fills(primitives).count, 1)
        let found = reach(fills(primitives)[0])
        XCTAssertEqual(found.y.upperBound - found.y.lowerBound, 200, accuracy: 0.05, "the whole circle")
    }

    func testValuesPastAnySumStayDrawable() {
        let primitives = pie(slice, rows: [["A", "1e308"], ["B", "1e308"], ["C", "1e308"]])
        XCTAssertEqual(fills(primitives).count, 3)
        XCTAssertTrue(primitives.allSatisfy(\.isDrawable))
    }

    func testATinyChartStaysDrawable() {
        var mark = slice
        mark["cornerRadius"] = 4
        mark["angularInset"] = 2
        mark["innerRadius"] = ["ratio": 0.5]
        XCTAssertTrue(pie(mark, rows: shares, width: 1, height: 1).allSatisfy(\.isDrawable))
    }

    func testAnExtremeRadiusStaysDrawable() {
        for radius in [1e300, -5, 0] {
            var mark = slice
            mark["innerRadius"] = radius
            mark["outerRadius"] = radius
            XCTAssertTrue(pie(mark, rows: shares).allSatisfy(\.isDrawable), "\(radius)")
        }
    }

    // MARK: - Plot style

    private func styled(_ style: [String: Any]) -> [ChartPrimitive] {
        layout(chart([bar], ["chartPlotStyle": style]), rows: [["Mon", "2"], ["Tue", "4"]])
    }

    private func layers(_ primitives: [ChartPrimitive]) -> [ChartPlotLayer] {
        primitives.compactMap { primitive in
            if case .beginPlot(let layer) = primitive { return layer } else { return nil }
        }
    }

    func testAChartWithoutAStyleHasNoLayer() {
        XCTAssertEqual(layers(layout(chart([bar]), rows: [["Mon", "2"]])), [])
    }

    func testABackgroundIsOverTheGridAndUnderTheMarks() throws {
        let primitives = styled(["background": "red"])
        let begin = try XCTUnwrap(primitives.firstIndex { if case .beginPlot = $0 { return true } else { return false } })
        let fill = try XCTUnwrap(primitives.firstIndex { if case .roundedFill = $0 { return true } else { return false } })
        let firstBar = try XCTUnwrap(primitives.firstIndex { if case .bar = $0 { return true } else { return false } })
        let lastLine = try XCTUnwrap(primitives.lastIndex { if case .line = $0 { return true } else { return false } })
        XCTAssertLessThan(lastLine, begin, "every gridline is under it")
        XCTAssertLessThan(begin, fill)
        XCTAssertLessThan(fill, firstBar)
    }

    func testOpacityRadiusAndClipAreTheLayers() throws {
        XCTAssertEqual(try XCTUnwrap(layers(styled(["opacity": 0.4])).first).opacity, 0.4)
        let rounded = try XCTUnwrap(layers(styled(["cornerRadius": 8])).first)
        XCTAssertEqual(rounded.radius, 8)
        XCTAssertTrue(rounded.clips)
        XCTAssertTrue(try XCTUnwrap(layers(styled(["clipShape": "rectangle"])).first).clips)
        XCTAssertFalse(try XCTUnwrap(layers(styled(["background": "red"])).first).clips, "a background alone cuts nothing")
    }

    func testACornerRadiusOf0Clips() throws {
        XCTAssertTrue(try XCTUnwrap(layers(styled(["cornerRadius": 0])).first).clips, "measured on macOS 27")
    }

    func testTheLargerOfACornerRadiusAndARoundedClipShapeShows() throws {
        for (corner, clip) in [(30.0, 4.0), (4.0, 30.0)] {
            let style: [String: Any] = ["cornerRadius": corner, "clipShape": ["type": "roundedRectangle", "cornerRadius": clip]]
            XCTAssertEqual(try XCTUnwrap(layers(styled(style)).first).radius, 30)
        }
    }

    func testARadiusStopsAtHalfTheShortSide() throws {
        let primitives = styled(["cornerRadius": "inf", "background": "red"])
        let layer = try XCTUnwrap(layers(primitives).first)
        XCTAssertEqual(layer.radius, layer.rect.height / 2, accuracy: 0.001)
        XCTAssertTrue(primitives.contains { if case .roundedFill = $0 { return true } else { return false } }, "the background stays")
    }

    func testABeginHasItsEnd() {
        func ends(_ primitives: [ChartPrimitive]) -> Int {
            primitives.filter { if case .endPlot = $0 { return true } else { return false } }.count
        }
        XCTAssertEqual(ends(styled(["background": "red", "opacity": 0.5])), 1)
        let tooLarge = styled(["background": "red", "opacity": 0.5, "frame": ["height": 1e45]])
        XCTAssertEqual(layers(tooLarge).count, 0, "past what GSK holds")
        XCTAssertEqual(ends(tooLarge), 0, "gone with its begin")
    }

    func testABorderDrawsAroundTheFrameAfterTheLayer() throws {
        let primitives = styled(["border": ["color": "red", "width": 2]])
        guard case .border(_, let width, let ink)? = primitives.last else { return XCTFail("expected a border last") }
        XCTAssertEqual(width, 2)
        XCTAssertEqual(ink, .color(.named(.red)))
        XCTAssertEqual(layers(primitives), [], "a border alone needs no layer")
    }

    func testPaddingMovesThePlotAndItsAxesIn() {
        let plain = rects(layout(chart([bar]), rows: [["Mon", "2"]]))[0]
        let padded = rects(layout(chart([bar], ["chartPlotStyle": ["padding": 10]]), rows: [["Mon", "2"]]))[0]
        XCTAssertEqual(padded.x + padded.width / 2, plain.x + plain.width / 2, accuracy: 0.001, "centered in the same room")
        XCTAssertEqual(padded.width, plain.width - 20 * 0.7, accuracy: 0.001)
        XCTAssertEqual(padded.height, plain.height - 20, accuracy: 0.001)
        func top(_ primitives: [ChartPrimitive]) throws -> Double { try XCTUnwrap(lines(primitives, ink: ChartLayout.gridInk).map(\.from.y).min()) }
        XCTAssertEqual(try top(layout(chart([bar], ["chartPlotStyle": ["padding": 10]]), rows: [["Mon", "2"]])),
                       try top(layout(chart([bar]), rows: [["Mon", "2"]])) + 10, accuracy: 0.001, "the gridlines go with it")
    }

    func testPaddingPastTheFrameLeavesAPointInTheMiddle() {
        let plain = rects(layout(chart([bar]), rows: [["Mon", "2"]]))[0]
        let style: [String: Any] = ["frame": ["height": 40], "padding": ["top": 30, "bottom": 20]]
        let squeezed = rects(layout(chart([bar], ["chartPlotStyle": style]), rows: [["Mon", "2"]]))[0]
        XCTAssertEqual(squeezed.height, 1, accuracy: 0.001)
        XCTAssertEqual(squeezed.y + squeezed.height / 2, plain.y + plain.height / 2 + 5, accuracy: 0.001, "centered, with what top adds over bottom")
    }

    func testAFrameFixesThePlotsSizeCenteredInItsRoom() {
        let plain = rects(layout(chart([bar]), rows: [["Mon", "2"]]))[0]
        let framed = rects(layout(chart([bar], ["chartPlotStyle": ["frame": ["height": 50]]]), rows: [["Mon", "2"]]))[0]
        XCTAssertEqual(framed.height, 50, accuracy: 0.001)
        XCTAssertEqual(framed.y + framed.height / 2, plain.y + plain.height / 2, accuracy: 0.001)
    }

    func testAMinimumAndAMaximumLimitThePlotsRoom() {
        let plain = rects(layout(chart([bar]), rows: [["Mon", "2"]]))[0]
        func framed(_ frame: [String: Any]) -> ChartRect {
            rects(layout(chart([bar], ["chartPlotStyle": ["frame": frame]]), rows: [["Mon", "2"]]))[0]
        }
        XCTAssertEqual(framed(["maxHeight": 50]).height, 50, accuracy: 0.001)
        XCTAssertEqual(framed(["maxWidth": 100]).width, 70, accuracy: 0.001)
        let tall = framed(["minHeight": 400])
        XCTAssertEqual(tall.height, 400, accuracy: 0.001)
        XCTAssertEqual(tall.y + 200, plain.y + plain.height / 2, accuracy: 0.001, "centered, past its room too")
        XCTAssertEqual(framed(["maxHeight": "inf", "minHeight": 30]), plain, "the room is between them")
        XCTAssertEqual(framed(["idealHeight": 40]), plain, "an ideal size changes nothing")
    }

    func testAFrameThatIsNoSizeLeavesThePlotAlone() {
        let plain = rects(layout(chart([bar]), rows: [["Mon", "2"]]))[0]
        for frame: [String: Any] in [["height": "inf"], ["width": -10], ["minWidth": "inf"], ["maxHeight": -1]] {
            XCTAssertEqual(rects(layout(chart([bar], ["chartPlotStyle": ["frame": frame]]), rows: [["Mon", "2"]]))[0], plain, "\(frame)")
        }
    }

    // MARK: - Axis titles

    private func turned(_ primitives: [ChartPrimitive]) -> (text: String, center: ChartPoint, degrees: Double)? {
        primitives.compactMap { primitive -> (String, ChartPoint, Double)? in
            if case .turnedText(let text, let center, let degrees, _) = primitive { return (text, center, degrees) } else { return nil }
        }.first
    }

    func testAnXTitleSitsUnderTheLabelsAtTheLeadingEnd() throws {
        let primitives = layout(chart([bar], ["chartXAxisLabel": "Days"]), rows: [["Mon", "1"]])
        let title = try XCTUnwrap(textPosition("Days", in: primitives)), label = try XCTUnwrap(textPosition("Mon", in: primitives))
        XCTAssertEqual(title.x, 0, accuracy: 0.001)
        XCTAssertEqual(title.y, label.y + 10 + 8, accuracy: 0.001, "past the label, 8 off")
        XCTAssertLessThanOrEqual(title.y + 10, 220, "inside the chart")
    }

    func testAYTitleSitsAboveThePlotAtTheChartsTrailingEdge() throws {
        let plain = rects(layout(chart([bar]), rows: [["Mon", "1"]]))[0]
        let primitives = layout(chart([bar], ["chartYAxisLabel": "Sales"]), rows: [["Mon", "1"]])
        XCTAssertEqual(try XCTUnwrap(textPosition("Sales", in: primitives)).x, 306, accuracy: 0.001)
        XCTAssertGreaterThan(rects(primitives)[0].y, plain.y, "the plot makes room")
    }

    func testAYTitleStaysByAFramedPlot() throws {
        let rows = [["Mon", "1"]]
        let plain = layout(chart([bar], ["chartYAxisLabel": "Sales"]), rows: rows)
        let framed = layout(chart([bar], ["chartYAxisLabel": "Sales", "chartPlotStyle": ["frame": ["width": 100]]]), rows: rows)
        let room = try XCTUnwrap(textPosition("Sales", in: plain)).x - (rects(plain)[0].x + rects(plain)[0].width / 2 + rects(plain)[0].width / 0.7 / 2)
        let center = rects(framed)[0].x + rects(framed)[0].width / 2
        XCTAssertEqual(try XCTUnwrap(textPosition("Sales", in: framed)).x, center + 50 + room, accuracy: 0.001, "its room off the plot, as without a frame")
    }

    func testAYTitleOnASideIsTurnedAndCentered() throws {
        let leading = layout(chart([bar], ["chartYAxisLabel": ["text": "Sales", "position": "leading"]]), rows: [["Mon", "1"]])
        let left = try XCTUnwrap(turned(leading))
        XCTAssertEqual(left.degrees, 90, "both sides read top to bottom, as measured")
        XCTAssertEqual(left.center.x, 5, accuracy: 0.001, "in the room of 18: the title of 10, then 8 to the plot")
        XCTAssertEqual(rects(leading)[0].x, 18 + (306 - 18 - 22) * 0.15, accuracy: 0.001, "the plot moves over: the bar is 0.7 of it, centered")
        XCTAssertEqual(left.center.y, 206 / 2, accuracy: 0.001, "the middle of the plot, from the chart's top to 206")
        let trailing = layout(chart([bar], ["chartYAxisLabel": ["text": "Sales", "position": "trailing"]]), rows: [["Mon", "1"]])
        let right = try XCTUnwrap(turned(trailing))
        XCTAssertEqual(right.degrees, 90)
        XCTAssertEqual(right.center.x, 306 - 5, accuracy: 0.001, "past the labels")
    }

    func testASideTitleTakesOnlyTheVerticalPartOfAnAlignment() throws {
        func centerY(_ alignment: String) throws -> Double {
            try XCTUnwrap(turned(layout(chart([bar], ["chartYAxisLabel": ["text": "Sales", "position": "leading", "alignment": alignment]]), rows: [["Mon", "1"]]))).center.y
        }
        let top = 0.0, bottom = 206.0, half = 15.0
        for alignment in ["top", "topLeading", "topTrailing"] {
            XCTAssertEqual(try centerY(alignment), top + half, accuracy: 0.001, "\(alignment): its start at the plot's top")
        }
        for alignment in ["bottom", "bottomLeading", "bottomTrailing"] {
            XCTAssertEqual(try centerY(alignment), bottom - half, accuracy: 0.001, "\(alignment): its end at the plot's bottom")
        }
        for alignment in ["center", "leading", "trailing"] {
            XCTAssertEqual(try centerY(alignment), (top + bottom) / 2, accuracy: 0.001, alignment)
        }
    }

    func testATitleBelowOrAboveTakesOnlyTheHorizontalPartOfAnAlignment() throws {
        func x(_ alignment: String) throws -> Double {
            try XCTUnwrap(textPosition("Days", in: layout(chart([bar], ["chartXAxisLabel": ["text": "Days", "alignment": alignment]]), rows: [["Mon", "1"]]))).x
        }
        for alignment in ["leading", "topLeading", "bottomLeading"] {
            XCTAssertEqual(try x(alignment), 0, accuracy: 0.001, alignment)
        }
        for alignment in ["trailing", "topTrailing", "bottomTrailing"] {
            XCTAssertEqual(try x(alignment), 284, accuracy: 0.001, alignment)
        }
        for alignment in ["center", "top", "bottom"] {
            XCTAssertEqual(try x(alignment), 142, accuracy: 0.001, alignment)
        }
    }

    func testAYTitleAlignsAlongTheWholeChartPastLeadingLabels() throws {
        let leadingAxis: [String: Any] = ["chartYAxis": [["type": "AxisMarks", "position": "leading"]]]
        func x(_ alignment: String?) throws -> Double {
            var label: [String: Any] = ["text": "Sales"]
            label["alignment"] = alignment
            var extra = leadingAxis
            extra["chartYAxisLabel"] = label
            return try XCTUnwrap(textPosition("Sales", in: layout(chart([bar], extra), rows: [["Mon", "1"]]))).x
        }
        XCTAssertEqual(try x("leading"), 0, accuracy: 0.001)
        XCTAssertEqual(try x("center"), 153, accuracy: 0.001)
        XCTAssertEqual(try x("trailing"), 306, accuracy: 0.001)
        XCTAssertEqual(try x(nil), 0, accuracy: 0.001, "with its labels on the leading edge, a title starts there")
    }

    func testAYTitleStaysTrailingUnlessTheLabelsTakeRoomOnlyOnTheLeadingEdge() throws {
        func x(_ axis: Any, rows: [[String]], _ mark: [String: Any]) throws -> Double {
            try XCTUnwrap(textPosition("Sales", in: layout(chart([mark], ["chartYAxis": axis, "chartYAxisLabel": "Sales"]), rows: rows))).x
        }
        let both = [["type": "AxisMarks", "position": "leading"], ["type": "AxisMarks", "position": "trailing"]]
        XCTAssertEqual(try x(both, rows: [["Mon", "1"]], bar), 306, accuracy: 0.001)
        let noLabels: [[String: Any]] = [["type": "AxisMarks", "position": "leading", "content": [["type": "AxisGridLine"]]]]
        XCTAssertEqual(try x(noLabels, rows: [["Mon", "1"]], bar), 306, accuracy: 0.001)
        XCTAssertEqual(try x("hidden", rows: [["Mon", "1"]], bar), 306, accuracy: 0.001)
        let bands = [["type": "AxisMarks", "position": "leading"]]
        XCTAssertEqual(try x(bands, rows: [["Mon", "1"]], sideways), 306, accuracy: 0.001, "labels of bands take no room")
    }

    func testAnXTitleTurnsOnASideAsAYTitleDoes() throws {
        let leading = layout(chart([bar], ["chartXAxisLabel": ["text": "Days", "position": "leading"]]), rows: [["Mon", "1"]])
        XCTAssertEqual(try XCTUnwrap(turned(leading)).text, "Days")
        XCTAssertEqual(leading, layout(chart([bar], ["chartYAxisLabel": ["text": "Days", "position": "leading"]]), rows: [["Mon", "1"]]))
    }

    func testTwoTitlesShareAnEdgeEachItsOwnSpacingOff() throws {
        let labels: [String: Any] = ["chartXAxisLabel": ["text": "Days", "position": "top", "spacing": 4], "chartYAxisLabel": ["text": "Sales", "spacing": 20]]
        let primitives = layout(chart([bar], labels), rows: [["Mon", "1"]])
        let plotTop = rects(primitives)[0].y
        XCTAssertEqual(plotTop, 30, accuracy: 0.001, "the larger of the two rooms, 10 + 20")
        XCTAssertEqual(try XCTUnwrap(textPosition("Days", in: primitives)).y, plotTop - 4, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(textPosition("Sales", in: primitives)).y, plotTop - 20, accuracy: 0.001)
    }

    func testASpacingPastTheTitleTakesNoRoomBack() {
        let plain = rects(layout(chart([bar]), rows: [["Mon", "1"]]))[0]
        let bottom = rects(layout(chart([bar], ["chartXAxisLabel": ["text": "Days", "spacing": -60]]), rows: [["Mon", "1"]]))[0]
        XCTAssertEqual(bottom.y + bottom.height, plain.y + plain.height, accuracy: 0.001)
        let side = rects(layout(chart([bar], ["chartYAxisLabel": ["text": "Sales", "position": "leading", "spacing": -60]]), rows: [["Mon", "1"]]))[0]
        XCTAssertEqual(side.x, plain.x, accuracy: 0.001)
    }

    func testATitleDrawsWithNoMarksAtAll() throws {
        let primitives = layout(chart([], ["chartXAxisLabel": "Days", "chartYAxisLabel": "Sales"]))
        XCTAssertEqual(try XCTUnwrap(textPosition("Days", in: primitives)).x, 0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(textPosition("Sales", in: primitives)).x, 306, accuracy: 0.001)
    }

    func testATopTitleStandsOutsideTopLabels() throws {
        let axis: [String: Any] = ["chartXAxis": [["type": "AxisMarks", "position": "top"]], "chartXAxisLabel": ["text": "Days", "position": "top"]]
        let primitives = layout(chart([bar], axis), rows: [["Mon", "1"]])
        let plotTop = rects(primitives)[0].y
        XCTAssertEqual(plotTop, 32, accuracy: 0.001, "a row of 14, 8 and the title of 10")
        XCTAssertEqual(try XCTUnwrap(textPosition("Days", in: primitives)).y, 10, accuracy: 0.001, "its bottom")
    }

    func testATitlesAlignmentAndSpacing() throws {
        let center = layout(chart([bar], ["chartXAxisLabel": ["text": "Days", "alignment": "center"]]), rows: [["Mon", "1"]])
        XCTAssertEqual(try XCTUnwrap(textPosition("Days", in: center)).x, (306 - 22) / 2, accuracy: 0.001, "the middle of the plot, less labels of 18 and their gap")
        let far = layout(chart([bar], ["chartXAxisLabel": ["text": "Days", "spacing": 20]]), rows: [["Mon", "1"]])
        let near = layout(chart([bar], ["chartXAxisLabel": "Days"]), rows: [["Mon", "1"]])
        XCTAssertLessThan(try XCTUnwrap(textPosition("Mon", in: far)).y, try XCTUnwrap(textPosition("Mon", in: near)).y, "more room under the plot")
    }

    func testAnXTitleOnTopStandsAboveThePlot() throws {
        let primitives = layout(chart([bar], ["chartXAxisLabel": ["text": "Days", "position": "top"]]), rows: [["Mon", "1"]])
        let title = try XCTUnwrap(textPosition("Days", in: primitives))
        XCTAssertLessThan(title.y, rects(primitives)[0].y)
    }

    func testAValueWithAUnitGoesInTheMiddleOfItsBin() {
        let scale = ChartAxisScale(kind: .dates(lo: Date(timeIntervalSinceReferenceDate: 0), hi: Date(timeIntervalSinceReferenceDate: 86400 * 10)), start: 0, end: 100)
        let date = Date(timeIntervalSinceReferenceDate: 86400 * 4 + 3600)
        let bin = ChartDates.bin(date, .day)
        let position = scale.position(.date(date), unit: .day)
        XCTAssertEqual(try XCTUnwrap(position), (scale.position(bin.start) + scale.position(bin.end)) / 2, accuracy: 0.001)
        XCTAssertEqual(scale.binWidth(.date(date), unit: .day), 10, accuracy: 0.5)
        XCTAssertEqual(scale.position(.date(date), unit: nil), scale.position(date))
    }

    func testADateAxisChoosesAStrideThatFits() {
        let lo = Date(timeIntervalSinceReferenceDate: 0)
        XCTAssertEqual(ChartDates.stride(lo, lo.addingTimeInterval(86400 * 28), count: 5).unit, .weekOfYear)
        XCTAssertEqual(ChartDates.stride(lo, lo.addingTimeInterval(86400 * 365), count: 5), ChartDateStride(unit: .month, count: 3))
        XCTAssertEqual(ChartDates.stride(lo, lo.addingTimeInterval(86400 * 365 * 8), count: 5), ChartDateStride(unit: .year, count: 2))
        // The start of a year in the time zone that bins dates, which need not be GMT.
        let january = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 1)) ?? lo
        let ticks = ChartDates.ticks(january, january.addingTimeInterval(86400 * 365), stride: ChartDateStride(unit: .month, count: 3))
        XCTAssertEqual(ticks.count, 5, "January to the next January: \(ticks)")
    }

    func testAnAutomaticDateAxisTakesTheStrideWithTicksClosestToFour() throws {
        // Each pair as Swift Charts strides it (measured on macOS 27). A date without a time is noon
        // (DateHelper), and weeks start on Sunday there.
        let saved = ChartDates.calendar
        defer { ChartDates.calendar = saved }
        ChartDates.calendar.firstWeekday = 1
        func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0, _ second: Int = 0) throws -> Date {
            try XCTUnwrap(saved.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)))
        }
        let cases: [(Date, Date, ChartDateStride)] = [
            (try date(2026, 1, 5), try date(2026, 1, 10), .init(unit: .day, count: 1)),
            (try date(2026, 1, 5), try date(2026, 1, 15), .init(unit: .day, count: 2)),
            (try date(2026, 1, 5), try date(2026, 1, 19), .init(unit: .weekOfYear, count: 1)),
            (try date(2026, 1, 5), try date(2026, 2, 9), .init(unit: .weekOfYear, count: 1)),
            (try date(2026, 1, 5), try date(2026, 2, 19), .init(unit: .weekOfYear, count: 2)),
            (try date(2026, 1, 5), try date(2026, 3, 21), .init(unit: .weekOfYear, count: 2)),
            (try date(2026, 1, 5), try date(2026, 4, 5), .init(unit: .month, count: 1)),
            (try date(2026, 1, 5), try date(2026, 5, 18), .init(unit: .month, count: 1)),
            (try date(2026, 1, 5), try date(2026, 6, 4), .init(unit: .month, count: 1)),
            (try date(2026, 1, 5), try date(2026, 7, 4), .init(unit: .month, count: 2)),
            (try date(2026, 1, 5), try date(2026, 11, 1), .init(unit: .month, count: 2)),
            (try date(2026, 1, 5), try date(2027, 1, 5), .init(unit: .month, count: 3)),
            (try date(2026, 1, 5), try date(2027, 5, 20), .init(unit: .month, count: 3)),
            (try date(2026, 1, 5), try date(2028, 1, 5), .init(unit: .month, count: 6)),
            (try date(2026, 1, 5), try date(2029, 1, 5), .init(unit: .year, count: 1)),
            (try date(2026, 1, 5), try date(2032, 1, 5), .init(unit: .year, count: 2)),
            (try date(2026, 1, 5), try date(2038, 1, 5), .init(unit: .year, count: 2)),
            (try date(2026, 1, 5), try date(2056, 1, 5), .init(unit: .year, count: 10)),
            // Ticks inside the span count, not the span over the stride: weeks would draw 6 here
            // (Jan 4 to Feb 8), and 5 from Jan 11 in the next.
            (try date(2026, 1, 3), try date(2026, 2, 8), .init(unit: .weekOfYear, count: 2)),
            (try date(2026, 1, 4), try date(2026, 2, 14), .init(unit: .weekOfYear, count: 1)),
            (try date(2026, 1, 5, 0), try date(2026, 1, 6, 0), .init(unit: .hour, count: 6)),
            (try date(2026, 1, 5, 0), try date(2026, 1, 7, 0), .init(unit: .hour, count: 12)),
            (try date(2026, 1, 5, 8), try date(2026, 1, 5, 14), .init(unit: .hour, count: 3)),
            (try date(2026, 1, 5, 8), try date(2026, 1, 5, 9), .init(unit: .minute, count: 15)),
            (try date(2026, 1, 5, 8), try date(2026, 1, 5, 8, 10), .init(unit: .minute, count: 5)),
            (try date(2026, 1, 5, 8), try date(2026, 1, 5, 8, 1), .init(unit: .second, count: 15)),
            (try date(2026, 1, 5, 8), try date(2026, 1, 5, 16), .init(unit: .hour, count: 3)),
            (try date(2026, 1, 5, 8), try date(2026, 1, 5, 20), .init(unit: .hour, count: 3)),
            (try date(2026, 1, 5, 8), try date(2026, 1, 5, 10), .init(unit: .minute, count: 30)),
            (try date(2026, 1, 5, 8), try date(2026, 1, 5, 8, 40), .init(unit: .minute, count: 15)),
            (try date(2026, 1, 5, 8), try date(2026, 1, 5, 8, 8), .init(unit: .minute, count: 5)),
            (try date(2026, 1, 5, 8), try date(2026, 1, 5, 8, 2), .init(unit: .second, count: 30)),
            (try date(2026, 1, 5, 8), try date(2026, 1, 5, 8, 0, 40), .init(unit: .second, count: 15)),
            (try date(2026, 1, 5, 8), try date(2026, 1, 5, 8, 0, 20), .init(unit: .second, count: 5)),
            (try date(2026, 1, 5, 8), try date(2026, 1, 5, 8, 0, 5), .init(unit: .second, count: 1)),
            // Predicted from the rule, then measured: all but the last held, which found
            // 30 minutes (9:30, 10:00, 10:30).
            (try date(2026, 3, 15), try date(2026, 4, 30), .init(unit: .weekOfYear, count: 2)),
            (try date(2026, 6, 10), try date(2026, 12, 20), .init(unit: .month, count: 2)),
            (try date(2026, 1, 5, 6), try date(2026, 1, 5, 18), .init(unit: .hour, count: 3)),
            (try date(2026, 1, 5), try date(2027, 8, 1), .init(unit: .month, count: 6)),
            (try date(2026, 1, 5), try date(2046, 1, 5), .init(unit: .year, count: 5)),
            (try date(2026, 1, 5), try date(2026, 1, 8), .init(unit: .day, count: 1)),
            (try date(2026, 1, 5, 9, 30), try date(2026, 1, 5, 11), .init(unit: .minute, count: 30)),
            // Of two as close (5 ticks against 3), the one within a year: 2 months would reach Jan 2027.
            (try date(2026, 3, 10), try date(2027, 1, 5), .init(unit: .month, count: 3)),
            (try date(2026, 3, 10), try date(2027, 2, 20), .init(unit: .month, count: 3)),
            // Predicted, then measured: the first, third and fourth held; the second found that a
            // year's labels need no year where 6 months' would (Aug 2026 ... Aug 2028).
            (try date(2026, 11, 20), try date(2027, 2, 1), .init(unit: .weekOfYear, count: 2)),
            (try date(2026, 2, 10), try date(2029, 1, 5), .init(unit: .year, count: 1)),
            (try date(2026, 3, 15), try date(2027, 1, 20), .init(unit: .month, count: 3)),
            (try date(2026, 7, 10), try date(2027, 5, 5), .init(unit: .month, count: 2)),
            // Ties of finer strides across a year stay with the finer one (predicted otherwise, then
            // measured): 2 weeks over months, 2 days over weeks.
            (try date(2026, 12, 1), try date(2027, 2, 21), .init(unit: .weekOfYear, count: 2)),
            (try date(2026, 12, 15), try date(2027, 3, 1), .init(unit: .weekOfYear, count: 2)),
            (try date(2026, 12, 28), try date(2027, 1, 10), .init(unit: .day, count: 2)),
            (try date(2026, 12, 29), try date(2027, 1, 11), .init(unit: .day, count: 2)),
        ]
        for (lo, hi, expected) in cases {
            XCTAssertEqual(ChartDates.axisStride(lo, hi), expected, "\(lo) to \(hi)")
        }
        // An AxisMarks's desiredCount is the ideal (measured over Jan 5 to May 18 and to Jan 5, 2027).
        let counts: [(Date, Int, ChartDateStride)] = [
            (try date(2026, 5, 18), 2, .init(unit: .month, count: 2)), (try date(2026, 5, 18), 3, .init(unit: .month, count: 1)),
            (try date(2026, 5, 18), 6, .init(unit: .month, count: 1)), (try date(2026, 5, 18), 8, .init(unit: .weekOfYear, count: 2)),
            (try date(2026, 5, 18), 12, .init(unit: .weekOfYear, count: 2)), (try date(2027, 1, 5), 2, .init(unit: .month, count: 6)),
            (try date(2027, 1, 5), 8, .init(unit: .month, count: 2)),
        ]
        for (hi, ideal, expected) in counts {
            XCTAssertEqual(ChartDates.axisStride(try date(2026, 1, 5), hi, ideal: ideal), expected, "to \(hi), \(ideal)")
        }
    }

    func testDateLabelsNameTheYearOrDayWhenTheTicksCrossOne() {
        // Each span's labels as Swift Charts writes them (measured on macOS 27); the test metrics
        // give a label's skeleton.
        let saved = ChartDates.calendar
        defer { ChartDates.calendar = saved }
        ChartDates.calendar.firstWeekday = 1
        let columns: [Any] = [["name": "when", "type": "date"], ["name": "high", "type": "number"]]
        let mark: [String: Any] = ["type": "PointMark", "x": value("When", "$when"), "y": value("High", "$high")]
        let description: [String: Any] = ["columns": columns, "content": [["type": "ForEach", "content": [mark]]]]
        let cases: [(String, String, String)] = [
            ("2026-10-10", "2027-03-10", "yMMM"),        // Nov 2026 ... Feb 2027
            ("2026-01-05", "2027-01-05", "MMM"),         // Apr, Jul, Oct: the last tick, Jan 1, does not count
            ("2025-12-20", "2026-03-20", "MMM"),         // Jan, Feb, Mar: the domain crosses, the ticks do not
            ("2026-12-10", "2027-01-09", "MMMd"),        // Dec 13, 20, 27, Jan 3
            ("2026-12-24", "2027-01-14", "yMMMd"),       // Dec 27, 2026, Jan 3, 2027, Jan 10, 2027
            ("2026-12-28", "2027-01-07", "yMMMd"),       // Dec 30, 2026 ... by 2 days
            ("2026-01-05T00:00", "2026-01-06T00:00", "j"),          // 12 AM ... 6 PM: midnight next is the last
            ("2026-01-05T18:00", "2026-01-06T06:00", "MMMdj"),      // Jan 5 at 6 PM ... Jan 6 at 3 AM
            ("2026-01-05T23:30", "2026-01-06T00:30", "MMMdjm"),     // Jan 5 at 11:30 PM ...
            ("2026-12-30T12:00", "2027-01-01T12:00", "yMMMdj"),     // Dec 30, 2026 at 12 PM ...
            // Predicted, then measured, all three held: Jan is drawn yet does not count, as the last.
            ("2026-09-10", "2027-01-20", "MMM"),         // Oct, Nov, Dec, Jan
            ("2026-12-29", "2027-01-02", "yMMMd"),       // Dec 30, 2026 ... Jan 2, 2027
            ("2026-01-05T20:00", "2026-01-06T01:00", "MMMdj"),      // Jan 5 at 8 PM ... Jan 6 at 1 AM
        ]
        for (lo, hi, skeleton) in cases {
            let found = layout(description, rows: [[lo, "1"], [hi, "2"]], width: 600).compactMap { primitive -> String? in
                if case .text(let text, _, let alignment, _) = primitive, alignment.y == 0 { return text } else { return nil }
            }
            XCTAssertFalse(found.isEmpty, "\(lo) to \(hi)")
            XCTAssertEqual(Set(found), [skeleton], "\(lo) to \(hi)")
        }
    }

    func testListedDatesAreLabeledByTheirTimeOfDay() {
        // Measured on macOS 27. At noon Swift Charts writes "12 PM" for Dec 1 and Jan 1, and "Nov 15
        // at 12 PM" ... for Nov 15, Dec 1 and Jan 1. At midnight (a date written without a time) it
        // writes "Dec" and "Jan", "Nov 15", "Dec 1" and "Jan 1", and "2026" ... for the starts of years.
        let columns: [Any] = [["name": "when", "type": "date"], ["name": "high", "type": "number"]]
        let mark: [String: Any] = ["type": "PointMark", "x": value("When", "$when"), "y": value("High", "$high")]
        func labels(_ values: [String], from: String = "2026-11-10", to: String = "2027-01-20", domain: [String]? = nil) -> [String] {
            var description: [String: Any] = ["columns": columns, "content": [["type": "ForEach", "content": [mark]]],
                                              "chartXAxis": [["type": "AxisMarks", "values": values]]]
            if let domain { description["chartXScale"] = ["domain": domain] }
            return layout(description, rows: [[from, "1"], [to, "2"]], width: 600).compactMap { primitive -> String? in
                if case .text(let text, _, let alignment, _) = primitive, alignment.y == 0 { return text } else { return nil }
            }
        }
        XCTAssertEqual(labels(["2026-12-01T12:00", "2027-01-01T12:00"]), ["j", "j"])
        XCTAssertEqual(labels(["2026-11-15T12:00", "2026-12-01T12:00", "2027-01-01T12:00"]), ["MMMdj", "MMMdj", "MMMdj"])
        XCTAssertEqual(labels(["2026-12-01", "2027-01-01"]), ["MMM", "MMM"])
        XCTAssertEqual(labels(["2026-11-15", "2026-12-01", "2027-01-01"]), ["MMMd", "MMMd", "MMMd"])
        // A listed date outside an explicit domain is not drawn but still sets the unit: "Dec 1", "Jan 1".
        // (With the automatic domain Swift Charts widens the axis to the listed dates and draws all three;
        // the shared layout's automatic domain is the data's alone.)
        XCTAssertEqual(labels(["2026-10-15", "2026-12-01", "2027-01-01"], domain: ["2026-11-10", "2027-01-20"]), ["MMMd", "MMMd"])
        XCTAssertEqual(labels(["2026-01-01", "2027-01-01", "2028-01-01"], from: "2025-06-01", to: "2028-06-01"), ["y", "y", "y"])
    }

    func testADateBarNamesTheYearWhenItsEndsDiffer() throws {
        // Its two ends both count (there is no Swift Charts reference: Apple writes seconds there).
        func ends(_ lo: String, _ hi: String) -> [String] {
            let description: [String: Any] = dated([["type": "PointMark", "x": value("High", "$high"), "y": value("High", "$high"), "foregroundStyle": ["by": value("When", "$when")]]])
            return texts(layout(description, rows: [[lo, "1", "A"], [hi, "2", "A"]])).filter { $0.contains("MMM") }
        }
        XCTAssertEqual(ends("2026-01-01", "2026-07-01"), ["MMM", "MMM"])
        XCTAssertEqual(ends("2026-12-01", "2027-02-01"), ["yMMM", "yMMM"])
    }

    func testADesiredCountOnADateAxisIsTheIdealCount() {
        // Swift Charts draws Mar and May for a desiredCount of 2 over Jan 5 to May 18.
        let columns: [Any] = [["name": "when", "type": "date"], ["name": "high", "type": "number"]]
        let mark: [String: Any] = ["type": "PointMark", "x": value("When", "$when"), "y": value("High", "$high")]
        let description: [String: Any] = ["columns": columns, "content": [["type": "ForEach", "content": [mark]]],
                                          "chartXAxis": [["type": "AxisMarks", "values": ["automatic": ["desiredCount": 2]]]]]
        let found = layout(description, rows: [["2026-01-05", "1"], ["2026-05-18", "2"]], width: 600).compactMap { primitive -> String? in
            if case .text(let text, _, let alignment, _) = primitive, alignment.y == 0 { return text } else { return nil }
        }
        XCTAssertEqual(found.count, 2, "\(found)")
    }

    func testDateTicksDoNotDependOnThePlotsLength() {
        // The timeline of the Swift test app's Chart.types: Feb, Mar, Apr and May at any width, as
        // Swift Charts draws them, without a year (once one tick, April, where months by three fit a
        // short plot).
        let columns: [Any] = [["name": "when", "type": "date"], ["name": "high", "type": "number"]]
        let mark: [String: Any] = ["type": "PointMark", "x": value("When", "$when"), "y": value("High", "$high")]
        let description: [String: Any] = ["columns": columns, "content": [["type": "ForEach", "content": [mark]]]]
        for width in [200.0, 356, 600] {
            let found = layout(description, rows: [["2026-01-05", "1"], ["2026-05-18", "2"]], width: width).compactMap { primitive -> String? in
                if case .text(let text, _, let alignment, _) = primitive, alignment.y == 0 { return text } else { return nil }
            }
            XCTAssertEqual(found, ["MMM", "MMM", "MMM", "MMM"], "width \(width)")
        }
    }

    func testValuesThatAreNotFiniteDrawNothingAndBreakNothing() {
        let found = rects(layout(chart([bar]), rows: [["Mon", "nan"], ["Tue", "inf"], ["Wed", "2"]]))
        XCTAssertEqual(found.count, 1)
    }

    func testValuesPastWhatGSKHoldsNeverReachIt() {
        let rows = [[["Mon", "1.7e308"]], [["Mon", "1.7e308"], ["Tue", "-1.7e308"]], [["Mon", "1e-323"]], [["Mon", "1e308"], ["Mon", "1e308"]]]
        for rows in rows {
            for stacking in ["standard", "normalized", "center", "unstacked"] {
                var mark = bar
                mark["stacking"] = stacking
                XCTAssertTrue(layout(chart([mark]), rows: rows).allSatisfy(\.isDrawable), "\(rows) \(stacking)")
            }
        }
        var wide = bar
        wide["width"] = 1e300
        XCTAssertEqual(rects(layout(chart([wide]), rows: [["Mon", "1"]])), [])
    }

    func testARuleWithAWidthGSKRefusesIsNotDrawn() {
        for width in [0, -1, "inf", 1e300] as [Any] {
            let rule: [String: Any] = ["type": "RuleMark", "y": value("Y", 1), "lineStyle": ["lineWidth": width], "foregroundStyle": "red"]
            XCTAssertEqual(lines(layout(["columns": columns, "content": [rule]]), ink: .color(.named(.red))).count, 0, "\(width)")
        }
    }

    func testAnEmptyChartAndATinySizeDrawWithoutCrashing() {
        XCTAssertEqual(rects(layout(["columns": columns])), [])
        XCTAssertEqual(rects(layout(chart([bar]), rows: [["Mon", "1"]], width: 1, height: 1)).count, 1)
    }
}
