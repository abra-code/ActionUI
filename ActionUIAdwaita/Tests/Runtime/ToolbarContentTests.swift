// Tests/Runtime/ToolbarContentTests.swift
/*
 Tests for ToolbarContent: a toolbar view's content clips what it draws to the space between the
 bars, as macOS cuts a shadow at its title bar, and a view that leaves the toolbar view clips no
 more. (NavigationStack's pages: NavigationStackRendererTests.)
*/

import XCTest
import CAdwaita
@testable import ActionUI

@MainActor
final class ToolbarContentTests: XCTestCase {
    override func setUp() async throws {
        // No super.setUp(): XCTestCase's does nothing, and on Linux calling it from the main actor
        // sends the non-Sendable test case across actors, which Swift 6 refuses.
        try AdwaitaTestHost.initialize()
    }

    func testTheContentClipsWhileItIsTheContent() throws {
        let toolbar = OwnedObject(retaining: UnsafeMutableRawPointer(adw_toolbar_view_new()!))
        let view = OpaquePointer(toolbar.pointer)
        let first = OwnedObject(retaining: UnsafeMutableRawPointer(gtk_box_new(GTK_ORIENTATION_VERTICAL, 0)!))
        let second = OwnedObject(retaining: UnsafeMutableRawPointer(gtk_box_new(GTK_ORIENTATION_VERTICAL, 0)!))
        ToolbarContent.set(view, first.widget)
        XCTAssertEqual(adw_toolbar_view_get_content(view), first.widget)
        XCTAssertEqual(gtk_widget_get_overflow(first.widget), GTK_OVERFLOW_HIDDEN)
        ToolbarContent.set(view, first.widget)
        XCTAssertEqual(gtk_widget_get_overflow(first.widget), GTK_OVERFLOW_HIDDEN, "set again, still clipped")
        // Another view takes its place: the first, out of the toolbar view, draws all of itself again.
        ToolbarContent.set(view, second.widget)
        XCTAssertEqual(gtk_widget_get_overflow(first.widget), GTK_OVERFLOW_VISIBLE)
        XCTAssertEqual(gtk_widget_get_overflow(second.widget), GTK_OVERFLOW_HIDDEN)
        ToolbarContent.set(view, nil)
        XCTAssertNil(adw_toolbar_view_get_content(view))
        XCTAssertEqual(gtk_widget_get_overflow(second.widget), GTK_OVERFLOW_VISIBLE)
    }

    /// A window's content needs no clip of its own: it lies in a toast overlay (WindowAssembly),
    /// which libadwaita clips.
    func testAWindowsToastOverlayClipsAlready() throws {
        let overlay = OwnedObject(retaining: UnsafeMutableRawPointer(adw_toast_overlay_new()!))
        XCTAssertEqual(gtk_widget_get_overflow(overlay.widget), GTK_OVERFLOW_HIDDEN)
    }
}
