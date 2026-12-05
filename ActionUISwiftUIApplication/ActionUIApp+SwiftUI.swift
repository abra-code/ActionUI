// ActionUISwiftUIApplication/ActionUIApp+SwiftUI.swift
/*
 The C functions of ActionUIApp.h for a guest app under the SwiftUI shell (ActionUIGuestApp.swift):
 every function the header declares, so guest code written for the AppKit, Linux or Windows hosts
 links unchanged. The lifecycle setters and the window functions work as there. What a SwiftUI App
 does not have, or this shell does not do yet, logs a warning and does nothing: actionUIAppRun (the
 App runs the app), the menu bar, the alert and file panels (a guest uses actionUIPresentAlert of
 ActionUIC.h), the remote server, and on iOS terminating. They may be called from any thread.
*/

import SwiftUI
import ActionUI
import ActionUIAppHeaders

// MARK: - Lifecycle handlers

@c
public func actionUIAppSetWillFinishLaunchingHandler(_ handler: ActionUIAppLifecycleHandler?) {
    GuestHandlers.willFinishLaunching = handler
}

@c
public func actionUIAppSetDidFinishLaunchingHandler(_ handler: ActionUIAppLifecycleHandler?) {
    GuestHandlers.didFinishLaunching = handler
}

@c
public func actionUIAppSetWillBecomeActiveHandler(_ handler: ActionUIAppLifecycleHandler?) {
    GuestHandlers.willBecomeActive = handler
}

@c
public func actionUIAppSetDidBecomeActiveHandler(_ handler: ActionUIAppLifecycleHandler?) {
    GuestHandlers.didBecomeActive = handler
}

@c
public func actionUIAppSetWillResignActiveHandler(_ handler: ActionUIAppLifecycleHandler?) {
    GuestHandlers.willResignActive = handler
}

@c
public func actionUIAppSetDidResignActiveHandler(_ handler: ActionUIAppLifecycleHandler?) {
    GuestHandlers.didResignActive = handler
}

@c
public func actionUIAppSetWillTerminateHandler(_ handler: ActionUIAppLifecycleHandler?) {
    GuestHandlers.willTerminate = handler
}

/// Kept, and not called: a SwiftUI App cannot cancel the end of the app.
@c
public func actionUIAppSetShouldTerminateHandler(_ handler: ActionUIAppShouldTerminateHandler?) {
    GuestHandlers.shouldTerminate = handler
    if handler != nil {
        logWarning("actionUIAppSetShouldTerminateHandler: a SwiftUI App does not ask before it ends; the handler is not called")
    }
}

@c
public func actionUIAppSetWindowWillCloseHandler(_ handler: ActionUIAppWindowHandler?) {
    GuestHandlers.windowWillClose = handler
}

@c
public func actionUIAppSetWindowWillPresentHandler(_ handler: ActionUIAppWindowHandler?) {
    GuestHandlers.windowWillPresent = handler
}

// MARK: - The application

/// The name comes from the bundle on Apple systems.
@c
public func actionUIAppSetName(_ name: UnsafePointer<CChar>) {}

/// The bundle identifier is the application identifier on Apple systems.
@c
public func actionUIAppSetApplicationID(_ applicationID: UnsafePointer<CChar>) {}

/// The icon comes from the app's asset catalog on Apple systems.
@c
public func actionUIAppSetIcon(_ path: UnsafePointer<CChar>) {}

@c
public func actionUIAppSetResourceFolder(_ path: UnsafePointer<CChar>?) {
    ActionUIResourceFolder.path = path.map { String(cString: $0) }
}

/// Nothing to do: the SwiftUI App runs the app, and the guest's start function returns to it.
@c
public func actionUIAppRun() {
    logWarning("actionUIAppRun: the SwiftUI App runs the app; return from the start function instead")
}

@c
public func actionUIAppTerminate() {
    #if os(macOS)
    runOnMainActorSync { NSApplication.shared.terminate(nil) }
    #else
    logWarning("actionUIAppTerminate: an app on this system does not end itself")
    #endif
}

@c
public func actionUIAppLoadMenuBar(_ jsonString: UnsafePointer<CChar>?) {
    logWarning("actionUIAppLoadMenuBar: not available under the SwiftUI shell yet")
}

// MARK: - Windows

/// Opens the guest's window from a URL, an absolute path, or the name of a file among the app's
/// resources (the resource folder, then the bundle): a guest on a phone cannot know where its bundle is.
@c
public func actionUIAppLoadAndPresentWindow(_ urlString: UnsafePointer<CChar>, _ windowUUID: UnsafePointer<CChar>,
                                            _ title: UnsafePointer<CChar>?) {
    let address = String(cString: urlString)
    let uuid = String(cString: windowUUID)
    let windowTitle = title.map { String(cString: $0) }
    runOnMainActorSync {
        guard let url = guestWindowURL(address) else {
            ActionUIModel.shared.logger.log(
                "actionUIAppLoadAndPresentWindow: '\(address)' is not an address, a path or a resource of the app", .error)
            return
        }
        ActionUIGuestApp.shared.present(ActionUIGuestApp.Window(id: uuid, source: .url(url), title: windowTitle))
    }
}

@c
public func actionUIAppLoadAndPresentWindowFromJSON(_ jsonString: UnsafePointer<CChar>, _ windowUUID: UnsafePointer<CChar>,
                                                    _ title: UnsafePointer<CChar>?) {
    let json = String(cString: jsonString)
    let uuid = String(cString: windowUUID)
    let windowTitle = title.map { String(cString: $0) }
    runOnMainActorSync {
        ActionUIGuestApp.shared.present(ActionUIGuestApp.Window(id: uuid, source: .json(json), title: windowTitle))
    }
}

@c
public func actionUIAppCloseWindow(_ windowUUID: UnsafePointer<CChar>) {
    let uuid = String(cString: windowUUID)
    runOnMainActorSync { ActionUIGuestApp.shared.close(uuid) }
}

/// A window's address: a URL with a scheme as it is, an absolute path as a file, else a file among
/// the app's resources: the resource folder (actionUIAppSetResourceFolder), then the bundle's.
@MainActor
func guestWindowURL(_ address: String) -> URL? {
    if address.hasPrefix("/") {
        return URL(fileURLWithPath: address)
    }
    if let url = URL(string: address), url.scheme != nil {
        return url
    }
    let folders = [ActionUIResourceFolder.path, Bundle.main.resourcePath].compactMap { $0 }
    for folder in folders {
        let candidate = URL(fileURLWithPath: folder).appendingPathComponent(address)
        // A file only: a folder of that name would fail later, with no word of why.
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isFolder), !isFolder.boolValue {
            return candidate
        }
    }
    return nil
}

// MARK: - Alerts and file panels

@c
public func actionUIAppRunAlert(_ configJSON: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    logWarning("actionUIAppRunAlert: not available under the SwiftUI shell; use actionUIPresentAlert")
    return nil
}

@c
public func actionUIAppRunOpenPanel(_ configJSON: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    logWarning("actionUIAppRunOpenPanel: not available under the SwiftUI shell yet")
    return nil
}

@c
public func actionUIAppRunSavePanel(_ configJSON: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    logWarning("actionUIAppRunSavePanel: not available under the SwiftUI shell yet")
    return nil
}

// MARK: - The remote server (not under the SwiftUI shell)

@c
public func actionUIAppStartRemoteServer(_ socketPath: UnsafePointer<CChar>?) -> Bool {
    logWarning("actionUIAppStartRemoteServer: no remote server under the SwiftUI shell")
    return false
}

@c
public func actionUIAppStopRemoteServer() {}

@c
public func actionUIAppRemoteServerToken() -> UnsafePointer<CChar>? { nil }

@c
public func actionUIAppRemoteCopyServerToken(_ outToken: UnsafeMutablePointer<CChar>?, _ outTokenSize: Int) -> Bool { false }

@c
public func actionUIAppRemoteServerEndpoint() -> UnsafePointer<CChar>? { nil }

@c
public func actionUIAppRemoteEnablePerformAction() -> Bool { false }

@c
public func actionUIAppRemoteUnexportToken() -> Bool { false }

@c
public func actionUIAppRemoteMintToken(_ label: UnsafePointer<CChar>?, _ outToken: UnsafeMutablePointer<CChar>?,
                                       _ outTokenSize: Int) -> Bool { false }

@c
public func actionUIAppRemoteRevokeTokensWithLabel(_ label: UnsafePointer<CChar>?) {}
