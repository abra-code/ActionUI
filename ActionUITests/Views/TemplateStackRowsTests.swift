// Tests/Views/TemplateStackRowsTests.swift
/*
 TemplateStackRowsTests.swift

 A stack's template rows are the stack's own children, as SwiftUI lays out a ForEach in a stack: each row
 shares the stack's room as a child written out would (a filling Color takes an even share), and so do the
 rows of a Group's template in a stack. The reference for the other renderers' template rows in stacks.
 Rendered on macOS and read back from the pixels.
*/

#if os(macOS)
import XCTest
import SwiftUI
import AppKit
@testable import ActionUI

@MainActor
final class TemplateStackRowsTests: XCTestCase {
    private var windowUUID: String!

    override func setUp() async throws {
        try await super.setUp()
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
        windowUUID = UUID().uuidString
    }

    override func tearDown() async throws {
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
        windowUUID = nil
        try await super.tearDown()
    }

    /// Rows of a template Color whose color is the row's first column: green, then blue.
    private let rows = [["#00FF00"], ["#0000FF"]]
    private let rowLeaves = [LayoutParityPixels.Leaf(id: 4, red: 0, green: 1, blue: 0),
                             LayoutParityPixels.Leaf(id: 5, red: 0, green: 0, blue: 1)]

    /// The frames of the green (4) and blue (5) rows and the red marker (9), drawn in a 300 x 300 window
    /// after the container with id 2 gets the two rows.
    private func frames(_ json: String, rows: [[String]]? = nil) throws -> [String: [Double]] {
        let data = Data(json.utf8)
        let model = ActionUIModel.shared
        let element = try model.loadDescription(from: data, format: "json", windowUUID: windowUUID)
        model.setElementRows(windowUUID: windowUUID, viewID: 2, rows: rows ?? self.rows)
        let viewModel = try XCTUnwrap(model.windowModels[windowUUID]?.viewModels[element.id])
        let host = NSHostingView(rootView: ActionUIView(element: element, model: viewModel, windowUUID: windowUUID))
        host.frame = NSRect(x: 0, y: 0, width: 300, height: 300)
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return LayoutParityPixels.frames(in: bitmap, width: 300,
                                         leaves: LayoutParityPixels.leaves(of: try JSONSerialization.jsonObject(with: data)) + rowLeaves,
                                         fixture: name)
    }

    /// A 300 x 300 VStack (spacing 0): `container`, then a red 10 x 10 marker (id 9).
    private func page(_ container: String) -> String {
        ##"{"type": "VStack", "id": 1, "properties": {"spacing": 0, "frame": {"width": 300, "height": 300}}, "children": [\##(container), {"type": "Color", "id": 9, "properties": {"color": "#FF0000", "frame": {"width": 10, "height": 10}}}]}"##
    }

    private let wideRow = ##"{"type": "Color", "id": 3, "properties": {"color": "$1", "frame": {"height": 20}}}"##
    private let tallRow = ##"{"type": "Color", "id": 3, "properties": {"color": "$1", "frame": {"width": 20}}}"##

    func testAnHStacksTemplateRowsShareItsWidth() throws {
        let frames = try frames(page(##"{"type": "HStack", "id": 2, "template": \##(wideRow)}"##))
        // Two filling rows in 300 with the default 8 between them: 146 each; the HStack is 20 tall,
        // centered with the marker in 300 (135 above).
        XCTAssertEqual(frames["4"], [0, 135, 146, 20])
        XCTAssertEqual(frames["5"], [154, 135, 146, 20])
        XCTAssertEqual(frames["9"], [145, 155, 10, 10])
    }

    func testAVStacksTemplateRowsShareItsHeight() throws {
        let frames = try frames(page(##"{"type": "VStack", "id": 2, "template": \##(tallRow)}"##))
        // The marker takes 10 of 300; the two filling rows share the other 290 (ActionUI's VStack spacing
        // is 0): 145 each, 20 wide, centered.
        XCTAssertEqual(frames["4"], [140, 0, 20, 145])
        XCTAssertEqual(frames["5"], [140, 145, 20, 145])
        XCTAssertEqual(frames["9"], [145, 290, 10, 10])
    }

    func testAGroupsTemplateRowsInAnHStackShareItsWidth() throws {
        let frames = try frames(page(##"{"type": "HStack", "id": 6, "children": [{"type": "Group", "id": 2, "template": \##(wideRow)}]}"##))
        XCTAssertEqual(frames["4"], [0, 135, 146, 20])
        XCTAssertEqual(frames["5"], [154, 135, 146, 20])
    }

    func testAnHStacksTemplateGroupRowKeepsItsChildrenApart() throws {
        let groupRow = ##"{"type": "Group", "id": 3, "children": [{"type": "Color", "id": 4, "properties": {"color": "$1", "frame": {"width": 50, "height": 20}}}, {"type": "Color", "id": 5, "properties": {"color": "$2", "frame": {"width": 50, "height": 20}}}]}"##
        let frames = try frames(page(##"{"type": "HStack", "id": 2, "template": \##(groupRow)}"##), rows: [["#00FF00", "#0000FF"]])
        XCTAssertEqual(frames["4"], [96, 135, 50, 20])
        XCTAssertEqual(frames["5"], [154, 135, 50, 20])
    }

    private let itemRow = ##"{"type": "Color", "id": 3, "properties": {"color": "$1", "frame": {"width": 50, "height": 20}}}"##

    // In a lazy stack or grid a Group's template rows are items (cells) of their own, with the item spacing
    // between them, as a ForEach in a Group there.
    func testAGroupsTemplateRowsInALazyVStackAreItems() throws {
        let frames = try frames(page(##"{"type": "LazyVStack", "id": 6, "properties": {"spacing": 10}, "children": [{"type": "Group", "id": 2, "template": \##(itemRow)}]}"##))
        XCTAssertEqual(frames["4"], [125, 120, 50, 20])
        XCTAssertEqual(frames["5"], [125, 150, 50, 20])
    }

    func testAGroupsTemplateRowsInALazyHStackAreItems() throws {
        let frames = try frames(page(##"{"type": "LazyHStack", "id": 6, "properties": {"spacing": 10}, "children": [{"type": "Group", "id": 2, "template": \##(itemRow)}]}"##))
        XCTAssertEqual(frames["4"], [95, 135, 50, 20])
        XCTAssertEqual(frames["5"], [155, 135, 50, 20])
    }

    func testAGroupsTemplateRowsInALazyVGridAreCells() throws {
        let frames = try frames(page(##"{"type": "LazyVGrid", "id": 6, "properties": {"columns": [{"minimum": 50, "maximum": 50}, {"minimum": 50, "maximum": 50}], "spacing": 10}, "children": [{"type": "Group", "id": 2, "template": \##(itemRow)}]}"##))
        XCTAssertEqual(frames["4"], [96, 135, 50, 20])
        XCTAssertEqual(frames["5"], [154, 135, 50, 20])
    }

    func testAGroupsTemplateRowsInALazyHGridAreCells() throws {
        let frames = try frames(page(##"{"type": "LazyHGrid", "id": 6, "properties": {"rows": [{"minimum": 20, "maximum": 20}, {"minimum": 20, "maximum": 20}], "spacing": 10, "frame": {"height": 100}}, "children": [{"type": "Group", "id": 2, "template": \##(itemRow)}]}"##))
        XCTAssertEqual(frames["4"], [125, 121, 50, 20])
        XCTAssertEqual(frames["5"], [125, 149, 50, 20])
    }

    // A lazy stack's or grid's template row whose root is a Group of two: each child is an item (cell) of its
    // own, with the item spacing between them, as a Group in a ForEach row there.
    private let groupRow = ##"{"type": "Group", "id": 3, "children": [{"type": "Color", "id": 4, "properties": {"color": "$1", "frame": {"width": 50, "height": 20}}}, {"type": "Color", "id": 5, "properties": {"color": "$2", "frame": {"width": 50, "height": 20}}}]}"##
    private let groupRows = [["#00FF00", "#0000FF"]]

    func testALazyVStacksTemplateGroupRowsChildrenAreItems() throws {
        let frames = try frames(page(##"{"type": "LazyVStack", "id": 2, "properties": {"spacing": 10}, "template": \##(groupRow)}"##), rows: groupRows)
        XCTAssertEqual(frames["4"], [125, 120, 50, 20])
        XCTAssertEqual(frames["5"], [125, 150, 50, 20])
    }

    func testALazyHStacksTemplateGroupRowsChildrenAreItems() throws {
        let frames = try frames(page(##"{"type": "LazyHStack", "id": 2, "properties": {"spacing": 10}, "template": \##(groupRow)}"##), rows: groupRows)
        XCTAssertEqual(frames["4"], [95, 135, 50, 20])
        XCTAssertEqual(frames["5"], [155, 135, 50, 20])
    }

    func testALazyVGridsTemplateGroupRowsChildrenAreCells() throws {
        let frames = try frames(page(##"{"type": "LazyVGrid", "id": 2, "properties": {"columns": [{"minimum": 50, "maximum": 50}, {"minimum": 50, "maximum": 50}], "spacing": 10}, "template": \##(groupRow)}"##), rows: groupRows)
        XCTAssertEqual(frames["4"], [96, 135, 50, 20])
        XCTAssertEqual(frames["5"], [154, 135, 50, 20])
    }

    // Two rows of two children in three columns: the cells flow on across rows (row 1's first child takes the
    // third cell of the first line), so the green box spans two lines and so does the blue.
    func testALazyVGridsTemplateGroupRowsFlowAcrossRows() throws {
        let frames = try frames(page(##"{"type": "LazyVGrid", "id": 2, "properties": {"columns": [{"minimum": 50, "maximum": 50}, {"minimum": 50, "maximum": 50}, {"minimum": 50, "maximum": 50}], "spacing": 10}, "template": \##(groupRow)}"##),
                                rows: [["#00FF00", "#00FF00"], ["#0000FF", "#0000FF"]])
        XCTAssertEqual(frames["4"], [67, 120, 108, 20])
        XCTAssertEqual(frames["5"], [67, 120, 166, 50])
        XCTAssertEqual(frames["9"], [145, 170, 10, 10])
    }

    func testALazyHGridsTemplateGroupRowsChildrenAreCells() throws {
        let frames = try frames(page(##"{"type": "LazyHGrid", "id": 2, "properties": {"rows": [{"minimum": 20, "maximum": 20}, {"minimum": 20, "maximum": 20}], "spacing": 10, "frame": {"height": 100}}, "template": \##(groupRow)}"##), rows: groupRows)
        XCTAssertEqual(frames["4"], [125, 121, 50, 20])
        XCTAssertEqual(frames["5"], [125, 149, 50, 20])
    }
}
#endif
