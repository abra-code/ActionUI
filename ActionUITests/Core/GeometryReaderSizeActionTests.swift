// Core/GeometryReaderSizeActionTests.swift
/*
 GeometryReader's sizeChangeActionID: fired with the first size, then once a change has settled.
*/

import XCTest
@testable import ActionUI

@MainActor
final class GeometryReaderSizeActionTests: XCTestCase {
    private struct Fired: Equatable {
        var viewID: Int
        var part: Int
        var width: Double?
        var height: Double?
    }

    private let model = ActionUIModel.shared
    private let window = "sizes"
    private var fired: [Fired] = []

    override func setUp() async throws {
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
        fired = []
        model.registerActionHandler(for: "resized") { [weak self] _, _, viewID, part, context in
            let size = context as? [String: Double]
            self?.fired.append(Fired(viewID: viewID, part: part, width: size?["width"], height: size?["height"]))
        }
    }

    override func tearDown() async throws {
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
    }

    // MARK: Helpers

    private func load(_ properties: String = #"{"sizeChangeActionID": "resized"}"#) throws {
        let json = #"{"type": "VStack", "id": 1, "children": [{"type": "GeometryReader", "id": 2, "properties": \#(properties), "content": {"type": "Text"}}]}"#
        _ = try model.loadDescription(from: Data(json.utf8), format: "json", windowUUID: window)
    }

    /// Gives the reader a size, as its renderer does.
    private func resize(_ width: Double, _ height: Double = 100) throws {
        let windowModel = try XCTUnwrap(model.windowModels[window])
        let element = try XCTUnwrap(windowModel.element?.findElement(by: 2))
        GeometryReader.sizeChanged(width: width, height: height, element: element, model: try XCTUnwrap(windowModel.viewModels[2]), windowUUID: window)
    }

    private func waitForActions(_ count: Int) async throws {
        for _ in 0..<500 where fired.count < count {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    /// Long enough for anything still to come.
    private func settle() async throws {
        try await Task.sleep(nanoseconds: 2 * GeometryReader.settleNanoseconds)
    }

    // MARK: Tests

    func testTheFirstSizeFiresAfterItsLayoutPassWithoutWaiting() async throws {
        try load()
        try resize(300)
        try resize(320)
        XCTAssertEqual(fired, [], "nothing fires during the layout pass")
        await Task.yield()
        for _ in 0..<20 where fired.isEmpty { await Task.yield() }
        XCTAssertEqual(fired, [Fired(viewID: 2, part: 0, width: 320, height: 100)])
        try await settle()
        XCTAssertEqual(fired.count, 1)
    }

    func testARunOfChangesFiresOnceWithTheLastSize() async throws {
        try load()
        try resize(300)
        try await waitForActions(1)
        for width in 301...330 {
            try resize(Double(width))
            await Task.yield()
        }
        XCTAssertEqual(fired.count, 1, "no action while the size changes")
        try await waitForActions(2)
        try await settle()
        XCTAssertEqual(fired.map(\.width), [300, 330])
    }

    func testASizeThatComesBackBeforeItSettlesFiresNothing() async throws {
        try load()
        try resize(300)
        try await waitForActions(1)
        try resize(400)
        try resize(300)
        try resize(300)
        try await settle()
        XCTAssertEqual(fired.count, 1)
    }

    func testASizeWithNoAreaIsNoSize() async throws {
        try load()
        try resize(0)
        try resize(300, 0)
        try await settle()
        XCTAssertEqual(fired, [])
        try resize(300)
        try await waitForActions(1)
        try resize(0)
        try await settle()
        XCTAssertEqual(fired.map(\.width), [300])
    }

    func testAnActionSetLaterFiresWithTheNextSize() async throws {
        try load("{}")
        try resize(300)
        try await settle()
        model.setElementProperty(windowUUID: window, viewID: 2, propertyName: "sizeChangeActionID", value: "resized")
        try resize(310)
        try await waitForActions(1)
        XCTAssertEqual(fired.map(\.width), [310])
    }

    func testAnElementRemovedOrAWindowClosedMeanwhileFiresNothing() async throws {
        try load()
        try resize(300)
        try await waitForActions(1)
        try resize(400)
        try model.removeElement(windowUUID: window, viewID: 2)
        try await settle()
        try load()
        try resize(300)
        model.windowModels[window] = nil
        try await settle()
        XCTAssertEqual(fired.count, 1)
    }

    func testARowsReaderFiresAsItsContainer() async throws {
        try load()
        let windowModel = try XCTUnwrap(model.windowModels[window])
        let element = try XCTUnwrap(windowModel.element?.findElement(by: 2))
        let row = ViewModel()
        row.properties = ["sizeChangeActionID": "resized"]
        row.templateContext = TemplateContext(parentID: 1, rowIndex: 3, row: [])
        GeometryReader.sizeChanged(width: 50, height: 40, element: element, model: row, windowUUID: window)
        try await waitForActions(1)
        XCTAssertEqual(fired, [Fired(viewID: 1, part: 3, width: 50, height: 40)])
    }
}
