// ActionUIWinUIApplication/ActionUIApp.swift
/*
 The actionUIApp* C functions on Windows, over WinUIApplication: the same names and signatures as
 ActionUIAppKitApplication's on Apple and ActionUIAdwaitaApplication's on Linux (prototypes in
 ActionUIAppKitApplication/include/ActionUIApp.h), so one host program (Python, Rust, Node, C) runs on
 all three. In ActionUI.dll with the C adapter, so both reach the same ActionUI.

 - Handlers, the name, the icon and the resource folder are set before actionUIAppRun, from the main
   thread. Before the run, a call that must wait for the main thread is refused from any other thread
   and logged there: the main thread runs no main queue yet, so the call would wait forever. Once the
   run has begun, any thread may call them (the call waits for the main thread). As on Linux.
 - actionUIAppRun runs the application on the calling thread, which must be the main thread, and
   returns when it ends. Windows presented before it wait for the start.
 - actionUIAppSetApplicationID sets the process's AppUserModelID as the application starts, so the
   taskbar groups its windows under their own icon (WinUIApplication.applicationID); set it before the run.

 - actionUIAppRunAlert, actionUIAppRunOpenPanel and actionUIAppRunSavePanel wait for the user's answer,
   the application running underneath (AppPanels).

 - The remote server (ActionUIRemote) starts from any thread, before the run or during it, and stops
   when the run ends. On Windows it serves a named pipe and puts nothing in the environment: a host
   gives a child it starts the endpoint (actionUIAppRemoteServerEndpoint) and a token of its own
   (actionUIAppRemoteMintToken). ActionUIRemote/PROTOCOL.md, "On Windows".

 - actionUIAppLoadMenuBar's commands show in a menu bar across the top of every window (AppCommands on
   WinUI): File, Edit, Format, View, each CommandMenu, Tools, Window and Help, each when it has items.
*/

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import Dispatch
import Synchronization
import ucrt
import ActionUI
import ActionUIAppServices
import ActionUIAppHeaders
import ActionUIRemote

// MARK: - Main thread

private let mainQueueKey: DispatchSpecificKey<Bool> = {
    let key = DispatchSpecificKey<Bool>()
    DispatchQueue.main.setSpecific(key: key, value: true)
    return key
}()

private var isMainThread: Bool {
    DispatchQueue.getSpecific(key: mainQueueKey) == true
}

/// True from just before actionUIAppRun runs the application until it returns: then the main thread
/// runs the main queue (MainLoopBridge) and another thread may wait for it.
private let applicationRuns = Atomic<Bool>(false)

/// The name actionUIAppSetName set, readable from any thread: the remote server answers
/// `actionui.hello` with it, and it may be started from a worker before the run.
private let appName = Mutex<String?>(nil)

/// Runs `operation` on the main actor: at once on the main thread, else queued there.
private func runOnMainActorAsync(_ operation: @escaping @MainActor () -> Void) {
    if isMainThread {
        MainActor.assumeIsolated { operation() }
    } else {
        DispatchQueue.main.async {
            MainActor.assumeIsolated { operation() }
        }
    }
}

/// Runs `operation` on the main actor and waits for it. From another thread before the run it is
/// refused and logged on that thread: nothing runs the main queue yet, so waiting would never end.
private func runOnMainActorSync(_ function: String = #function, _ operation: @MainActor () -> Void) {
    if isMainThread {
        MainActor.assumeIsolated { operation() }
    } else if applicationRuns.load(ordering: .acquiring) {
        DispatchQueue.main.sync {
            MainActor.assumeIsolated { operation() }
        }
    } else {
        ConsoleLogger(maxLevel: .error).log("\(function): refused from a thread other than the main thread before actionUIAppRun", .error)
    }
}

// MARK: - Lifecycle handlers

@c
public func actionUIAppSetWillFinishLaunchingHandler(_ handler: ActionUIAppLifecycleHandler?) {
    runOnMainActorSync { WinUIApplication.shared.handlers.willFinishLaunching = handler.map { call in { call() } } }
}

@c
public func actionUIAppSetDidFinishLaunchingHandler(_ handler: ActionUIAppLifecycleHandler?) {
    runOnMainActorSync { WinUIApplication.shared.handlers.didFinishLaunching = handler.map { call in { call() } } }
}

@c
public func actionUIAppSetWillBecomeActiveHandler(_ handler: ActionUIAppLifecycleHandler?) {
    runOnMainActorSync { WinUIApplication.shared.handlers.willBecomeActive = handler.map { call in { call() } } }
}

@c
public func actionUIAppSetDidBecomeActiveHandler(_ handler: ActionUIAppLifecycleHandler?) {
    runOnMainActorSync { WinUIApplication.shared.handlers.didBecomeActive = handler.map { call in { call() } } }
}

@c
public func actionUIAppSetWillResignActiveHandler(_ handler: ActionUIAppLifecycleHandler?) {
    runOnMainActorSync { WinUIApplication.shared.handlers.willResignActive = handler.map { call in { call() } } }
}

@c
public func actionUIAppSetDidResignActiveHandler(_ handler: ActionUIAppLifecycleHandler?) {
    runOnMainActorSync { WinUIApplication.shared.handlers.didResignActive = handler.map { call in { call() } } }
}

@c
public func actionUIAppSetWillTerminateHandler(_ handler: ActionUIAppLifecycleHandler?) {
    runOnMainActorSync { WinUIApplication.shared.handlers.willTerminate = handler.map { call in { call() } } }
}

@c
public func actionUIAppSetShouldTerminateHandler(_ handler: ActionUIAppShouldTerminateHandler?) {
    runOnMainActorSync { WinUIApplication.shared.handlers.shouldTerminate = handler.map { call in { call() } } }
}

@c
public func actionUIAppSetWindowWillCloseHandler(_ handler: ActionUIAppWindowHandler?) {
    runOnMainActorSync {
        WinUIApplication.shared.handlers.windowWillClose = handler.map { call in { uuid in uuid.withCString { call($0) } } }
    }
}

@c
public func actionUIAppSetWindowWillPresentHandler(_ handler: ActionUIAppWindowHandler?) {
    runOnMainActorSync {
        WinUIApplication.shared.handlers.windowWillPresent = handler.map { call in { uuid in uuid.withCString { call($0) } } }
    }
}

// MARK: - The application

/// The application's name: a window's title when none is given.
@c
public func actionUIAppSetName(_ name: UnsafePointer<CChar>) {
    let swiftName = String(cString: name)
    runOnMainActorSync {
        // In here, so a refused call (from a worker before the run) leaves the name unchanged.
        appName.withLock { $0 = swiftName }
        WinUIApplication.shared.name = swiftName
    }
}

/// The application's identifier: the process's AppUserModelID once the application starts (set it before
/// the run; WinUIApplication.applicationID).
@c
public func actionUIAppSetApplicationID(_ applicationID: UnsafePointer<CChar>) {
    let swiftID = String(cString: applicationID)
    runOnMainActorSync { WinUIApplication.shared.applicationID = swiftID }
}

/// The windows' icon: the path of an image file, or the name of an image in the app's Assets folder.
@c
public func actionUIAppSetIcon(_ path: UnsafePointer<CChar>) {
    let swiftPath = String(cString: path)
    runOnMainActorSync { WinUIApplication.shared.icon = swiftPath }
}

/// The folder of the app's resources, whose ActionUI JSON is the app's own (by default the running
/// program's folder). An interpreted host, whose program is the interpreter, passes its script's
/// folder; NULL: back to the program's folder.
@c
public func actionUIAppSetResourceFolder(_ path: UnsafePointer<CChar>?) {
    let swiftPath = path.map { String(cString: $0) }
    runOnMainActorSync { WinUIApplication.shared.resourceFolder = swiftPath }
}

// MARK: - Preferences and folders

// The app's preferences and folders (ActionUIApp.h), kept by ActionUIAppServices: preferences.json and the
// app's own files in %LOCALAPPDATA%\<name>, <name> the application ID (actionUIAppSetApplicationID), else
// the program's name. Any thread: a problem is logged on the main thread's next turn, not waited for, as
// waiting would block a worker the main thread may be waiting on.

private func logPreferencesProblem(_ message: String) {
    runOnMainActorAsync { ActionUIModel.shared.logger.log(message, .warning) }
}

/// The preferences store, with a damaged file logged once; nil (logged) when %LOCALAPPDATA% is not set.
private func preferencesStore(_ function: String) -> PreferencesStore? {
    guard let store = AppPreferences.store else {
        logPreferencesProblem("\(function): %LOCALAPPDATA% is not set, so the preferences have no folder")
        return nil
    }
    if store.takeDamageReport() {
        logPreferencesProblem("\(function): \(store.filePath) could not be read as a JSON object of strings; it reads as no preferences and is renamed \(PreferencesStore.damagedFileName) at the next change")
    }
    return store
}

@c
public func actionUIAppGetPreference(_ key: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    guard let key, key.pointee != 0 else { return nil }
    guard let value = preferencesStore("actionUIAppGetPreference")?.string(forKey: String(cString: key)) else { return nil }
    // The C runtime's strdup (its POSIX name is deprecated): actionUIFreeString frees it.
    return value.withCString { _strdup($0) }
}

@c
public func actionUIAppSetPreference(_ key: UnsafePointer<CChar>?, _ value: UnsafePointer<CChar>?) -> Bool {
    guard let key, key.pointee != 0 else { return false }
    guard let store = preferencesStore("actionUIAppSetPreference") else { return false }
    do {
        try store.set(value.map { String(cString: $0) }, forKey: String(cString: key))
        return true
    } catch {
        logPreferencesProblem("actionUIAppSetPreference: \(store.filePath) could not be saved: \(error)")
        return false
    }
}

@c
public func actionUIAppGetResourceFolder() -> UnsafeMutablePointer<CChar>? {
    // The first folder resources are looked up in (WinUIApplication.resourceFolders), from any thread.
    guard let folder = AppFolders.firstResourceFolder() else { return nil }
    return folder.withCString { _strdup($0) }
}

@c
public func actionUIAppGetDataFolder() -> UnsafeMutablePointer<CChar>? {
    do {
        return try AppPlaces.dataFolder().withCString { _strdup($0) }
    } catch {
        logPreferencesProblem("actionUIAppGetDataFolder: the app's data folder could not be made: \(error)")
        return nil
    }
}

/// The bytes of a file among the app's resources, by its name with its extension, from the first resource
/// folder that has it (AppFolders: the host's folder alone, else the program's Resources folder, then the
/// program's folder), from any thread. A NUL follows them, so actionUIFreeString frees them; *outLength is
/// their count without it. NULL (and *outLength 0) when there is no such file, the name is not a plain file
/// name (a separator, a drive or stream colon, a device's name), or the file cannot be read.
@c
public func actionUIAppReadResource(_ name: UnsafePointer<CChar>?,
                                    _ outLength: UnsafeMutablePointer<Int>?) -> UnsafeMutablePointer<CChar>? {
    outLength?.pointee = 0
    guard let name, name.pointee != 0,
          let path = AppFolders.resourceFromAnyThread(String(cString: name)),
          let copy = AppResourceFile.copyBytes(atPath: path) else {
        return nil
    }
    outLength?.pointee = copy.count
    return copy.bytes
}

/// Runs the application until it ends. Must be called from the main thread; from another thread it
/// is refused and logged.
@c
public func actionUIAppRun() {
    guard isMainThread else {
        // Printed here, not queued for the main thread's logger: the main thread is not running the
        // application, so nothing may ever run the main queue to show it.
        ConsoleLogger(maxLevel: .error).log("actionUIAppRun must be called from the main thread; refused", .error)
        return
    }
    // A run from a handler while the application runs is refused by run(); it must not clear the flag
    // of the run still going on.
    let alreadyRunning = applicationRuns.exchange(true, ordering: .acquiringAndReleasing)
    MainActor.assumeIsolated {
        _ = WinUIApplication.shared.run()
    }
    if !alreadyRunning {
        applicationRuns.store(false, ordering: .releasing)
        // After the willTerminate handler (in the run), so it could still use the bridge. The C
        // function, not ActionUIRemoteServer.stopShared(): it also forgets the endpoint and token it
        // hands out, which a host that goes on after the run would otherwise still read.
        actionUIRemoteStopServer()
    }
}

/// Ends the application, unless the shouldTerminate handler says no.
@c
public func actionUIAppTerminate() {
    runOnMainActorAsync { WinUIApplication.shared.terminate() }
}

/// Adds the CommandMenu and CommandGroup elements in `jsonString` (an array of them; NULL: none) to the
/// menu bar every window shows (WinUIApplication.loadMenuBar). From any thread once the run has begun;
/// before it, from the main thread.
@c
public func actionUIAppLoadMenuBar(_ jsonString: UnsafePointer<CChar>?) {
    let json = jsonString.map { String(cString: $0) }
    runOnMainActorSync { _ = WinUIApplication.shared.loadMenuBar(json: json) }
}

// MARK: - Windows

/// Loads the ActionUI JSON at `urlString` into a new window: a file URL, an http or https URL, an
/// absolute path (a drive, root or network path), or the name (or relative path) of a file among the
/// app's resources ("Root.json"), looked up in the resource folder, then the program's Resources
/// folder and its folder (WindowAddress), as the Apple hosts look a name up. `title` NULL: the file's
/// name.
@c
public func actionUIAppLoadAndPresentWindow(_ urlString: UnsafePointer<CChar>,
                                            _ windowUUID: UnsafePointer<CChar>,
                                            _ title: UnsafePointer<CChar>?) {
    let swiftURL = String(cString: urlString)
    let swiftUUID = String(cString: windowUUID)
    let swiftTitle = title.map { String(cString: $0) }
    runOnMainActorSync {
        let folders = [ActionUIResourceFolder.path].compactMap { $0 } + AppFolders.programFolders()
        guard let address = WindowAddress.resolve(swiftURL, resourceFolders: folders) else {
            ActionUIModel.shared.logger.log(
                "actionUIAppLoadAndPresentWindow: '\(swiftURL)' is not an address, a path or a resource of the app", .error)
            return
        }
        WinUIApplication.shared.presentWindow(url: address, windowUUID: swiftUUID, title: swiftTitle)
    }
}

/// Loads the ActionUI JSON in `jsonString` into a new window. `title` NULL: the application's
/// name.
@c
public func actionUIAppLoadAndPresentWindowFromJSON(_ jsonString: UnsafePointer<CChar>,
                                                    _ windowUUID: UnsafePointer<CChar>,
                                                    _ title: UnsafePointer<CChar>?) {
    let json = String(cString: jsonString)
    let swiftUUID = String(cString: windowUUID)
    let swiftTitle = title.map { String(cString: $0) }
    runOnMainActorSync {
        WinUIApplication.shared.presentWindow(json: json, windowUUID: swiftUUID, title: swiftTitle)
    }
}

/// Closes the window showing `windowUUID`; the windowWillClose handler fires.
@c
public func actionUIAppCloseWindow(_ windowUUID: UnsafePointer<CChar>) {
    let swiftUUID = String(cString: windowUUID)
    runOnMainActorAsync { WinUIApplication.shared.closeWindow(swiftUUID) }
}

// MARK: - The alert (AppPanels)

/// The chosen button's title, or nil when the alert closed unanswered; the caller frees it with
/// actionUIFreeString.
@c
public func actionUIAppRunAlert(_ configJSON: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    let json = configJSON.map { String(cString: $0) }
    var chosen: String?
    runOnMainActorSync { chosen = AppPanels.runAlert(json: json) }
    // The C runtime's strdup (its POSIX name is deprecated): actionUIFreeString frees it.
    return chosen.map { title in title.withCString { _strdup($0) } }
}

// MARK: - File panels (AppPanels)

/// A JSON array of the chosen paths, or nil when the panel was canceled; the caller frees it with
/// actionUIFreeString.
@c
public func actionUIAppRunOpenPanel(_ configJSON: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    let json = configJSON.map { String(cString: $0) }
    var chosen: [String]?
    runOnMainActorSync { chosen = AppPanels.runOpenPanel(json: json) }
    guard let chosen, let paths = try? ActionUIJSON.string(from: chosen) else { return nil }
    return paths.withCString { _strdup($0) }
}

/// The chosen path, or nil when the panel was canceled; the caller frees it with actionUIFreeString.
@c
public func actionUIAppRunSavePanel(_ configJSON: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    let json = configJSON.map { String(cString: $0) }
    var chosen: String?
    runOnMainActorSync { chosen = AppPanels.runSavePanel(json: json) }
    return chosen.map { path in path.withCString { _strdup($0) } }
}

// MARK: - The remote server

/// Starts the remote server on the pipe `socketPath` (`\\.\pipe\...`), or on a new pipe of its own
/// when it is NULL (`\\.\pipe\actionui-<process id>-<random>`). Nothing goes into the environment on
/// Windows: give a child the endpoint and a token of its own. `actionui.hello` answers with the name set
/// with actionUIAppSetName. Safe from any thread; false when a server is already running or the pipe
/// could not be made (logged).
@c
public func actionUIAppStartRemoteServer(_ socketPath: UnsafePointer<CChar>?) -> CBool {
    guard let name = appName.withLock({ $0 }) else {
        return actionUIRemoteStartServer(socketPath, nil, nil)
    }
    return name.withCString { actionUIRemoteStartServer(socketPath, $0, nil) }
}

/// Stops the server and closes its connections.
@c
public func actionUIAppStopRemoteServer() {
    actionUIRemoteStopServer()
}

/// The token the running server requires, or NULL when it requires none; owned by the library and
/// valid until the next start or stop.
@c
public func actionUIAppRemoteServerToken() -> UnsafePointer<CChar>? {
    return actionUIRemoteServerToken()
}

/// The same token, copied into the caller's buffer under the library's lock: what a host with more
/// than one thread should use (a concurrent stop frees the buffer the pointer form returns).
@c
public func actionUIAppRemoteCopyServerToken(_ outToken: UnsafeMutablePointer<CChar>?, _ outTokenSize: Int) -> CBool {
    return actionUIRemoteCopyServerToken(outToken, outTokenSize)
}

/// Turn on the running server's `actionui.performAction`, which fires an element's action as a click
/// would, for a test harness. Off until this is called; it ends with the server. False when no server
/// is running.
@c
public func actionUIAppRemoteEnablePerformAction() -> CBool {
    return actionUIRemoteEnablePerformAction()
}

/// The pipe name of the running server, or NULL when none is running; owned by the library and valid
/// until the next start or stop.
@c
public func actionUIAppRemoteServerEndpoint() -> UnsafePointer<CChar>? {
    return actionUIRemoteServerEndpoint()
}

/// Removes `ACTIONUI_REMOTE_TOKEN` from this process's environment. The server never puts it there on
/// Windows, so this is false unless the host (or its parent) did. The token stays valid.
@c
public func actionUIAppRemoteUnexportToken() -> CBool {
    return actionUIRemoteUnexportToken()
}

/// Mint a new token for the running server under `label`, for one child or one piece of work, and
/// write it, NUL-terminated, to `outToken` (128 bytes is always enough). Withdraw it with
/// `actionUIAppRemoteRevokeTokensWithLabel` when that work ends. False when no server is running, the
/// label is empty, or the buffer is too small.
@c
public func actionUIAppRemoteMintToken(_ label: UnsafePointer<CChar>?, _ outToken: UnsafeMutablePointer<CChar>?,
                                       _ outTokenSize: Int) -> CBool {
    return actionUIRemoteMintToken(label, outToken, outTokenSize)
}

/// Withdraw every token minted under `label`; a connection that presented one is refused from its
/// next request.
@c
public func actionUIAppRemoteRevokeTokensWithLabel(_ label: UnsafePointer<CChar>?) {
    actionUIRemoteRevokeTokensWithLabel(label)
}
