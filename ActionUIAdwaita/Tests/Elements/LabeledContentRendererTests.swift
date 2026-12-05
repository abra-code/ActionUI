// Tests/Elements/LabeledContentRendererTests.swift
/*
 Tests for the LabeledContent renderer on GTK: the title, then the children in a row, 8 points
 apart (measured on macOS 27); as large as that unless a child fills; an empty title keeps its
 gap, as in SwiftUI; a title too long for the row wraps and leaves the content its minimum, as on
 macOS, and one that fits keeps its width; the row is a group named after the title, which is read
 once.
*/

import XCTest
import CAdwaita
@testable import ActionUI

@MainActor
final class LabeledContentRendererTests: XCTestCase {
    private var windowUUID = ""
    private var windows: [AdwaitaWindow] = []

    override func setUp() async throws {
        // No super.setUp(): XCTestCase's does nothing, and on Linux calling it from the main actor
        // sends the non-Sendable test case across actors, which Swift 6 refuses.
        try AdwaitaTestHost.initialize()
        ActionUIRegistry.shared.loadBuiltIns()
        windowUUID = "labeledcontent-\(name)"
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

    /// x and width of `widget` in `ancestor`.
    private func span(_ widget: WidgetPointer, in ancestor: WidgetPointer) -> [Int] {
        var rect = graphene_rect_t()
        _ = gtk_widget_compute_bounds(widget, ancestor, &rect)
        return [Int(rect.origin.x.rounded()), Int(rect.size.width.rounded())]
    }

    private func width(_ widget: WidgetPointer) -> Int {
        var minimum: Int32 = 0
        var natural: Int32 = 0
        gtk_widget_measure(widget, GTK_ORIENTATION_HORIZONTAL, -1, &minimum, &natural, nil, nil)
        return Int(natural)
    }

    func testTheTitleThenTheChildrenInARow() throws {
        let node = try render(##"""
            {"type": "LabeledContent", "id": 1, "properties": {"title": "Name"}, "children": [
              {"type": "Color", "id": 2, "properties": {"color": "#00FF00", "frame": {"width": 20, "height": 20}}},
              {"type": "Color", "id": 3, "properties": {"color": "#0000FF", "frame": {"width": 20, "height": 20}}}]}
            """##)
        let title = try XCTUnwrap(gtk_widget_get_first_child(node.widget))
        XCTAssertEqual(swiftString(gtk_label_get_text(opaque(title))), "Name")
        let titleWidth = width(title)
        XCTAssertEqual(width(node.widget), titleWidth + 8 + 20 + 8 + 20)
        XCTAssertEqual(gtk_widget_compute_expand(node.widget, GTK_ORIENTATION_HORIZONTAL), 0, "fixed children: it does not grow")
        gtk_widget_allocate(node.outerWidget, Int32(titleWidth + 56), 40, -1, nil)
        XCTAssertEqual(span(try XCTUnwrap(node.childNodes[2]).outerWidget, in: node.widget), [titleWidth + 8, 20])
        XCTAssertEqual(span(try XCTUnwrap(node.childNodes[3]).outerWidget, in: node.widget), [titleWidth + 36, 20])
    }

    func testALongTitleWrapsAndLeavesTheContentItsMinimum() throws {
        let node = try render(##"""
            {"type": "LabeledContent", "id": 1, "properties": {"title": "A long title that does not fit on one line beside its content"}, "children": [
              {"type": "Color", "id": 2, "properties": {"color": "#FF0000", "frame": {"minWidth": 50, "maxWidth": "infinity", "minHeight": 20, "maxHeight": 20}}}]}
            """##)
        let title = try XCTUnwrap(gtk_widget_get_first_child(node.widget))
        XCTAssertGreaterThan(width(title), 300, "the title is longer than the row on one line")
        gtk_widget_allocate(node.outerWidget, 300, 60, -1, nil)
        let titleSpan = span(title, in: node.widget)
        let content = span(try XCTUnwrap(node.childNodes[2]).outerWidget, in: node.widget)
        // As macOS splits it (labeledcontent-long-title-shares-row: content at 247, 53 of 300): the title
        // is offered 300 less the content's 50 and the gap, and takes its longest line; the content the rest.
        XCTAssertEqual(titleSpan[0], 0)
        XCTAssertLessThanOrEqual(titleSpan[1], 300 - 50 - 8)
        XCTAssertEqual(content, [titleSpan[1] + 8, 300 - titleSpan[1] - 8])
        var titleHeight: Int32 = 0
        gtk_widget_measure(title, GTK_ORIENTATION_VERTICAL, Int32(titleSpan[1]), &titleHeight, nil, nil, nil)
        var lineHeight: Int32 = 0
        gtk_widget_measure(title, GTK_ORIENTATION_VERTICAL, -1, &lineHeight, nil, nil, nil)
        XCTAssertGreaterThan(titleHeight, lineHeight, "the title wraps")
    }

    func testAShortTitleKeepsItsWidthBesideAFillingChild() throws {
        let node = try render(##"""
            {"type": "LabeledContent", "id": 1, "properties": {"title": "First name"}, "children": [
              {"type": "Color", "id": 2, "properties": {"color": "#00FF00", "frame": {"minWidth": 50, "maxWidth": "infinity", "height": 20}}}]}
            """##)
        let title = try XCTUnwrap(gtk_widget_get_first_child(node.widget))
        let natural = width(title)
        // Just room for both: the title is not broken.
        gtk_widget_allocate(node.outerWidget, Int32(natural + 8 + 50), 40, -1, nil)
        XCTAssertEqual(span(title, in: node.widget), [0, natural])
        XCTAssertEqual(span(try XCTUnwrap(node.childNodes[2]).outerWidget, in: node.widget), [natural + 8, 50])
    }

    func testAFillingChildTakesTheRestAndAnEmptyTitleKeepsItsGap() throws {
        let node = try render(##"""
            {"type": "LabeledContent", "id": 1, "properties": {"title": "Name"}, "children": [
              {"type": "Color", "id": 2, "properties": {"color": "#00FF00", "frame": {"height": 20}}}]}
            """##)
        XCTAssertNotEqual(gtk_widget_compute_expand(node.widget, GTK_ORIENTATION_HORIZONTAL), 0)
        let titleWidth = width(try XCTUnwrap(gtk_widget_get_first_child(node.widget)))
        gtk_widget_allocate(node.outerWidget, 400, 40, -1, nil)
        XCTAssertEqual(span(try XCTUnwrap(node.childNodes[2]).outerWidget, in: node.widget), [titleWidth + 8, 400 - titleWidth - 8])

        ActionUIModel.shared.setElementProperty(windowUUID: windowUUID, viewID: 1, propertyName: "title", value: "")
        AdwaitaTestHost.drainMainLoop()
        gtk_widget_allocate(node.outerWidget, 400, 40, -1, nil)
        XCTAssertEqual(span(try XCTUnwrap(node.childNodes[2]).outerWidget, in: node.widget), [8, 392], "an empty title still has its gap, as in SwiftUI")
    }

    func testTheRowIsAGroupNamedAfterTheTitle() throws {
        let root = try render(##"""
            {"type": "VStack", "id": 1, "children": [
              {"type": "LabeledContent", "id": 2, "properties": {"title": "Name"}, "children": [{"type": "Text", "id": 3, "properties": {"text": "Ann"}}]},
              {"type": "LabeledContent", "id": 4, "properties": {"title": ""}, "children": [{"type": "Text", "id": 5, "properties": {"text": "Bo"}}]}]}
            """##)
        let named = try XCTUnwrap(root.childNodes[2]).widget!
        XCTAssertEqual(gtk_accessible_get_accessible_role(OpaquePointer(named)), GTK_ACCESSIBLE_ROLE_GROUP)
        XCTAssertNotEqual(gtk_test_accessible_has_property(OpaquePointer(named), GTK_ACCESSIBLE_PROPERTY_LABEL), 0, "named after its title")
        let title = try XCTUnwrap(gtk_widget_get_first_child(named))
        XCTAssertEqual(gtk_accessible_get_accessible_role(OpaquePointer(title)), GTK_ACCESSIBLE_ROLE_PRESENTATION, "the title is read once, as the name")
        let untitled = try XCTUnwrap(root.childNodes[4]).widget!
        XCTAssertEqual(gtk_test_accessible_has_property(OpaquePointer(untitled), GTK_ACCESSIBLE_PROPERTY_LABEL), 0, "no title, no name")
    }
}
