// Add-ons/ActionUIQuickLook/Sources/DesktopPreviewer.swift
/*
 The previewer of the desktop on Linux: GNOME's Sushi, which Files starts for the space bar. It shows a file in a window of
 its own, and has viewers for types that ActionUI has no element for: fonts, Office documents (with LibreOffice), and what the
 user's own Sushi viewers add. A program calls it over the session bus, which starts it, by the interface that Files uses.

 It has no part in a file that is a web page: it gives such a page the network, which the element does not
 (DesktopPreviewer.shows).
*/

#if os(Linux)

import CAdwaita
import FoundationEssentials

// GLib's flags by their values: GLib 2.88 declares them so that Swift has no names for the C constants.
/// G_DBUS_CALL_FLAGS_NONE
private let dbusCallFlagsNone = GDBusCallFlags(rawValue: 0)
/// G_DBUS_CALL_FLAGS_NO_AUTO_START
private let dbusCallFlagsNoAutoStart = GDBusCallFlags(rawValue: 1 << 0)
/// G_BUS_NAME_WATCHER_FLAGS_NONE
private let busNameWatcherFlagsNone = GBusNameWatcherFlags(rawValue: 0)

@MainActor
enum DesktopPreviewer {
    private static let service = "org.gnome.NautilusPreviewer"
    private static let path = "/org/gnome/NautilusPreviewer"
    private static let interface = "org.gnome.NautilusPreviewer2"
    /// The previewer ends itself 12 seconds after its window was closed. One that ends sooner after a call has failed.
    private static let watchSeconds = 10
    /// The latest call. Its Close took the window of every earlier one, so only it can still fail: an earlier one's watch
    /// would take its end for its own, in another element too.
    private static weak var latestCall: PreviewerCall?

    /// Whether the session bus can start the previewer. Tests replace it.
    static var isInstalled: () -> Bool = {
        guard let bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nil, nil) else { return false }
        defer { g_object_unref(UnsafeMutableRawPointer(bus)) }
        // The bus itself answers, at once.
        guard let reply = g_dbus_connection_call_sync(bus, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                                                      "ListActivatableNames", nil, nil, dbusCallFlagsNone, 500, nil, nil) else {
            return false
        }
        defer { g_variant_unref(reply) }
        guard let names = g_variant_get_child_value(reply, 0) else { return false }
        defer { g_variant_unref(names) }
        return (0..<g_variant_n_children(names)).contains { index in
            guard let name = g_variant_get_child_value(names, index) else { return false }
            defer { g_variant_unref(name) }
            return String(cString: g_variant_get_string(name, nil)) == service
        }
    }

    /// Whether the previewer may show a file of this type. The type is the desktop's, by which the previewer chooses its
    /// viewer: a page can have any name.
    static func shows(contentType: String) -> Bool {
        g_content_type_is_a(contentType, "text/html") == 0 && g_content_type_is_a(contentType, "application/xhtml+xml") == 0
    }

    /// Shows the file at `path` in a new window of the previewer, in place of the one it has. `failed` runs, once at most, with the
    /// reason when the previewer does not answer or ends. Tests replace it.
    static var show: (_ path: String, _ failed: @escaping @MainActor (String) -> Void) -> Void = { file, failed in
        guard let bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nil, nil) else {
            failed("there is no session bus")
            return
        }
        defer { g_object_unref(UnsafeMutableRawPointer(bus)) }
        // A window that it has stays behind the others when it gets another file, but a new one comes to the front. This call
        // does not start the previewer, and the calls arrive in their order.
        g_dbus_connection_call(bus, service, path, interface, "Close", nil, nil, dbusCallFlagsNoAutoStart, -1, nil, nil, nil)
        latestCall?.retire()
        let call = PreviewerCall(failed)
        latestCall = call
        // The address, no parent window, and no closing when it shows this file already.
        var arguments: [OpaquePointer?] = [g_variant_new_string(URL(fileURLWithPath: file).absoluteString), g_variant_new_string(""),
                                           g_variant_new_boolean(0)]
        g_dbus_connection_call(bus, service, path, interface, "ShowFile", g_variant_new_tuple(&arguments, gsize(arguments.count)), nil,
                               dbusCallFlagsNone, -1, nil, { source, result, data in
            // Pointers are not Sendable; their addresses are. GDBus calls back on the main thread.
            let (source, result, data) = (UInt(bitPattern: source), UInt(bitPattern: result), UInt(bitPattern: data))
            MainActor.assumeIsolated {
                guard let data = UnsafeMutableRawPointer(bitPattern: data), let bus = OpaquePointer(bitPattern: source) else { return }
                Unmanaged<PreviewerCall>.fromOpaque(data).takeRetainedValue().answered(on: bus, OpaquePointer(bitPattern: result))
            }
        }, Unmanaged.passRetained(call).toOpaque())
    }

    /// One call of the previewer, until it is known that it did not fail.
    @MainActor
    private final class PreviewerCall {
        private var failed: (@MainActor (String) -> Void)?
        private var watch: guint = 0

        init(_ failed: @escaping @MainActor (String) -> Void) { self.failed = failed }

        func answered(on bus: OpaquePointer, _ result: OpaquePointer?) {
            var error: UnsafeMutablePointer<GError>?
            if let reply = g_dbus_connection_call_finish(bus, result, &error) {
                g_variant_unref(reply)
                watchPreviewer(on: bus)
                return
            }
            fail(error.map { String(cString: $0.pointee.message) } ?? "no answer")
            g_clear_error(&error)
        }

        /// The previewer answers before it reads the file, so an answer does not say that it can show it: Sushi 46 ends on an
        /// Office document when there is no LibreOffice.
        private func watchPreviewer(on bus: OpaquePointer) {
            watch = g_bus_watch_name_on_connection(bus, service, busNameWatcherFlagsNone, nil, { _, _, data in
                let data = UInt(bitPattern: data)
                MainActor.assumeIsolated {
                    guard let data = UnsafeMutableRawPointer(bitPattern: data) else { return }
                    Unmanaged<PreviewerCall>.fromOpaque(data).takeUnretainedValue().fail("it ended")
                }
            }, Unmanaged.passRetained(self).toOpaque(), { data in
                data.map { Unmanaged<PreviewerCall>.fromOpaque($0).release() }
            })
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(watchSeconds) * 1_000_000_000)
                g_bus_unwatch_name(watch)
            }
        }

        /// A later call took over: this one no longer reports.
        func retire() {
            failed = nil
        }

        private func fail(_ reason: String) {
            let failed = failed
            self.failed = nil
            failed?(reason)
        }
    }
}

#endif
