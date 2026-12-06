// Tests/Views/GroupTemplateTests.swift
/*
 GroupTemplateTests.swift

 A Group inside a template instance draws its children, as SwiftUI draws
 ForEach { Group { ... } }. Rendered on macOS and read back from the pixels.
*/

#if os(macOS)
import XCTest
import SwiftUI
import AppKit
@testable import ActionUI

@MainActor
final class GroupTemplateTests: XCTestCase {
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

    /// The frames of the description's Colors, drawn in a 300 x 300 window after the container with
    /// id 2 gets `rows`.
    private func frames(_ json: String, rows: [[String]], extraLeaves: [LayoutParityPixels.Leaf] = []) throws -> [String: [Double]] {
        let data = Data(json.utf8)
        let model = ActionUIModel.shared
        let element = try model.loadDescription(from: data, format: "json", windowUUID: windowUUID)
        model.setElementRows(windowUUID: windowUUID, viewID: 2, rows: rows)
        let viewModel = try XCTUnwrap(model.windowModels[windowUUID]?.viewModels[element.id])
        let host = NSHostingView(rootView: ActionUIView(element: element, model: viewModel, windowUUID: windowUUID))
        host.frame = NSRect(x: 0, y: 0, width: 300, height: 300)
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return LayoutParityPixels.frames(in: bitmap, width: 300,
                                         leaves: LayoutParityPixels.leaves(of: try JSONSerialization.jsonObject(with: data)) + extraLeaves,
                                         fixture: name)
    }

    /// A 300 x 300 VStack (spacing 0): `container` (id 2), then a red 10 x 10 marker (id 9).
    private func page(_ container: String) -> String {
        ##"{"type": "VStack", "id": 1, "properties": {"spacing": 0, "frame": {"width": 300, "height": 300}}, "children": [\##(container), {"type": "Color", "id": 9, "properties": {"color": "#FF0000", "frame": {"width": 10, "height": 10}}}]}"##
    }

    private let green = ##"{"type": "Color", "id": 4, "properties": {"color": "#00FF00", "frame": {"width": 40, "height": 20}}}"##

    func testAGroupAsATemplateRootDrawsItsChildren() throws {
        let frames = try frames(page(##"{"type": "VStack", "id": 2, "template": {"type": "Group", "id": 5, "children": [\##(green)]}}"##),
                                rows: [["a"], ["b"]])
        // Two rows of 40 x 20 stacked (40 tall), centered with the marker in 300: 125 above.
        XCTAssertEqual(frames["4"], [130, 125, 40, 40])
        XCTAssertEqual(frames["9"], [145, 165, 10, 10])
    }

    /// Measured on macOS 27.2 in plain SwiftUI: ZStack { ForEach { Group { Spacer(); Color 40x20 } } }
    /// is the Color's size, the Spacer takes no room.
    func testASpacerInATemplateZStacksGroupTakesNoRoom() throws {
        let frames = try frames(page(##"{"type": "ZStack", "id": 2, "template": {"type": "Group", "id": 5, "children": [{"type": "Spacer", "id": 3}, \##(green)]}}"##),
                                rows: [["a"], ["b"]])
        XCTAssertEqual(frames["4"], [130, 135, 40, 20])
        XCTAssertEqual(frames["9"], [145, 155, 10, 10])
    }

    func testAGroupsChildInATemplateGetsTheRowsData() throws {
        // The Color's color is the row's first column, so it is drawn only if the Group builds it with the row.
        let template = ##"{"type": "HStack", "id": 6, "children": [{"type": "Group", "id": 5, "children": [{"type": "Color", "id": 4, "properties": {"color": "$1", "frame": {"width": 40, "height": 20}}}]}]}"##
        let frames = try frames(page(##"{"type": "VStack", "id": 2, "template": \##(template)}"##), rows: [["#00FF00"]],
                                extraLeaves: [LayoutParityPixels.Leaf(id: 4, red: 0, green: 1, blue: 0)])
        XCTAssertEqual(frames["4"], [130, 135, 40, 20])
    }
}
#endif
