// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

// AdwaitaPlatform+OpeningKeys.swift - a window that has just opened ignores the keyboard for a moment
// (OpeningKeyGuard). On Linux every window, not only a dialog: each takes the focus as it opens, so Ctrl+W typed
// in a terminal, which deletes a word there, would close a report that came up meanwhile.

#if os(Linux)
import CAdwaita

/// A window's guard and, in a dialog, its first focus, which goes to its first text field: GTK gives it to the first
/// text that can be selected, the dialog's message. With the guard, the keys that are down: GTK does not mark a
/// repeat. On the main thread, as all of GTK.
final class LinuxOpeningKeys {
    private var keys = OpeningKeyGuard()
    private var held: Set<guint> = []
    /// Whether the window's first text field, if it has one, is to be given the focus.
    private var focusesField = false

    /// Watches the keys of `window` (a GtkWindow) before anything in it gets them, the window's own shortcuts
    /// included. The window owns the watch.
    static func watch(_ window: UnsafeMutableRawPointer, isDialog: Bool) {
        let watch = LinuxOpeningKeys()
        watch.focusesField = isDialog
        let context = Unmanaged.passRetained(watch).toOpaque()
        g_object_set_data_full(window.assumingMemoryBound(to: GObject.self), "actionui-mcp-opening-keys", context) { context in
            guard let context else { return }
            Unmanaged<LinuxOpeningKeys>.fromOpaque(context).release()
        }
        g_signal_connect_data(window, "notify::is-active", unsafeBitCast(activeChanged, to: GCallback.self), context, nil, GConnectFlags(rawValue: 0))
        let controller = gtk_event_controller_key_new()!
        gtk_event_controller_set_propagation_phase(controller, GTK_PHASE_CAPTURE)
        let instance = UnsafeMutableRawPointer(controller)
        g_signal_connect_data(instance, "key-pressed", unsafeBitCast(keyPressed, to: GCallback.self), context, nil, GConnectFlags(rawValue: 0))
        g_signal_connect_data(instance, "key-released", unsafeBitCast(keyReleased, to: GCallback.self), context, nil, GConnectFlags(rawValue: 0))
        gtk_widget_add_controller(window.assumingMemoryBound(to: GtkWidget.self), controller)
        let click = gtk_gesture_click_new()!
        gtk_gesture_single_set_button(click, 0)
        gtk_event_controller_set_propagation_phase(click, GTK_PHASE_CAPTURE)
        g_signal_connect_data(UnsafeMutableRawPointer(click), "pressed", unsafeBitCast(clicked, to: GCallback.self), context, nil, GConnectFlags(rawValue: 0))
        gtk_widget_add_controller(window.assumingMemoryBound(to: GtkWidget.self), click)
    }

    private static func from(_ context: gpointer?) -> LinuxOpeningKeys? {
        context.map { Unmanaged<LinuxOpeningKeys>.fromOpaque($0).takeUnretainedValue() }
    }

    private static let activeChanged: @convention(c) (UnsafeMutablePointer<GtkWindow>?, gpointer?, gpointer?) -> Void = { window, _, context in
        guard let window, let watch = from(context) else { return }
        if gtk_window_is_active(window) != 0 {
            watch.keys.gotFocus()
            if watch.focusesField {
                watch.focusesField = false
                _ = focusFirstTextField(in: UnsafeMutableRawPointer(window).assumingMemoryBound(to: GtkWidget.self))
            }
        } else {
            // The release of a key that is down goes to another window.
            watch.held = []
        }
    }

    private static let keyReleased: @convention(c) (OpaquePointer?, guint, guint, GdkModifierType, gpointer?) -> Void = { _, _, keycode, _, context in
        from(context)?.held.remove(keycode)
    }

    private static let clicked: @convention(c) (OpaquePointer?, gint, Double, Double, gpointer?) -> Void = { _, _, _, _, context in
        from(context)?.keys.userClicked()
    }

    /// Nonzero when the key goes no further.
    private static let keyPressed: @convention(c) (OpaquePointer?, guint, guint, GdkModifierType, gpointer?) -> gboolean = { controller, _, keycode, _, context in
        guard let controller, let watch = from(context), !watch.keys.isOver else { return 0 }
        if let event = gtk_event_controller_get_current_event(controller), gdk_key_event_is_modifier(event) != 0 { return 0 }
        let isRepeat = !watch.held.insert(keycode).inserted
        return watch.keys.ignoresKey(isRepeat: isRepeat) ? 1 : 0
    }

    /// Focuses the first text field under `widget`, in the order of the tree, that is shown and that the user can
    /// edit, its text selected. Whether there was one. The number boxes of a DatePicker are none, as on macOS.
    private static func focusFirstTextField(in widget: UnsafeMutablePointer<GtkWidget>) -> Bool {
        guard gtk_widget_get_mapped(widget) != 0, gtk_widget_is_sensitive(widget) != 0 else { return false }
        let raw = UnsafeMutableRawPointer(widget)
        let instance = raw.assumingMemoryBound(to: GTypeInstance.self)
        if g_type_check_instance_is_a(instance, gtk_spin_button_get_type()) != 0 { return false }
        if g_type_check_instance_is_a(instance, gtk_text_get_type()) != 0 {
            return gtk_editable_get_editable(OpaquePointer(widget)) != 0 && gtk_widget_grab_focus(widget) != 0
        }
        if g_type_check_instance_is_a(instance, gtk_text_view_get_type()) != 0 {
            return gtk_text_view_get_editable(raw.assumingMemoryBound(to: GtkTextView.self)) != 0 && gtk_widget_grab_focus(widget) != 0
        }
        var child = gtk_widget_get_first_child(widget)
        while let current = child {
            if focusFirstTextField(in: current) { return true }
            child = gtk_widget_get_next_sibling(current)
        }
        return false
    }
}
#endif
