// Tests/Elements/AdaptiveViewRendererTests.swift
/*
 Tests for the AdaptiveView renderer on GTK: in a window, every frame painted shows the layout for the
 size it is painted at, the first frame and nested AdaptiveViews included; the views of the layout left
 disappear with their own actions, and a focused field among them does not submit; the content is
 centered; what is typed stays; moved to another window, it follows that window. (Which layout is for
 which size, and what two layouts share, is Core's: AdaptiveLayoutTests, AdaptiveViewModelTests.)
*/

import XCTest
import CAdwaita
@testable import ActionUI
@testable import ActionUIAdwaitaApplication

@MainActor
final class AdaptiveViewRendererTests: XCTestCase {
    private var windowUUID = ""
    private var tree: AdwaitaWindow?
    private var window: UnsafeMutablePointer<GtkWindow>?
    private var fired: [String] = []

    override func setUp() async throws {
        // No super.setUp(): XCTestCase's does nothing, and on Linux calling it from the main actor
        // sends the non-Sendable test case across actors, which Swift 6 refuses.
        try AdwaitaTestHost.initialize()
        ActionUIRegistry.shared.loadBuiltIns()
        windowUUID = "adaptive-\(name)"
        fired = []
        ActionUIModel.shared.setDefaultActionHandler { [weak self] actionID, _, _, _, _ in
            MainActor.assumeIsolated { self?.fired.append(actionID) }
        }
    }

    override func tearDown() async throws {
        tree?.detach()
        tree = nil
        if let window {
            gtk_window_destroy(window)
        }
        window = nil
        AdwaitaTestHost.drainMainLoop()
        ActionUIModel.shared.windowModels[windowUUID] = nil
        ActionUIModel.shared.removeDefaultActionHandler()
    }

    private func load(_ json: String) throws -> RenderNode {
        _ = try ActionUIModel.shared.loadDescription(from: Data(json.utf8), format: "json", windowUUID: windowUUID)
        let tree = AdwaitaWindow(windowModel: try XCTUnwrap(ActionUIModel.shared.windowModels[windowUUID]))
        self.tree = tree
        return try XCTUnwrap(tree.root)
    }

    /// Shows `json` in a window; `painting` runs in each frame, after its last layout and before it is painted.
    private func present(_ json: String, width: Int32, height: Int32, painting: @escaping @MainActor () -> Void = {}) throws -> RenderNode {
        let root = try load(json)
        let window: UnsafeMutablePointer<GtkWindow> = typed(adw_window_new()!)
        self.window = window
        gtk_window_set_default_size(window, width, height)
        adw_window_set_content(typed(window), root.outerWidget)
        gtk_widget_realize(typed(window))
        let clock = try XCTUnwrap(gtk_widget_get_frame_clock(typed(window)))
        connectSignal(UnsafeMutableRawPointer(clock), "paint", .instanceOnly, painting)
        gtk_window_present(window)
        return root
    }

    private func value(_ id: Int) -> String? {
        ActionUIModel.shared.getElementValue(windowUUID: windowUUID, viewID: id) as? String
    }

    /// Resizes the window until `condition` holds. A size set right after the first frame can be lost: the
    /// compositor answers that frame with the size it had, when it makes the window the active one.
    private func resize(_ window: UnsafeMutablePointer<GtkWindow>?, _ width: Int32, _ height: Int32, until condition: () -> Bool) throws -> Bool {
        let window = try XCTUnwrap(window)
        for _ in 0..<8 {
            gtk_window_set_default_size(window, width, height)
            if AdwaitaTestHost.runMainLoop(until: condition, timeoutMilliseconds: 250) { return true }
        }
        return false
    }

    private func text(_ id: Int, _ name: String) -> String {
        #"{"type": "Text", "id": \#(id), "properties": {"text": "\#(name)", "onAppearActionID": "\#(name).appear", "onDisappearActionID": "\#(name).disappear"}}"#
    }

    private func adaptive(wide: String, narrow: String, id: Int = 1) -> String {
        #"{"type": "AdaptiveView", "id": \#(id), "properties": {"valueChangeActionID": "changed\#(id)"}, "layouts": [{"name": "wide", "when": {"minWidth": 600}, "content": \#(wide)}, {"name": "narrow", "content": \#(narrow)}]}"#
    }

    func testEveryFrameShowsTheLayoutForItsSize() throws {
        var node: RenderNode?
        var frames: [(width: Int32, shown: String?)] = []
        node = try present(adaptive(wide: text(10, "wide"), narrow: text(11, "narrow")), width: 800, height: 300) {
            guard let node, gtk_widget_get_mapped(node.widget) != 0 else { return }
            let shown = node.childNodes.values.first.flatMap { gtk_widget_get_mapped($0.outerWidget) != 0 && gtk_widget_get_width($0.outerWidget) > 0 ? $0.element.id : nil }
            frames.append((gtk_widget_get_width(node.widget), shown.map { $0 == 10 ? "wide" : "narrow" }))
        }
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { !frames.isEmpty && fired.contains("wide.appear") }))
        XCTAssertEqual(value(1), "wide")
        for width: Int32 in [500, 700, 400] {
            XCTAssertTrue(try resize(window, width, 300, until: { frames.last?.width == width }), "\(frames)")
        }
        XCTAssertEqual(frames.filter { $0.shown != ($0.width >= 600 ? "wide" : "narrow") }.map { "\($0.width) \($0.shown ?? "nothing")" }, [])
        XCTAssertEqual(value(1), "narrow")
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { fired.filter { $0 == "changed1" }.count == 4 }), "\(fired)")
    }

    func testANestedOneIsRightInTheSameFrame() throws {
        var node: RenderNode?
        var frames: [String] = []
        let inner = adaptive(wide: text(20, "wide"), narrow: text(21, "narrow"), id: 2)
        node = try present(adaptive(wide: inner, narrow: inner.replacing("\"id\": 2,", with: "\"id\": 3,").replacing("\"id\": 20,", with: "\"id\": 30,").replacing("\"id\": 21,", with: "\"id\": 31,")), width: 800, height: 300) {
            guard let node, gtk_widget_get_mapped(node.widget) != 0 else { return }
            let nested = node.childNodes.values.first
            frames.append("\(gtk_widget_get_width(node.widget)): \(nested?.element.id ?? 0) \(nested?.childNodes.keys.first ?? 0)")
        }
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { !frames.isEmpty }))
        XCTAssertTrue(try resize(window, 500, 300, until: { frames.last?.hasPrefix("500") == true }), "\(frames)")
        XCTAssertEqual(Set(frames), ["800: 2 20", "500: 3 31"])
    }

    /// Two layouts with one id at their root are one element: each has its own widgets and actions, and
    /// the leaving one disappears with its own action.
    func testASharedIDGetsNewWidgetsAndItsOwnActions() throws {
        let root = try present(adaptive(wide: text(10, "wide"), narrow: text(10, "narrow")), width: 800, height: 300)
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { fired.contains("wide.appear") }), "\(fired)")
        let first = try XCTUnwrap(root.childNodes[10])
        XCTAssertTrue(try resize(window, 500, 300, until: { fired.contains("narrow.appear") }), "\(fired)")
        XCTAssertFalse(root.childNodes[10] === first)
        XCTAssertEqual(fired.filter { !$0.hasPrefix("changed") }, ["wide.appear", "wide.disappear", "narrow.appear"])
    }

    func testTypedTextStays() throws {
        let field = #"{"type": "TextField", "id": 10}"#
        let root = try present(adaptive(wide: #"{"type": "HStack", "children": [\#(field)]}"#, narrow: #"{"type": "VStack", "children": [\#(field)]}"#), width: 800, height: 300)
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { value(1) == "wide" }))
        let editable = try XCTUnwrap(root.childNodes.values.first?.childNodes[10]?.widget)
        // Kept, so that the new one cannot get its address.
        g_object_ref(editable)
        defer { g_object_unref(editable) }
        gtk_editable_set_text(OpaquePointer(editable), "typed")
        XCTAssertEqual(value(10), "typed")
        XCTAssertTrue(try resize(window, 500, 300, until: { value(1) == "narrow" }))
        let other = try XCTUnwrap(root.childNodes.values.first?.childNodes[10]?.widget)
        XCTAssertNotEqual(other, editable)
        XCTAssertEqual(String(cString: gtk_editable_get_text(OpaquePointer(other))), "typed")
    }

    /// Outside a window there is no frame clock. The content is centered, also when it is larger.
    func testContentIsCentered() throws {
        let color = ##"{"type": "Color", "id": 10, "properties": {"color": "#FF0000", "frame": {"width": 700, "height": 50}}}"##
        let node = try load(adaptive(wide: color, narrow: color))
        for (width, x) in [(800, 50), (500, -100)] {
            gtk_widget_allocate(node.outerWidget, Int32(width), 300, -1, nil)
            AdwaitaTestHost.drainMainLoop()
            gtk_widget_allocate(node.outerWidget, Int32(width), 300, -1, nil)
            let content = try XCTUnwrap(node.childNodes[10]).outerWidget
            var bounds = graphene_rect_t()
            XCTAssertNotEqual(gtk_widget_compute_bounds(content, node.widget, &bounds), 0)
            XCTAssertEqual([bounds.origin.x, bounds.origin.y], [Float(x), 125], "\(width)")
        }
    }

    func testNothingInATemplate() throws {
        let node = try load(#"{"type": "VStack", "id": 5, "template": \#(adaptive(wide: text(10, "wide"), narrow: text(11, "narrow")))}"#)
        ActionUIModel.shared.setElementRows(windowUUID: windowUUID, viewID: 5, rows: [["a"], ["b"]])
        AdwaitaTestHost.drainMainLoop()
        let rows = templateRowNodes(node.widget)
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.allSatisfy { gtk_widget_get_visible($0.outerWidget) == 0 })
    }

    /// AdaptiveViews `depth` deep, each with a wide and a narrow layout, ids from 100 up; the Texts at the
    /// bottom are named after the last layout above them.
    private func nested(_ depth: Int, _ name: String = "", ids: inout Int) -> String {
        ids += 1
        let id = ids
        guard depth > 0 else { return text(id, name) }
        return adaptive(wide: nested(depth - 1, "wide", ids: &ids), narrow: nested(depth - 1, "narrow", ids: &ids), id: id)
    }

    func testThreeLevelsAreRightInTheSameFrame() throws {
        var node: RenderNode?
        var frames: [String] = []
        var ids = 100
        node = try present(nested(3, ids: &ids), width: 800, height: 300) {
            guard let node, gtk_widget_get_mapped(node.widget) != 0 else { return }
            var bottom: RenderNode? = node
            while let current = bottom, current.element.type != "Text" { bottom = current.childNodes.values.first }
            let shown = bottom.flatMap { gtk_widget_get_mapped($0.outerWidget) != 0 && gtk_widget_get_width($0.outerWidget) > 0 ? $0.properties["text"] as? String : nil }
            frames.append("\(gtk_widget_get_width(node.widget)) \(shown ?? "nothing")")
        }
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { frames.last == "800 wide" }), "\(frames)")
        XCTAssertTrue(try resize(window, 500, 300, until: { frames.last == "500 narrow" }), "\(frames)")
        XCTAssertEqual(Set(frames), ["800 wide", "500 narrow"])
    }

    func testAFocusedFieldLeftBehindDoesNotSubmit() throws {
        let field = #"{"type": "TextField", "id": 10, "properties": {"actionID": "submit"}}"#
        let root = try present(adaptive(wide: field, narrow: text(11, "narrow")), width: 800, height: 300)
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { root.childNodes[10].map { gtk_widget_get_mapped($0.widget) != 0 } == true }))
        XCTAssertNotEqual(gtk_widget_grab_focus(try XCTUnwrap(root.childNodes[10]).widget), 0)
        AdwaitaTestHost.drainMainLoop()
        fired = []
        XCTAssertTrue(try resize(window, 500, 300, until: { fired.contains("narrow.appear") }), "\(fired)")
        XCTAssertFalse(fired.contains("submit"), "\(fired)")
    }

    /// A sheet of an element only the layout left has closes with its action and stays closed; one of an
    /// element both have stays open and fires nothing.
    func testSheetsOfTheLayoutLeft() throws {
        func carrier(_ id: Int) -> String {
            #"{"type": "Button", "id": \#(id), "properties": {"title": "A", "sheetOnDismissActionID": "gone\#(id)"}, "sheet": {"type": "Text", "properties": {"text": "Sheet"}}}"#
        }
        for (id, isShared) in [(10, false), (11, true)] {
            fired = []
            let root = try present(adaptive(wide: #"{"type": "HStack", "children": [\#(carrier(10)), \#(carrier(11))]}"#,
                                            narrow: #"{"type": "HStack", "children": [\#(carrier(11))]}"#), width: 800, height: 300)
            func isOpen() -> Bool {
                root.childNodes.values.first?.childNodes[id]?.presentations?.root(.sheet) != nil
            }
            XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { value(1) == "wide" }))
            ActionUIModel.shared.setElementState(windowUUID: windowUUID, viewID: id, key: "sheetVisible", value: true)
            XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: isOpen))
            for (width, layout) in [(Int32(500), "narrow"), (800, "wide")] {
                XCTAssertTrue(try resize(window, width, 300, until: { value(1) == layout }))
                AdwaitaTestHost.drainMainLoop()
                XCTAssertEqual(isOpen(), isShared, layout)
            }
            XCTAssertEqual(fired.filter { $0.hasPrefix("gone") }, isShared ? [] : ["gone10"])
            tree?.detach()
            tree = nil
            gtk_window_destroy(try XCTUnwrap(window))
            window = nil
            AdwaitaTestHost.drainMainLoop()
        }
    }

    /// Moved to another window, it follows that window's frame clock.
    func testMovedToAnotherWindow() throws {
        let root = try present(adaptive(wide: text(10, "wide"), narrow: text(11, "narrow")), width: 800, height: 300)
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { value(1) == "wide" }))
        adw_window_set_content(typed(try XCTUnwrap(window)), nil)
        let other: UnsafeMutablePointer<GtkWindow> = typed(adw_window_new()!)
        defer { gtk_window_destroy(other) }
        gtk_window_set_default_size(other, 500, 300)
        adw_window_set_content(typed(other), root.outerWidget)
        gtk_window_present(other)
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { value(1) == "narrow" }))
        gtk_window_destroy(try XCTUnwrap(window))
        window = nil
        AdwaitaTestHost.drainMainLoop()
        XCTAssertTrue(try resize(other, 900, 300, until: { value(1) == "wide" }))
        adw_window_set_content(typed(other), nil)
    }
}
