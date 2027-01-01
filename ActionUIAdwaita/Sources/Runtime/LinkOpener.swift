// Sources/Runtime/LinkOpener.swift
/*
 Opening an address in another app: a Link, a link in a Text or a markdown TextEditor, a WebView's
 link that leaves the view, ShareLink's mail draft.

 GTK's own way (GtkUriLauncher, which a GtkLinkButton and a GtkLabel use too) starts the app for the
 address as a child of this process when the desktop has no portal for it, and a child gets this
 process's whole environment. A host that runs the remote server has the server's address and
 token there, for the programs it starts itself; a browser, a mail app or the handler of any other
 scheme a link names has no business with them. So ActionUI starts the app itself, with those
 variables taken out of the child's environment (environmentNotPassedOn), and the GTK widgets'
 own handlers are not used.

 The app is found as GTK finds it: the desktop's default for the address's scheme, or for a file's
 type. In a sandbox (Flatpak, Snap) GIO asks the portal, which starts the app outside.
*/

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import CAdwaita

@MainActor
public enum LinkOpener {
    /// The environment variables an app opened for an address does not get: the remote server's
    /// address and token. A host with secrets of its own in its environment adds their names.
    public static var environmentNotPassedOn: Set<String> = ["ACTIONUI_REMOTE_ENDPOINT", "ACTIONUI_REMOTE_TOKEN"]

    /// Opens `uri` in the user's app for it, from the window `widget` is in. For add-on elements
    /// too. Tests replace `launch`.
    public static func open(_ uri: String, from widget: UnsafeMutablePointer<GtkWidget>) {
        launch(uri, widget)
    }

    /// What `open` does. Tests replace it.
    static var launch: @MainActor (String, WidgetPointer) -> Void = { uri, widget in
        let context = launchContext(for: widget)
        g_app_info_launch_default_for_uri_async(uri, context, nil, launchEnded, nil)
        g_object_unref(UnsafeMutableRawPointer(context))
    }

    /// The context an app is started with: the widget's display (so the app gets the display and,
    /// where the desktop has one, the token that lets its window come to the front), and an
    /// environment without environmentNotPassedOn. The caller releases it.
    static func launchContext(for widget: WidgetPointer) -> UnsafeMutablePointer<GAppLaunchContext> {
        let display = gtk_widget_get_display(widget)
        let context: UnsafeMutablePointer<GAppLaunchContext> = typed(gdk_display_get_app_launch_context(display)!)
        for name in environmentNotPassedOn {
            g_app_launch_context_unsetenv(context, name)
        }
        return context
    }

    /// The environment a context starts an app with, as "NAME=value" entries.
    static func environment(of context: UnsafeMutablePointer<GAppLaunchContext>) -> [String] {
        guard let entries = g_app_launch_context_get_environment(context) else { return [] }
        defer { g_strfreev(entries) }
        var result: [String] = []
        var index = 0
        while let entry = entries[index] {
            result.append(String(cString: entry))
            index += 1
        }
        return result
    }
}

/// The end of a launch: a failure (no app for the address) is logged.
private let launchEnded: @convention(c) (UnsafeMutablePointer<GObject>?, OpaquePointer?, gpointer?) -> Void = { _, result, _ in
    var error: UnsafeMutablePointer<GError>?
    guard g_app_info_launch_default_for_uri_finish(result, &error) == 0 else { return }
    let reason = error.flatMap { swiftString($0.pointee.message) } ?? "unknown error"
    if let error { g_error_free(error) }
    // GIO calls back on the main context, where the launch was started.
    MainActor.assumeIsolated {
        ActionUIModel.shared.logger.log("Could not open a link in another app: \(reason)", .warning)
    }
}
