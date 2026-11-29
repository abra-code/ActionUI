// Tests/Elements/ControlGroupRendererTests.swift
/*
 Tests for the ControlGroup renderer on GTK: its children side by side with no gap, their buttons
 joined by the fixed linked rules (each button after the first, a toggle button too, overlaps the one before by a pixel,
 as libadwaita's linked buttons do); it does not grow; its children's padding and frame do not
 apply, as on macOS.
*/

import XCTest
import CAdwaita
@testable import ActionUI

@MainActor
final class ControlGroupRendererTests: XCTestCase {
    private var windowUUID = ""
    private var windows: [AdwaitaWindow] = []

    override func setUp() async throws {
        // No super.setUp(): XCTestCase's does nothing, and on Linux calling it from the main actor
        // sends the non-Sendable test case across actors, which Swift 6 refuses.
        try AdwaitaTestHost.initialize()
        ActionUIRegistry.shared.loadBuiltIns()
        windowUUID = "controlgroup-\(name)"
    }

    override func tearDown() async throws {
        windows = []
        AdwaitaTestHost.drainMainLoop()
        ActionUIModel.shared.windowModels[windowUUID] = nil
        ActionUIRegistry.shared.loadBuiltIns()
    }

    private func render(_ json: String) throws -> RenderNode {
        _ = try ActionUIModel.shared.loadDescription(from: Data(json.utf8), format: "json", windowUUID: windowUUID)
        let window = AdwaitaWindow(windowModel: try XCTUnwrap(ActionUIModel.shared.windowModels[windowUUID]))
        windows.append(window)
        return try XCTUnwrap(window.root)
    }

    /// [x, width] of `widget` in `ancestor`.
    private func span(_ widget: WidgetPointer, in ancestor: WidgetPointer) -> [Int] {
        var bounds = graphene_rect_t()
        _ = gtk_widget_compute_bounds(widget, ancestor, &bounds)
        return [Int(bounds.origin.x), Int(bounds.size.width)]
    }

    private let threeButtons = #"""
        {"type": "ControlGroup", "id": 1, "properties": {"title": "Style"}, "children": [
          {"type": "Button", "id": 2, "properties": {"title": "Bold"}},
          {"type": "Button", "id": 3, "properties": {"title": "Italic"}},
          {"type": "Toggle", "id": 4, "properties": {"title": "Underline", "style": "button"}}]}
        """#

    func testChildrenSitSideBySideWithTheirButtonsJoined() throws {
        let group = try render(threeButtons)
        XCTAssertNotEqual(gtk_widget_has_css_class(group.widget, ControlGroup.linkedClass), 0)
        var minimum: Int32 = 0
        var natural: Int32 = 0
        gtk_widget_measure(group.widget, GTK_ORIENTATION_HORIZONTAL, -1, &minimum, &natural, nil, nil)
        gtk_widget_allocate(group.widget, natural, 40, -1, nil)
        let buttons = try [2, 3, 4].map { try XCTUnwrap(group.childNodes[$0]) }
        let boxes = buttons.map { span($0.outerWidget, in: group.widget) }
        XCTAssertEqual(boxes[0][0], 0)
        XCTAssertEqual(boxes[1][0], boxes[0][0] + boxes[0][1], "no gap between the boxes")
        XCTAssertEqual(boxes[2][0], boxes[1][0] + boxes[1][1])
        let widgets = buttons.map { span($0.widget, in: group.widget) }
        XCTAssertEqual(widgets[0][0], 0, "the first button keeps its edge")
        XCTAssertEqual(widgets[1][0], boxes[1][0] - 1, "a later button overlaps the one before, as linked buttons do")
        XCTAssertEqual(widgets[2][0], boxes[2][0] - 1)
    }

    func testAChildsZIndexLeavesTheButtonsInOrder() throws {
        // The linked corners follow sibling order (:first-child, :last-child), so a zIndex does
        // not move a button among them.
        let group = try render(#"""
            {"type": "ControlGroup", "id": 1, "children": [
              {"type": "Button", "id": 2, "properties": {"title": "Bold", "zIndex": 1}},
              {"type": "Button", "id": 3, "properties": {"title": "Italic"}}]}
            """#)
        let first = try XCTUnwrap(group.childNodes[2])
        XCTAssertEqual(gtk_widget_get_first_child(group.widget), first.outerWidget)
    }

    func testAChildsPaddingAndFrameDoNotApplyAsOnMacOS() throws {
        let root = try render(#"""
            {"type": "VStack", "id": 1, "children": [
              {"type": "ControlGroup", "id": 2, "children": [
                {"type": "Button", "id": 3, "properties": {"title": "Back"}},
                {"type": "Button", "id": 4, "properties": {"title": "Forward"}}]},
              {"type": "ControlGroup", "id": 5, "children": [
                {"type": "Button", "id": 6, "properties": {"title": "Back", "padding": "default"}},
                {"type": "Button", "id": 7, "properties": {"title": "Forward", "padding": "default", "frame": {"width": 200}}}]}]}
            """#)
        func size(_ id: Int) throws -> [Int32] {
            let widget = try XCTUnwrap(root.childNodes[id]?.outerWidget)
            var minimum: Int32 = 0
            var width: Int32 = 0
            var height: Int32 = 0
            gtk_widget_measure(widget, GTK_ORIENTATION_HORIZONTAL, -1, &minimum, &width, nil, nil)
            gtk_widget_measure(widget, GTK_ORIENTATION_VERTICAL, -1, &minimum, &height, nil, nil)
            return [width, height]
        }
        XCTAssertEqual(try size(5), try size(2), "padded and framed buttons stay joined (macOS: 198 x 24 either way)")
    }

    func testDoesNotGrowWhenOfferedMore() throws {
        let group = try render(threeButtons)
        XCTAssertEqual(gtk_widget_compute_expand(group.widget, GTK_ORIENTATION_HORIZONTAL), 0)
        XCTAssertEqual(gtk_widget_compute_expand(group.widget, GTK_ORIENTATION_VERTICAL), 0)
    }
}
