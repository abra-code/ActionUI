// ActionUITests/Common/ActionUIWindowSizeTests.swift
// The size a macOS window opens at for ActionUI content (ActionUIWindowSize), which the AppKit host and
// the SwiftUI App shell share.

#if os(macOS)
import XCTest
import AppKit
import SwiftUI
@testable import ActionUI

@MainActor
final class ActionUIWindowSizeTests: XCTestCase {
    func testAFrameIdealSizeIsTheOpeningSize() {
        let view = AnyView(Color.blue.frame(minWidth: 320, idealWidth: 420, minHeight: 420, idealHeight: 560))
        XCTAssertEqual(ActionUIWindowSize.openingSize(of: view), NSSize(width: 420, height: 560))
    }

    func testWideContentOpensAtTheOpeningWidthWithItsHeightThere() {
        let line = String(repeating: "A long line that wraps at the opening width. ", count: 60)
        let size = ActionUIWindowSize.openingSize(of: AnyView(Text(line)))
        XCTAssertEqual(size.width, ActionUIWindowSize.openingWidth)
        XCTAssertGreaterThan(size.height, 40, "the text wraps onto several lines")
    }

    func testTheWindowGetsTheLayoutSizeBelowItsTitlebar() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: AnyView(Color.blue))
        ActionUIWindowSize.setOpeningSize(NSSize(width: 420, height: 560), of: window)
        XCTAssertEqual(window.contentLayoutRect.size, NSSize(width: 420, height: 560))
        XCTAssertGreaterThan(window.frame.height, 560, "the titlebar is added above the layout")
    }
}
#endif
