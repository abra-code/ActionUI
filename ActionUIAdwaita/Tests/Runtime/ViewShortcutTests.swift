// Tests/Runtime/ViewShortcutTests.swift
/*
 Tests for keyboardShortcut on a view (ViewShortcut): a managed-scope shortcut controller on the
 element's widget with the accelerator the menu commands use (command as Ctrl, an empty list the
 bare key); its action activates the widget, so a Button fires its action; a changed shortcut
 replaces the controller and a removed one takes it away; a bare-Return button is the window's
 default widget, so Return in a text field presses it; a bare arrow or space comes before GTK's own
 use of it, unless the focused control uses the key.
*/

import XCTest
import CAdwaita
@testable import ActionUI

@MainActor
final class ViewShortcutTests: XCTestCase {
    private var windowUUID = ""
    private var renderTree: AdwaitaWindow?
    private var gtkWindow: UnsafeMutablePointer<GtkWindow>?
    private var fired: [String] = []

    override func setUp() async throws {
        // No super.setUp(): XCTestCase's does nothing, and on Linux calling it from the main actor
        // sends the non-Sendable test case across actors, which Swift 6 refuses.
        try AdwaitaTestHost.initialize()
        ActionUIRegistry.shared.loadBuiltIns()
        windowUUID = "view-shortcut-\(name)"
        fired = []
        ActionUIModel.shared.registerActionHandler(for: "test.save") { [weak self] actionID, _, _, _, _ in
            MainActor.assumeIsolated { self?.fired.append(actionID) }
        }
    }

    override func tearDown() async throws {
        renderTree?.detach()
        renderTree = nil
        if let gtkWindow {
            gtk_window_destroy(gtkWindow)
        }
        gtkWindow = nil
        AdwaitaTestHost.drainMainLoop()
        ActionUIModel.shared.windowModels[windowUUID] = nil
        ActionUIModel.shared.unregisterActionHandler(for: "test.save")
    }

    /// `json` in a window on screen (a button activates only once realized).
    private func present(_ json: String) throws -> RenderNode {
        _ = try ActionUIModel.shared.loadDescription(from: Data(json.utf8), format: "json", windowUUID: windowUUID)
        let tree = AdwaitaWindow(windowModel: try XCTUnwrap(ActionUIModel.shared.windowModels[windowUUID]))
        renderTree = tree
        let window: UnsafeMutablePointer<GtkWindow> = typed(adw_window_new()!)
        gtkWindow = window
        adw_window_set_content(typed(window), tree.contentWidget)
        gtk_window_present(window)
        AdwaitaTestHost.drainMainLoop()
        return try XCTUnwrap(tree.root)
    }

    private let button = #"""
        {"type": "Button", "id": 1, "properties": {"title": "Save", "actionID": "test.save", "keyboardShortcut": {"key": "s"}}}
        """#

    func testAButtonsShortcutIsAManagedControllerThatFiresItsAction() throws {
        let node = try present(button)
        let installed = try XCTUnwrap(attached(on: UnsafeMutableRawPointer(node.widget), key: ViewShortcut.installedKey))
        XCTAssertEqual(installed.accelerator, "<Control>s", "no modifiers given: command, Ctrl on Linux")
        XCTAssertEqual(gtk_shortcut_controller_get_scope(installed.controller), GTK_SHORTCUT_SCOPE_MANAGED)
        let shortcuts = installed.controller
        XCTAssertEqual(g_list_model_get_n_items(shortcuts), 1)
        let shortcut = try XCTUnwrap(g_list_model_get_item(shortcuts, 0))
        defer { g_object_unref(shortcut) }
        let action = try XCTUnwrap(gtk_shortcut_get_action(OpaquePointer(shortcut)))
        // What the key does: the widget activated, the button pressed and clicked.
        XCTAssertNotEqual(gtk_shortcut_action_activate(action, GtkShortcutActionFlags(0), node.widget, nil), 0)
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { fired == ["test.save"] }), "fired: \(fired)")
    }

    func testAChangedShortcutReplacesTheControllerAndARemovedOneGoes() throws {
        let node = try present(button)
        let first = try XCTUnwrap(attached(on: UnsafeMutableRawPointer(node.widget), key: ViewShortcut.installedKey))
        ActionUIModel.shared.setElementProperty(windowUUID: windowUUID, viewID: 1, propertyName: "keyboardShortcut",
                                                value: ["key": "return", "modifiers": [String]()] as [String: Any])
        AdwaitaTestHost.drainMainLoop()
        let second = try XCTUnwrap(attached(on: UnsafeMutableRawPointer(node.widget), key: ViewShortcut.installedKey))
        XCTAssertEqual(second.accelerator, "Return", "an empty list: the bare key")
        XCTAssertFalse(first === second)
        ActionUIModel.shared.setElementProperty(windowUUID: windowUUID, viewID: 1, propertyName: "keyboardShortcut", value: "none")
        AdwaitaTestHost.drainMainLoop()
        XCTAssertNil(attached(on: UnsafeMutableRawPointer(node.widget), key: ViewShortcut.installedKey))
    }

    func testASwitchTogglesShortcutIsOnTheSwitchWhichItToggles() throws {
        let node = try present(#"""
            {"type": "Toggle", "id": 1, "properties": {"title": "Wi-Fi", "style": "switch", "keyboardShortcut": {"key": "t"}}}
            """#)
        // The element's widget is the box holding the title and the switch; the box has nothing to
        // activate.
        let control = Toggle.accessibleWidget(node.widget)
        XCTAssertNil(attached(on: UnsafeMutableRawPointer(node.widget), key: ViewShortcut.installedKey))
        let installed = try XCTUnwrap(attached(on: UnsafeMutableRawPointer(control), key: ViewShortcut.installedKey))
        let shortcut = try XCTUnwrap(g_list_model_get_item(installed.controller, 0))
        defer { g_object_unref(shortcut) }
        let action = try XCTUnwrap(gtk_shortcut_get_action(OpaquePointer(shortcut)))
        XCTAssertNotEqual(gtk_shortcut_action_activate(action, GtkShortcutActionFlags(0), control, nil), 0)
        // With animations on, an activated GtkSwitch changes state only when its 100 ms toggle
        // animation ends, on the frame clock: wait for the value rather than drain the loop once.
        let value = { ActionUIModel.shared.windowModels[self.windowUUID]?.viewModels[1]?.value as? Bool }
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { value() == true }), "value: \(String(describing: value()))")
    }

    func testAReturnButtonIsTheWindowsDefaultSoReturnInATextFieldPressesIt() throws {
        let root = try present(#"""
            {"type": "VStack", "id": 1, "children": [
              {"type": "TextField", "id": 2, "properties": {"placeholder": "Name"}},
              {"type": "Button", "id": 3, "properties": {"title": "OK", "actionID": "test.save", "keyboardShortcut": {"key": "return", "modifiers": []}}}]}
            """#)
        let button = try XCTUnwrap(root.childNodes[3])
        let window = try XCTUnwrap(gtkWindow)
        XCTAssertTrue(gtk_window_get_default_widget(window) == button.widget, "the default button")
        // Return in the field: it leaves Return to the window, whose default widget is pressed.
        let field = try XCTUnwrap(root.childNodes[2])
        let entry = try XCTUnwrap(Self.descendant(of: field.widget, type: gtk_text_get_type()))
        // What Return in the field emits.
        AdwaitaTestHost.emit("activate", on: UnsafeMutableRawPointer(entry))
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { fired == ["test.save"] }), "fired: \(fired)")
        ActionUIModel.shared.setElementProperty(windowUUID: windowUUID, viewID: 3, propertyName: "keyboardShortcut", value: "none")
        AdwaitaTestHost.drainMainLoop()
        XCTAssertNil(gtk_window_get_default_widget(window), "no longer the default without the shortcut")
    }

    /// `widget` or its first descendant of `type`, depth first.
    private static func descendant(of widget: WidgetPointer, type: GType) -> WidgetPointer? {
        if Gtk.Widget(widget).isA(type) { return widget }
        for child in Array(Gtk.Widget(widget).children) {
            if let found = descendant(of: child.pointer, type: type) { return found }
        }
        return nil
    }

    /// GTK moves the focus with a bare arrow, and a focused button takes the space, before the bubble
    /// phase reaches the window's shortcuts (seen with real keys), so these are in the capture phase.
    func testABareArrowOrSpaceLeavesTheKeyToAControlThatUsesIt() throws {
        let root = try present(#"""
            {"type": "VStack", "id": 1, "children": [
              {"type": "TextField", "id": 2, "properties": {"placeholder": "Name"}},
              {"type": "Slider", "id": 3, "properties": {"range": {"min": 0, "max": 10}}},
              {"type": "Button", "id": 4, "properties": {"title": "Other"}},
              {"type": "Button", "id": 5, "properties": {"title": "Next", "actionID": "test.save", "keyboardShortcut": {"key": "rightArrow", "modifiers": []}}},
              {"type": "Button", "id": 6, "properties": {"title": "Play", "actionID": "test.save", "keyboardShortcut": {"key": "space", "modifiers": []}}},
              {"type": "Button", "id": 7, "properties": {"title": "Save", "actionID": "test.save", "keyboardShortcut": {"key": "s", "modifiers": []}}}]}
            """#)
        let window = try XCTUnwrap(gtkWindow)
        func widget(_ id: Int) throws -> WidgetPointer { try XCTUnwrap(root.childNodes[id]).widget }
        func controller(_ id: Int) throws -> OpaquePointer {
            try XCTUnwrap(attached(on: UnsafeMutableRawPointer(try widget(id)), key: ViewShortcut.installedKey)).controller
        }
        /// Whether the shortcut of view `id` takes its key.
        func takesKey(_ id: Int) throws -> Bool {
            let shortcut = try XCTUnwrap(g_list_model_get_item(try controller(id), 0))
            defer { g_object_unref(shortcut) }
            let action = try XCTUnwrap(gtk_shortcut_get_action(OpaquePointer(shortcut)))
            return gtk_shortcut_action_activate(action, GtkShortcutActionFlags(0), try widget(id), nil) != 0
        }
        XCTAssertEqual(gtk_event_controller_get_propagation_phase(try controller(5)), GTK_PHASE_CAPTURE)
        XCTAssertEqual(gtk_event_controller_get_propagation_phase(try controller(6)), GTK_PHASE_CAPTURE)
        XCTAssertEqual(gtk_event_controller_get_propagation_phase(try controller(7)), GTK_PHASE_BUBBLE, "a letter: typed first")

        gtk_window_set_focus(window, nil)
        XCTAssertTrue(try takesKey(5), "nothing focused")
        XCTAssertTrue(try takesKey(6), "nothing focused")
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { fired.count == 2 }), "fired: \(fired)")

        gtk_window_set_focus(window, try XCTUnwrap(Self.descendant(of: try widget(2), type: gtk_text_get_type())))
        XCTAssertFalse(try takesKey(5), "a text field moves its cursor")
        XCTAssertFalse(try takesKey(6), "a text field types the space")
        gtk_window_set_focus(window, try XCTUnwrap(Self.descendant(of: try widget(3), type: gtk_scale_get_type())))
        XCTAssertFalse(try takesKey(5), "a slider moves")

        gtk_window_set_focus(window, try widget(4))
        gtk_window_set_focus_visible(window, 0)
        XCTAssertTrue(try takesKey(5), "a button uses no arrow")
        XCTAssertTrue(try takesKey(6), "a button clicked with the mouse")
        // GTK takes a second press during a button's press animation as the same one.
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { fired.count == 4 }), "fired: \(fired)")
        gtk_window_set_focus_visible(window, 1)
        XCTAssertTrue(try takesKey(5), "a button uses no arrow")
        XCTAssertFalse(try takesKey(6), "a button reached with the keyboard is pressed by the space")
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { fired.count == 5 }), "fired: \(fired)")
    }

    /// A focused check box or switch uses no arrow and takes the space only from the keyboard, as a
    /// button; a radio button in a group keeps the arrows, which move to the next one.
    func testACheckBoxOrSwitchLeavesTheArrowsToTheShortcut() throws {
        let root = try present(#"""
            {"type": "VStack", "id": 1, "children": [
              {"type": "Toggle", "id": 2, "properties": {"title": "Loop"}},
              {"type": "Toggle", "id": 3, "properties": {"title": "Shuffle", "style": "switch"}},
              {"type": "Picker", "id": 4, "properties": {"title": "Size", "options": ["S", "M", "L"], "pickerStyle": "radioGroup"}},
              {"type": "Button", "id": 5, "properties": {"title": "Next", "actionID": "test.save", "keyboardShortcut": {"key": "rightArrow", "modifiers": []}}},
              {"type": "Button", "id": 6, "properties": {"title": "Play", "actionID": "test.save", "keyboardShortcut": {"key": "space", "modifiers": []}}}]}
            """#)
        let window = try XCTUnwrap(gtkWindow)
        func widget(_ id: Int) throws -> WidgetPointer { try XCTUnwrap(root.childNodes[id]).widget }
        func usesKey(space: Bool, focus: WidgetPointer) -> Bool {
            gtk_window_set_focus(window, focus)
            return ViewShortcut.focusUsesKey(isSpace: space, shortcutOn: (try? widget(space ? 6 : 5)) ?? focus)
        }
        let check = try XCTUnwrap(Self.descendant(of: try widget(2), type: gtk_check_button_get_type()))
        let toggle = try XCTUnwrap(Self.descendant(of: try widget(3), type: gtk_switch_get_type()))
        let radio = try XCTUnwrap(Self.descendant(of: try widget(4), type: gtk_check_button_get_type()))
        gtk_window_set_focus_visible(window, 0)
        for (name, focus) in [("check box", check), ("switch", toggle)] {
            XCTAssertFalse(usesKey(space: false, focus: focus), "\(name): no arrow")
            XCTAssertFalse(usesKey(space: true, focus: focus), "\(name): clicked with the mouse")
        }
        XCTAssertTrue(usesKey(space: false, focus: radio), "a radio button moves with the arrows")
        gtk_window_set_focus_visible(window, 1)
        XCTAssertTrue(usesKey(space: true, focus: check), "a check box reached with the keyboard is toggled by the space")
    }

    /// The arrows move a list's rows also while a button in a row has the focus.
    func testAButtonInAListRowLeavesTheArrowsToTheList() throws {
        let root = try present(#"""
            {"type": "VStack", "id": 1, "children": [
              {"type": "List", "id": 2, "properties": {"frame": {"height": 200}}, "children": [
                {"type": "Button", "id": 3, "properties": {"title": "In the row", "actionID": "test.save"}}]},
              {"type": "Button", "id": 4, "properties": {"title": "Next", "actionID": "test.save", "keyboardShortcut": {"key": "downArrow", "modifiers": []}}}]}
            """#)
        let window = try XCTUnwrap(gtkWindow)
        let next = try XCTUnwrap(root.childNodes[4]).widget!
        let list = try XCTUnwrap(root.childNodes[2]).widget!
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { Self.descendant(of: list, type: gtk_button_get_type()) != nil }), "no row made")
        gtk_window_set_focus(window, try XCTUnwrap(Self.descendant(of: list, type: gtk_button_get_type())))
        gtk_window_set_focus_visible(window, 0)
        XCTAssertTrue(ViewShortcut.focusUsesKey(isSpace: false, shortcutOn: next), "the arrows are the list's")
        XCTAssertFalse(ViewShortcut.focusUsesKey(isSpace: true, shortcutOn: next), "clicked with the mouse")
    }

    func testCoreShortcutsMapLikeMenuShortcuts() {
        XCTAssertEqual(AppCommands.accelerator(key: "s", modifiers: [.command, .shift]), "<Control><Shift>s")
        XCTAssertEqual(AppCommands.accelerator(key: "escape", modifiers: []), "Escape")
        XCTAssertEqual(AppCommands.accelerator(key: "clear", modifiers: [.option]), "<Alt>Clear")
        XCTAssertEqual(AppCommands.accelerator(key: "k", modifiers: [.capslock]), "<Control>k", "Caps Lock alone: not the bare key")
    }
}
