// Tests/Layout/ZOrderTests.swift
/*
 Tests for zIndex on GTK (ZOrder): a container's children draw and take clicks in z order (by
 zIndex, equal values in the JSON's order) while the layouts place them in the elements' order; a
 change at run time sorts again; a Group's zIndex orders the Group, its children's order them
 among themselves; a grid's cells keep their places; a background view's zIndex is not applied.
 Leaves are StackLayoutTests' test Rectangle.
*/

import XCTest
import CAdwaita
@testable import ActionUI

@MainActor
final class ZOrderTests: XCTestCase {
    private var windowUUID = ""
    private var windows: [AdwaitaWindow] = []

    override func setUp() async throws {
        // No super.setUp(): XCTestCase's does nothing, and on Linux calling it from the main actor
        // sends the non-Sendable test case across actors, which Swift 6 refuses.
        try AdwaitaTestHost.initialize()
        ActionUIRegistry.shared.loadBuiltIns()
        ActionUIRegistry.shared.renderers["Rectangle"] = TestBlockRenderer.self
        windowUUID = "z-order-\(name)"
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

    /// A test Rectangle `width` x `height` with extra base modifier properties (JSON members).
    private func block(_ id: Int, _ width: Int, _ height: Int, _ modifiers: String = "") -> String {
        let extra = modifiers.isEmpty ? "" : ", " + modifiers
        return #"{"type": "Rectangle", "id": \#(id), "properties": {"w": \#(width), "h": \#(height)\#(extra)}}"#
    }

    /// The node with element id `id` among `root`'s descendants.
    private func node(_ id: Int, in root: RenderNode) -> RenderNode? {
        if root.element.id == id { return root }
        for child in root.childNodes.values {
            if let found = node(id, in: child) { return found }
        }
        return nil
    }

    /// The element ids of `container`'s children, in sibling order (the order GTK draws and picks
    /// in), each child being the box of one of `root`'s nodes or a box around one (a Group's).
    private func siblingIDs(_ container: WidgetPointer, in root: RenderNode) -> [Int] {
        Gtk.Widget(container).children.map { id(ofBox: $0.pointer, in: root) }
    }

    /// The element ids of `container`'s children in the order its layout places them.
    private func layoutIDs(_ container: WidgetPointer, in root: RenderNode) -> [Int] {
        layoutChildren(container).map { id(ofBox: $0, in: root) }
    }

    private func id(ofBox box: WidgetPointer, in root: RenderNode) -> Int {
        func search(_ node: RenderNode) -> Int? {
            // A Group's box around a child holds the child's box in its content group.
            let around = gtk_widget_get_parent(node.outerWidget).flatMap { gtk_widget_get_parent($0) }
            if node.outerWidget == box || around == box {
                return node.element.id
            }
            for child in node.childNodes.values {
                if let found = search(child) { return found }
            }
            return nil
        }
        return search(root) ?? -1
    }

    /// The element id of the node whose widget a click at (x, y) of the root's box lands in.
    private func picked(_ root: RenderNode, _ x: Double, _ y: Double) -> Int {
        guard var widget = gtk_widget_pick(root.outerWidget, x, y, GTK_PICK_DEFAULT) else { return -1 }
        func search(_ node: RenderNode) -> Int? {
            if node.widget == widget { return node.element.id }
            for child in node.childNodes.values {
                if let found = search(child) { return found }
            }
            return nil
        }
        while true {
            if let found = search(root) { return found }
            guard let parent = gtk_widget_get_parent(widget) else { return -1 }
            widget = parent
        }
    }

    /// Shows `root` in a window and waits until it is mapped and laid out. The caller destroys the
    /// window.
    private func present(_ root: RenderNode) throws -> WidgetPointer {
        let window = gtk_window_new()!
        gtk_window_set_child(typed(window), root.outerWidget)
        gtk_window_present(typed(window))
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: {
            gtk_widget_get_mapped(root.outerWidget) != 0 && gtk_widget_get_width(root.widget) > 0
        }))
        AdwaitaTestHost.drainMainLoop()
        return window
    }

    /// [x, y, width, height] of element `id`'s widget in the root's box.
    private func frame(_ id: Int, in root: RenderNode) throws -> [Int] {
        var bounds = graphene_rect_t()
        _ = gtk_widget_compute_bounds(try XCTUnwrap(node(id, in: root)).widget, root.outerWidget, &bounds)
        return [Int(bounds.origin.x), Int(bounds.origin.y), Int(bounds.size.width), Int(bounds.size.height)]
    }

    func testAZStacksChildrenDrawAndTakeClicksByZIndex() throws {
        // The demo's case: the 40 x 40 block (zIndex 2) and the 60 x 60 one (zIndex 1) over the
        // 80 x 80 one, listed last.
        let root = try render(#"{"type": "ZStack", "id": 1, "children": [\#(block(2, 40, 40, #""zIndex": 2"#)), \#(block(3, 60, 60, #""zIndex": 1"#)), \#(block(4, 80, 80))]}"#)
        XCTAssertEqual(siblingIDs(root.widget, in: root), [4, 3, 2], "drawn lowest zIndex first")
        XCTAssertEqual(layoutIDs(root.widget, in: root), [2, 3, 4], "laid out in the JSON's order")
        let window = try present(root)
        defer { gtk_window_destroy(typed(window)) }
        // Coordinates from the bottom block's corner: the window may be larger than the stack.
        let bottom = try frame(4, in: root)
        XCTAssertEqual(bottom[2...], [80, 80])
        XCTAssertEqual(try frame(2, in: root), [bottom[0] + 20, bottom[1] + 20, 40, 40], "centered, as laid out before")
        let x = Double(bottom[0])
        let y = Double(bottom[1])
        XCTAssertEqual(picked(root, x + 40, y + 40), 2, "the center: the top block")
        XCTAssertEqual(picked(root, x + 15, y + 15), 3, "inside the middle block only")
        XCTAssertEqual(picked(root, x + 5, y + 5), 4, "the corner: the bottom block")
    }

    func testAnHStackLaysOutInElementOrderAndDrawsInZOrder() throws {
        // The first block, moved 30 right over the second, is on top of it with zIndex 1.
        let root = try render(#"{"type": "HStack", "id": 1, "properties": {"spacing": 0}, "children": [\#(block(2, 20, 20, #""zIndex": 1, "offset": {"x": 30}"#)), \#(block(3, 20, 20)), \#(block(4, 20, 20))]}"#)
        XCTAssertEqual(siblingIDs(root.widget, in: root), [3, 4, 2])
        let window = try present(root)
        defer { gtk_window_destroy(typed(window)) }
        XCTAssertEqual(try frame(3, in: root)[0] - (try frame(2, in: root)[0] - 30), 20, "the second block 20 after the first's place")
        XCTAssertEqual(try frame(4, in: root)[0] - (try frame(3, in: root)[0]), 20)
        let second = try frame(3, in: root)
        XCTAssertEqual(picked(root, Double(second[0] + 15), Double(second[1] + 10)), 2, "the moved block covers the second")
    }

    func testWithoutZIndexOrEqualOnesTheJSONsOrderStays() throws {
        let root = try render(#"{"type": "ZStack", "id": 1, "children": [\#(block(2, 40, 40, #""zIndex": 1"#)), \#(block(3, 60, 60, #""zIndex": 1"#)), \#(block(4, 80, 80, #""zIndex": 1"#))]}"#)
        XCTAssertEqual(siblingIDs(root.widget, in: root), [2, 3, 4])
        XCTAssertEqual(layoutIDs(root.widget, in: root), [2, 3, 4])
        let plain = try render(#"{"type": "VStack", "id": 1, "children": [\#(block(2, 10, 10)), \#(block(3, 10, 10))]}"#)
        XCTAssertEqual(siblingIDs(plain.widget, in: plain), [2, 3])
    }

    func testAZIndexChangedAtRunTimeSortsAgain() throws {
        let root = try render(#"{"type": "HStack", "id": 1, "properties": {"spacing": 0}, "children": [\#(block(2, 20, 20)), \#(block(3, 20, 20)), \#(block(4, 20, 20))]}"#)
        XCTAssertEqual(siblingIDs(root.widget, in: root), [2, 3, 4])
        ActionUIModel.shared.setElementProperty(windowUUID: windowUUID, viewID: 3, propertyName: "zIndex", value: 5)
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(siblingIDs(root.widget, in: root), [2, 4, 3])
        XCTAssertEqual(layoutIDs(root.widget, in: root), [2, 3, 4])
        ActionUIModel.shared.setElementProperty(windowUUID: windowUUID, viewID: 2, propertyName: "zIndex", value: -1)
        ActionUIModel.shared.setElementProperty(windowUUID: windowUUID, viewID: 3, propertyName: "zIndex", value: 0)
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(siblingIDs(root.widget, in: root), [2, 3, 4], "-1 first, then the equal 0s in order")
        ActionUIModel.shared.setElementProperty(windowUUID: windowUUID, viewID: 4, propertyName: "zIndex", value: -2)
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(siblingIDs(root.widget, in: root), [4, 2, 3])
        XCTAssertEqual(layoutIDs(root.widget, in: root), [2, 3, 4])
    }

    func testChildrenInsertedAndRemovedAtRunTimeKeepBothOrders() throws {
        let root = try render(#"{"type": "VStack", "id": 1, "children": [\#(block(2, 10, 10, #""zIndex": 3"#)), \#(block(3, 10, 10))]}"#)
        XCTAssertEqual(siblingIDs(root.widget, in: root), [3, 2])
        _ = try ActionUIModel.shared.insertElement(windowUUID: windowUUID, parentID: 1, json: block(5, 10, 10, #""zIndex": 1"#))
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(siblingIDs(root.widget, in: root), [3, 5, 2])
        XCTAssertEqual(layoutIDs(root.widget, in: root), [2, 3, 5])
        try ActionUIModel.shared.removeElement(windowUUID: windowUUID, viewID: 2)
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(siblingIDs(root.widget, in: root), [3, 5])
        XCTAssertEqual(layoutIDs(root.widget, in: root), [3, 5])
    }

    func testAGroupsZIndexOrdersTheGroupAndItsChildrenAmongThemselves() throws {
        let root = try render(#"""
            {"type": "ZStack", "id": 1, "children": [
              {"type": "Group", "id": 2, "properties": {"zIndex": 1}, "children": [\#(block(3, 20, 20, #""zIndex": 1"#)), \#(block(4, 30, 30))]},
              \#(block(5, 40, 40))]}
            """#)
        XCTAssertEqual(siblingIDs(root.widget, in: root), [5, 2], "the Group over the block after it")
        let group = try XCTUnwrap(node(2, in: root))
        XCTAssertEqual(siblingIDs(group.widget, in: root), [4, 3], "the Group's children by their own zIndex")
        XCTAssertEqual(stackChildren(root.widget).map { id(ofBox: $0, in: root) }, [3, 4, 5], "laid out in the JSON's order")
        let window = try present(root)
        defer { gtk_window_destroy(typed(window)) }
        let bottom = try frame(5, in: root)
        XCTAssertEqual(picked(root, Double(bottom[0] + 20), Double(bottom[1] + 20)), 3, "the Group's top child over the block")
    }

    func testAGridsCellsKeepTheirPlaces() throws {
        let root = try render(#"""
            {"type": "Grid", "id": 1, "properties": {"horizontalSpacing": 0, "verticalSpacing": 0}, "rows": [
              [\#(block(2, 20, 20, #""zIndex": 1"#)), \#(block(3, 20, 20))],
              [\#(block(4, 20, 20)), \#(block(5, 20, 20))]]}
            """#)
        XCTAssertEqual(siblingIDs(root.widget, in: root), [3, 4, 5, 2])
        let window = try present(root)
        defer { gtk_window_destroy(typed(window)) }
        let origin = try frame(2, in: root)
        XCTAssertEqual(try frame(3, in: root)[0] - origin[0], 20)
        XCTAssertEqual(try frame(4, in: root)[1] - origin[1], 20)
        XCTAssertEqual(try frame(5, in: root)[0] - origin[0], 20)
        XCTAssertEqual(try frame(5, in: root)[1] - origin[1], 20)
    }

    func testTabMovesByPositionNotByZIndex() throws {
        // The first button is last among the siblings (zIndex 1), but Tab still reaches it first:
        // GTK sorts Tab focus by where the widgets are.
        let root = try render(#"""
            {"type": "HStack", "id": 1, "children": [
              {"type": "Button", "id": 2, "properties": {"title": "One", "zIndex": 1}},
              {"type": "Button", "id": 3, "properties": {"title": "Two"}}]}
            """#)
        XCTAssertEqual(siblingIDs(root.widget, in: root), [3, 2])
        let window = try present(root)
        defer { gtk_window_destroy(typed(window)) }
        _ = gtk_widget_child_focus(window, GTK_DIR_TAB_FORWARD)
        let focused = try XCTUnwrap(gtk_root_get_focus(OpaquePointer(window)))
        let first = try XCTUnwrap(node(2, in: root))
        XCTAssertTrue(focused == first.widget || gtk_widget_is_ancestor(focused, first.widget) != 0, "the leftmost button first")
    }

    func testABackgroundViewsZIndexIsNotApplied() throws {
        let root = try render(#"""
            {"type": "VStack", "id": 1, "children": [
              {"type": "Rectangle", "id": 2, "properties": {"w": 20, "h": 20},
               "background": {"type": "Rectangle", "id": 3, "properties": {"w": 20, "h": 20, "zIndex": 5}}}]}
            """#)
        let element = try XCTUnwrap(node(2, in: root))
        let background = try XCTUnwrap(element.decorations?.nodes.first)
        let content = try XCTUnwrap(ModifierBox.content(of: element.outerWidget))
        XCTAssertEqual(gtk_widget_get_first_child(content), background.outerWidget, "the background stays under its element")
    }
}
