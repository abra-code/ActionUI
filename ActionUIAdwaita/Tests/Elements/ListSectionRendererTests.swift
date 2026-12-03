// Tests/Elements/ListSectionRendererTests.swift
/*
 Tests for a Section or a Group among a List's children on GTK, against SwiftUI on macOS 27: each of
 their children is a row of the List, in order, selected by its id; a Section's header is shown
 above its first row (GTK's row header, not a row), a Group's box is there, empty, and its
 onAppearActionID fires; children inserted into
 or removed from a Section at run time add or take away their rows, and the header follows the
 Section's first row; the List's last row alone has no line below it; a Section's header text starts
 where the rows' text does; a wrapped Text in a Section's row starts at the row's leading edge.
*/

import XCTest
import CAdwaita
import Observation
@testable import ActionUI

@MainActor
final class ListSectionRendererTests: XCTestCase {
    private var windowUUID = ""
    private var windows: [AdwaitaWindow] = []
    private var gtkWindows: [UnsafeMutablePointer<GtkWindow>] = []
    private var fired: [(actionID: String, context: Any?)] = []

    private let sectionsList = #"""
        {"type": "List", "id": 1, "properties": {"actionID": "test.pick"}, "children": [
          {"type": "Text", "id": 2, "properties": {"text": "Apple"}},
          {"type": "Section", "id": 3, "properties": {"header": "Stone fruit"}, "children": [
            {"type": "Text", "id": 4, "properties": {"text": "Cherry"}},
            {"type": "Text", "id": 5, "properties": {"text": "Damson"}}]},
          {"type": "Group", "id": 6, "children": [
            {"type": "Text", "id": 7, "properties": {"text": "Elderberry"}}]}]}
        """#

    override func setUp() async throws {
        try AdwaitaTestHost.initialize()
        ActionUIRegistry.shared.loadBuiltIns()
        windowUUID = "list-sections-\(name)"
        fired = []
        ActionUIModel.shared.registerActionHandler(for: "test.pick") { [weak self] actionID, _, _, _, context in
            MainActor.assumeIsolated { self?.fired.append((actionID, context)) }
        }
    }

    override func tearDown() async throws {
        for window in gtkWindows {
            gtk_window_destroy(window)
        }
        gtkWindows = []
        windows = []
        AdwaitaTestHost.drainMainLoop()
        ActionUIModel.shared.windowModels[windowUUID] = nil
        ActionUIModel.shared.unregisterActionHandler(for: "test.pick")
        ActionUIRegistry.shared.loadBuiltIns()
    }

    private func render(_ json: String) throws -> RenderNode {
        _ = try ActionUIModel.shared.loadDescription(from: Data(json.utf8), format: "json", windowUUID: windowUUID)
        let window = AdwaitaWindow(windowModel: try XCTUnwrap(ActionUIModel.shared.windowModels[windowUUID]))
        windows.append(window)
        let gtkWindow: UnsafeMutablePointer<GtkWindow> = typed(adw_window_new()!)
        gtkWindows.append(gtkWindow)
        gtk_window_set_default_size(gtkWindow, 300, 400)
        adw_window_set_content(typed(gtkWindow), window.contentWidget)
        gtk_window_present(gtkWindow)
        settle()
        return try XCTUnwrap(window.root)
    }

    private func settle() {
        _ = AdwaitaTestHost.runMainLoop(until: { false }, timeoutMilliseconds: 300)
        AdwaitaTestHost.drainMainLoop()
    }

    private func box(_ node: RenderNode) throws -> OpaquePointer {
        OpaquePointer(try XCTUnwrap(attached(on: node.widget, key: listStateKey)).box)
    }

    private func row(_ node: RenderNode, _ index: Int32) throws -> UnsafeMutablePointer<GtkListBoxRow> {
        try XCTUnwrap(gtk_list_box_get_row_at_index(try box(node), index), "row \(index)")
    }

    /// The number of rows the list box shows.
    private func rowCount(_ node: RenderNode) throws -> Int32 {
        var count: Int32 = 0
        while gtk_list_box_get_row_at_index(try box(node), count) != nil {
            count += 1
        }
        return count
    }

    private func isIn(_ child: RenderNode, row: UnsafeMutablePointer<GtkListBoxRow>) -> Bool {
        gtk_widget_is_ancestor(child.outerWidget, typed(row)) != 0
    }

    func testSectionAndGroupChildrenAreRowsInOrder() throws {
        let node = try render(sectionsList)
        let section = try XCTUnwrap(node.childNodes[3])
        let group = try XCTUnwrap(node.childNodes[6])
        XCTAssertEqual(try rowCount(node), 4)
        XCTAssertTrue(isIn(try XCTUnwrap(node.childNodes[2]), row: try row(node, 0)))
        XCTAssertTrue(isIn(try XCTUnwrap(section.childNodes[4]), row: try row(node, 1)))
        XCTAssertTrue(isIn(try XCTUnwrap(section.childNodes[5]), row: try row(node, 2)))
        XCTAssertTrue(isIn(try XCTUnwrap(group.childNodes[7]), row: try row(node, 3)))
        // The header above the Section's first row only; the Group has none.
        XCTAssertNil(gtk_list_box_row_get_header(try row(node, 0)))
        XCTAssertEqual(gtk_list_box_row_get_header(try row(node, 1)), section.outerWidget)
        XCTAssertNil(gtk_list_box_row_get_header(try row(node, 2)))
        XCTAssertEqual(gtk_list_box_row_get_header(try row(node, 3)), group.outerWidget, "a Group's box, shown with its rows")
        var bounds = graphene_rect_t()
        XCTAssertNotEqual(gtk_widget_compute_bounds(group.outerWidget, node.outerWidget, &bounds), 0)
        XCTAssertEqual(bounds.size.height, 0, "and takes no room")
    }

    func testARowInASectionIsSelectedByItsID() throws {
        let node = try render(sectionsList)
        try XCTUnwrap(attached(on: node.widget, key: listStateKey)).input.isActive = true
        gtk_list_box_select_row(try box(node), try row(node, 2))
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(node.model.value as? [String], ["5"])
        XCTAssertEqual(fired.first?.context as? Int, 5)
        node.model.value = ["7"]
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(gtk_list_box_get_selected_row(try box(node)).map { gtk_list_box_row_get_index($0) }, 3)
    }

    func testTheListsSelectionDoesNotSyncItsSectionsAgain() throws {
        let node = try render(sectionsList)
        let section = try XCTUnwrap(node.childNodes[3])
        final class Flag: @unchecked Sendable { var isSet = false }
        let changed = Flag()
        // What a Section's sync reads, the List's rows placed again with it.
        UpdateGuard.applying {
            withObservationTracking {
                ListSections.sync(section.widget, section, header: true)
            } onChange: {
                changed.isSet = true
            }
        }
        node.model.value = ["7"]
        XCTAssertFalse(changed.isSet, "the List's own sync shows its selection")
    }

    func testChildrenInsertedIntoASectionAndRemovedComeAndGoAsRows() throws {
        let node = try render(sectionsList)
        let section = try XCTUnwrap(node.childNodes[3])
        _ = try ActionUIModel.shared.insertElement(windowUUID: windowUUID, parentID: 3,
                                                   json: #"{"type": "Text", "id": 8, "properties": {"text": "Plum"}}"#)
        settle()
        XCTAssertEqual(try rowCount(node), 5)
        XCTAssertTrue(isIn(try XCTUnwrap(section.childNodes[8]), row: try row(node, 3)), "after the Section's others")
        try ActionUIModel.shared.removeElement(windowUUID: windowUUID, viewID: 4)
        settle()
        XCTAssertEqual(try rowCount(node), 4)
        XCTAssertTrue(isIn(try XCTUnwrap(section.childNodes[5]), row: try row(node, 1)))
        XCTAssertEqual(gtk_list_box_row_get_header(try row(node, 1)), section.outerWidget, "the header follows the first row")
        // The Section itself removed: its rows and header go.
        try ActionUIModel.shared.removeElement(windowUUID: windowUUID, viewID: 3)
        settle()
        XCTAssertEqual(try rowCount(node), 2)
        XCTAssertNil(gtk_widget_get_parent(section.outerWidget), "the Section's header left the list")
        XCTAssertEqual(gtk_list_box_row_get_header(try row(node, 1)), try XCTUnwrap(node.childNodes[6]).outerWidget, "the Group's row")
    }

    func testAGroupsAppearActionFiresWithItsRows() throws {
        _ = try render(#"""
            {"type": "List", "id": 1, "children": [
              {"type": "Group", "id": 2, "properties": {"onAppearActionID": "test.pick"}, "children": [
                {"type": "Text", "id": 3, "properties": {"text": "Cherry"}}]}]}
            """#)
        XCTAssertEqual(fired.map(\.actionID), ["test.pick"])
    }

    func testOnlyTheLastRowHasNoLine() throws {
        let node = try render(sectionsList)
        let count = try rowCount(node)
        for index in 0..<count {
            XCTAssertEqual(Gtk.Widget(typed(try row(node, index))).hasCSSClass(LazyListRows.lastRowClass), index == count - 1, "row \(index)")
        }
    }

    func testTheHeaderTextStartsWhereTheRowsTextDoes() throws {
        let node = try render(sectionsList)
        let section = try XCTUnwrap(node.childNodes[3])
        var header = graphene_rect_t()
        var text = graphene_rect_t()
        let label = try XCTUnwrap(Gtk.Widget(section.widget).firstChild.flatMap { ModifierBox.content(of: $0.pointer) }
            .flatMap { ModifierBox.element(inContent: $0) })
        XCTAssertNotEqual(gtk_widget_compute_bounds(label, node.outerWidget, &header), 0)
        XCTAssertNotEqual(gtk_widget_compute_bounds(try XCTUnwrap(section.childNodes[4]).outerWidget, node.outerWidget, &text), 0)
        XCTAssertEqual(Gtk.Label(label).text, "Stone fruit")
        XCTAssertEqual(header.origin.x, text.origin.x, accuracy: 0.5)
        XCTAssertLessThan(header.origin.y, text.origin.y, "above the row")
    }

    func testAWrappedTextInASectionRowStartsAtTheLeadingEdge() throws {
        let node = try render(sectionsList)
        let section = try XCTUnwrap(node.childNodes[3])
        XCTAssertEqual(Text.boxPosition(try XCTUnwrap(section.childNodes[4])), 0)
    }
}
