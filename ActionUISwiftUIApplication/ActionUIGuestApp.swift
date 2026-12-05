// ActionUISwiftUIApplication/ActionUIGuestApp.swift
/*
 A SwiftUI App shell for app logic written in another language: Rust, C, C++, or anything with a C
 interface (the "guest"). The app's own Swift is two lines:

     @main struct MyApp: App {
         init() { ActionUIGuestApp.start(my_guest_start) }
         var body: some Scene { ActionUIGuestScene() }
     }

 The guest's start function registers its action handlers (ActionUIC.h) and lifecycle handlers, and
 opens its first window, with the same calls as under the AppKit host on macOS (ActionUIApp.h):
 actionUIAppLoadAndPresentWindow and the actionUIAppSet...Handler setters. So a guest's code is the
 same on a Mac and on a phone. It works on iOS, iPadOS, visionOS and macOS; on macOS it hosts a
 guest bundled in an app built with Xcode, while the AppKit host (ActionUIAppKitApplication) stays
 for programs that own main. An app links one of the two: both define the actionUIApp* functions.

 Unlike the AppKit host, nothing waits for actionUIAppRun: the SwiftUI App owns the run loop, and the
 guest's setup is one call from the App's init, before any scene exists.
*/

import SwiftUI
import ActionUI
import ActionUIAppHeaders

/// The guest's windows and lifecycle handlers: what the guest asked for, which the scenes show.
@MainActor
public final class ActionUIGuestApp: ObservableObject {
    public static let shared = ActionUIGuestApp()

    /// A window the guest asked for, by its window UUID.
    struct Window: Identifiable, Equatable {
        enum Source: Equatable {
            case url(URL)
            case json(String)
        }
        let id: String
        let source: Source
        let title: String?
    }

    /// The windows in the order the guest opened them: the first is the main scene's content.
    @Published private(set) var windows: [Window] = []
    private var started = false
    private var launched = false

    private init() {
        // The system's last word before the app ends (it may not come on iOS, which usually suspends
        // an app and ends it later without telling it).
        #if os(macOS)
        let terminating: Notification.Name? = NSApplication.willTerminateNotification
        #elseif os(watchOS)
        let terminating: Notification.Name? = nil
        #else
        let terminating: Notification.Name? = UIApplication.willTerminateNotification
        #endif
        if let terminating {
            NotificationCenter.default.addObserver(forName: terminating, object: nil, queue: .main) { _ in
                GuestHandlers.willTerminate?()
            }
        }
    }

    /// Runs the guest's start function once, from the App's init, before any scene exists (a Scene's
    /// init can run more than once). Then the will-finish-launching handler, if the guest set one.
    public static func start(_ start: () -> Void) {
        let app = shared
        guard !app.started else {
            ActionUIModel.shared.logger.log("ActionUIGuestApp.start: the guest was started already", .warning)
            return
        }
        app.started = true
        start()
        GuestHandlers.willFinishLaunching?()
    }

    /// For tests: no windows, not started, not launched, no handlers.
    func resetForTesting() {
        windows = []
        presented = []
        opening = []
        notShown = []
        started = false
        launched = false
        GuestHandlers.resetForTesting()
    }

    // MARK: - Windows

    func present(_ window: Window) {
        if let index = windows.firstIndex(where: { $0.id == window.id }) {
            windows[index] = window
        } else {
            windows.append(window)
        }
    }

    /// The window UUIDs on screen now, and those asked to open and not on screen yet: the scenes
    /// open the guest's windows that are in neither.
    var presented: Set<String> = []
    var opening: Set<String> = []
    /// The windows a one-window device could not show, warned about once each.
    var notShown: Set<String> = []

    func close(_ windowUUID: String) {
        guard windows.contains(where: { $0.id == windowUUID }) else {
            ActionUIModel.shared.logger.log("actionUIAppCloseWindow: no window '\(windowUUID)'", .warning)
            return
        }
        forget(windowUUID)
    }

    /// The user closed a window of the guest's (macOS): as if the guest closed it, with no warning
    /// when the guest closed it already.
    func closedByUser(_ windowUUID: String) {
        guard window(windowUUID) != nil else { return }
        forget(windowUUID)
    }

    private func forget(_ windowUUID: String) {
        // Out of the list before the handler, as under the AppKit host: a window the handler opens
        // again under the same UUID stays.
        windows.removeAll { $0.id == windowUUID }
        // Opened again under this UUID, it is a new window: opened, or warned about, anew.
        opening.remove(windowUUID)
        notShown.remove(windowUUID)
        GuestHandlers.windowWillClose(windowUUID)
        // The window's ActionUI model goes after the handler, which may read its values, and after
        // this turn of the run loop. Not when the guest opened a window under the same UUID again by
        // then: its view keeps the model, and would show nothing without it.
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard self.window(windowUUID) == nil else { return }
                ActionUIModel.shared.removeWindow(windowUUID)
            }
        }
    }

    func window(_ windowUUID: String) -> Window? {
        windows.first { $0.id == windowUUID }
    }

    // MARK: - Lifecycle

    /// The first scene appeared: the app finished launching.
    func sceneAppeared() {
        guard !launched else { return }
        launched = true
        GuestHandlers.didFinishLaunching?()
    }

    /// The app's scene phase changed: the macOS names for the same moments. Becoming active is
    /// will then did, after the launch finished; leaving active (to inactive, or straight to the
    /// background) is will then did resign. The background itself has no handler of its own.
    func phaseChanged(from old: ScenePhase, to new: ScenePhase) {
        if new == .active, old != .active {
            // The launch finishes first, as under the AppKit host: on macOS the scene can be active
            // before its first view appears.
            sceneAppeared()
            GuestHandlers.willBecomeActive?()
            GuestHandlers.didBecomeActive?()
        } else if old == .active, new != .active {
            GuestHandlers.willResignActive?()
            GuestHandlers.didResignActive?()
        }
    }
}

/// The guest's C handlers. Set from any thread through the C setters, called on the main thread.
enum GuestHandlers {
    nonisolated(unsafe) static var willFinishLaunching: ActionUIAppLifecycleHandler?
    nonisolated(unsafe) static var didFinishLaunching: ActionUIAppLifecycleHandler?
    nonisolated(unsafe) static var willBecomeActive: ActionUIAppLifecycleHandler?
    nonisolated(unsafe) static var didBecomeActive: ActionUIAppLifecycleHandler?
    nonisolated(unsafe) static var willResignActive: ActionUIAppLifecycleHandler?
    nonisolated(unsafe) static var didResignActive: ActionUIAppLifecycleHandler?
    nonisolated(unsafe) static var willTerminate: ActionUIAppLifecycleHandler?
    nonisolated(unsafe) static var shouldTerminate: ActionUIAppShouldTerminateHandler?
    nonisolated(unsafe) static var windowWillClose: ActionUIAppWindowHandler?
    nonisolated(unsafe) static var windowWillPresent: ActionUIAppWindowHandler?

    static func resetForTesting() {
        willFinishLaunching = nil
        didFinishLaunching = nil
        willBecomeActive = nil
        didBecomeActive = nil
        willResignActive = nil
        didResignActive = nil
        willTerminate = nil
        shouldTerminate = nil
        windowWillClose = nil
        windowWillPresent = nil
    }

    static func windowWillClose(_ windowUUID: String) {
        guard let handler = windowWillClose else { return }
        windowUUID.withCString { handler($0) }
    }

    static func windowWillPresent(_ windowUUID: String) {
        guard let handler = windowWillPresent else { return }
        windowUUID.withCString { handler($0) }
    }
}

/// Runs `operation` on the main thread and returns its result: at once on the main thread, else
/// waiting for it there. The C functions may be called from any thread.
func runOnMainActorSync<T>(_ operation: @MainActor () -> T) -> T {
    nonisolated(unsafe) var result: T!
    if Thread.isMainThread {
        MainActor.assumeIsolated { result = operation() }
    } else {
        DispatchQueue.main.sync {
            MainActor.assumeIsolated { result = operation() }
        }
    }
    return result
}

/// Logs a warning on the main thread, from any thread.
func logWarning(_ message: String) {
    runOnMainActorSync { ActionUIModel.shared.logger.log(message, .warning) }
}
