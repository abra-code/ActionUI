// Tests/Views/GeometryReaderTests.swift
/*
 GeometryReaderTests.swift

 Tests for the GeometryReader component in the ActionUI component library.
 Verifies JSON decoding, Props reading, and view construction.
*/

import XCTest
import SwiftUI
@testable import ActionUI

@MainActor
final class GeometryReaderTests: XCTestCase {
    private var logger: XCTestLogger!
    private var windowUUID: String!

    override func setUp() async throws {
        try await super.setUp()
        logger = XCTestLogger(maxLevel: .verbose)
        ActionUIModel.shared.logger = logger
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
        windowUUID = UUID().uuidString
    }

    override func tearDown() async throws {
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
        logger = nil
        windowUUID = nil
        try await super.tearDown()
    }

    // MARK: - Props

    func testPropsValidAlignment() {
        let properties: [String: Any] = ["alignment": "center"]
        let props = GeometryReader.Props(properties)
        XCTAssertEqual(props.alignment, .center, "Valid alignment should be preserved")
    }

    func testPropsAllAlignments() {
        let validAlignments = ["topLeading", "top", "topTrailing", "leading", "center", "trailing", "bottomLeading", "bottom", "bottomTrailing"]
        for alignment in validAlignments {
            let properties: [String: Any] = ["alignment": alignment]
            let props = GeometryReader.Props(properties)
            XCTAssertEqual(props.alignment.rawValue, alignment, "Alignment '\(alignment)' should be valid")
        }
    }

    func testPropsInvalidAlignment() {
        let properties: [String: Any] = ["alignment": "invalid"]
        let props = GeometryReader.Props(properties)
        XCTAssertEqual(props.alignment, .topLeading, "Invalid alignment should default to 'topLeading'")
    }

    func testPropsNoAlignment() {
        let properties: [String: Any] = [:]
        let props = GeometryReader.Props(properties)
        XCTAssertEqual(props.alignment, .topLeading, "Missing alignment should default to 'topLeading'")
    }

    // MARK: - Initial States

    func testInitialStatesSetsSizeDefault() {
        let viewModel = ViewModel()
        viewModel.states = [:]
        let states = GeometryReader.initialStates(viewModel)
        let size = states["size"] as? [Double]
        XCTAssertEqual(size, [0.0, 0.0], "Initial size should be [0.0, 0.0]")
    }

    func testInitialStatesPreservesExistingSize() {
        let viewModel = ViewModel()
        viewModel.states = ["size": [320.0, 480.0] as [Double]]
        let states = GeometryReader.initialStates(viewModel)
        let size = states["size"] as? [Double]
        XCTAssertEqual(size, [320.0, 480.0], "Existing size should be preserved")
    }

    // MARK: - View Construction

    func testConstruction() throws {
        let elementDict: [String: Any] = [
            "id": 1,
            "type": "GeometryReader",
            "properties": [
                "alignment": "center"
            ],
            "content": [
                "type": "Text",
                "id": 10,
                "properties": ["text": "Hello"]
            ] as [String: Any]
        ]

        let element = try ActionUIElement(from: elementDict, logger: logger)
        let properties = element.properties
        let viewModel = ViewModel()
        let _ = ActionUIRegistry.shared.buildView(for: element, model: viewModel, windowUUID: windowUUID, properties: properties)

        logger.log("After buildView viewModel = \(String(describing: viewModel))", .debug)
    }

    func testConstructionWithoutContent() throws {
        let elementDict: [String: Any] = [
            "id": 1,
            "type": "GeometryReader",
            "properties": [:] as [String: Any]
        ]

        let element = try ActionUIElement(from: elementDict, logger: logger)
        let properties = element.properties
        let viewModel = ViewModel()
        let _ = ActionUIRegistry.shared.buildView(for: element, model: viewModel, windowUUID: windowUUID, properties: properties)
    }

    // MARK: - JSON Decoding

    func testJSONDecoding() throws {
        let jsonString = """
        {
            "id": 1,
            "type": "GeometryReader",
            "properties": {
                "alignment": "center",
                "padding": 10.0
            },
            "content": {
                "type": "Text",
                "id": 10,
                "properties": { "text": "Content inside GeometryReader" }
            }
        }
        """
        guard let jsonData = jsonString.data(using: .utf8) else {
            XCTFail("Failed to convert JSON string to Data")
            return
        }

        let actionUIModel = ActionUIModel.shared
        let element = try actionUIModel.loadDescription(from: jsonData, format: "json", windowUUID: windowUUID)

        XCTAssertEqual(element.id, 1, "Element ID should be 1")
        XCTAssertEqual(element.type, "GeometryReader", "Element type should be GeometryReader")
        XCTAssertEqual(element.properties["alignment"] as? String, "center", "alignment should be 'center'")

        // Verify content subview was parsed
        let content = element.subviews?["content"] as? any ActionUIElementBase
        XCTAssertNotNil(content, "Content subview should exist")
        XCTAssertEqual(content?.id, 10, "Content element ID should be 10")
        XCTAssertEqual(content?.type, "Text", "Content element type should be Text")

        guard let windowModel = actionUIModel.windowModels[windowUUID],
              let viewModel = windowModel.viewModels[element.id] else {
            XCTFail("Failed to retrieve viewModel")
            return
        }
        let size = viewModel.states["size"] as? [Double]
        XCTAssertEqual(size, [0.0, 0.0], "Initial size state should be [0.0, 0.0]")
    }

    func testJSONDecodingWithDefaultAlignment() throws {
        let jsonString = """
        {
            "id": 1,
            "type": "GeometryReader",
            "properties": {},
            "content": {
                "type": "Spacer",
                "id": 10,
                "properties": {}
            }
        }
        """
        guard let jsonData = jsonString.data(using: .utf8) else {
            XCTFail("Failed to convert JSON string to Data")
            return
        }

        let element = try ActionUIModel.shared.loadDescription(from: jsonData, format: "json", windowUUID: windowUUID)
        XCTAssertEqual(element.type, "GeometryReader")
        XCTAssertNil(element.properties["alignment"], "No alignment property when not specified")
    }

    // MARK: - sizeChangeActionID

#if os(macOS)
    func testTheActionFiresForTheFirstSizeAndAWindowResize() throws {
        var sizes: [[String: Double]] = []
        ActionUIModel.shared.registerActionHandler(for: "resized") { _, _, _, _, context in
            sizes.append(context as? [String: Double] ?? [:])
        }
        let element = try ActionUIModel.shared.loadDescription(from: [
            "type": "GeometryReader", "id": 1, "properties": ["sizeChangeActionID": "resized"], "content": ["type": "Text", "id": 2]
        ] as [String: Any], windowUUID: windowUUID)
        let model = try XCTUnwrap(ActionUIModel.shared.windowModels[windowUUID]?.viewModels[1])
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: ActionUIView(element: element, model: model, windowUUID: windowUUID))
        host.sizingOptions = []
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }

        func spin(until count: Int) {
            for _ in 0..<100 where sizes.count < count { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        }
        spin(until: 1)
        XCTAssertEqual(sizes, [["width": 300, "height": 200]])
        for width in [320, 340, 360] {
            window.setContentSize(NSSize(width: width, height: 200))
            host.layoutSubtreeIfNeeded() // no turn of the run loop: nothing settles in between on a busy machine
        }
        spin(until: 2)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(sizes, [["width": 300, "height": 200], ["width": 360, "height": 200]])
        XCTAssertEqual(model.states["size"] as? [Double], [360, 200])
    }

    /// A row's view model is made again at each render of its container, here before the row's new size has
    /// settled: the size still fires.
    func testARowFiresItsSettledSizeWhenItsContainerRendersMeanwhile() throws {
        var fired: [[Double]] = []
        ActionUIModel.shared.registerActionHandler(for: "resized") { _, _, viewID, viewPartID, context in
            fired.append([Double(viewID), Double(viewPartID), (context as? [String: Double])?["width"] ?? 0])
        }
        let element = try ActionUIModel.shared.loadDescription(from: [
            "type": "VStack", "id": 1,
            "template": ["type": "GeometryReader", "properties": ["sizeChangeActionID": "resized"], "content": ["type": "Text", "properties": ["text": "$1"]]],
        ] as [String: Any], windowUUID: windowUUID)
        let model = try XCTUnwrap(ActionUIModel.shared.windowModels[windowUUID]?.viewModels[1])
        ActionUIModel.shared.setElementRows(windowUUID: windowUUID, viewID: 1, rows: [["a"]])
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: ActionUIView(element: element, model: model, windowUUID: windowUUID))
        host.sizingOptions = []
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }

        for _ in 0..<100 where fired.isEmpty { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertEqual(fired, [[1, 0, 300]])
        window.setContentSize(NSSize(width: 340, height: 200))
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        ActionUIModel.shared.setElementRows(windowUUID: windowUUID, viewID: 1, rows: [["b"]])
        for _ in 0..<200 where fired.count < 2 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(fired, [[1, 0, 300], [1, 0, 340]], "the row's new size")
    }

    /// A LoadableView that loads other content has a new view model at the same place: it fires for its first size too.
    func testContentLoadedAgainFiresForItsFirstSize() throws {
        var fired: [Int] = []
        ActionUIModel.shared.registerActionHandler(for: "resized") { _, _, viewID, _, _ in fired.append(viewID) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("geometry-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func file(_ name: String, id: Int) throws -> String {
            let url = folder.appendingPathComponent(name)
            let json: [String: Any] = ["type": "GeometryReader", "id": id, "properties": ["sizeChangeActionID": "resized"], "content": ["type": "Text"]]
            try JSONSerialization.data(withJSONObject: json).write(to: url)
            return url.path
        }
        let sources = [try file("First.json", id: 2), try file("Copy.json", id: 2), try file("Other.json", id: 3)]
        let root = try JSONSerialization.data(withJSONObject: [
            "type": "VStack", "id": 1, "children": [["type": "LoadableView", "id": 5, "properties": ["filePath": sources[0]]]],
        ] as [String: Any])
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: FileLoadableView(data: root, sourceName: "root", windowUUID: windowUUID, isContentView: true,
                                                                      logger: ActionUIModel.shared.logger).frame(width: 400, height: 100))
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        func spin(until count: Int) {
            for _ in 0..<50 where fired.count < count { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        }
        spin(until: 1)
        XCTAssertEqual(fired, [2])
        for (source, id) in [(sources[1], 2), (sources[2], 3)] {
            ActionUIModel.shared.setElementValue(windowUUID: windowUUID, viewID: 5, value: source)
            spin(until: fired.count + 1)
            XCTAssertEqual(fired.last, id, source)
            XCTAssertEqual(ActionUIModel.shared.getElementState(windowUUID: windowUUID, viewID: id, key: "size") as? [Double], [400, 100], source)
        }
        XCTAssertEqual(fired, [2, 2, 3])
    }
#endif
}
