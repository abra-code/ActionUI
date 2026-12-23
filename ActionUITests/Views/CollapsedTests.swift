// Views/CollapsedTests.swift
/*
 A collapsed element is out of the layout, as if it were not in the ActionUI JSON: a window with one is
 drawn pixel for pixel as the same window without it, before and after a change at run time. The
 other renderers check the collapsed-* fixtures of LayoutParity.
*/

#if os(macOS)
import XCTest
import SwiftUI
import AppKit
@testable import ActionUI

@MainActor
final class CollapsedTests: XCTestCase {
    private var logger: XCTestLogger!

    override func setUp() async throws {
        try await super.setUp()
        logger = XCTestLogger(maxLevel: .warning)
        ActionUIModel.shared.logger = logger
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
    }

    override func tearDown() async throws {
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
        logger = nil
        try await super.tearDown()
    }

    private struct Window {
        let uuid: String
        let host: NSHostingView<ActionUIView>

        /// The window's picture, after SwiftUI applied what changed.
        @MainActor
        func picture() throws -> Data {
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            return try XCTUnwrap(bitmap.tiffRepresentation)
        }
    }

    private func open(_ json: [String: Any]) throws -> Window {
        let model = ActionUIModel.shared
        let uuid = UUID().uuidString
        let element = try model.loadDescription(from: json, windowUUID: uuid)
        let viewModel = try XCTUnwrap(model.windowModels[uuid]?.viewModels[element.id])
        let host = NSHostingView(rootView: ActionUIView(element: element, model: viewModel, windowUUID: uuid))
        host.frame = NSRect(x: 0, y: 0, width: 300, height: 300)
        return Window(uuid: uuid, host: host)
    }

    private func color(_ id: Int, _ color: String) -> [String: Any] {
        ["type": "Color", "id": id, "properties": ["color": color, "frame": ["width": 40, "height": 20]]]
    }

    /// A container of `type` with a red Color, the element under test (nil: absent) and a blue Color.
    private func container(_ type: String, _ middle: [String: Any]?) -> [String: Any] {
        ["type": type, "id": 1, "properties": ["frame": ["width": 300, "height": 300], "background": "#FFFFFF"],
         "children": [color(2, "#FF0000"), middle, color(4, "#0000FF")].compactMap { $0 }]
    }

    private func middle(collapsed: Bool) -> [String: Any] {
        ["type": "Text", "id": 3, "properties": [
            "text": "Between", "collapsed": collapsed, "padding": 10, "background": "#00FF00",
            "frame": ["width": 90, "height": 40],
        ]]
    }

    func testACollapsedElementLeavesNoTraceInAnyContainer() throws {
        for type in ["VStack", "HStack", "ZStack", "Form", "LazyVStack"] {
            let without = try open(container(type, nil)).picture()
            let shown = try open(container(type, middle(collapsed: false))).picture()
            let collapsed = try open(container(type, middle(collapsed: true))).picture()
            XCTAssertNotEqual(without, shown, "\(type): the test sees the element when it is not collapsed")
            XCTAssertEqual(without, collapsed, "\(type): a collapsed element is as an absent one")
        }
    }

    func testCollapsingAndShowingAtRunTime() throws {
        for type in ["VStack", "HStack", "Form"] {
            let window = try open(container(type, middle(collapsed: false)))
            let shown = try window.picture()
            ActionUIModel.shared.setElementProperty(windowUUID: window.uuid, viewID: 3, propertyName: "collapsed", value: true)
            XCTAssertEqual(try window.picture(), try open(container(type, nil)).picture(), "\(type): collapsed at run time")
            // Its value and properties can be set while it is out of the layout.
            ActionUIModel.shared.setElementValue(windowUUID: window.uuid, viewID: 3, viewPartID: 0, value: "Changed")
            XCTAssertEqual(ActionUIModel.shared.getElementValue(windowUUID: window.uuid, viewID: 3) as? String, "Changed")
            ActionUIModel.shared.setElementValue(windowUUID: window.uuid, viewID: 3, viewPartID: 0, value: "Between")
            ActionUIModel.shared.setElementProperty(windowUUID: window.uuid, viewID: 3, propertyName: "collapsed", value: false)
            XCTAssertEqual(try window.picture(), shown, "\(type): shown again in its place")
        }
    }

    /// A List draws its rows only in a window, so its rows are counted in the table that SwiftUI makes for it.
    func testACollapsedElementIsNoRowOfAList() throws {
        func rows(_ element: [String: Any]?, change: Bool? = nil) throws -> Int {
            let list = try open(container("List", element))
            let window = NSWindow(contentRect: list.host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.contentView = list.host
            func count() throws -> Int {
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
                list.host.layoutSubtreeIfNeeded()
                return try XCTUnwrap(table(in: list.host)).numberOfRows
            }
            guard let change else { return try count() }
            _ = try count()
            ActionUIModel.shared.setElementProperty(windowUUID: list.uuid, viewID: 3, propertyName: "collapsed", value: change)
            return try count()
        }
        XCTAssertEqual(try rows(nil), 2)
        XCTAssertEqual(try rows(middle(collapsed: false)), 3)
        XCTAssertEqual(try rows(middle(collapsed: true)), 2)
        XCTAssertEqual(try rows(middle(collapsed: false), change: true), 2)
        XCTAssertEqual(try rows(middle(collapsed: true), change: false), 3)
    }

    private func table(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        for subview in view.subviews { if let found = table(in: subview) { return found } }
        return nil
    }

    func testATemplateRowReadsItFromItsColumn() throws {
        func rows(_ template: [String: Any]) throws -> Data {
            var json = container("VStack", nil)
            json["children"] = nil
            json["template"] = template
            let window = try open(json)
            ActionUIModel.shared.setElementRows(windowUUID: window.uuid, viewID: 1, rows: [["true"], ["false"]])
            return try window.picture()
        }
        var note = color(3, "#00FF00")
        note["properties"] = ["color": "#00FF00", "frame": ["width": 40, "height": 20], "collapsed": "$1"]
        let measured = try rows(["type": "HStack", "id": 5, "children": [color(2, "#FF0000"), note]])
        note["properties"] = ["color": "#00FF00", "frame": ["width": 40, "height": 20]]
        let both = try rows(["type": "HStack", "id": 5, "children": [color(2, "#FF0000"), note]])
        let one = try rows(["type": "HStack", "id": 5, "children": [color(2, "#FF0000")]])
        XCTAssertNotEqual(measured, both, "the first row's is collapsed")
        XCTAssertNotEqual(measured, one, "the second row's is not")
    }
}
#endif
