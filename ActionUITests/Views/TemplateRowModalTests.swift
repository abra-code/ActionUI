// Tests/Views/TemplateRowModalTests.swift
/*
 TemplateRowModalTests.swift

 A sheet or popover carried by an element in a template row presents on Apple: its shown flag is kept
 in the window (WindowModel.rowPresentationModel), not in the row's model, which every render of the
 container builds again; its content is built for the row ("$1" filled in: here the row's color); it stays open while the
 container renders again, closes when the row's data changes (but not when a row-bound control in it
 writes the row), and its dismiss action names the
 container and the row. Rendered in a real macOS window, where an open sheet is the window's
 attachedSheet.
*/

#if os(macOS)
import XCTest
import SwiftUI
import AppKit
@testable import ActionUI

@MainActor
final class TemplateRowModalTests: XCTestCase {
    private var windowUUID: String!
    private var fired: [(actionID: String, viewID: Int, viewPartID: Int)] = []

    override func setUp() async throws {
        try await super.setUp()
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
        windowUUID = UUID().uuidString
        fired = []
        ActionUIModel.shared.setDefaultActionHandler { [weak self] actionID, _, viewID, viewPartID, _ in
            MainActor.assumeIsolated { self?.fired.append((actionID, viewID, viewPartID)) }
        }
    }

    override func tearDown() async throws {
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
        windowUUID = nil
        try await super.tearDown()
    }

    private func spin(_ seconds: Double) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// The color at the center of the sheet's content, as red, green, blue in 0...1, to one decimal.
    private func centerColor(of sheet: NSWindow) throws -> [Double] {
        let view = try XCTUnwrap(sheet.contentView)
        view.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let color = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
        return [color.redComponent, color.greenComponent, color.blueComponent].map { (Double($0) * 10).rounded() / 10 }
    }

    /// A VStack (id 2) whose template is a Button (id 3) carrying a sheet and a popover that show its row, in a window.
    private func showRows() throws -> NSWindow {
        let json = #"""
            {"type": "VStack", "id": 1, "children": [
              {"type": "VStack", "id": 2, "template":
                {"type": "Button", "id": 3, "properties": {"title": "Row $1", "sheetOnDismissActionID": "row.dismissed"},
                 "sheet": {"type": "Color", "id": 4, "properties": {"color": "$1", "frame": {"width": 120, "height": 120}}},
                 "popover": {"type": "Color", "id": 5, "properties": {"color": "$1", "frame": {"width": 80, "height": 80}}}}}]}
            """#
        let model = ActionUIModel.shared
        let element = try model.loadDescription(from: Data(json.utf8), format: "json", windowUUID: windowUUID)
        model.setElementRows(windowUUID: windowUUID, viewID: 2, rows: [["#FF0000"], ["#0000FF"], ["#00FF00"]])
        let viewModel = try XCTUnwrap(model.windowModels[windowUUID]?.viewModels[element.id])
        let host = NSHostingView(rootView: ActionUIView(element: element, model: viewModel, windowUUID: windowUUID)
            .frame(width: 300, height: 300))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 300), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        spin(0.3)
        return window
    }

    /// What a tap on row 1's Button writes: its sheet's shown flag, in the window's holder for the row.
    private func openRowOneSheet(row: [String] = ["#0000FF"]) throws {
        let windowModel = try XCTUnwrap(ActionUIModel.shared.windowModels[windowUUID])
        let holder = windowModel.rowPresentationModel(elementID: 3, context: TemplateContext(parentID: 2, rowIndex: 1, row: row))
        holder.states["sheetVisible"] = true
        spin(0.8)
    }

    func testARowsSheetOpensWithTheRowsContent() throws {
        let window = try showRows()
        defer { window.orderOut(nil) }
        try openRowOneSheet()
        let sheet = try XCTUnwrap(window.attachedSheet, "row 1's sheet did not open")
        // Row 1's blue (a color-space conversion leaves a little green), not row 0's red or row 2's green.
        let rgb = try centerColor(of: sheet)
        XCTAssertTrue(rgb[2] > 0.8 && rgb[0] < 0.3 && rgb[1] < 0.3, "the sheet shows \(rgb), not row 1's blue")
    }

    func testARowsSheetStaysOpenWhileTheContainerRendersAgain() throws {
        let window = try showRows()
        defer { window.orderOut(nil) }
        try openRowOneSheet()
        XCTAssertNotNil(window.attachedSheet)
        // Another row changes: the container renders again and builds every row's model again.
        ActionUIModel.shared.setElementRows(windowUUID: windowUUID, viewID: 2, rows: [["#FFFF00"], ["#0000FF"], ["#00FF00"]])
        spin(0.8)
        XCTAssertNotNil(window.attachedSheet, "row 1's sheet closed when row 0 changed")
        XCTAssertTrue(fired.isEmpty)
    }

    func testARowsSheetClosesWhenItsRowChangesAndItsDismissActionNamesTheRow() throws {
        let window = try showRows()
        defer { window.orderOut(nil) }
        try openRowOneSheet()
        XCTAssertNotNil(window.attachedSheet)
        ActionUIModel.shared.setElementRows(windowUUID: windowUUID, viewID: 2, rows: [["#FF0000"], ["#00FFFF"], ["#00FF00"]])
        spin(1.0)
        XCTAssertNil(window.attachedSheet, "row 1's sheet stayed open for data the row no longer shows")
        XCTAssertEqual(fired.map(\.actionID), ["row.dismissed"])
        XCTAssertEqual(fired.first?.viewID, 2)
        XCTAssertEqual(fired.first?.viewPartID, 1)
    }

    func testARowsSheetDoesNotOpenAgainWhenItsRowComesBackAfterRemoval() throws {
        let window = try showRows()
        defer { window.orderOut(nil) }
        try openRowOneSheet()
        XCTAssertNotNil(window.attachedSheet)
        ActionUIModel.shared.setElementRows(windowUUID: windowUUID, viewID: 2, rows: [["#FF0000"]])
        spin(1.0)
        XCTAssertNil(window.attachedSheet)
        XCTAssertEqual(fired.map(\.actionID), ["row.dismissed"])
        // The same data at the same index again: a new row, its sheet closed.
        ActionUIModel.shared.setElementRows(windowUUID: windowUUID, viewID: 2, rows: [["#FF0000"], ["#0000FF"], ["#00FF00"]])
        spin(1.0)
        XCTAssertNil(window.attachedSheet, "the removed row's sheet opened again")
    }

    func testARowBoundToggleInARowsSheetKeepsTheSheetOpen() throws {
        let json = #"""
            {"type": "VStack", "id": 1, "children": [
              {"type": "VStack", "id": 2, "template":
                {"type": "Button", "id": 3, "properties": {"title": "Row $1"},
                 "sheet": {"type": "Toggle", "id": 4, "properties": {"title": "Favorite", "isOn": "$2"}}}}]}
            """#
        let model = ActionUIModel.shared
        let element = try model.loadDescription(from: Data(json.utf8), format: "json", windowUUID: windowUUID)
        model.setElementRows(windowUUID: windowUUID, viewID: 2, rows: [["a", "false"], ["b", "false"]])
        let viewModel = try XCTUnwrap(model.windowModels[windowUUID]?.viewModels[element.id])
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 300), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ActionUIView(element: element, model: viewModel, windowUUID: windowUUID)
            .frame(width: 300, height: 300))
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        spin(0.3)
        let windowModel = try XCTUnwrap(model.windowModels[windowUUID])
        let drawn = TemplateContext(parentID: 2, rowIndex: 1, row: ["b", "false"])
        windowModel.rowPresentationModel(elementID: 3, context: drawn).states["sheetVisible"] = true
        spin(0.8)
        XCTAssertNotNil(window.attachedSheet)
        // What the sheet's Toggle does when the user turns it on: it writes its row.
        XCTAssertTrue(TemplateHelper.commitRowToggle(true, context: drawn, column: 1, actionID: nil, windowUUID: windowUUID))
        spin(0.8)
        XCTAssertEqual(model.windowModels[windowUUID]?.viewModels[2]?.states["content"] as? [[String]], [["a", "false"], ["b", "true"]])
        XCTAssertNotNil(window.attachedSheet, "the row's sheet closed when its own Toggle wrote the row")
    }

    /// The first text field under `view`.
    private func textField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        for subview in view.subviews {
            if let field = textField(in: subview) { return field }
        }
        return nil
    }

    func testTextTypedInARowsSheetStaysWhenTheRowsOwnToggleWritesIt() throws {
        let json = #"""
            {"type": "VStack", "id": 1, "children": [
              {"type": "VStack", "id": 2, "template":
                {"type": "Button", "id": 3, "properties": {"title": "Row $1"},
                 "sheet": {"type": "VStack", "id": 4, "properties": {"frame": {"width": 200, "height": 120}}, "children": [
                   {"type": "Text", "id": 5, "properties": {"text": "Note for $1"}},
                   {"type": "Toggle", "id": 7, "properties": {"title": "Done", "isOn": "$2"}},
                   {"type": "TextField", "id": 6, "properties": {"title": "Note"}}]}}}]}
            """#
        let model = ActionUIModel.shared
        let element = try model.loadDescription(from: Data(json.utf8), format: "json", windowUUID: windowUUID)
        model.setElementRows(windowUUID: windowUUID, viewID: 2, rows: [["a", "false"], ["b", "false"]])
        let viewModel = try XCTUnwrap(model.windowModels[windowUUID]?.viewModels[element.id])
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 300), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ActionUIView(element: element, model: viewModel, windowUUID: windowUUID)
            .frame(width: 300, height: 300))
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        spin(0.3)
        let windowModel = try XCTUnwrap(model.windowModels[windowUUID])
        windowModel.rowPresentationModel(elementID: 3, context: TemplateContext(parentID: 2, rowIndex: 1, row: ["b", "false"]))
            .states["sheetVisible"] = true
        spin(0.8)
        let sheet = try XCTUnwrap(window.attachedSheet, "row 1's sheet did not open")
        let field = try XCTUnwrap(sheet.contentView.flatMap(textField(in:)), "no text field in the sheet")
        // What typing does: the field editor inserts the text, and the field reports the change.
        XCTAssertTrue(sheet.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor())
        editor.insertText("hello")
        spin(0.5)
        // Another row changes: the container renders again and builds every row again.
        model.setElementRows(windowUUID: windowUUID, viewID: 2, rows: [["z", "false"], ["b", "false"]])
        spin(0.8)
        XCTAssertNotNil(window.attachedSheet)
        let after = try XCTUnwrap(window.attachedSheet?.contentView.flatMap(textField(in:)))
        XCTAssertEqual(after.stringValue, "hello", "the text typed in row 1's sheet was lost when row 0 changed")
        // The sheet's own Toggle writes row 1: the sheet stays open and builds its content for the new row.
        let drawn = TemplateContext(parentID: 2, rowIndex: 1, row: ["b", "false"])
        XCTAssertTrue(TemplateHelper.commitRowToggle(true, context: drawn, column: 1, actionID: nil, windowUUID: windowUUID))
        spin(0.8)
        XCTAssertNotNil(window.attachedSheet)
        let written = try XCTUnwrap(window.attachedSheet?.contentView.flatMap(textField(in:)))
        XCTAssertEqual(written.stringValue, "hello", "the text typed in row 1's sheet was lost when its Toggle wrote the row")
    }

    func testARowsHolderGoesAwayWhenItsRowIsRemovedOrItsContainerIs() throws {
        let window = try showRows()
        defer { window.orderOut(nil) }
        let model = ActionUIModel.shared
        let windowModel = try XCTUnwrap(model.windowModels[windowUUID])
        let rowTwo = TemplateContext(parentID: 2, rowIndex: 2, row: ["#00FF00"])
        let held = windowModel.rowPresentationModel(elementID: 3, context: rowTwo)
        XCTAssertTrue(windowModel.rowPresentationModel(elementID: 3, context: rowTwo) === held)
        // Fewer rows: row 2's holder goes; the same data back at index 2 gets a new one.
        model.setElementRows(windowUUID: windowUUID, viewID: 2, rows: [["#FF0000"], ["#0000FF"]])
        model.setElementRows(windowUUID: windowUUID, viewID: 2, rows: [["#FF0000"], ["#0000FF"], ["#00FF00"]])
        XCTAssertFalse(windowModel.rowPresentationModel(elementID: 3, context: rowTwo) === held, "row 2's holder outlived the row")
        // The same through the rows written as plain state.
        let again = windowModel.rowPresentationModel(elementID: 3, context: rowTwo)
        XCTAssertTrue(model.setElementState(windowUUID: windowUUID, viewID: 2, key: "content", value: [["#FF0000"], ["#0000FF"]]))
        model.setElementRows(windowUUID: windowUUID, viewID: 2, rows: [["#FF0000"], ["#0000FF"], ["#00FF00"]])
        XCTAssertFalse(windowModel.rowPresentationModel(elementID: 3, context: rowTwo) === again, "row 2's holder outlived the row set as state")
        // Rows cleared, then the container removed: their holders go too.
        let rowOne = TemplateContext(parentID: 2, rowIndex: 1, row: ["#0000FF"])
        let first = windowModel.rowPresentationModel(elementID: 3, context: rowOne)
        model.clearElementRows(windowUUID: windowUUID, viewID: 2)
        XCTAssertFalse(windowModel.rowPresentationModel(elementID: 3, context: rowOne) === first)
        let second = windowModel.rowPresentationModel(elementID: 3, context: rowOne)
        try model.removeElement(windowUUID: windowUUID, viewID: 2)
        XCTAssertFalse(windowModel.rowPresentationModel(elementID: 3, context: rowOne) === second)
    }

    func testAChartsAnnotationHoldersStayWhenTheHostSetsFewerRows() throws {
        // A Chart annotation's row index is into a ForEach's inline data, not into the host's rows.
        let model = ActionUIModel.shared
        _ = try model.loadDescription(from: Data(#"{"type": "Chart", "id": 10}"#.utf8), format: "json", windowUUID: windowUUID)
        let windowModel = try XCTUnwrap(model.windowModels[windowUUID])
        let inline = TemplateContext(parentID: 10, rowIndex: 3, row: ["Thu", "4"])
        let held = windowModel.rowPresentationModel(elementID: 7, context: inline)
        model.setElementRows(windowUUID: windowUUID, viewID: 10, rows: [])
        XCTAssertTrue(windowModel.rowPresentationModel(elementID: 7, context: inline) === held, "an annotation's holder went with the host's rows")
    }

    /// The visible popover windows (on macOS a SwiftUI popover is a window of its own).
    private func popoverWindows() -> [NSWindow] {
        NSApp.windows.filter { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
    }

    func testARowsPopoverOpensAndClosesWhenItsRowChanges() throws {
        let window = try showRows()
        defer { window.orderOut(nil) }
        let before = popoverWindows().count
        let windowModel = try XCTUnwrap(ActionUIModel.shared.windowModels[windowUUID])
        let holder = windowModel.rowPresentationModel(elementID: 3, context: TemplateContext(parentID: 2, rowIndex: 1, row: ["#0000FF"]))
        holder.states["popoverVisible"] = true
        spin(0.8)
        XCTAssertEqual(popoverWindows().count, before + 1, "row 1's popover did not open")
        ActionUIModel.shared.setElementRows(windowUUID: windowUUID, viewID: 2, rows: [["#FFFF00"], ["#0000FF"], ["#00FF00"]])
        spin(0.8)
        XCTAssertEqual(popoverWindows().count, before + 1, "row 1's popover closed when row 0 changed")
        ActionUIModel.shared.setElementRows(windowUUID: windowUUID, viewID: 2, rows: [["#FFFF00"], ["#00FFFF"], ["#00FF00"]])
        spin(1.0)
        XCTAssertEqual(popoverWindows().count, before, "row 1's popover stayed open for data the row no longer shows")
    }
}
#endif
