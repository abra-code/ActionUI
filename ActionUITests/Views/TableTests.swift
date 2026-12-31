// Tests/Views/TableTests.swift
/*
 TableTests.swift

 Tests for the Table component in the ActionUI component library (macOS, iOS and visionOS; an empty view elsewhere).
 Verifies JSON decoding, element creation from dictionaries, view construction, and state handling.
*/

import XCTest
import SwiftUI
@testable import ActionUI

@MainActor
final class TableTests: XCTestCase {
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
    
    #if os(iOS)
    /// How far to the right the first row's text reaches in a Table 390 wide whose first column is 60
    /// wide and whose second is the widest, in a compact or a regular width.
    private func textEnd(_ sizeClass: UserInterfaceSizeClass) throws -> CGFloat {
        let json = """
        {"id": 1, "type": "Table", "properties": {"columns": ["Name", "Kind"], "widths": [60, 200]}}
        """
        let element = try ActionUIModel.shared.loadDescription(from: Data(json.utf8), format: "json", windowUUID: windowUUID)
        let model = try XCTUnwrap(ActionUIModel.shared.windowModels[windowUUID]?.viewModels[element.id])
        model.states["content"] = [["A name that needs much more than sixty points", ""]]
        let root = ActionUIView(element: element, model: model, windowUUID: windowUUID)
            .environment(\.horizontalSizeClass, sizeClass).environment(\.colorScheme, .light)
        let size = CGSize(width: 390, height: 300)
        let controller = UIHostingController(rootView: root)
        controller.safeAreaRegions = []
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = controller
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        controller.view.frame = window.bounds
        controller.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: size, format: format).image { controller.view.layer.render(in: $0.cgContext) }
        let picture = try XCTUnwrap(image.cgImage)
        let (wide, high) = (picture.width, picture.height)
        var gray = [UInt8](repeating: 255, count: wide * high)
        gray.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.setFillColor(gray: 1, alpha: 1)
            context?.fill(CGRect(origin: .zero, size: size))
            context?.draw(picture, in: CGRect(origin: .zero, size: size))
        }
        // The text is black, the separators and headers are lighter.
        let ends = gray.indices.filter { gray[$0] < 60 }.map { $0 % wide }
        return CGFloat(try XCTUnwrap(ends.max(), "no text drawn"))
    }

    /// Where only the first column is drawn (an iPhone) its text has the whole row, not its column's width.
    func testTheFirstColumnTakesTheWholeRowInACompactWidth() throws {
        XCTAssertGreaterThan(try textEnd(.compact), 250)
        XCTAssertLessThan(try textEnd(.regular), 100, "beside other columns it keeps its width")
    }
    #endif

    func testTableConstruction() throws {
        #if os(macOS) || os(iOS) || os(visionOS)
        let jsonString = """
        {
            "id": 1,
            "type": "Table",
            "properties": {
                "columns": ["Name", "Action"],
                "widths": [100, 80],
                "minWidths": [60, 40],
                "actionID": "table.action",
                "padding": 10.0
            }
        }
        """
        guard let jsonData = jsonString.data(using: .utf8) else {
            XCTFail("Failed to convert JSON string to Data")
            return
        }

        let actionUIModel = ActionUIModel.shared

        let element = try actionUIModel.loadDescription(from: jsonData, format: "json", windowUUID: windowUUID)

        guard let windowModel = actionUIModel.windowModels[windowUUID],
              let viewModel = windowModel.viewModels[element.id] else {
            XCTFail("Failed to retrieve viewModel")
            return
        }

        let properties = element.properties

        let _ = ActionUIRegistry.shared.buildView(for: element, model: viewModel, windowUUID: windowUUID, properties: properties)

        XCTAssertEqual(viewModel.states["content"] as? [[String]], [], "State content should start empty")

        // columnTypes should be auto-populated with Text defaults for each column
        let props = Table.Props(properties)
        XCTAssertEqual(props.columnTypes.count, 2, "columnTypes should have 2 entries")
        XCTAssertEqual(props.columnTypes[0].viewType, .text, "Default viewType should be Text")
        XCTAssertEqual(props.columnTypes[1].viewType, .text, "Default viewType should be Text")
        XCTAssertEqual((element.properties["columns"] as? [String])?.count, 2, "Columns should have 2 elements")
        XCTAssertEqual((element.properties["widths"] as? [Int])?.count, 2, "Widths should have 2 elements")
        XCTAssertEqual(props.minWidths, [60, 40], "minWidths should be preserved")
        XCTAssertEqual(element.properties["actionID"] as? String, "table.action", "ActionID should be table.action")
        XCTAssertEqual(element.properties.cgFloat(forKey: "padding"), 10.0, "Padding should be 10.0")
        XCTAssertNil(element.subviews?["children"], "Children should be nil")
        #endif
    }
    
    func testTablePropsIgnoreInvalidValues() {
        let properties: [String: Any] = [
            "columnTypes": [
                ["viewType": "Invalid", "dataInterpretation": "invalid", "actionContext": "invalid"]
            ],
            "columns": 123,
            "widths": ["100"],
            "minWidths": ["60"],
            "doubleClickActionID": 789
        ]

        let props = Table.Props(properties)

        XCTAssertEqual(props.columnTypes.count, 1, "columnTypes should have 1 entry")
        XCTAssertEqual(props.columnTypes.first?.viewType, .text, "Invalid viewType should default to Text")
        XCTAssertEqual(props.columns, [], "Invalid columns should default to []")
        XCTAssertNil(props.widths, "Invalid widths should be ignored")
        XCTAssertNil(props.minWidths, "Invalid minWidths should be ignored")
        XCTAssertNil(props.doubleClickActionID, "Invalid doubleClickActionID should be ignored")
    }

    func testTablePropsMinWidths() {
        let properties: [String: Any] = [
            "columns": ["Name", "Action", "Icon"],
            "widths": [100, 80, 40],
            "minWidths": [80, 60, 30]
        ]

        let props = Table.Props(properties)

        XCTAssertEqual(props.minWidths, [80, 60, 30], "Valid minWidths should be preserved")
    }

    func testTablePropsMissing() {
        let properties: [String: Any] = [:]

        let props = Table.Props(properties)

        XCTAssertEqual(props.columnTypes.count, 0, "Missing columnTypes with no columns should be empty")
        XCTAssertEqual(props.columns, [], "Missing columns should default to []")
        XCTAssertNil(props.widths, "Missing widths should be nil")
        XCTAssertNil(props.minWidths, "Missing minWidths should be nil")
        XCTAssertNil(props.doubleClickActionID, "Missing doubleClickActionID should be nil")
    }

    // MARK: - Row management tests (where SwiftUI has a Table: macOS, iOS and visionOS)

    #if os(macOS) || os(iOS) || os(visionOS)
    private func loadTableElement(columns: [String] = ["Name", "Age"]) throws {
        let elementDict: [String: Any] = [
            "id": 1,
            "type": "Table",
            "properties": [
                "columns": columns,
                "actionID": "table.action"
            ]
        ]
        _ = try ActionUIModel.shared.loadDescription(from: elementDict, windowUUID: windowUUID)
    }

    private func tableSelectionFixture() throws -> (ViewModel, Binding<Set<String>>, () -> Int) {
        try loadTableElement()
        let model = ActionUIModel.shared
        let rows = [["Alice", "30"], ["Bob", "25"], ["Carol", "40"]]
        model.setElementRows(windowUUID: windowUUID, viewID: 1, rows: rows)
        let viewModel = try XCTUnwrap(model.windowModels[windowUUID]?.viewModels[1])
        final class Counter { var calls = 0 }
        let counter = Counter()
        model.registerActionHandler(for: "table.action") { _, _, viewID, viewPartID, _ in
            XCTAssertEqual(viewID, 1)
            XCTAssertEqual(viewPartID, 0)
            counter.calls += 1
        }
        let rowData = rows.enumerated().map { TableRowData(id: "row-\($0.offset)", values: $0.element) }
        let binding = Table.makeSelectionBinding(
            rowData: rowData, model: viewModel, actionID: "table.action", windowUUID: windowUUID, viewID: 1)
        return (viewModel, binding, { counter.calls })
    }

    private func drainMainQueue() async {
        let done = expectation(description: "main queue drained")
        DispatchQueue.main.async { done.fulfill() }
        await fulfillment(of: [done], timeout: 2)
    }

    func testTableSelection_selectAndDeselectFireAction() async throws {
        let (viewModel, binding, calls) = try tableSelectionFixture()
        binding.wrappedValue = ["row-1"]
        await drainMainQueue()
        XCTAssertEqual(viewModel.value as? [String], ["Bob", "25"])
        XCTAssertEqual(binding.wrappedValue, ["row-1"])
        binding.wrappedValue = []
        await drainMainQueue()
        XCTAssertEqual(viewModel.value as? [String], [])
        XCTAssertEqual(calls(), 2)
        binding.wrappedValue = ["row-9"]
        await drainMainQueue()
        XCTAssertEqual(calls(), 2, "an unknown row id is ignored")
    }

    func testTableSelection_aRefreshBeforeTheDeferredWriteKeepsTheNewColumns() async throws {
        let (viewModel, binding, calls) = try tableSelectionFixture()
        binding.wrappedValue = ["row-1"] // the click takes ["Bob", "25"]; the write waits for the main queue
        ActionUIModel.shared.setElementRows(windowUUID: windowUUID, viewID: 1, rows: [["Bob", "26"], ["Alice", "30"]])
        await drainMainQueue()
        XCTAssertEqual(viewModel.value as? [String], ["Bob", "26"], "the clicked row as it is now, so the table can highlight it")
        XCTAssertEqual(calls(), 1)
    }

    func testTableSetRowsKeepsSelectionWhenAnotherColumnChanges() throws {
        try loadTableElement()
        let model = ActionUIModel.shared
        model.setElementRows(windowUUID: windowUUID, viewID: 1, rows: [["Alice", "30"], ["Bob", "25"]])
        model.selectElementRow(windowUUID: windowUUID, viewID: 1, index: 1)
        model.setElementRows(windowUUID: windowUUID, viewID: 1, rows: [["Bob", "26"], ["Alice", "30"]])
        XCTAssertEqual(model.getElementValue(windowUUID: windowUUID, viewID: 1) as? [String], ["Bob", "26"])
    }

    func testTableGetRowsEmptyOnLoad() throws {
        try loadTableElement()
        let rows = ActionUIModel.shared.getElementRows(windowUUID: windowUUID, viewID: 1)
        XCTAssertEqual(rows, [], "Freshly loaded Table should have empty rows")
    }

    func testTableSetAndGetRows() throws {
        try loadTableElement()
        let model = ActionUIModel.shared
        let newRows = [["Alice", "30"], ["Bob", "25"]]
        model.setElementRows(windowUUID: windowUUID, viewID: 1, rows: newRows)
        XCTAssertEqual(model.getElementRows(windowUUID: windowUUID, viewID: 1), newRows)
    }

    func testTableClearRows() throws {
        try loadTableElement()
        let model = ActionUIModel.shared
        model.setElementRows(windowUUID: windowUUID, viewID: 1, rows: [["Alice", "30"]])
        model.clearElementRows(windowUUID: windowUUID, viewID: 1)
        XCTAssertEqual(model.getElementRows(windowUUID: windowUUID, viewID: 1), [])
    }

    func testTableAppendRows() throws {
        try loadTableElement()
        let model = ActionUIModel.shared
        model.setElementRows(windowUUID: windowUUID, viewID: 1, rows: [["Alice", "30"]])
        model.appendElementRows(windowUUID: windowUUID, viewID: 1, rows: [["Bob", "25"], ["Charlie", "22"]])
        XCTAssertEqual(model.getElementRows(windowUUID: windowUUID, viewID: 1), [
            ["Alice", "30"], ["Bob", "25"], ["Charlie", "22"]
        ])
    }

    // MARK: - Row selection tests

    func testTableSelectRowByIndex() throws {
        try loadTableElement()
        let model = ActionUIModel.shared
        model.setElementRows(windowUUID: windowUUID, viewID: 1, rows: [["Alice", "30"], ["Bob", "25"], ["Carol", "40"]])
        let selected = model.selectElementRow(windowUUID: windowUUID, viewID: 1, index: 1)
        XCTAssertEqual(selected, ["Bob", "25"], "selectElementRow should return the selected row's values")
        XCTAssertEqual(model.getElementValue(windowUUID: windowUUID, viewID: 1) as? [String], ["Bob", "25"],
                       "Selected value should be the chosen row")
        // Rows must be untouched by selection
        XCTAssertEqual(model.getElementRows(windowUUID: windowUUID, viewID: 1),
                       [["Alice", "30"], ["Bob", "25"], ["Carol", "40"]], "Selection must not alter rows")
    }

    func testTableSelectRowByIndexOutOfRangeClears() throws {
        try loadTableElement()
        let model = ActionUIModel.shared
        model.setElementRows(windowUUID: windowUUID, viewID: 1, rows: [["Alice", "30"], ["Bob", "25"]])
        _ = model.selectElementRow(windowUUID: windowUUID, viewID: 1, index: 0)
        let cleared = model.selectElementRow(windowUUID: windowUUID, viewID: 1, index: 99)
        XCTAssertNil(cleared, "Out-of-range index should return nil")
        XCTAssertEqual(model.getElementValue(windowUUID: windowUUID, viewID: 1) as? [String], [],
                       "Out-of-range selection should clear the selection")
    }

    func testTableSelectRowByContentAnyColumn() throws {
        try loadTableElement()
        let model = ActionUIModel.shared
        model.setElementRows(windowUUID: windowUUID, viewID: 1, rows: [["Alice", "30"], ["Bob", "25"], ["Carol", "40"]])
        let idx = model.selectElementRow(windowUUID: windowUUID, viewID: 1, matching: "25")
        XCTAssertEqual(idx, 1, "Should match the row whose value is 25 in any column")
        XCTAssertEqual(model.getElementValue(windowUUID: windowUUID, viewID: 1) as? [String], ["Bob", "25"])
    }

    func testTableSelectRowByContentSpecificColumn() throws {
        try loadTableElement()
        let model = ActionUIModel.shared
        // "30" appears in column 1 of row 0 and as a name in column 0 of row 2
        model.setElementRows(windowUUID: windowUUID, viewID: 1, rows: [["Alice", "30"], ["Bob", "25"], ["30", "99"]])
        let idxCol1 = model.selectElementRow(windowUUID: windowUUID, viewID: 1, matching: "30", column: 1)
        XCTAssertEqual(idxCol1, 0, "Matching column 1 should select Alice's row")
        let idxCol0 = model.selectElementRow(windowUUID: windowUUID, viewID: 1, matching: "30", column: 0)
        XCTAssertEqual(idxCol0, 2, "Matching column 0 should select the row whose name is 30")
    }

    func testTableSelectRowByContentNoMatchLeavesSelection() throws {
        try loadTableElement()
        let model = ActionUIModel.shared
        model.setElementRows(windowUUID: windowUUID, viewID: 1, rows: [["Alice", "30"], ["Bob", "25"]])
        _ = model.selectElementRow(windowUUID: windowUUID, viewID: 1, index: 0)
        let idx = model.selectElementRow(windowUUID: windowUUID, viewID: 1, matching: "nope")
        XCTAssertNil(idx, "No match should return nil")
        XCTAssertEqual(model.getElementValue(windowUUID: windowUUID, viewID: 1) as? [String], ["Alice", "30"],
                       "A failed content match must leave the existing selection unchanged")
    }

    func testTableClearSelection() throws {
        try loadTableElement()
        let model = ActionUIModel.shared
        model.setElementRows(windowUUID: windowUUID, viewID: 1, rows: [["Alice", "30"], ["Bob", "25"]])
        _ = model.selectElementRow(windowUUID: windowUUID, viewID: 1, index: 1)
        model.clearElementSelection(windowUUID: windowUUID, viewID: 1)
        XCTAssertEqual(model.getElementValue(windowUUID: windowUUID, viewID: 1) as? [String], [],
                       "clearElementSelection should empty the selection")
    }

    func testTableGetColumnCountFromContent() throws {
        try loadTableElement(columns: ["Name", "Age"])
        let model = ActionUIModel.shared
        // Load a row with a hidden 3rd column (e.g. a row ID not shown in the UI)
        model.setElementRows(windowUUID: windowUUID, viewID: 1, rows: [["Alice", "30", "hidden-id"]])
        XCTAssertEqual(model.getElementColumnCount(windowUUID: windowUUID, viewID: 1), 3,
                       "Column count from content should include hidden columns beyond visible ones")
    }

    func testTableGetColumnCountFromPropertiesBeforeContentLoaded() throws {
        try loadTableElement(columns: ["Name", "Age"])
        XCTAssertEqual(ActionUIModel.shared.getElementColumnCount(windowUUID: windowUUID, viewID: 1), 2,
                       "Column count should reflect the 'columns' property when no content is loaded")
    }
    #endif
}
