// ActionUISwiftUIApplication/ActionUIGuestScene.swift
/*
 The scenes of a guest app (ActionUIGuestApp.swift): one window group of the guest's windows, each
 window showing one of them by its window UUID; at launch, the first the guest opened.
 - Where the system has several windows (macOS, iPadOS, visionOS), each of the guest's windows is a
   window of its own. Any window on screen opens the ones the guest asked for since (opening a
   window already shown brings it forward). A window closes itself when the guest closes it, or when
   it shows a UUID the guest has not opened (a window the system restored). On macOS a window the
   user closes is closed for the guest too, as under the AppKit host; on iPadOS it is not, because
   the system also disconnects a window it keeps.
 - Where the system has one window (an iPhone), that window shows the guest's first window; a later
   one is refused with a warning (a guest shows a sheet there instead: actionUIPresentModal), and
   when the guest closes the window shown, the next one takes its place.
 Not done: with no window on screen (macOS, the user closed them all), the guest's new windows open
 only once a window is back.
 The app's scene phase reaches the guest's lifecycle handlers.
*/

import SwiftUI
import ActionUI

/// The guest app's scenes: put it in the App's body.
public struct ActionUIGuestScene: Scene {
    @ObservedObject private var app = ActionUIGuestApp.shared
    @Environment(\.scenePhase) private var phase

    public init() {}

    public var body: some Scene {
        #if os(macOS) || os(iOS) || os(visionOS)
        WindowGroup(id: GuestSceneID.window, for: String.self) { $windowUUID in
            GuestWindowView(app: app, windowUUID: $windowUUID)
        } defaultValue: {
            ActionUIGuestApp.shared.windows.first?.id ?? ""
        }
        .onChange(of: phase) { old, new in
            app.phaseChanged(from: old, to: new)
        }
        #else
        WindowGroup {
            GuestWindowView(app: app, windowUUID: .constant(app.windows.first?.id ?? ""))
        }
        .onChange(of: phase) { old, new in
            app.phaseChanged(from: old, to: new)
        }
        #endif
    }
}

enum GuestSceneID {
    static let window = "actionui.guest.window"
}

/// One window of the guest app, showing the guest's window `windowUUID` ("" before the guest opened one).
struct GuestWindowView: View {
    @ObservedObject var app: ActionUIGuestApp
    @Binding var windowUUID: String
    #if os(macOS) || os(iOS) || os(visionOS)
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    #endif

    var body: some View {
        Group {
            if let window = app.window(windowUUID) {
                GuestWindowContent(window: window).id(window.id)
            } else {
                // The guest opened no window yet, or closed this one.
                Color.clear
            }
        }
        .onAppear {
            app.sceneAppeared()
            app.presented.insert(windowUUID)
            app.opening.remove(windowUUID)
            sync()
        }
        .onDisappear {
            app.presented.remove(windowUUID)
            #if os(macOS)
            app.closedByUser(windowUUID)
            #endif
        }
        .onChange(of: app.windows) {
            sync()
        }
    }

    private var multipleWindows: Bool {
        #if os(macOS) || os(iOS) || os(visionOS)
        return supportsMultipleWindows
        #else
        return false
        #endif
    }

    /// This window follows the guest's: it closes, or hands over on a one-window device, when the
    /// guest closed what it shows; and the guest's windows not on screen yet open.
    private func sync() {
        var dismissed = false
        if app.window(windowUUID) == nil {
            if windowUUID.isEmpty || !multipleWindows {
                // Nothing shown yet, or the only window: show the guest's first window, if any.
                if let first = app.windows.first {
                    app.presented.remove(windowUUID)
                    windowUUID = first.id
                    app.presented.insert(first.id)
                }
            } else {
                // Closed by the guest, or restored by the system and never opened by the guest. It
                // closes below, after the guest's other windows open: when it is the only window (the
                // guest closed it and opened another in the same turn, or the system restored only a
                // window the guest does not open), nothing else would open them.
                dismissed = true
            }
        }
        for window in app.windows where !app.presented.contains(window.id) && !app.opening.contains(window.id) {
            #if os(macOS) || os(iOS) || os(visionOS)
            if multipleWindows {
                app.opening.insert(window.id)
                openWindow(id: GuestSceneID.window, value: window.id)
                continue
            }
            #endif
            if window.id != app.windows.first?.id, !app.notShown.contains(window.id) {
                app.notShown.insert(window.id)
                ActionUIModel.shared.logger.log(
                    "actionUIAppLoadAndPresentWindow: this device shows one window; '\(window.id)' is not shown (present a sheet with actionUIPresentModal instead)",
                    .warning)
            }
        }
        if dismissed {
            app.presented.remove(windowUUID)
            #if os(macOS) || os(iOS) || os(visionOS)
            dismissWindow(id: GuestSceneID.window, value: windowUUID)
            #endif
        }
    }
}

/// One of the guest's windows: its JSON, from a file, an address or a string.
struct GuestWindowContent: View {
    let window: ActionUIGuestApp.Window

    var body: some View {
        content
            .modifier(GuestWindowTitle(title: window.title))
            .onAppear { GuestHandlers.windowWillPresent(window.id) }
    }

    @ViewBuilder private var content: some View {
        let logger = ActionUIModel.shared.logger
        switch window.source {
        case .url(let url) where url.isFileURL:
            FileLoadableView(fileURL: url, windowUUID: window.id, isContentView: true, logger: logger)
        case .url(let url):
            RemoteLoadableView(url: url, windowUUID: window.id, isContentView: true, logger: logger)
        case .json(let json):
            FileLoadableView(data: Data(json.utf8), sourceName: "\(window.id).json", windowUUID: window.id,
                             isContentView: true, logger: logger)
        }
    }
}

/// The window's title, when the guest gave one (the title bar on macOS).
private struct GuestWindowTitle: ViewModifier {
    let title: String?

    func body(content: Content) -> some View {
        if let title {
            content.navigationTitle(title)
        } else {
            content
        }
    }
}
