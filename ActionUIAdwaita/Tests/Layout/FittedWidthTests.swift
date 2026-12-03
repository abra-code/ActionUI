// Tests/Layout/FittedWidthTests.swift
/*
 Tests for a wrapping Text's width on GTK (FittedWidth), against SwiftUI on macOS 27: a Text that
 wraps is as wide as its longest line, not as the width it is offered, so its background and
 padding end there; it breaks its lines where it would at the whole offer; a Spacer beside it in
 an HStack takes what it leaves; a frame wider than it places it by the frame's alignment; in a
 List row it starts at the leading edge, as wide as its lines. A Text on one line keeps its
 natural width.
*/

import XCTest
import CAdwaita
@testable import ActionUI

@MainActor
final class FittedWidthTests: XCTestCase {
    private var windowUUID = ""
    private var windows: [AdwaitaWindow] = []
    private var gtkWindows: [UnsafeMutablePointer<GtkWindow>] = []

    /// Wraps at any width below about 400 pixels, its lines shorter than the width.
    private let long = "Uncharacteristically straightforward recommendations about incomprehensibilities"

    override func setUp() async throws {
        try AdwaitaTestHost.initialize()
        ActionUIRegistry.shared.loadBuiltIns()
        windowUUID = "fitted-width-\(name)"
    }

    override func tearDown() async throws {
        for window in gtkWindows {
            gtk_window_destroy(window)
        }
        gtkWindows = []
        windows = []
        AdwaitaTestHost.drainMainLoop()
        ActionUIModel.shared.windowModels[windowUUID] = nil
    }

    private func render(_ json: String) throws -> RenderNode {
        _ = try ActionUIModel.shared.loadDescription(from: Data(json.utf8), format: "json", windowUUID: windowUUID)
        let window = AdwaitaWindow(windowModel: try XCTUnwrap(ActionUIModel.shared.windowModels[windowUUID]))
        windows.append(window)
        return try XCTUnwrap(window.root)
    }

    /// [x, y, width, height] of `widget` in `ancestor`.
    private func frame(_ widget: WidgetPointer, in ancestor: WidgetPointer) -> [Int] {
        var bounds = graphene_rect_t()
        _ = gtk_widget_compute_bounds(widget, ancestor, &bounds)
        return [Int(bounds.origin.x), Int(bounds.origin.y), Int(bounds.size.width), Int(bounds.size.height)]
    }

    private func height(_ widget: WidgetPointer, forWidth width: Int32) -> Int {
        var minimum: Int32 = 0
        var natural: Int32 = 0
        gtk_widget_measure(widget, GTK_ORIENTATION_VERTICAL, width, &minimum, &natural, nil, nil)
        return Int(natural)
    }

    func testAWrappedTextsBackgroundEndsAtItsLongestLine() throws {
        // The frame places the stack, now as wide as the Text, at its leading edge (centered, as in
        // SwiftUI, without the alignment).
        let node = try render(#"""
            {"type": "VStack", "id": 1, "properties": {"alignment": "leading", "frame": {"width": 200, "height": 400, "alignment": "topLeading"}}, "children": [
              {"type": "Text", "id": 2, "properties": {"text": "\#(long)", "padding": 10, "background": "#3478F6"}}]}
            """#)
        gtk_widget_allocate(node.outerWidget, 200, 400, -1, nil)
        let text = try XCTUnwrap(node.childNodes[2])
        let box = frame(text.outerWidget, in: node.outerWidget)
        let label = frame(text.widget, in: node.outerWidget)
        XCTAssertLessThan(box[2], 200, "narrower than the stack")
        XCTAssertEqual(box[0], 0, "at the leading edge")
        XCTAssertEqual(label[2], box[2] - 20, "the padding around its lines")
        XCTAssertEqual(label[3], height(text.widget, forWidth: 180), "the same lines as at the whole width")
    }

    func testATextOnOneLineKeepsItsNaturalWidth() throws {
        let node = try render(#"""
            {"type": "VStack", "id": 1, "properties": {"frame": {"width": 200, "height": 400}}, "children": [
              {"type": "Text", "id": 2, "properties": {"text": "Short"}}]}
            """#)
        gtk_widget_allocate(node.outerWidget, 200, 400, -1, nil)
        let text = try XCTUnwrap(node.childNodes[2])
        XCTAssertEqual(frame(text.outerWidget, in: node.outerWidget)[2], Gtk.Widget(text.widget).measure(GTK_ORIENTATION_HORIZONTAL).natural)
        XCTAssertEqual(FittedWidth.width(text.widget, given: 150), 150, "a width it fits in is left as given")
    }

    func testASpacerTakesWhatAWrappedTextLeavesInAnHStack() throws {
        let node = try render(#"""
            {"type": "HStack", "id": 1, "properties": {"frame": {"width": 300, "height": 400}}, "children": [
              {"type": "Text", "id": 2, "properties": {"text": "\#(long)"}},
              {"type": "Spacer", "id": 3, "properties": {"minLength": 40}}]}
            """#)
        gtk_widget_allocate(node.outerWidget, 300, 400, -1, nil)
        let text = frame(try XCTUnwrap(node.childNodes[2]).outerWidget, in: node.outerWidget)
        let spacer = frame(try XCTUnwrap(node.childNodes[3]).outerWidget, in: node.outerWidget)
        XCTAssertEqual(text[0], 0, "at the leading edge, not centered")
        XCTAssertLessThan(text[2], 260, "as wide as its lines")
        XCTAssertEqual(spacer[0], text[2])
        XCTAssertEqual(spacer[0] + spacer[2], 300, "the Spacer takes the rest")
    }

    func testTwoWrappedTextsInAnHStackKeepTheWidthsTheyTakeOfTheOffer() throws {
        // Shared out of the narrower width the two take of 400, the first would be offered less
        // than it took and wrap into more lines: the stack keeps the widths it gives them at 400.
        let node = try render(#"""
            {"type": "VStack", "id": 1, "properties": {"alignment": "leading", "frame": {"width": 400, "height": 600, "alignment": "topLeading"}}, "children": [
              {"type": "HStack", "id": 2, "properties": {"spacing": 8}, "children": [
                {"type": "Text", "id": 3, "properties": {"text": "\#(long)"}},
                {"type": "Text", "id": 4, "properties": {"text": "Incomprehensibilities and"}}]}]}
            """#)
        gtk_widget_allocate(node.outerWidget, 400, 600, -1, nil)
        let stack = try XCTUnwrap(node.childNodes[2])
        let children = stackChildren(stack.widget)
        let atOffer = StackLayout.childWidths(stack.widget, children, width: 400)
        XCTAssertEqual(children.map { Int(gtk_widget_get_width($0)) }, atOffer)
        for (child, width) in zip(children, atOffer) {
            XCTAssertEqual(Int(gtk_widget_get_height(child)), height(child, forWidth: Int32(width)), "the lines it has at the offer")
        }
    }

    func testAFrameWiderThanAWrappedTextPlacesItByItsAlignment() throws {
        let node = try render(#"""
            {"type": "VStack", "id": 1, "properties": {"frame": {"width": 200, "height": 400}}, "children": [
              {"type": "Text", "id": 2, "properties": {"text": "\#(long)", "frame": {"maxWidth": "infinity", "alignment": "trailing"}}}]}
            """#)
        gtk_widget_allocate(node.outerWidget, 200, 400, -1, nil)
        let text = try XCTUnwrap(node.childNodes[2])
        XCTAssertEqual(frame(text.outerWidget, in: node.outerWidget)[2], 200, "the frame takes the whole width")
        let label = frame(text.widget, in: node.outerWidget)
        XCTAssertLessThan(label[2], 200)
        XCTAssertEqual(label[0] + label[2], 200, "its lines at the frame's trailing edge")
    }

    func testAWrappedTextInAListRowIsAsWideAsItsLines() throws {
        let node = try render(#"""
            {"type": "List", "id": 1, "children": [
              {"type": "Text", "id": 2, "properties": {"text": "\#(long)", "background": "#3478F6"}},
              {"type": "Text", "id": 3, "properties": {"text": "Cherry"}}]}
            """#)
        let gtkWindow: UnsafeMutablePointer<GtkWindow> = typed(adw_window_new()!)
        gtkWindows.append(gtkWindow)
        gtk_window_set_default_size(gtkWindow, 240, 400)
        adw_window_set_content(typed(gtkWindow), try XCTUnwrap(windows.last).contentWidget)
        gtk_window_present(gtkWindow)
        _ = AdwaitaTestHost.runMainLoop(until: { false }, timeoutMilliseconds: 300)
        AdwaitaTestHost.drainMainLoop()
        let wrapped = try XCTUnwrap(node.childNodes[2])
        let short = try XCTUnwrap(node.childNodes[3])
        let row = try XCTUnwrap(gtk_widget_get_parent(wrapped.outerWidget))
        let box = frame(wrapped.outerWidget, in: row)
        XCTAssertEqual(box[0], 0, "at the row's leading edge")
        XCTAssertLessThan(box[2], Int(gtk_widget_get_width(row)), "narrower than the row")
        XCTAssertEqual(frame(wrapped.widget, in: node.outerWidget)[0], frame(short.widget, in: node.outerWidget)[0],
                       "its lines start where a one-line row's text does")
    }
}
