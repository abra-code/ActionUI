// Tests/Layout/AccessibleValueTests.swift
/*
 Tests for the values assistive technologies read after an element's name (the renderers'
 accessibleValue, which ModifierBox writes as the accessible description, before the hint): a
 menu Picker's shown item, a compact DatePicker's shown date and a Stepper's value when its label
 does not show it. GTK names the button inside a dropdown or a menu button after its parent, so
 without these Orca read "Color combo box Color" and "Date toggle button" (Orca 48, measured), and a
 Stepper's group only its label. The description written is read from the box's accessibility
 state: GTK has no getter for an accessible property's value outside its variadic test calls.
*/

import XCTest
import CAdwaita
@testable import ActionUI

@MainActor
final class AccessibleValueTests: XCTestCase {
    private var windowUUID = ""
    private var windows: [AdwaitaWindow] = []

    override func setUp() async throws {
        // No super.setUp(): XCTestCase's does nothing, and on Linux calling it from the main actor
        // sends the non-Sendable test case across actors, which Swift 6 refuses.
        try AdwaitaTestHost.initialize()
        ActionUIRegistry.shared.loadBuiltIns()
        windowUUID = "accessible-value-\(name)"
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

    /// The accessible description the box last wrote for the element.
    private func description(_ node: RenderNode) -> String? {
        attached(on: node.widget, key: accessibilityStateKey)?.hint
    }

    func testAMenuPickersDescriptionIsTheItemItShows() throws {
        let node = try render(#"{"type": "Picker", "id": 1, "properties": {"title": "Color", "options": ["Red", "Green", "Blue"]}}"#)
        XCTAssertEqual(description(node), "Red", "no value: the first item, as the dropdown shows")
        // Plain string options are tagged by their place, from 1.
        ActionUIModel.shared.setElementValue(windowUUID: windowUUID, viewID: 1, value: "3")
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(description(node), "Blue")
        // A value no item has leaves the dropdown on the item it showed, which it still reads.
        ActionUIModel.shared.setElementValue(windowUUID: windowUUID, viewID: 1, value: "2")
        AdwaitaTestHost.drainMainLoop()
        ActionUIModel.shared.setElementValue(windowUUID: windowUUID, viewID: 1, value: "Blue")
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(description(node), "Green")
        // The user's pick.
        gtk_drop_down_set_selected(OpaquePointer(Picker.accessibleWidget(node.widget)), 0)
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(description(node), "Red")
    }

    func testTheValueComesBeforeTheHint() throws {
        let node = try render(#"{"type": "Picker", "id": 1, "properties": {"title": "Color", "options": ["Red", "Green"], "accessibilityHint": "The paint"}}"#)
        XCTAssertEqual(description(node), "Red. The paint")
    }

    func testASegmentedPickerHasNoValueDescription() throws {
        let node = try render(#"{"type": "Picker", "id": 1, "properties": {"title": "Color", "options": ["Red", "Green"], "pickerStyle": "segmented"}}"#)
        XCTAssertNil(description(node), "each segment is its own control")
    }

    func testAStepperWithoutAFormatReadsItsValue() throws {
        let node = try render(#"{"type": "Stepper", "id": 1, "properties": {"label": "Count", "value": 3, "range": {"min": 0, "max": 10}}}"#)
        XCTAssertEqual(description(node), "3")
        // A press of the plus button.
        let plus = try XCTUnwrap(gtk_widget_get_last_child(try XCTUnwrap(gtk_widget_get_last_child(node.widget))))
        AdwaitaTestHost.emit("clicked", on: plus)
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(description(node), "4")
        // Fractional steps add up to 0.30000000000000004, read as 0.3; large values in full.
        ActionUIModel.shared.setElementValue(windowUUID: windowUUID, viewID: 1, value: 0.1 + 0.2)
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(description(node), "0\(NumberPrintf.systemDecimalSeparator)3")
        ActionUIModel.shared.setElementValue(windowUUID: windowUUID, viewID: 1, value: 1234567.0)
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(description(node), "1234567")
        ActionUIModel.shared.setElementValue(windowUUID: windowUUID, viewID: 1, value: Double.nan)
        AdwaitaTestHost.drainMainLoop()
        XCTAssertNil(description(node), "no number to read")
        let formatted = try render(#"{"type": "Stepper", "id": 2, "properties": {"labelFormat": "Count: %.0f", "value": 3}}"#)
        XCTAssertNil(description(formatted), "the label shows the value")
    }

    func testACompactDatePickerReadsItsDateAndAGraphicalOneDoesNot() throws {
        let node = try render(#"{"type": "DatePicker", "id": 1, "properties": {"title": "Date"}}"#)
        let shown = try XCTUnwrap(DatePicker.accessibleValue(node))
        XCTAssertFalse(shown.isEmpty)
        XCTAssertEqual(description(node), shown)
        // The user's pick in the popover's calendar. GtkCalendar reports a pick only when the day number changes, so
        // the day picked is never the day number of today, which the calendar shows first.
        let calendar = try XCTUnwrap(attached(on: node.widget, key: datePickerPartsKey)?.calendar)
        let now = g_date_time_new_now_local()
        let today = g_date_time_get_day_of_month(now)
        g_date_time_unref(now)
        let day = g_date_time_new_local(2024, 7, today == 16 ? 17 : 16, 0, 0, 0)
        gtk_calendar_select_day(OpaquePointer(calendar), day)
        g_date_time_unref(day)
        AdwaitaTestHost.drainMainLoop()
        let picked = try XCTUnwrap(DatePicker.accessibleValue(node))
        XCTAssertNotEqual(picked, shown)
        XCTAssertEqual(description(node), picked)
        let graphical = try render(#"{"type": "DatePicker", "id": 2, "properties": {"title": "Date", "displayStyle": "graphical"}}"#)
        XCTAssertNil(description(graphical), "the calendar carries its own day")
    }
}
