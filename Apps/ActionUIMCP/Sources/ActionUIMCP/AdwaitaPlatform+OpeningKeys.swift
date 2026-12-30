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

/// A window's guard, with the keys that are down: GTK does not mark a repeat. On the main thread, as all of GTK.
final class LinuxOpeningKeys {
    private var keys = OpeningKeyGuard()
    private var held: Set<guint> = []

    /// Watches the keys of `window` (a GtkWindow) before anything in it gets them, the window's own shortcuts
    /// included. The window owns the watch.
    static func watch(_ window: UnsafeMutableRawPointer) {
        let watch = LinuxOpeningKeys()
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
    }

    private static func from(_ context: gpointer?) -> LinuxOpeningKeys? {
        context.map { Unmanaged<LinuxOpeningKeys>.fromOpaque($0).takeUnretainedValue() }
    }

    private static let activeChanged: @convention(c) (UnsafeMutablePointer<GtkWindow>?, gpointer?, gpointer?) -> Void = { window, _, context in
        guard let window, let watch = from(context) else { return }
        if gtk_window_is_active(window) != 0 {
            watch.keys.gotFocus()
        } else {
            // The release of a key that is down goes to another window.
            watch.held = []
        }
    }

    private static let keyReleased: @convention(c) (OpaquePointer?, guint, guint, GdkModifierType, gpointer?) -> Void = { _, _, keycode, _, context in
        from(context)?.held.remove(keycode)
    }

    /// Nonzero when the key goes no further.
    private static let keyPressed: @convention(c) (OpaquePointer?, guint, guint, GdkModifierType, gpointer?) -> gboolean = { controller, keyval, keycode, state, context in
        guard let controller, let watch = from(context), !watch.keys.isOver, let window = gtk_event_controller_get_widget(controller) else { return 0 }
        if let event = gtk_event_controller_get_current_event(controller), gdk_key_event_is_modifier(event) != 0 { return 0 }
        let isShortcut = state.rawValue & (GDK_CONTROL_MASK.rawValue | GDK_ALT_MASK.rawValue | GDK_SUPER_MASK.rawValue) != 0
        // They press buttons from a text field too.
        let pressesButtons = [guint(GDK_KEY_Return), guint(GDK_KEY_KP_Enter), guint(GDK_KEY_ISO_Enter), guint(GDK_KEY_Escape)].contains(keyval)
        let entersText = !isShortcut && !pressesButtons && editsText(in: window)
        let isRepeat = !watch.held.insert(keycode).inserted
        return watch.keys.ignoresKey(entersText: entersText, isRepeat: isRepeat) ? 1 : 0
    }

    /// Whether a text field of `window` has the focus.
    private static func editsText(in window: UnsafeMutablePointer<GtkWidget>) -> Bool {
        guard let focus = gtk_root_get_focus(OpaquePointer(window)) else { return false }
        let instance = UnsafeMutableRawPointer(focus).assumingMemoryBound(to: GTypeInstance.self)
        if g_type_check_instance_is_a(instance, gtk_text_get_type()) != 0 {
            return gtk_editable_get_editable(OpaquePointer(focus)) != 0
        }
        guard g_type_check_instance_is_a(instance, gtk_text_view_get_type()) != 0 else { return false }
        return gtk_text_view_get_editable(UnsafeMutableRawPointer(focus).assumingMemoryBound(to: GtkTextView.self)) != 0
    }
}
#endif
