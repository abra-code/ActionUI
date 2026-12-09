// Tests/Runtime/NodePresentationsTests.swift
/*
 Tests for NodePresentations, the sheet, full-screen cover and popover an element declares, in a
 window on screen: a Button's click shows its sheet, closing it sets the state false and fires
 sheetOnDismissActionID once, and a state the host sets false closes it and fires the action too; a
 full-screen cover is a dialog as well; a Button's popover sits on the side its arrow edge names,
 its clicks show and hide it and popoverActionID fires as it shows; a click on a Text toggles its
 popover; the user's close sets the state false; a node that leaves the tree takes its
 presentations down without an action, and a removed element's open popover is released with
 its node; the host's close of a window showing a sheet closes the window. In a template row: the
 sheet shows the row's data and its actions name the container and the row; a write by the row's
 own Toggle (in the sheet or popover) keeps it open, shown again with the new data; new data from
 the host, or the row going, closes it and fires the dismiss action, also when the host answers
 the row's Toggle with other data; a removed container takes its rows' sheets down without an
 action; the host's close of the window takes a row's sheet down, and shows it again when the
 window stays.
*/

import XCTest
import CAdwaita
@testable import ActionUI
@testable import ActionUIAdwaitaApplication

@MainActor
final class NodePresentationsTests: XCTestCase {
    private var windowUUID = ""
    private var gtkWindow: UnsafeMutablePointer<GtkWindow>?
    private var renderTree: AdwaitaWindow?
    private var fired: [String] = []
    /// Each fired action's id, viewID and viewPartID.
    private var targets: [String] = []
    private var actionIDs: [String] = []

    override func setUp() async throws {
        // No super.setUp(): XCTestCase's does nothing, and on Linux calling it from the main actor
        // sends the non-Sendable test case across actors, which Swift 6 refuses.
        try AdwaitaTestHost.initialize()
        ActionUIRegistry.shared.loadBuiltIns()
        windowUUID = "node-presentations-\(name)"
        fired = []
        targets = []
    }

    override func tearDown() async throws {
        renderTree?.detach()
        renderTree = nil
        if let gtkWindow {
            gtk_window_destroy(gtkWindow)
        }
        gtkWindow = nil
        for actionID in actionIDs {
            ActionUIModel.shared.unregisterActionHandler(for: actionID)
        }
        actionIDs = []
        AdwaitaTestHost.drainMainLoop()
        ActionUIModel.shared.windowModels[windowUUID] = nil
    }

    /// `json` in a window on screen; `origin`: where it came from (nil: the host's).
    private func present(_ json: String, origin: JSONContentOrigin? = nil) throws -> RenderNode {
        _ = try ActionUIModel.shared.loadDescription(from: Data(json.utf8), format: "json", windowUUID: windowUUID, origin: origin)
        let tree = AdwaitaWindow(windowModel: try XCTUnwrap(ActionUIModel.shared.windowModels[windowUUID]))
        renderTree = tree
        let window: UnsafeMutablePointer<GtkWindow> = typed(adw_window_new()!)
        gtkWindow = window
        adw_window_set_content(typed(window), tree.contentWidget)
        gtk_window_set_default_size(window, 480, 360)
        gtk_window_present(window)
        AdwaitaTestHost.drainMainLoop()
        return try XCTUnwrap(tree.root)
    }

    private func record(_ actionID: String) {
        actionIDs.append(actionID)
        ActionUIModel.shared.registerActionHandler(for: actionID) { [weak self] id, _, viewID, viewPartID, _ in
            MainActor.assumeIsolated {
                self?.fired.append(id)
                self?.targets.append("\(id) \(viewID)/\(viewPartID)")
            }
        }
    }

    private func state(_ viewID: Int, _ key: String) -> Bool? {
        ActionUIModel.shared.getElementState(windowUUID: windowUUID, viewID: viewID, key: key) as? Bool
    }

    private func wait(_ condition: () -> Bool) -> Bool {
        AdwaitaTestHost.runMainLoop(until: condition, timeoutMilliseconds: 3000)
    }

    /// Emits a GtkGestureClick's "released" (one press at 1, 1), as the user's click would.
    private func release(_ gesture: UnsafeMutableRawPointer) {
        let type = gesture.assumingMemoryBound(to: GTypeInstance.self).pointee.g_class.pointee.g_type
        let id = g_signal_lookup("released", type)
        precondition(id != 0)
        var values = [GValue(), GValue(), GValue(), GValue()]
        g_value_init(&values[0], type)
        g_value_set_object(&values[0], gesture)
        g_value_init(&values[1], GType(6 << 2))  // G_TYPE_INT
        g_value_set_int(&values[1], 1)
        g_value_init(&values[2], GType(15 << 2))  // G_TYPE_DOUBLE
        g_value_set_double(&values[2], 1)
        g_value_init(&values[3], GType(15 << 2))
        g_value_set_double(&values[3], 1)
        g_signal_emitv(&values, id, 0, nil)
        for index in values.indices {
            g_value_unset(&values[index])
        }
    }

    /// The first GtkGestureClick on `widget`.
    private func clickGesture(on widget: WidgetPointer) -> UnsafeMutableRawPointer? {
        let controllers = gtk_widget_observe_controllers(widget)!
        defer { g_object_unref(UnsafeMutableRawPointer(controllers)) }
        for index in 0..<g_list_model_get_n_items(controllers) {
            guard let item = g_list_model_get_item(controllers, index) else { continue }
            g_object_unref(item)
            if g_type_check_instance_is_a(item.assumingMemoryBound(to: GTypeInstance.self), gtk_gesture_click_get_type()) != 0 {
                return item
            }
        }
        return nil
    }

    // MARK: Sheets

    private static let sheetJSON = #"""
        {"type": "VStack", "id": 1, "children": [
            {"type": "Button", "id": 2, "properties": {"title": "Show", "sheetOnDismissActionID": "test.dismissed"},
             "sheet": {"type": "Text", "id": 20, "properties": {"text": "In the sheet"}}},
            {"type": "Button", "id": 3, "properties": {"title": "Cover", "fullScreenCoverOnDismissActionID": "test.cover"},
             "fullScreenCover": {"type": "Text", "id": 30, "properties": {"text": "In the cover"}}}
        ]}
        """#

    func testALessTrustedButtonsSheetIsNotShown() throws {
        let remote = JSONContentOrigin(source: .remote(URL(string: "https://example.com/v.json")!), trust: .lessTrusted, parentID: nil)
        let root = try present(Self.sheetJSON, origin: remote)
        let button = try XCTUnwrap(root.childNodes[2])
        let presentations = try XCTUnwrap(button.presentations)
        AdwaitaTestHost.emit("clicked", on: button.widget)
        XCTAssertNotEqual(state(2, "sheetVisible"), true, "a refused tap changes no state (Core's Button.userTapped)")
        XCTAssertFalse(wait { presentations.root(.sheet) != nil }, "nothing is shown over the window")
    }

    func testAButtonsClickShowsItsSheetAndClosingItFiresTheDismissActionOnce() throws {
        let root = try present(Self.sheetJSON)
        record("test.dismissed")
        let button = try XCTUnwrap(root.childNodes[2])
        let presentations = try XCTUnwrap(button.presentations)
        AdwaitaTestHost.emit("clicked", on: button.widget)
        XCTAssertEqual(state(2, "sheetVisible"), true)
        XCTAssertTrue(wait { presentations.root(.sheet) != nil })
        let text = try XCTUnwrap(presentations.root(.sheet)?.widget)
        XCTAssertEqual(swiftString(gtk_label_get_text(opaque(text))), "In the sheet")
        XCTAssertTrue(wait { gtk_widget_get_mapped(text) != 0 }, "shown over the window")
        XCTAssertEqual(gtk_widget_get_overflow(try XCTUnwrap(presentations.root(.sheet)?.outerWidget)), GTK_OVERFLOW_HIDDEN,
                       "clipped below the dialog's header bar (ToolbarContent)")

        let dialog: UnsafeMutablePointer<AdwDialog> = typed(try XCTUnwrap(presentations.widget(.sheet)))
        XCTAssertNotEqual(adw_dialog_close(dialog), 0, "as the dialog's close button does")
        XCTAssertTrue(wait { presentations.root(.sheet) == nil })
        XCTAssertEqual(state(2, "sheetVisible"), false)
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(fired, ["test.dismissed"])
    }

    func testAStateTheHostSetsFalseClosesTheSheetAndFiresTheDismissAction() throws {
        let root = try present(Self.sheetJSON)
        record("test.dismissed")
        let presentations = try XCTUnwrap(root.childNodes[2]?.presentations)
        XCTAssertTrue(ActionUIModel.shared.setElementState(windowUUID: windowUUID, viewID: 2, key: "sheetVisible", value: true))
        XCTAssertTrue(wait { presentations.root(.sheet) != nil }, "the host can show it too")
        let dialog = try XCTUnwrap(presentations.widget(.sheet))
        // Held, so it can be asked about once the node lets it go.
        g_object_ref(dialog)
        defer { g_object_unref(dialog) }
        XCTAssertTrue(ActionUIModel.shared.setElementState(windowUUID: windowUUID, viewID: 2, key: "sheetVisible", value: false))
        XCTAssertTrue(wait { presentations.root(.sheet) == nil && gtk_widget_get_parent(dialog) == nil })
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(fired, ["test.dismissed"], "any dismissal fires it, once")
    }

    func testAFullScreenCoverIsADialogToo() throws {
        let root = try present(Self.sheetJSON)
        record("test.cover")
        let button = try XCTUnwrap(root.childNodes[3])
        let presentations = try XCTUnwrap(button.presentations)
        AdwaitaTestHost.emit("clicked", on: button.widget)
        XCTAssertTrue(wait { presentations.root(.fullScreenCover) != nil })
        let widget = try XCTUnwrap(presentations.widget(.fullScreenCover))
        XCTAssertTrue(Gtk.Widget(widget).isA(adw_dialog_get_type()))
        XCTAssertNotEqual(adw_dialog_close(typed(widget)), 0)
        XCTAssertTrue(wait { presentations.root(.fullScreenCover) == nil })
        XCTAssertEqual(state(3, "fullScreenCoverVisible"), false)
        XCTAssertEqual(fired, ["test.cover"])
    }

    // MARK: Popovers

    private static let popoverJSON = #"""
        {"type": "VStack", "id": 1, "children": [
            {"type": "Button", "id": 2, "properties": {"title": "Pop", "popoverArrowEdge": "bottom", "popoverActionID": "test.shown"},
             "popover": {"type": "Text", "id": 20, "properties": {"text": "In the popover"}}},
            {"type": "Text", "id": 3, "properties": {"text": "Tap me", "popoverArrowEdge": "trailing"},
             "popover": {"type": "Text", "id": 30, "properties": {"text": "Text's popover"}}}
        ]}
        """#

    func testAButtonsPopoverSitsWhereItsArrowEdgeSaysAndItsClicksShowAndHideIt() throws {
        let root = try present(Self.popoverJSON)
        record("test.shown")
        let button = try XCTUnwrap(root.childNodes[2])
        let presentations = try XCTUnwrap(button.presentations)
        AdwaitaTestHost.emit("clicked", on: button.widget)
        XCTAssertTrue(wait { presentations.root(.popover) != nil })
        let popover = try XCTUnwrap(presentations.widget(.popover))
        XCTAssertEqual(gtk_popover_get_position(typed(popover)), GTK_POS_BOTTOM, "an arrow at the bottom edge: the popover below, as on macOS")
        XCTAssertTrue(gtk_widget_get_parent(popover) == button.outerWidget, "on the element's box")
        let text = try XCTUnwrap(presentations.root(.popover)?.widget)
        XCTAssertEqual(swiftString(gtk_label_get_text(opaque(text))), "In the popover")
        XCTAssertEqual(fired, ["test.shown"])

        AdwaitaTestHost.emit("clicked", on: button.widget)
        XCTAssertEqual(state(2, "popoverVisible"), false, "a second click hides it")
        XCTAssertTrue(wait { presentations.root(.popover) == nil })
        XCTAssertEqual(fired, ["test.shown"], "fired as it shows only")
    }

    func testAClickOnATextTogglesItsPopoverAndTheUsersCloseSetsTheStateFalse() throws {
        let root = try present(Self.popoverJSON)
        let text = try XCTUnwrap(root.childNodes[3])
        let presentations = try XCTUnwrap(text.presentations)
        let gesture = try XCTUnwrap(clickGesture(on: text.outerWidget))
        release(gesture)
        XCTAssertEqual(state(3, "popoverVisible"), true)
        XCTAssertTrue(wait { presentations.root(.popover) != nil })
        let popover = try XCTUnwrap(presentations.widget(.popover))
        XCTAssertEqual(gtk_popover_get_position(typed(popover)), GTK_POS_RIGHT, "an arrow at the trailing edge: the popover after, as on macOS")

        // As a click outside it does.
        gtk_popover_popdown(typed(popover))
        XCTAssertTrue(wait { presentations.root(.popover) == nil })
        XCTAssertEqual(state(3, "popoverVisible"), false)
        XCTAssertNil(clickGesture(on: try XCTUnwrap(root.childNodes[2]).outerWidget), "a Button toggles through its click")
    }

    // MARK: Leaving the tree

    func testANodeThatLeavesTheTreeTakesItsPresentationsDownWithoutAnAction() throws {
        let root = try present(Self.sheetJSON)
        record("test.dismissed")
        let presentations = try XCTUnwrap(root.childNodes[2]?.presentations)
        XCTAssertTrue(ActionUIModel.shared.setElementState(windowUUID: windowUUID, viewID: 2, key: "sheetVisible", value: true))
        XCTAssertTrue(wait { presentations.root(.sheet) != nil })
        renderTree?.detach()
        XCTAssertNil(presentations.root(.sheet))
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(fired, [])
        XCTAssertEqual(state(2, "sheetVisible"), true, "the state stays")
    }

    func testARemovedElementsOpenPopoverIsReleasedWithItsNode() throws {
        let root = try present(Self.popoverJSON)
        let model = try XCTUnwrap(root.childNodes[3]?.model)
        model.states["popoverVisible"] = true
        XCTAssertTrue(wait { root.childNodes[3]?.presentations?.widget(.popover).map { gtk_widget_get_mapped($0) != 0 } ?? false })
        let popover = try XCTUnwrap(root.childNodes[3]?.presentations?.widget(.popover))
        // A heap slot: GLib writes NULL into it when the popover is finalized.
        let slot = UnsafeMutablePointer<gpointer?>.allocate(capacity: 1)
        defer { slot.deallocate() }
        slot.pointee = UnsafeMutableRawPointer(popover)
        g_object_add_weak_pointer(typed(OpaquePointer(popover)), slot)
        weak let removed = root.childNodes[3]
        try ActionUIModel.shared.removeElement(windowUUID: windowUUID, viewID: 3)
        // The node and its box go in the flush, before the popover's queued unparent runs.
        AdwaitaTestHost.drainMainLoop()
        XCTAssertNil(removed)
        XCTAssertNil(slot.pointee, "the popover was released")
        if let alive = slot.pointee {
            g_object_remove_weak_pointer(typed(OpaquePointer(alive)), slot)
        }
        XCTAssertEqual(model.states["popoverVisible"] as? Bool, true, "the state stays")
    }

    func testTheHostsCloseOfAWindowShowingASheetClosesTheWindow() throws {
        let app = AdwaitaApplication()
        let uuid = "node-presentations-app"
        var events: [String] = []
        var shown = false
        var stillOpen = true
        app.handlers.windowWillClose = { events.append("close \($0)") }
        actionIDs.append("test.dismissed")
        ActionUIModel.shared.registerActionHandler(for: "test.dismissed") { id, _, _, _, _ in
            MainActor.assumeIsolated { events.append(id) }
        }
        app.handlers.didFinishLaunching = {
            // A watchdog: a window that stays open fails the test instead of hanging it.
            _ = runAfter(milliseconds: 5000) { app.terminate() }
            app.presentWindow(json: Data(Self.sheetJSON.utf8), windowUUID: uuid, title: nil)
            _ = ActionUIModel.shared.setElementState(windowUUID: uuid, viewID: 2, key: "sheetVisible", value: true)
            _ = runAfter(milliseconds: 300) {
                shown = app.gtkWindow(uuid).flatMap { adw_application_window_get_visible_dialog(typed($0)) } != nil
                // AdwDialogHost would close the sheet instead of the window.
                app.closeWindow(uuid)
                stillOpen = app.gtkWindow(uuid) != nil
                app.terminate()
            }
        }
        XCTAssertEqual(app.run(), 0, "terminate ended the application")
        ActionUIModel.shared.windowModels[uuid] = nil
        XCTAssertTrue(shown)
        XCTAssertFalse(stillOpen)
        XCTAssertEqual(events, ["close \(uuid)"], "no dismiss action fired")
    }

    func testPresentationsTakenDownAreRestoredFromTheirStates() throws {
        let root = try present(Self.sheetJSON)
        record("test.dismissed")
        let presentations = try XCTUnwrap(root.childNodes[2]?.presentations)
        XCTAssertTrue(ActionUIModel.shared.setElementState(windowUUID: windowUUID, viewID: 2, key: "sheetVisible", value: true))
        XCTAssertTrue(wait { presentations.root(.sheet) != nil })
        root.takeDownPresentations()
        XCTAssertNil(presentations.root(.sheet))
        root.restorePresentations()
        XCTAssertNotNil(presentations.root(.sheet), "a window that did not close shows its sheet again")
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(fired, [])
    }

    func testPopoverContentWithNothingToFocusTakesTheFocus() throws {
        // A window of texts only: nothing in it has the focus (GTK's focus code logged a critical).
        let root = try present(#"""
            {"type": "VStack", "id": 1, "children": [
                {"type": "Text", "id": 2, "properties": {"text": "Tap me"},
                 "popover": {"type": "Text", "id": 20, "properties": {"text": "Only text"}}},
                {"type": "Text", "id": 3, "properties": {"text": "Tap me too"},
                 "popover": {"type": "VStack", "id": 30, "children": [{"type": "Button", "id": 31, "properties": {"title": "Act"}}]}}
            ]}
            """#)
        let textOnly = try XCTUnwrap(root.childNodes[2]?.presentations)
        release(try XCTUnwrap(clickGesture(on: try XCTUnwrap(root.childNodes[2]).outerWidget)))
        XCTAssertTrue(wait { textOnly.root(.popover) != nil })
        let content = try XCTUnwrap(textOnly.root(.popover)?.outerWidget)
        XCTAssertNotEqual(gtk_widget_get_focusable(content), 0)
        XCTAssertTrue(wait { gtk_widget_is_focus(content) != 0 }, "the keyboard is in the popover, so Escape closes it")

        let withButton = try XCTUnwrap(root.childNodes[3]?.presentations)
        release(try XCTUnwrap(clickGesture(on: try XCTUnwrap(root.childNodes[3]).outerWidget)))
        XCTAssertTrue(wait { withButton.root(.popover) != nil })
        XCTAssertEqual(gtk_widget_get_focusable(try XCTUnwrap(withButton.root(.popover)?.outerWidget)), 0,
                       "a popover with a control focuses the control, with no extra stop")
    }

    func testAControlThatCannotTakeTheFocusLeavesItToTheContent() throws {
        // A disabled stack's Button and a hidden Button cannot take the focus either.
        let root = try present(#"""
            {"type": "VStack", "id": 1, "children": [
                {"type": "Text", "id": 2, "properties": {"text": "Tap me"},
                 "popover": {"type": "VStack", "id": 20, "properties": {"disabled": true}, "children": [{"type": "Button", "id": 21, "properties": {"title": "Act"}}]}},
                {"type": "Text", "id": 3, "properties": {"text": "Tap me too"},
                 "popover": {"type": "VStack", "id": 30, "children": [{"type": "Button", "id": 31, "properties": {"title": "Act", "hidden": true}}]}}
            ]}
            """#)
        for id in [2, 3] {
            let node = try XCTUnwrap(root.childNodes[id])
            let presentations = try XCTUnwrap(node.presentations)
            release(try XCTUnwrap(clickGesture(on: node.outerWidget)))
            XCTAssertTrue(wait { presentations.root(.popover) != nil })
            let content = try XCTUnwrap(presentations.root(.popover)?.outerWidget)
            XCTAssertTrue(wait { gtk_widget_is_focus(content) != 0 }, "element \(id)")
            gtk_popover_popdown(typed(try XCTUnwrap(presentations.widget(.popover))))
            XCTAssertTrue(wait { presentations.root(.popover) == nil })
        }
    }

    // MARK: Template rows

    /// A row of a stack's template: a Button whose sheet shows the row and holds a Toggle bound to
    /// the row's first column, and a Text whose popover holds one too.
    private static let rowsJSON = #"""
        {"type": "VStack", "id": 1, "template": {"type": "HStack", "id": 2, "children": [
            {"type": "Button", "id": 3, "properties": {"title": "$2", "sheetOnDismissActionID": "test.dismissed"},
             "sheet": {"type": "VStack", "id": 30, "children": [
                {"type": "Text", "id": 31, "properties": {"text": "Sheet $2 $1"}},
                {"type": "Toggle", "id": 32, "properties": {"style": "checkbox", "isOn": "$1", "title": "Done"}}]}},
            {"type": "Text", "id": 4, "properties": {"text": "Info $2", "popoverActionID": "test.popover"},
             "popover": {"type": "VStack", "id": 40, "children": [
                {"type": "Text", "id": 41, "properties": {"text": "Popover $2 $1"}},
                {"type": "Toggle", "id": 42, "properties": {"style": "checkbox", "isOn": "$1", "title": "Done"}}]}}
        ]}}
        """#

    private func presentRows(_ rows: [[String]]) throws -> RenderNode {
        let root = try present(Self.rowsJSON)
        record("test.dismissed")
        record("test.popover")
        setRows(rows)
        return root
    }

    private func setRows(_ rows: [[String]]) {
        ActionUIModel.shared.setElementRows(windowUUID: windowUUID, viewID: 1, rows: rows)
        AdwaitaTestHost.drainMainLoop()
    }

    /// The carrier `id` in row `index` of the stack `root`.
    private func carrier(_ root: RenderNode, row index: Int, _ id: Int) throws -> RenderNode {
        let rows = templateRowNodes(root.widget)
        guard index < rows.count else { throw XCTSkip("row \(index) of \(rows.count) not made") }
        return try XCTUnwrap(rows[index].childNodes[id])
    }

    private func label(_ node: RenderNode?) -> String? {
        node.flatMap { swiftString(gtk_label_get_text(opaque($0.widget))) }
    }

    func testARowsSheetShowsTheRowAndItsDismissNamesTheContainerAndTheRow() throws {
        let root = try presentRows([["false", "Apple"], ["false", "Cherry"]])
        let button = try carrier(root, row: 1, 3)
        let presentations = try XCTUnwrap(button.presentations)
        AdwaitaTestHost.emit("clicked", on: button.widget)
        XCTAssertTrue(wait { presentations.root(.sheet) != nil })
        XCTAssertEqual(label(presentations.root(.sheet)?.childNodes[31]), "Sheet Cherry false")
        XCTAssertNil(try carrier(root, row: 0, 3).presentations?.root(.sheet), "the other row shows nothing")
        let dialog: UnsafeMutablePointer<AdwDialog> = typed(try XCTUnwrap(presentations.widget(.sheet)))
        XCTAssertNotEqual(adw_dialog_close(dialog), 0)
        XCTAssertTrue(wait { presentations.root(.sheet) == nil })
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(targets, ["test.dismissed 1/1"])
        XCTAssertEqual(button.model.presentationModel.states["sheetVisible"] as? Bool, false)
    }

    func testTheRowsOwnToggleInItsSheetKeepsTheSheetOpenWithTheNewData() throws {
        let root = try presentRows([["false", "Apple"], ["false", "Cherry"]])
        let button = try carrier(root, row: 0, 3)
        AdwaitaTestHost.emit("clicked", on: button.widget)
        XCTAssertTrue(wait { button.presentations?.root(.sheet) != nil })
        let dialog = try XCTUnwrap(button.presentations?.widget(.sheet))
        let check: UnsafeMutablePointer<GtkCheckButton> = typed(try XCTUnwrap(button.presentations?.root(.sheet)?.childNodes[32]).widget)
        gtk_check_button_set_active(check, 1)
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(root.model.states["content"] as? [[String]], [["true", "Apple"], ["false", "Cherry"]])
        let made = try carrier(root, row: 0, 3)
        XCTAssertFalse(made === button, "the row is made again for its new data")
        XCTAssertEqual(made.presentations?.widget(.sheet), dialog, "the same dialog stays on screen")
        XCTAssertEqual(label(made.presentations?.root(.sheet)?.childNodes[31]), "Sheet Apple true", "shown with the new data")
        let shown = try XCTUnwrap(made.presentations?.root(.sheet)?.widget)
        XCTAssertTrue(wait { gtk_widget_get_mapped(shown) != 0 })
        XCTAssertEqual(targets, [], "no dismissal")

        // The new row node owns it now: closing it reports to that node.
        XCTAssertNotEqual(adw_dialog_close(typed(dialog)), 0)
        XCTAssertTrue(wait { made.presentations?.root(.sheet) == nil })
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(targets, ["test.dismissed 1/0"])
        XCTAssertEqual(made.model.presentationModel.states["sheetVisible"] as? Bool, false)
    }

    func testTheRowsOwnToggleInItsPopoverKeepsThePopoverOpenOnTheNewRow() throws {
        let root = try presentRows([["false", "Apple"]])
        let text = try carrier(root, row: 0, 4)
        release(try XCTUnwrap(clickGesture(on: text.outerWidget)))
        XCTAssertTrue(wait { text.presentations?.root(.popover) != nil })
        XCTAssertEqual(targets, ["test.popover 1/0"], "the popover action names the container and the row")
        let popover = try XCTUnwrap(text.presentations?.widget(.popover))
        let check: UnsafeMutablePointer<GtkCheckButton> = typed(try XCTUnwrap(text.presentations?.root(.popover)?.childNodes[42]).widget)
        gtk_check_button_set_active(check, 1)
        AdwaitaTestHost.drainMainLoop()
        let made = try carrier(root, row: 0, 4)
        XCTAssertFalse(made === text)
        XCTAssertEqual(made.presentations?.widget(.popover), popover)
        XCTAssertEqual(gtk_widget_get_parent(popover), made.outerWidget, "on the new row's box")
        XCTAssertEqual(label(made.presentations?.root(.popover)?.childNodes[41]), "Popover Apple true")
        XCTAssertTrue(wait { gtk_widget_get_mapped(popover) != 0 }, "still shown")
    }

    func testTheHostsNewDataForTheRowClosesItsSheetAndFiresTheDismiss() throws {
        let root = try presentRows([["false", "Apple"], ["false", "Cherry"]])
        let button = try carrier(root, row: 0, 3)
        AdwaitaTestHost.emit("clicked", on: button.widget)
        XCTAssertTrue(wait { button.presentations?.root(.sheet) != nil })
        let presentations = try XCTUnwrap(button.presentations)
        setRows([["false", "Plum"], ["false", "Cherry"]])
        XCTAssertNil(presentations.root(.sheet))
        XCTAssertNil(try carrier(root, row: 0, 3).presentations?.root(.sheet), "the new data shows no sheet")
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(targets, ["test.dismissed 1/0"])
    }

    func testARemovedRowsSheetClosesFiresTheDismissAndDoesNotComeBackWithTheRow() throws {
        let root = try presentRows([["false", "Apple"], ["false", "Cherry"]])
        let button = try carrier(root, row: 1, 3)
        AdwaitaTestHost.emit("clicked", on: button.widget)
        XCTAssertTrue(wait { button.presentations?.root(.sheet) != nil })
        let presentations = try XCTUnwrap(button.presentations)
        setRows([["false", "Apple"]])
        XCTAssertNil(presentations.root(.sheet))
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(targets, ["test.dismissed 1/1"])
        setRows([["false", "Apple"], ["false", "Cherry"]])
        XCTAssertNil(try carrier(root, row: 1, 3).presentations?.root(.sheet), "the row coming back does not open it again")
    }

    func testTheHostsWindowCloseTakesDownARowsSheetAndRestoresIt() throws {
        let root = try presentRows([["false", "Apple"]])
        let button = try carrier(root, row: 0, 3)
        AdwaitaTestHost.emit("clicked", on: button.widget)
        XCTAssertTrue(wait { button.presentations?.root(.sheet) != nil })
        root.takeDownPresentations()
        XCTAssertNil(button.presentations?.root(.sheet), "a row is not a child node: the live presentations are walked")
        root.restorePresentations()
        XCTAssertNotNil(button.presentations?.root(.sheet), "a window that did not close shows it again")
    }

    func testTheHostAnsweringTheRowsToggleWithOtherDataClosesItsSheet() throws {
        let root = try present(#"""
            {"type": "VStack", "id": 1, "template": {"type": "Button", "id": 3, "properties": {"title": "$2", "sheetOnDismissActionID": "test.dismissed"},
                 "sheet": {"type": "Toggle", "id": 32, "properties": {"style": "checkbox", "isOn": "$1", "title": "Done $2", "actionID": "test.toggled"}}}}
            """#)
        record("test.dismissed")
        actionIDs.append("test.toggled")
        let uuid = windowUUID
        ActionUIModel.shared.registerActionHandler(for: "test.toggled") { _, _, _, _, _ in
            MainActor.assumeIsolated {
                // The host recomputes the row (a derived cell) in answer to the toggle.
                ActionUIModel.shared.setElementRows(windowUUID: uuid, viewID: 1, rows: [["true", "Apple (done)"]])
            }
        }
        setRows([["false", "Apple"]])
        let button = try XCTUnwrap(templateRowNodes(root.widget).first)
        AdwaitaTestHost.emit("clicked", on: button.widget)
        XCTAssertTrue(wait { button.presentations?.root(.sheet) != nil })
        let dialog = try XCTUnwrap(button.presentations?.widget(.sheet))
        g_object_ref(dialog)
        defer { g_object_unref(dialog) }
        let check: UnsafeMutablePointer<GtkCheckButton> = typed(try XCTUnwrap(button.presentations?.root(.sheet)).widget)
        gtk_check_button_set_active(check, 1)
        AdwaitaTestHost.drainMainLoop()
        XCTAssertEqual(root.model.states["content"] as? [[String]], [["true", "Apple (done)"]])
        let made = try XCTUnwrap(templateRowNodes(root.widget).first)
        XCTAssertFalse(made === button)
        XCTAssertNil(made.presentations?.root(.sheet), "the host's data shows no sheet")
        XCTAssertTrue(wait { gtk_widget_get_parent(dialog) == nil }, "not left on screen to no one")
        XCTAssertEqual(targets, ["test.dismissed 1/0"])
    }

    func testARemovedContainerTakesItsRowsSheetDownWithoutAnAction() throws {
        let root = try present(#"""
            {"type": "VStack", "id": 100, "children": [
              {"type": "VStack", "id": 1, "template": {"type": "Button", "id": 3, "properties": {"title": "$2", "sheetOnDismissActionID": "test.dismissed"},
                 "sheet": {"type": "Text", "id": 31, "properties": {"text": "Sheet $2"}}}},
              {"type": "Text", "id": 101, "properties": {"text": "Other"}}]}
            """#)
        record("test.dismissed")
        setRows([["false", "Apple"]])
        let button = try XCTUnwrap(templateRowNodes(try XCTUnwrap(root.childNodes[1]).widget).first)
        AdwaitaTestHost.emit("clicked", on: button.widget)
        XCTAssertTrue(wait { button.presentations?.root(.sheet) != nil })
        let dialog = try XCTUnwrap(button.presentations?.widget(.sheet))
        g_object_ref(dialog)
        defer { g_object_unref(dialog) }
        try ActionUIModel.shared.removeElement(windowUUID: windowUUID, viewID: 1)
        AdwaitaTestHost.drainMainLoop()
        XCTAssertNil(root.childNodes[1])
        XCTAssertTrue(wait { gtk_widget_get_parent(dialog) == nil }, "its rows leave with it (TemplateRows)")
        XCTAssertEqual(targets, [], "as any element that leaves the tree: no action")
    }
}
