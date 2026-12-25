// Core/AdaptiveViewModelTests.swift
/*
 The elements in an AdaptiveView's layouts, through the public model API: the same id in two layouts is
 one element. What the app and the user changed stays when another layout is shown, and what only the
 JSON gives follows the layout.
*/

import XCTest
@testable import ActionUI

@MainActor
final class AdaptiveViewModelTests: XCTestCase {
    private final class RecordingLogger: ActionUILogger, @unchecked Sendable {
        var errors: [String] = []
        var warnings: [String] = []
        func log(_ message: String, _ level: LoggerLevel) {
            if level == .error { errors.append(message) }
            if level == .warning { warnings.append(message) }
        }
    }

    private let logger = RecordingLogger()
    private let model = ActionUIModel.shared
    private let window = "adaptive"

    override func setUp() async throws {
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
        model.logger = logger
    }

    override func tearDown() async throws {
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
    }

    // MARK: Helpers

    private func load(_ json: String) throws {
        _ = try model.loadDescription(from: Data(json.utf8), format: "json", windowUUID: window)
    }

    /// A stack (1) with an AdaptiveView (2): "wide" from 600 points, else "narrow".
    private func load(wide: String, narrow: String, properties: String = "{}") throws {
        try load(#"{"type": "VStack", "id": 1, "children": [{"type": "AdaptiveView", "id": 2, "properties": \#(properties), "layouts": [{"name": "wide", "when": {"minWidth": 600}, "content": \#(wide)}, {"name": "narrow", "content": \#(narrow)}]}]}"#)
    }

    private var windowModel: WindowModel { model.windowModels[window]! }

    private func viewModel(_ id: Int) throws -> ViewModel {
        try XCTUnwrap(windowModel.viewModels[id])
    }

    /// Gives the AdaptiveView `id` a size, as its renderer does.
    private func resize(_ id: Int = 2, width: Double, height: Double = 500) throws {
        let element = try XCTUnwrap(windowModel.element?.findElement(by: id) as? ActionUIElement)
        try resize(element, width: width, height: height)
    }

    private func resize(_ element: ActionUIElement, width: Double, height: Double) throws {
        let model = try viewModel(element.id)
        if AdaptiveView.sizeChanged(width: width, height: height, element: element, model: model, windowUUID: window) {
            AdaptiveView.layoutChanged(element: element, model: model, windowUUID: window)
        }
    }

    private func value(_ id: Int) -> String? { model.getElementValueAsString(windowUUID: window, viewID: id) }

    /// The ids of the children an element shows.
    private func children(_ id: Int, in layout: Int) throws -> [Int] {
        let adaptive = try XCTUnwrap(windowModel.element?.findElement(by: 2))
        let content = try XCTUnwrap(AdaptiveView.layouts(of: adaptive)[layout].content)
        let element = try XCTUnwrap(content.findElement(by: id))
        let shown = ActionUIRegistry.shared.applyDynamicSubviews(to: element, model: try viewModel(id))
        return (shown.subviews?["children"] as? [ActionUIElement])?.map(\.id) ?? []
    }

    // MARK: The layout in use

    func testTheValueIsTheNameOfTheLayoutShown() throws {
        try load(wide: #"{"type": "Text"}"#, narrow: #"{"type": "Text"}"#)
        XCTAssertNil(model.getElementValue(windowUUID: window, viewID: 2), "nothing is shown before the first size")
        try resize(width: 700)
        XCTAssertEqual(value(2), "wide")
        try resize(width: 300)
        XCTAssertEqual(value(2), "narrow")
        XCTAssertEqual(logger.errors, [])
    }

    func testTheActionFiresOnceForEachSwitch() throws {
        var fired: [String?] = []
        model.registerActionHandler(for: "layout") { [weak self] _, _, id, _, _ in
            XCTAssertEqual(id, 2)
            fired.append(self?.value(2))
        }
        try load(wide: #"{"type": "Text"}"#, narrow: #"{"type": "Text"}"#, properties: #"{"valueChangeActionID": "layout"}"#)
        try resize(width: 700)
        try resize(width: 800)
        try resize(width: 0)
        XCTAssertEqual(fired, ["wide"], "another size with the same layout, or no size, is no change")
        try resize(width: 300)
        XCTAssertEqual(fired, ["wide", "narrow"], "the new value is there when the action runs")
    }

    func testTheAppCannotSetTheValue() throws {
        try load(wide: #"{"type": "Text"}"#, narrow: #"{"type": "Text"}"#)
        try resize(width: 700)
        model.setElementValue(windowUUID: window, viewID: 2, value: "narrow")
        model.setElementValueFromString(windowUUID: window, viewID: 2, value: "narrow")
        XCTAssertFalse(model.appendElementText(windowUUID: window, viewID: 2, text: "r"))
        XCTAssertEqual(value(2), "wide")
        XCTAssertEqual(logger.warnings.count, 3, "\(logger.warnings)")
    }

    // MARK: One id in two layouts

    func testASharedIDIsNoError() throws {
        try load(wide: #"{"type": "HStack", "children": [{"type": "Text", "id": 10}]}"#, narrow: #"{"type": "VStack", "children": [{"type": "Text", "id": 10}]}"#)
        XCTAssertEqual(logger.errors, [])
    }

    /// A window without one searches its tree as before, also after one with shared ids.
    func testANewRootForgetsSharedIDs() throws {
        try load(wide: #"{"type": "Text", "id": 10}"#, narrow: #"{"type": "Text", "id": 10}"#)
        XCTAssertTrue(windowModel.hasElementsInSeveralPlaces)
        try load(#"{"type": "VStack", "id": 1, "children": [{"type": "Text", "id": 10}]}"#)
        XCTAssertFalse(windowModel.hasElementsInSeveralPlaces)
    }

    func testAnIDTwiceInOneLayoutIsAnError() throws {
        try load(wide: #"{"type": "HStack", "children": [{"type": "Text", "id": 10}, {"type": "Text", "id": 10}]}"#, narrow: #"{"type": "Text", "id": 11}"#)
        XCTAssertEqual(logger.errors.count, 1)
    }

    func testAnIDInALayoutAndOutsideIsAnError() throws {
        try load(wide: #"{"type": "Text", "id": 1}"#, narrow: #"{"type": "Text"}"#)
        XCTAssertEqual(logger.errors.count, 1)
    }

    /// A row here and a column there, a Table here and a List there: one element, with its rows.
    func testTypesWithTheSameKindOfValueOrNoneShareAnID() throws {
        for (wide, narrow) in [("LazyHStack", "LazyVStack"), ("HStack", "Grid"), ("Table", "List"), ("List", "LazyVStack"), ("TextField", "TextEditor")] {
            try load(wide: #"{"type": "\#(wide)", "id": 10}"#, narrow: #"{"type": "\#(narrow)", "id": 10}"#)
            model.setElementRows(windowUUID: window, viewID: 10, rows: [["a"]])
            try resize(width: 300)
            XCTAssertEqual(model.getElementInfo(windowUUID: window)[10], narrow)
            XCTAssertEqual(model.getElementRows(windowUUID: window, viewID: 10), [["a"]])
            XCTAssertEqual(logger.errors, [], "\(wide), \(narrow)")
        }
    }

    /// A Gauge here and a ProgressView there: a number in both, though only one may have none.
    func testAnOptionalValueIsOfTheSameKind() throws {
        try load(wide: #"{"type": "Gauge", "id": 10, "properties": {"value": 0.2}}"#, narrow: #"{"type": "ProgressView", "id": 10, "properties": {"value": 0.3}}"#)
        XCTAssertEqual(logger.errors, [])
        try resize(width: 700)
        model.setElementValue(windowUUID: window, viewID: 10, value: 0.7)
        try resize(width: 300)
        XCTAssertEqual(model.getElementValue(windowUUID: window, viewID: 10) as? Double, 0.7)
    }

    func testAnotherKindOfValueIsAnError() throws {
        try load(wide: #"{"type": "Text", "id": 10}"#, narrow: #"{"type": "Toggle", "id": 10, "properties": {"isOn": true}}"#)
        XCTAssertEqual(logger.errors.count, 1)
        XCTAssertTrue(logger.errors[0].contains("Text"))
        // It still works as what the layout shown says it is.
        try resize(width: 300)
        XCTAssertEqual(model.getElementInfo(windowUUID: window)[10], "Toggle")
        XCTAssertEqual(model.getElementValue(windowUUID: window, viewID: 10) as? Bool, true)
    }

    func testAValueSetByTheAppStays() throws {
        try load(wide: #"{"type": "Text", "id": 10, "properties": {"text": "W"}}"#, narrow: #"{"type": "Text", "id": 10, "properties": {"text": "N"}}"#)
        try resize(width: 700)
        model.setElementValue(windowUUID: window, viewID: 10, value: "set")
        try resize(width: 300)
        XCTAssertEqual(value(10), "set")
        try resize(width: 700)
        XCTAssertEqual(value(10), "set")
    }

    func testAValueSetBeforeTheFirstSizeStays() throws {
        try load(wide: #"{"type": "Text", "id": 10, "properties": {"text": "W"}}"#, narrow: #"{"type": "Text", "id": 10, "properties": {"text": "N"}}"#)
        model.setElementValue(windowUUID: window, viewID: 10, value: "set")
        try resize(width: 300)
        XCTAssertEqual(value(10), "set")
    }

    func testAValueFromTheJSONFollowsTheLayout() throws {
        try load(wide: #"{"type": "Text", "id": 10, "properties": {"text": "W"}}"#, narrow: #"{"type": "Text", "id": 10, "properties": {"text": "N"}}"#)
        try resize(width: 300)
        XCTAssertEqual(value(10), "N")
        try resize(width: 700)
        XCTAssertEqual(value(10), "W")
        try resize(width: 300)
        XCTAssertEqual(value(10), "N")
    }

    func testPropertiesFollowTheLayoutExceptThoseTheAppSet() throws {
        try load(wide: #"{"type": "Text", "id": 10, "properties": {"text": "x", "font": "title", "opacity": 0.5, "lineLimit": 2}}"#,
                 narrow: #"{"type": "Text", "id": 10, "properties": {"text": "x", "font": "body", "padding": 4}}"#)
        try resize(width: 700)
        XCTAssertEqual(try viewModel(10).properties["font"] as? String, "title")
        model.setElementProperty(windowUUID: window, viewID: 10, propertyName: "opacity", value: 1.0)
        model.setElementProperty(windowUUID: window, viewID: 10, propertyName: "hidden", value: true)
        try resize(width: 300)
        var properties = try viewModel(10).properties
        XCTAssertEqual(properties["font"] as? String, "body")
        XCTAssertEqual(properties["padding"] as? Int, 4)
        XCTAssertNil(properties["lineLimit"], "only the other layout gives it")
        XCTAssertEqual(properties["opacity"] as? Double, 1.0)
        XCTAssertEqual(properties["hidden"] as? Bool, true)
        try resize(width: 700)
        properties = try viewModel(10).properties
        XCTAssertEqual(properties["font"] as? String, "title")
        XCTAssertEqual(properties["lineLimit"] as? Int, 2)
        XCTAssertNil(properties["padding"])
        XCTAssertEqual(properties["opacity"] as? Double, 1.0)
    }

    func testRowsStay() throws {
        let row = #""template": {"type": "Text", "properties": {"text": "$1"}}"#
        try load(wide: #"{"type": "LazyHStack", "id": 10, \#(row)}"#, narrow: #"{"type": "LazyHStack", "id": 10, "properties": {"spacing": 3}, \#(row)}"#)
        model.setElementRows(windowUUID: window, viewID: 10, rows: [["a"], ["b"]])
        try resize(width: 300)
        XCTAssertEqual(model.getElementRows(windowUUID: window, viewID: 10), [["a"], ["b"]])
        try resize(width: 700)
        XCTAssertEqual(model.getElementRows(windowUUID: window, viewID: 10), [["a"], ["b"]])
    }

    func testAnElementOfTheLayoutNotShownCanBeFilled() throws {
        try load(wide: #"{"type": "HStack", "id": 12, "template": {"type": "Text"}}"#, narrow: #"{"type": "Text"}"#)
        try resize(width: 300)
        XCTAssertTrue(model.hasElement(windowUUID: window, viewID: 12))
        model.setElementRows(windowUUID: window, viewID: 12, rows: [["a"]])
        try resize(width: 700)
        XCTAssertEqual(model.getElementRows(windowUUID: window, viewID: 12), [["a"]])
        XCTAssertEqual(logger.errors + logger.warnings, [])
    }

    /// The sheet and popover of an element only the layout left has close, the sheet's dismiss action is
    /// returned, and they stay closed when the layout comes back; one of an element both have stays open.
    func testASheetOnlyTheLayoutLeftHasClosesForGood() throws {
        func carrier(_ id: Int) -> String {
            #"{"type": "Button", "id": \#(id), "properties": {"sheetOnDismissActionID": "gone"}, "sheet": {"type": "Text"}, "popover": {"type": "Text"}}"#
        }
        try load(wide: #"{"type": "HStack", "children": [\#(carrier(10)), \#(carrier(11)), \#(carrier(12))]}"#, narrow: carrier(11))
        try resize(width: 700)
        for id in [10, 11] { model.setElementState(windowUUID: window, viewID: id, key: "sheetVisible", value: true) }
        model.setElementState(windowUUID: window, viewID: 10, key: "popoverVisible", value: true)
        var actions: [PresentationDismissal] = []
        let element = try XCTUnwrap(windowModel.element?.findElement(by: 2) as? ActionUIElement)
        XCTAssertTrue(AdaptiveView.sizeChanged(width: 300, height: 500, element: element, model: try viewModel(2), windowUUID: window) { actions = $0 })
        XCTAssertEqual(actions.map(\.viewID), [10])
        XCTAssertEqual(actions.map(\.actionID), ["gone"])
        XCTAssertEqual(try viewModel(10).states["sheetVisible"] as? Bool, false)
        XCTAssertEqual(try viewModel(10).states["popoverVisible"] as? Bool, false)
        XCTAssertEqual(try viewModel(11).states["sheetVisible"] as? Bool, true)
        XCTAssertNil(try viewModel(12).states["sheetVisible"])
        try resize(width: 700)
        XCTAssertEqual(try viewModel(10).states["sheetVisible"] as? Bool, false, "it does not open again by itself")
    }

    /// The app can be told of a switch and change an element of the new layout at once.
    func testChangesFromTheActionApplyToTheNewLayout() throws {
        model.registerActionHandler(for: "layout") { [model, window] _, _, _, _, _ in
            model.setElementProperty(windowUUID: window, viewID: 10, propertyName: "font", value: "caption")
        }
        try load(wide: #"{"type": "Text", "id": 10, "properties": {"font": "title"}}"#, narrow: #"{"type": "Text", "id": 10, "properties": {"font": "body"}}"#, properties: #"{"valueChangeActionID": "layout"}"#)
        try resize(width: 300)
        XCTAssertEqual(try viewModel(10).properties["font"] as? String, "caption")
    }

    // MARK: Inserting and removing

    private func loadStacks() throws {
        try load(wide: #"{"type": "VStack", "id": 10, "children": [{"type": "Text", "id": 11}, {"type": "Text", "id": 12}]}"#,
                 narrow: #"{"type": "ZStack", "children": [{"type": "VStack", "id": 10, "children": [{"type": "Text", "id": 12}, {"type": "Text", "id": 13}]}, {"type": "Text", "id": 11}]}"#)
    }

    private func insert(_ id: Int, _ position: InsertPosition) throws {
        _ = try model.insertElement(windowUUID: window, parentID: 10, dict: ["type": "Text", "id": id], position: position)
    }

    func testAnInsertedElementIsInBothLayouts() throws {
        try loadStacks()
        try resize(width: 700)
        try insert(20, .append)
        try insert(21, .prepend)
        try insert(22, .after(siblingID: 11))
        XCTAssertEqual(try children(10, in: 0), [21, 11, 22, 12, 20])
        try resize(width: 300)
        XCTAssertEqual(try children(10, in: 1), [21, 12, 13, 20, 22], "after a sibling that is not there: at the end")
        try insert(23, .before(siblingID: 13))
        XCTAssertEqual(try children(10, in: 1), [21, 12, 23, 13, 20, 22])
        try resize(width: 700)
        XCTAssertEqual(try children(10, in: 0), [21, 11, 22, 12, 20, 23])
    }

    /// The app need not know which layout is shown: a sibling of either one will do.
    func testASiblingOfTheLayoutNotShown() throws {
        try loadStacks()
        try resize(width: 300)
        try insert(20, .before(siblingID: 11))
        XCTAssertEqual(try children(10, in: 1), [12, 13, 20])
        try resize(width: 700)
        XCTAssertEqual(try children(10, in: 0), [20, 11, 12])
        XCTAssertThrowsError(try insert(21, .before(siblingID: 99)))
        XCTAssertFalse(model.hasElement(windowUUID: window, viewID: 21))
    }

    func testARemovedElementIsGoneFromBothLayouts() throws {
        try loadStacks()
        try resize(width: 700)
        try model.removeElement(windowUUID: window, viewID: 12)
        XCTAssertFalse(model.hasElement(windowUUID: window, viewID: 12))
        XCTAssertEqual(try children(10, in: 0), [11])
        try resize(width: 300)
        XCTAssertEqual(try children(10, in: 1), [13])
        // The id is free again.
        try insert(12, .append)
        XCTAssertEqual(try children(10, in: 1), [13, 12])
    }

    func testAnInsertedElementIsRemovedFromBothLayouts() throws {
        try loadStacks()
        try resize(width: 700)
        try insert(20, .append)
        try resize(width: 300)
        try model.removeElement(windowUUID: window, viewID: 20)
        XCTAssertEqual(try children(10, in: 1), [12, 13])
        try resize(width: 700)
        XCTAssertEqual(try children(10, in: 0), [11, 12])
    }

    /// 11 is in the stack in one layout and beside it in the other: removing the stack leaves it there.
    func testRemovingAContainerKeepsWhatAnotherLayoutHasElsewhere() throws {
        try load(wide: #"{"type": "HStack", "children": [{"type": "VStack", "id": 10, "children": [{"type": "Text", "id": 11}, {"type": "Text", "id": 12}]}]}"#,
                 narrow: #"{"type": "ZStack", "children": [{"type": "VStack", "id": 10}, {"type": "Text", "id": 11}]}"#)
        try resize(width: 700)
        try model.removeElement(windowUUID: window, viewID: 10)
        XCTAssertFalse(model.hasElement(windowUUID: window, viewID: 10))
        XCTAssertFalse(model.hasElement(windowUUID: window, viewID: 12))
        XCTAssertTrue(model.hasElement(windowUUID: window, viewID: 11))
    }

    /// 11 can be taken out of the stack, but it is all there is in the other layout.
    func testAnElementThatIsAWholeLayoutIsNotRemoved() throws {
        try load(wide: #"{"type": "VStack", "id": 10, "children": [{"type": "Text", "id": 11}]}"#, narrow: #"{"type": "Text", "id": 11}"#)
        try resize(width: 700)
        XCTAssertThrowsError(try model.removeElement(windowUUID: window, viewID: 11))
        XCTAssertTrue(model.hasElement(windowUUID: window, viewID: 11))
        XCTAssertEqual(try children(10, in: 0), [11])
    }

    func testRowsOfAGridAreInsertedInBothLayouts() throws {
        try load(wide: #"{"type": "Grid", "id": 10, "rows": [[{"type": "Text", "id": 11}]]}"#, narrow: #"{"type": "Grid", "id": 10, "rows": []}"#)
        try resize(width: 700)
        _ = try model.insertRow(windowUUID: window, parentID: 10, cells: [["type": "Text", "id": 20]], position: .at(1))
        try resize(width: 300)
        let rows = try XCTUnwrap(try viewModel(10).dynamicSubviews?["rows"] as? [[ActionUIElement]])
        XCTAssertEqual(rows.map { $0.map(\.id) }, [[20]])
    }

    // MARK: Nesting

    private func inner(_ text: String) -> String {
        #"{"type": "AdaptiveView", "id": 30, "layouts": [{"name": "tall", "when": {"minHeight": 400}, "content": {"type": "Text", "id": 31, "properties": {"text": "\#(text) tall"}}}, {"name": "flat", "content": {"type": "Text", "id": 31, "properties": {"text": "\#(text) flat"}}}]}"#
    }

    func testAnAdaptiveViewInBothLayoutsOfAnother() throws {
        try load(wide: inner("wide"), narrow: #"{"type": "VStack", "children": [\#(inner("narrow"))]}"#)
        XCTAssertEqual(logger.errors, [])
        try resize(width: 700)
        try resize(30, width: 700, height: 500)
        XCTAssertEqual(value(31), "wide tall")
        try resize(30, width: 700, height: 100)
        XCTAssertEqual(value(31), "wide flat")
        // The inner one goes on with the layout of the same name, in the other one's JSON.
        try resize(width: 300)
        XCTAssertEqual(value(30), "flat")
        XCTAssertEqual(value(31), "narrow flat")
        let narrow = try XCTUnwrap(AdaptiveView.layouts(of: try XCTUnwrap(windowModel.element?.findElement(by: 2)))[1].content?.findElement(by: 30) as? ActionUIElement)
        try resize(narrow, width: 300, height: 500)
        XCTAssertEqual(value(31), "narrow tall")
    }

    /// An element inserted while one layout is shown brings its own AdaptiveView, and is changed later.
    func testAnInsertedAdaptiveView() throws {
        try loadStacks()
        try resize(width: 700)
        _ = try model.insertElement(windowUUID: window, parentID: 10, json: inner("in"))
        let element = try JSONDecoder().decode(ActionUIElement.self, from: Data(inner("in").utf8))
        try resize(element, width: 100, height: 100)
        XCTAssertEqual(value(31), "in flat")
        try resize(width: 300)
        XCTAssertEqual(value(31), "in flat")
        try resize(element, width: 100, height: 500)
        XCTAssertEqual(value(31), "in tall")
        try model.removeElement(windowUUID: window, viewID: 30)
        XCTAssertFalse(model.hasElement(windowUUID: window, viewID: 31))
    }
}
