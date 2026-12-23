// Tests/Elements/CollapsedRendererTests.swift
/*
 Tests for the collapsed property on GTK: a collapsed element's box is not visible, so its container
 gives it no place and no spacing, at the first render and when the property changes at run time; an
 element that hides its own box (an EmptyView, a Link with no URL) stays hidden when shown again; a
 List has no row for a collapsed child or for the children of a collapsed Section; a template's rows
 whose own column collapses them are left out and the others report their content index. (Its layout
 against SwiftUI is in the layout parity fixtures: collapsed-*.)
*/

import XCTest
import CAdwaita
@testable import ActionUI

@MainActor
final class CollapsedRendererTests: XCTestCase {
    private var windowUUID = ""
    private var tree: AdwaitaWindow?
    private var gtkWindow: UnsafeMutablePointer<GtkWindow>?

    override func setUp() async throws {
        // No super.setUp(): XCTestCase's does nothing, and on Linux calling it from the main actor
        // sends the non-Sendable test case across actors, which Swift 6 refuses.
        try AdwaitaTestHost.initialize()
        ActionUIRegistry.shared.loadBuiltIns()
        ActionUIRegistry.shared.renderers["Rectangle"] = TestBlockRenderer.self
        windowUUID = "collapsed-\(name)"
    }

    override func tearDown() async throws {
        if let gtkWindow {
            gtk_window_destroy(gtkWindow)
        }
        gtkWindow = nil
        tree = nil
        AdwaitaTestHost.drainMainLoop()
        ActionUIModel.shared.windowModels[windowUUID] = nil
        ActionUIRegistry.shared.loadBuiltIns()
    }

    /// `json` in a window that is not shown.
    private func render(_ json: String) throws -> RenderNode {
        _ = try ActionUIModel.shared.loadDescription(from: Data(json.utf8), format: "json", windowUUID: windowUUID)
        let tree = AdwaitaWindow(windowModel: try XCTUnwrap(ActionUIModel.shared.windowModels[windowUUID]))
        self.tree = tree
        AdwaitaTestHost.drainMainLoop()
        return try XCTUnwrap(tree.root)
    }

    /// `json` in a window on screen, for the rows a list view makes only when it lays them out there.
    private func present(_ json: String) throws -> RenderNode {
        let root = try render(json)
        let window: UnsafeMutablePointer<GtkWindow> = typed(adw_window_new()!)
        gtkWindow = window
        gtk_window_set_default_size(window, 300, 400)
        adw_window_set_content(typed(window), try XCTUnwrap(tree).contentWidget)
        gtk_window_present(window)
        settle()
        return root
    }

    private func settle() {
        _ = AdwaitaTestHost.runMainLoop(until: { false }, timeoutMilliseconds: 300)
        AdwaitaTestHost.drainMainLoop()
    }

    private func setCollapsed(_ id: Int, _ collapsed: Bool) {
        ActionUIModel.shared.setElementProperty(windowUUID: windowUUID, viewID: id, propertyName: "collapsed", value: collapsed)
        AdwaitaTestHost.drainMainLoop()
    }

    private func setRows(_ id: Int, _ rows: [[String]]) {
        ActionUIModel.shared.setElementRows(windowUUID: windowUUID, viewID: id, rows: rows)
        AdwaitaTestHost.drainMainLoop()
    }

    private func node(_ id: Int, in root: RenderNode) -> RenderNode? {
        if root.element.id == id { return root }
        for child in root.childNodes.values {
            if let found = node(id, in: child) { return found }
        }
        return nil
    }

    private func block(_ id: Int, _ width: Int, _ height: Int, _ more: String = "") -> String {
        #"{"type": "Rectangle", "id": \#(id), "properties": {"w": \#(width), "h": \#(height)\#(more)}}"#
    }

    private func naturalHeight(_ node: RenderNode) -> Int {
        Gtk.Widget(node.outerWidget).measure(GTK_ORIENTATION_VERTICAL).natural
    }

    private func isShown(_ id: Int, in root: RenderNode) throws -> Bool {
        Gtk.Widget(try XCTUnwrap(node(id, in: root)).outerWidget).isVisible
    }

    /// How many rows the List `node`'s list box has.
    private func listRowCount(_ node: RenderNode) throws -> Int {
        let box = OpaquePointer(try XCTUnwrap(attached(on: node.widget, key: listStateKey)).box)
        var count: Int32 = 0
        while gtk_list_box_get_row_at_index(box, count) != nil {
            count += 1
        }
        return Int(count)
    }

    func testAStackGivesItNoPlaceAndNoSpacing() throws {
        let root = try render(#"{"type": "VStack", "id": 1, "properties": {"spacing": 10}, "children": [\#(block(2, 20, 20)), \#(block(3, 20, 30, #", "collapsed": true, "padding": 5"#)), \#(block(4, 20, 20))]}"#)
        XCTAssertEqual(naturalHeight(root), 50)
        setCollapsed(3, false)
        XCTAssertEqual(naturalHeight(root), 100, "shown again: 30, its padding and a second gap")
        setCollapsed(3, true)
        XCTAssertEqual(naturalHeight(root), 50)
    }

    func testAGroupsCollapsedChildAndACollapsedGroupTakeNoPlace() throws {
        let root = try render(#"{"type": "VStack", "id": 1, "properties": {"spacing": 10}, "children": [\#(block(2, 20, 20)), {"type": "Group", "id": 3, "children": [\#(block(4, 20, 20, #", "collapsed": true"#)), \#(block(5, 20, 20))]}]}"#)
        XCTAssertEqual(naturalHeight(root), 50)
        setCollapsed(4, false)
        XCTAssertEqual(naturalHeight(root), 80)
        setCollapsed(3, true)
        XCTAssertEqual(naturalHeight(root), 20)
        setCollapsed(3, false)
        XCTAssertEqual(naturalHeight(root), 80)
    }

    func testItDoesNotMakeItsStackExpand() throws {
        let root = try render(#"{"type": "HStack", "id": 1, "children": [\#(block(2, 20, 20)), {"type": "Spacer", "id": 3, "properties": {"collapsed": true}}]}"#)
        XCTAssertFalse(Gtk.Widget(root.outerWidget).expands(GTK_ORIENTATION_HORIZONTAL))
        setCollapsed(3, false)
        XCTAssertTrue(Gtk.Widget(root.outerWidget).expands(GTK_ORIENTATION_HORIZONTAL))
    }

    func testAnElementThatHidesItsOwnBoxStaysHiddenWhenShownAgain() throws {
        let root = try render(#"{"type": "VStack", "id": 1, "children": [{"type": "Link", "id": 2, "properties": {"title": "Nowhere", "collapsed": true}}, {"type": "EmptyView", "id": 3, "properties": {"collapsed": true}}, {"type": "Link", "id": 4, "properties": {"title": "Site", "url": "https://example.com", "collapsed": true}}]}"#)
        for id in [2, 3, 4] {
            XCTAssertFalse(try isShown(id, in: root), "\(id)")
            setCollapsed(id, false)
        }
        XCTAssertFalse(try isShown(2, in: root), "a Link with no URL shows nothing")
        XCTAssertFalse(try isShown(3, in: root), "an EmptyView shows nothing")
        XCTAssertTrue(try isShown(4, in: root))
    }

    func testASpacerBesideACollapsedLayerFillsTheZStack() throws {
        let root = try render(#"{"type": "ZStack", "id": 1, "children": [{"type": "Spacer", "id": 2}, \#(block(3, 20, 20, #", "collapsed": true"#))]}"#)
        XCTAssertTrue(Gtk.Widget(root.outerWidget).expands(GTK_ORIENTATION_VERTICAL))
        setCollapsed(3, false)
        XCTAssertFalse(Gtk.Widget(root.outerWidget).expands(GTK_ORIENTATION_VERTICAL), "beside another view it takes no room")
    }

    func testAListHasNoRowForACollapsedChildOrSection() throws {
        let root = try render(#"{"type": "List", "id": 1, "children": [{"type": "Text", "id": 2, "properties": {"text": "One"}}, {"type": "Text", "id": 3, "properties": {"text": "Two", "collapsed": true}}, {"type": "Section", "id": 4, "properties": {"header": "More", "collapsed": true}, "children": [{"type": "Text", "id": 5, "properties": {"text": "Three"}}, {"type": "Text", "id": 6, "properties": {"text": "Four"}}]}]}"#)
        XCTAssertEqual(try listRowCount(root), 1)
        setCollapsed(3, false)
        XCTAssertEqual(try listRowCount(root), 2)
        setCollapsed(4, false)
        XCTAssertEqual(try listRowCount(root), 4)
        setCollapsed(5, true)
        XCTAssertEqual(try listRowCount(root), 3)
        setCollapsed(4, true)
        XCTAssertEqual(try listRowCount(root), 2)
    }

    func testALazyStackLeavesOutTheRowsTheirColumnCollapses() throws {
        let root = try render(#"{"type": "LazyVStack", "id": 1, "properties": {"spacing": 10}, "template": {"type": "Text", "properties": {"text": "$1", "collapsed": "$2", "frame": {"height": 20}}}}"#)
        setRows(1, [["One", "false"], ["Two", "true"], ["Three", ""]])
        XCTAssertEqual(naturalHeight(root), 50)
        let rows = try XCTUnwrap(attached(on: root.widget, key: lazyRowsKey))
        XCTAssertEqual(rows.made.sorted { $0.key < $1.key }.map { $0.value.model.templateContext?.rowIndex }, [0, 2], "the index in the content")
        // The same shown rows at other places in the content: the instances report the new ones.
        setRows(1, [["Zero", "1"], ["One", "false"], ["Three", ""]])
        XCTAssertEqual(rows.made.sorted { $0.key < $1.key }.map { $0.value.model.templateContext?.rowIndex }, [1, 2])
        XCTAssertEqual(naturalHeight(root), 50)
    }

    func testAListLeavesOutTheRowsTheirColumnCollapses() throws {
        let root = try present(#"{"type": "List", "id": 1, "properties": {"actionID": "test.pick"}, "template": {"type": "Text", "properties": {"text": "$1", "collapsed": "$2"}}}"#)
        setRows(1, [["One", "true"], ["Two", "false"], ["Three", "false"]])
        settle()
        let state = try XCTUnwrap(attached(on: root.widget, key: listStateKey))
        let lazy = try XCTUnwrap(state.lazy)
        XCTAssertEqual(lazy.rows.map(\.first), ["Two", "Three"])
        XCTAssertEqual(lazy.made.sorted { $0.key < $1.key }.map { $0.value.model.templateContext?.rowIndex }, [1, 2])
        // The value is the content's row; the selection is at its place among the shown rows.
        root.model.value = ["Three", "false"]
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(lazy.selectedPosition, 1)
    }

    func testAMenuLeavesACollapsedItemOut() throws {
        let root = try render(#"{"type": "Menu", "id": 1, "properties": {"title": "More"}, "children": [{"type": "Button", "id": 2, "properties": {"title": "Copy"}}, {"type": "Button", "id": 3, "properties": {"title": "Secret", "collapsed": true}}]}"#)
        func titles() -> Int {
            var items: [Int: any ActionUIElementBase] = [:]
            return Menu.entries(root.subviews("children"), root, &items).count
        }
        XCTAssertEqual(titles(), 1)
        setCollapsed(3, false)
        XCTAssertEqual(titles(), 2)
    }

    func testATabWithCollapsedContentStaysSelected() throws {
        func tab(_ id: Int, _ more: String = "") -> String {
            #"{"type": "Tab", "id": \#(id), "properties": {"title": "Tab"}, "content": {"type": "Text", "id": \#(id * 10), "properties": {"text": "Page"\#(more)}}}"#
        }
        let root = try present(#"{"type": "TabView", "id": 1, "properties": {"selection": 1}, "children": [\#(tab(2)), \#(tab(3)), \#(tab(4, #", "collapsed": true"#))]}"#)
        let stack = try XCTUnwrap(attached(on: root.widget, key: tabViewPartsKey)).stack
        XCTAssertEqual(swiftString(adw_view_stack_get_visible_child_name(stack)), "tab-1")
        setCollapsed(30, true)
        XCTAssertEqual(swiftString(adw_view_stack_get_visible_child_name(stack)), "tab-1", "its page is empty")
        XCTAssertFalse(try isShown(30, in: root))
        ActionUIModel.shared.setElementValue(windowUUID: windowUUID, viewID: 1, value: 2)
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(swiftString(adw_view_stack_get_visible_child_name(stack)), "tab-2")
    }

    func testAnElementInsertedCollapsedAppearsOnlyWhenShown() throws {
        var actions: [String] = []
        let model = ActionUIModel.shared
        model.setDefaultActionHandler { actionID, _, _, _, _ in actions.append(actionID) }
        defer { model.removeDefaultActionHandler() }
        let root = try present(#"{"type": "VStack", "id": 1, "children": [\#(block(2, 20, 20))]}"#)
        let inserted = #"{"type": "VStack", "id": 3, "properties": {"collapsed": true, "onAppearActionID": "outer", "onDisappearActionID": "gone"}, "children": [{"type": "Text", "id": 4, "properties": {"text": "x", "onAppearActionID": "inner"}}]}"#
        _ = try model.insertElement(windowUUID: windowUUID, parentID: 1, json: inserted, container: "children")
        settle()
        XCTAssertFalse(try isShown(3, in: root))
        XCTAssertEqual(actions, [])
        setCollapsed(3, false)
        settle()
        XCTAssertEqual(Set(actions), ["outer", "inner"])
    }
}
