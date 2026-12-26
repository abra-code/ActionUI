// Sources/Runtime/ViewShortcut.swift
/*
 A view's keyboardShortcut (a base modifier) on GTK: the key, pressed anywhere in the view's
 window, activates the element's widget, as SwiftUI's keyboardShortcut triggers a control from
 anywhere in its window. Activating does what the keyboard does to the control: a Button presses
 and fires its action (GTK's "clicked" after its press animation), a Toggle toggles, a Menu or
 Picker opens; a view with nothing to activate ignores it, as SwiftUI's do. A disabled control is
 not activated (GTK skips insensitive and unmapped widgets); a hidden one still is, since hidden
 keeps the widget mapped (transparent, not targetable). The controller goes on the control GTK
 activates (the renderer's accessibleWidget: a switch toggle's switch, not its box).

 The key and modifiers are read as the menu commands read theirs (AppCommands.accelerator):
 command and control are Ctrl, option Alt, shift Shift, an empty list the bare key.

 A button whose shortcut is the bare Return is also its window's default widget, as macOS makes
 it the default button: Return in a text field that leaves Return to the window (one without an
 action of its own) presses it too.

 A bare arrow, Home, End, Page Up, Page Down or space needs more: GTK's window moves the focus with
 the arrows, and a focused button takes the space, before the window's shortcuts see them. Such a
 shortcut is handled on the way down to the focus (the capture phase), and leaves the key alone when
 the focused control uses it itself (focusUsesKey): typing in a text field, moving a slider, a list
 or a menu goes first, as on macOS.
*/

import CAdwaita

@MainActor
enum ViewShortcut {
    /// The shortcut controller installed on a widget, with its accelerator.
    final class Installed {
        let controller: OpaquePointer
        let accelerator: String
        /// The "map" handler that makes a default button its window's default widget, 0 for none.
        var mapHandler: gulong = 0

        init(controller: OpaquePointer, accelerator: String) {
            self.controller = controller
            self.accelerator = accelerator
        }
    }

    static let installedKey = AttachKey<Installed>("actionui-view-shortcut")

    /// Makes `widget` (an element's widget) answer `shortcut`, replacing the shortcut it had; nil
    /// takes it away.
    static func apply(_ shortcut: BaseModifiers.KeyboardShortcut?, to widget: WidgetPointer) {
        let accelerator = shortcut.flatMap { AppCommands.accelerator(key: $0.key, modifiers: $0.modifiers) }
        let installed = attached(on: widget, key: installedKey)
        guard installed?.accelerator != accelerator else { return }
        if let installed {
            gtk_widget_remove_controller(widget, installed.controller)
            if installed.mapHandler != 0 {
                g_signal_handler_disconnect(UnsafeMutableRawPointer(widget), installed.mapHandler)
                if let window = rootWindow(widget), gtk_window_get_default_widget(window) == widget {
                    gtk_window_set_default_widget(window, nil)
                }
            }
            g_object_set_data(typed(OpaquePointer(widget)), installedKey.name, nil)
        }
        guard let accelerator, let trigger = gtk_shortcut_trigger_parse_string(accelerator) else { return }
        // The managed scope: the window handles the key wherever its focus is.
        let controller = gtk_shortcut_controller_new()!
        gtk_shortcut_controller_set_scope(controller, GTK_SHORTCUT_SCOPE_MANAGED)
        let action: OpaquePointer
        if accelerator == "space" || navigationKeys.contains(accelerator) {
            // The phase is set before the widget has the controller: the window takes it up there.
            gtk_event_controller_set_propagation_phase(controller, GTK_PHASE_CAPTURE)
            let isSpace = UnsafeMutableRawPointer(bitPattern: accelerator == "space" ? 1 : 0)
            action = gtk_callback_action_new({ widget, _, isSpace in
                guard let widget else { return 0 }
                return MainActor.assumeIsolated {
                    // Not handled: the key goes on to the focused control.
                    if ViewShortcut.focusUsesKey(isSpace: isSpace != nil, shortcutOn: widget) { return 0 }
                    return gtk_widget_activate(widget)
                }
            }, isSpace, nil)!
        } else {
            // gtk_activate_action_get is the shared action without a reference; the shortcut takes one.
            action = gtk_activate_action_get()!
            g_object_ref(UnsafeMutableRawPointer(action))
        }
        gtk_shortcut_controller_add_shortcut(controller, gtk_shortcut_new(trigger, action))
        gtk_widget_add_controller(widget, controller)
        let record = Installed(controller: controller, accelerator: accelerator)
        attach(record, to: UnsafeMutableRawPointer(widget), key: installedKey)
        if accelerator == "Return", Gtk.Widget(widget).isA(gtk_button_get_type()) {
            // The window's default widget once the button is in a window (and each time it shows
            // again, after another default button had the place).
            record.mapHandler = connectSignal(UnsafeMutableRawPointer(widget), "map", .instanceOnly) {
                makeDefault(widget)
            }
            if gtk_widget_get_mapped(widget) != 0 {
                makeDefault(widget)
            }
        }
    }

    /// The bare keys, as AppCommands.accelerator names them, that move the focus or a control's value.
    private static let navigationKeys: Set<String> = ["Left", "Right", "Up", "Down", "Home", "End", "Page_Up", "Page_Down"]

    /// Whether the focused control of `widget`'s window uses a navigation key, or the space, itself,
    /// so a shortcut on `widget` leaves it the key. A button uses none of the navigation keys, and the
    /// space only when the window shows the focus (the user moved it there with the keyboard): a click
    /// leaves the focus on a button too. In a list's or table's row a button leaves the list its arrows.
    /// A dialog keeps its keys from the views under it.
    static func focusUsesKey(isSpace: Bool, shortcutOn widget: WidgetPointer) -> Bool {
        guard let window = rootWindow(widget), let focus = gtk_window_get_focus(window) else { return false }
        let dialog = adw_dialog_get_type()
        guard gtk_widget_get_ancestor(focus, dialog) == gtk_widget_get_ancestor(widget, dialog) else { return true }
        let focused = Gtk.Widget(focus)
        if focused.isA(gtk_window_get_type()) { return false }
        // A check box (a check button outside a radio group) and a switch use the keys as a button
        // does; a radio button in a group moves to the next one with the arrows.
        let isCheckBox = focused.isA(gtk_check_button_get_type())
            && gtk_accessible_get_accessible_role(OpaquePointer(focus)) == GTK_ACCESSIBLE_ROLE_CHECKBOX
        guard focused.isA(gtk_button_get_type()) || focused.isA(gtk_switch_get_type()) || isCheckBox else { return true }
        if isSpace { return gtk_window_get_focus_visible(window) != 0 }
        // In a row of a list or table, the arrows move to another row.
        let listTypes = [gtk_list_view_get_type(), gtk_column_view_get_type(), gtk_list_box_get_type()]
        return listTypes.contains { gtk_widget_get_ancestor(focus, $0) != nil }
    }

    private static func makeDefault(_ widget: WidgetPointer) {
        if let window = rootWindow(widget), gtk_window_get_default_widget(window) != widget {
            gtk_window_set_default_widget(window, widget)
        }
    }

    /// The window `widget` is in, if any.
    private static func rootWindow(_ widget: WidgetPointer) -> UnsafeMutablePointer<GtkWindow>? {
        guard let root = gtk_widget_get_root(widget) else { return nil }
        let rootWidget: WidgetPointer = typed(root)
        return Gtk.Widget(rootWidget).isA(gtk_window_get_type()) ? typed(root) : nil
    }
}
