// ActionUIWinUIApplication/WinUIApplication.swift
/*
 The application on Windows: WinUI's Application, its windows and its lifecycle, which the
 actionUIApp* C functions drive (on Apple ActionUIAppKitApplication does this with NSApplication, on
 Linux AdwaitaApplication with an AdwApplication). Public, for them and for Swift programs.

 - run() attaches the Windows App SDK runtime, starts WinUI on the calling thread (with
   MainLoopBridge, so main-actor work runs) and returns when the application ends. It runs once in a
   process (WinUI starts once); a second run is refused and logged.
 - Windows presented before the application has started wait, and appear when it starts, after the
   willFinishLaunching handler and before didFinishLaunching, as on Linux.
 - A window holds a UI from ActionUI JSON, its root element's box as the window's content. It opens at
   the UI's size (WinUIWindow.openingSize: its measured size, no wider than 900 unless its
   minimum needs more, at least 418 tall when it grows vertically, 480 x 320 when too small to say),
   or the size given, measured again once the content has loaded and grown to what the content needs
   (WinUIWindow.fit and fittingSize); it is cloaked until then. Its title is the one given, else the
   application's name.
 - A file's ActionUI JSON is loaded as from that file, so it is the app's own only inside the app's
   resources (JSONContentOrigin); JSON the host passes is the host's own. If the host set a resource
   folder, a file opened from the program's folder is not the app's own (WindowAddress). A window from an http or https
   address opens at once, as on Apple and Linux: at 900 x 418 (the content size a SwiftUI WindowGroup
   opens at), with a spinner, and windowWillPresent fires then, before its JSON is there. The JSON loads
   (RemoteFetch: the cap on ActionUI JSON, 120 seconds, redirects only to http and https) into that
   window, judged by the address it finally came from; the window keeps its size unless the content needs
   more. Closing the UUID meanwhile drops the load, presenting it again replaces the window and the load.
   ActionUI JSON that cannot be loaded is logged and shown as its error text in the window, as on Apple.
 - Closing a window (by the user or closeWindow) fires windowWillClose, then its model is removed.
   The user closing the last window asks shouldTerminate (false
   keeps the window open), then ends the application; the host closing it (closeWindow) does not, so a host can close one window before
   opening the next, as on Apple and Linux. Presenting a window
   again under the same UUID replaces it, with no windowWillClose, as on Linux.
 - renderOffscreen builds a prepared window as presentWindow(prepared:) does and draws it where the user
   never sees it (OffscreenWindow).
 - terminate() asks shouldTerminate, then closes every window (each firing windowWillClose) and ends
   the run; willTerminate fires as the run ends.

 - An alert or a file panel (AppPanels) opens over the active window, else the one presented last, and
   returns nil when that window closes under it or the application terminates.

 - A WindowGroup at the root of a window's ActionUI JSON is read as on Linux (WinUIWindow): its title is
   the window's when the host gives none, and its commands, when the JSON is the app's own, join the menu
   bar with its first window and leave with its last.
 - Commands the host loads (loadMenuBar) show in a menu bar across the top of every window, made for
   each window (AppCommands on WinUI); a window presented after the load opens that much taller, so its
   content keeps its size. Exit terminates (asking shouldTerminate), About shows the application's name
   in an alert.

 - Active state: the application is active while the window the user works in is one of its own (an
   ActionUI window, a file dialog over one), from Windows' foreground events
   (actionUIWinUIForegroundWatchAdd). Windows has no "will" events, so willBecomeActive and
   willResignActive fire just before their "did" events. The state is settled on the main queue's next
   turn, so moving between the application's own windows changes nothing; as on Linux.
 - windowWillPresent fires once the window has its content (the ActionUI JSON loaded, its models
   there), just before it is sized and shown, as on Apple and Linux: the handler can set the window's
   values. A window from an address is the exception: it fires as the window opens with its spinner.

 - The icon (icon) shows in every window's title bar, Alt+Tab and the taskbar: the path of an image
   file (an .ico, or a PNG, JPEG, BMP, GIF or TIFF; not SVG), or the name of an image in the Assets
   folder at the app's root (AppFolders.asset), as Linux finds one there; set at any time.
 - The taskbar groups the application's windows under its own button, which shows their icon: as it
   starts (after willFinishLaunching, before any window), the process gets the AppUserModelID set
   (applicationID), else one made from the name, unless it has a package identity or its host set one
   (actionUIWinUISetAppUserModelID). Without it an interpreter's windows (python.exe) are grouped as
   that program, with its icon. With neither an ID nor a name, Windows groups them by program.
   A host that fills its own WinUI windows (it does not run this application) keeps its own ID.
 - A window opens no larger than the work area of its display (the screen less the taskbar), and
   within it, as macOS keeps a window on its screen: a larger content is laid out in what it has.

 Not yet: a window that is already open when commands are first loaded keeps its size, so its
 content gives the bar its room.
*/

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import ActionUI
import ActionUIAppServices
import CWinUI
import Dispatch
import WinSDK

@MainActor
public final class WinUIApplication {
    public static let shared = WinUIApplication()

    /// Removes the current folder from the places Windows searches for a DLL loaded by name, for the whole
    /// process, so a file named like a DLL in the folder the program was started in is never loaded. Call
    /// it first in a program's start; ActionUI never changes the process's DLL search on its own.
    @discardableResult
    public static func removeCurrentFolderFromDLLSearch() -> Bool {
        actionUIWinUIRemoveCurrentFolderFromDLLSearch()
    }

    /// The host's lifecycle handlers (actionUIAppSet...Handler).
    public struct Handlers {
        public var willFinishLaunching: (() -> Void)?
        public var didFinishLaunching: (() -> Void)?
        public var willBecomeActive: (() -> Void)?
        public var didBecomeActive: (() -> Void)?
        public var willResignActive: (() -> Void)?
        public var didResignActive: (() -> Void)?
        public var willTerminate: (() -> Void)?
        public var shouldTerminate: (() -> Bool)?
        public var windowWillClose: ((String) -> Void)?
        public var windowWillPresent: ((String) -> Void)?

        public init() {}
    }

    public var handlers = Handlers()
    /// The application's name: a window's title when none is given.
    public var name: String?
    /// The application's identifier (reverse DNS, as on Apple and Linux): the process's AppUserModelID, set
    /// as the application starts (see the header); nil: one made from the name.
    public var applicationID: String? {
        // The app's folders are named after it (ActionUIAppServices).
        didSet { AppPlaces.applicationID = applicationID }
    }
    /// The windows' icon: the path of an image file, or the name of an image in the app's Assets folder
    /// (see the header); nil: Windows' own. Every open window takes a new one, or Windows' own again.
    public var icon: String? {
        didSet {
            guard icon != oldValue else { return }
            reportedIcon = false
            for shown in windows.values {
                if let icon, !icon.isEmpty {
                    applyIcon(to: shown.window)
                } else if !actionUIWinUIWindowSetIconFile(shown.window.pointer, nil) {
                    ActionUIModel.shared.logger.log("WinUIApplication: \(WinUIError.last("giving a window Windows' own icon again"))", .warning)
                }
            }
        }
    }
    /// Whether a failure to show the icon was logged (once for each icon set).
    private var reportedIcon = false
    /// For a host with work to do when no window is open, such as a server: the application goes on when
    /// the user closes the last window, until terminate. As on Linux.
    public var keepsRunningWithoutWindows = false

    /// Whether windows can show here: the process is in a window station the user sees (not a service's or
    /// a remote shell's, where WinUI's windows have no desktop).
    public var hasDisplay: Bool {
        guard let station = GetProcessWindowStation() else { return false }
        var flags = USEROBJECTFLAGS()
        var needed: DWORD = 0
        guard GetUserObjectInformationW(UnsafeMutableRawPointer(station), Int32(UOI_FLAGS), &flags,
                                        DWORD(MemoryLayout<USEROBJECTFLAGS>.size), &needed) else { return false }
        return flags.dwFlags & DWORD(WSF_VISIBLE) != 0
    }

    /// How a prepared window shows (presentWindow(prepared:)), as on Linux.
    public struct WindowOptions: Sendable {
        /// A line shown first in the title bar, before the window's title, whatever its JSON does; nil or
        /// empty: none.
        public var subtitle: String?
        /// The size of the window's content; nil opens it at its content's own size. A width or height of
        /// zero or less keeps the content's own size for that side.
        public var contentSize: (width: Int, height: Int)?
        /// Whether the user can resize the window.
        public var isResizable = true
        /// Whether the window takes the focus as it opens; false opens it in front of the other programs'
        /// windows and leaves the focus where it is.
        public var activates = true
        /// Where the window's frame opens: its top-left corner in screen pixels, as position(windowUUID:)
        /// gives it. nil, or a place that would leave the title bar on no monitor: where Windows puts it.
        public var position: (x: Int32, y: Int32)?
        /// The yellow and black mark above the window's content (WinUIApplication+Mark.swift); nil: none.
        public var mark: WindowMark?
        /// Sees the keys pressed in the window before anything in it does (WinUIApplication+Keys.swift); nil: none.
        public var keys: WindowKeys?
        /// Whether the window opens with the keyboard focus in its first text field, if it has one.
        public var focusesFirstTextField = false

        public init(subtitle: String? = nil, contentSize: (width: Int, height: Int)? = nil, isResizable: Bool = true,
                    activates: Bool = true, position: (x: Int32, y: Int32)? = nil, mark: WindowMark? = nil) {
            self.subtitle = subtitle
            self.contentSize = contentSize
            self.isResizable = isResizable
            self.activates = activates
            self.position = position
            self.mark = mark
        }
    }

    /// ActionUI JSON loaded into its window's model and not shown yet: what loaded it said is in `error`
    /// (nil when it loaded), so a host can refuse it before any WinUI object is made. Shows once.
    public final class PreparedWindow {
        public let windowUUID: String
        public let error: String?
        /// The error `error` says, shown in the window as a load error is (not its text again).
        fileprivate let failure: (any Error)?
        var isUsed = false

        fileprivate init(windowUUID: String, error: String?, failure: (any Error)?) {
            self.windowUUID = windowUUID
            self.error = error
            self.failure = failure
        }
    }
    /// The folder of the app's resources (ActionUIResourceFolder): set before the first window loads,
    /// as the configuration it is part of is fixed then.
    public var resourceFolder: String? {
        get { ActionUIResourceFolder.path }
        set { ActionUIResourceFolder.path = newValue }
    }

    /// The folders the app's resources are looked up in, in order: the resourceFolder alone when one is
    /// set; else the program's Resources folder when it has one, then the program's folder. The same
    /// folders hold the app's trusted files. Empty only when Windows cannot tell the program's folder.
    public var resourceFolders: [String] { AppFolders.resourceFolders() }

    /// One window on screen: its WinUI window and the tree of its ActionUI JSON.
    @MainActor private final class Shown {
        let window: WinUIObject
        /// The spinner's while the window waits for its ActionUI JSON from an address (presentRemote).
        private(set) var tree: WinUIWindow
        /// False when the window shows the error its ActionUI JSON could not be loaded with, or a spinner.
        var showsContent: Bool
        /// When it was presented, among the windows: the latest is the largest.
        let order: Int
        /// The WindowGroup whose commands this window brought to the menu bar, if any: they go when the
        /// group's last window does.
        var commandsKey: String?
        /// The mark above its content, kept with the window (its row's layout refers to it).
        var mark: MarkView?
        /// True once its tree left the model (detachTree).
        private(set) var isTreeDetached = false
        /// True once prepareWindow loaded new JSON under this window's UUID while the window was on screen:
        /// the window still shows its old content, which no longer reacts (its tree is out of the model),
        /// until presentWindow(prepared:) replaces the window with one showing the new JSON. Not set by a
        /// failed fill, whose spinner's tree is out of the model too.
        var isAwaitingReplacement = false

        init(window: WinUIObject, tree: WinUIWindow, showsContent: Bool, order: Int) {
            self.window = window
            self.tree = tree
            self.showsContent = showsContent
            self.order = order
        }

        /// Takes the tree out of the model, once (prepareWindow may have taken it out before present or
        /// closed do).
        func detachTree() {
            guard !isTreeDetached else { return }
            isTreeDetached = true
            tree.detach()
        }

        /// Shows `newTree`, attached to the model, in place of the detached one.
        func replaceTree(_ newTree: WinUIWindow) {
            tree = newTree
            isTreeDetached = false
        }
    }

    private var windows: [String: Shown] = [:]
    /// Windows asked for before the application started, presented when it starts; closeWindow drops
    /// one.
    private var pending: [(windowUUID: String, present: () -> Void)] = []
    /// The closed windows whose models go after this turn of the main loop (closed); presenting the
    /// UUID again takes it out, as its model is in use again.
    private var queuedModelRemovals: Set<String> = []
    /// The windows closeWindow is closing: their closing does not end the application.
    private var closingByHost: Set<String> = []
    /// The windows loading from a server, by UUID: the load's number, so a newer load, or a close,
    /// makes an older one's result go unused.
    private var loading: [String: Int] = [:]
    private var loadCount = 0
    private var presentCount = 0
    private var isRunning = false
    /// Whether the application is active, as last reported to the handlers, and whether a check of it
    /// is queued (queueActiveCheck).
    private var isActive = false
    private var activeCheckQueued = false
    /// The foreground watch while the application runs (actionUIWinUIForegroundWatchAdd); 0: none.
    private var foregroundWatch: UInt64 = 0
    /// From just before the waiting windows appear (after willFinishLaunching) until the run ends.
    private(set) var hasStarted = false
    /// Whether a run has begun in this process: WinUI's Application starts once.
    private var hasRun = false

    private init() {
        let commands = AppCommands.shared
        commands.appName = { [weak self] in self?.name ?? ProcessInfo.processInfo.processName }
        commands.exitHandler = { [weak self] in self?.terminate() }
        commands.aboutHandler = { name in
            // After the click has been handled: the alert waits for its answer. Posted to the UI thread's
            // own queue, not DispatchQueue.main: inside a main-queue block libdispatch runs no other
            // main-queue work (its drain does not re-enter), so main-actor work and other threads' calls
            // would wait until the alert is answered.
            let box = Unmanaged.passRetained(AboutRequest(name)).toOpaque()
            if !actionUIWinUIPostDelayed(0, showAbout, box) {
                Unmanaged<AboutRequest>.fromOpaque(box).release()
                ActionUIModel.shared.logger.log("WinUIApplication: \(WinUIError.last("showing About"))", .error)
            }
        }
        commands.changed = { [weak self] in self?.showMenuBars() }
    }

    // MARK: Commands

    /// Adds the CommandMenu and CommandGroup elements in `json` (an array of them) to the menu bar every
    /// window shows; nil only makes the bar show. False, logged, for JSON that is not such an array.
    @discardableResult
    public func loadMenuBar(json: String?) -> Bool {
        AppCommands.shared.load(json: json)
    }

    /// A window that has left `windows` (or never got in): its WindowGroup's commands (under `key`) leave
    /// the menu bar with the group's last window.
    private func releaseCommands(_ key: String?) {
        guard let key, !windows.values.contains(where: { $0.commandsKey == key }) else { return }
        AppCommands.shared.removeWindowGroup(key)
    }

    /// Gives each window a menu bar made anew from the commands (AppCommands).
    private func showMenuBars() {
        for (windowUUID, shown) in windows {
            let bar = AppCommands.shared.makeMenuBar(windowUUID: windowUUID)
            if !actionUIWinUIWindowSetMenuBar(shown.window.pointer, bar?.pointer) {
                ActionUIModel.shared.logger.log("WinUIApplication: \(WinUIError.last("showing the menu bar of \(windowUUID)"))", .error)
            }
        }
    }

    // MARK: Running

    /// Runs the application on the calling thread (the main thread) until it ends; false when it could
    /// not start (logged), or when it is already running.
    @discardableResult
    public func run() -> Bool {
        let logger = ActionUIModel.shared.logger
        guard !isRunning else {
            logger.log("WinUIApplication: run() while the application runs; refused", .error)
            return false
        }
        guard !hasRun else {
            logger.log("WinUIApplication: run() after the application ended; refused (WinUI starts once in a process)", .error)
            return false
        }
        // A host that runs its own WinUI application fills its own windows (actionUILoadIntoHostWindow...):
        // a process has one Application, which is the host's.
        guard !actionUIWinUIApplicationExists() else {
            logger.log("WinUIApplication: run() while the host's own WinUI application runs; refused (fill the host's windows instead)", .error)
            return false
        }
        guard actionUIWinUIInitialize() else {
            logger.log("WinUIApplication: \(WinUIError.last("attaching the Windows App SDK runtime"))", .error)
            return false
        }
        isRunning = true
        hasRun = true
        let ran = actionUIWinUIRun({ _ in
            MainActor.assumeIsolated { WinUIApplication.shared.launched() }
        }, nil)
        if !ran {
            logger.log("WinUIApplication: \(WinUIError.last("running WinUI"))", .error)
        }
        handlers.willTerminate?()
        if foregroundWatch != 0 {
            actionUIWinUIForegroundWatchRemove(foregroundWatch)
            foregroundWatch = 0
        }
        isActive = false
        for (uuid, shown) in windows {
            shown.detachTree()
            ActionUIModel.shared.removeWindow(uuid)
        }
        windows = [:]
        // The main queue does not run after the run: the removals still queued happen here.
        for uuid in queuedModelRemovals {
            ActionUIModel.shared.removeWindow(uuid)
        }
        queuedModelRemovals = []
        closingByHost = []
        loading = [:]
        pending = []
        hasStarted = false
        isRunning = false
        // The shim dropped its watch of the main queue as the run ended: a next run installs it again.
        MainLoopBridge.runEnded()
        actionUIWinUIShutdown()
        return ran
    }

    /// WinUI is ready: main-actor work starts to run, the waiting windows appear.
    private func launched() {
        MainLoopBridge.install()
        foregroundWatch = actionUIWinUIForegroundWatchAdd(foregroundChanged, nil, nil)
        if foregroundWatch == 0 {
            ActionUIModel.shared.logger.log("WinUIApplication: \(WinUIError.last("watching the foreground window")); the become and resign active handlers will not fire", .error)
        }
        handlers.willFinishLaunching?()
        // After the handler, which may set the name or ID, and before any window (windows presented so far
        // wait in `pending`), as Windows asks.
        applyAppUserModelID()
        hasStarted = true
        let waiting = pending
        pending = []
        for window in waiting {
            window.present()
        }
        handlers.didFinishLaunching?()
    }

    /// Ends the application, unless the shouldTerminate handler says no: every window closes (each
    /// firing windowWillClose), then the run ends. Before the run, nothing.
    public func terminate() {
        guard isRunning else { return }
        if let shouldTerminate = handlers.shouldTerminate, !shouldTerminate() {
            return
        }
        // An alert waiting for an answer returns nil, as the process ends with it up on macOS.
        AppPanels.dismissAll()
        for uuid in Array(windows.keys) {
            closeWindow(uuid)
        }
        actionUIWinUIQuit()
    }

    // MARK: Windows

    /// Loads the ActionUI JSON at `url` (a file URL or a path) into a new window showing `windowUUID`, titled
    /// `title`, else the file's name.
    public func presentWindow(url text: String, windowUUID: String, title: String?) {
        // A file URL, an http or https address, else a path (a one-letter scheme is a drive,
        // "C:\docs\a.json", so a path); another scheme is not loaded.
        let fileURL: URL?
        if let parsed = URL(string: text), let scheme = parsed.scheme?.lowercased(), scheme.count > 1 {
            if scheme == "http" || scheme == "https" {
                presentRemote(parsed, windowUUID: windowUUID, title: title)
                return
            }
            fileURL = parsed.isFileURL ? parsed : nil
        } else {
            fileURL = URL(fileURLWithPath: text)
        }
        guard let fileURL else {
            present(windowUUID: windowUUID, title: title ?? text) {
                throw ActionUIError("only files and http and https addresses are loaded (\(text))")
            }
            return
        }
        let fileName = fileURL.deletingPathExtension().lastPathComponent
        present(windowUUID: windowUUID, title: title, defaultTitle: fileName, fileName: fileURL.lastPathComponent) {
            try WinUIWindow.load(file: fileURL, windowUUID: windowUUID, readsWindowGroup: true)
        }
    }

    /// The content size a window from an http or https address opens at: SwiftUI WindowGroup's default on
    /// macOS 27 (ActionUIWindowSize.unmeasuredSize on Apple), as the window opens before its content is there.
    static let remoteOpeningSize = (width: 900, height: 418)

    /// What a window from an address shows while its ActionUI JSON loads: a spinner in the middle, as Apple's
    /// RemoteLoadableView shows.
    static let loadingJSON = #"{"type": "ProgressView", "properties": {"frame": {"maxWidth": "infinity", "maxHeight": "infinity"}}}"#

    /// Opens a window showing `windowUUID` at once, at remoteOpeningSize with a spinner (titled `title`, else
    /// the address's last part), as on Apple, then fetches the ActionUI JSON at the http or https `url` into it,
    /// judged by the address it finally came from (fill); before the start it waits, as other windows do.
    private func presentRemote(_ url: URL, windowUUID: String, title: String?) {
        guard hasStarted else {
            pending.append((windowUUID, { [weak self] in self?.presentRemote(url, windowUUID: windowUUID, title: title) }))
            return
        }
        // "https://example.com/" has the last part "/": the whole address then, as for none.
        let lastPart = url.deletingPathExtension().lastPathComponent
        let addressTitle = lastPart.isEmpty || lastPart == "/" ? url.absoluteString : lastPart
        // Nil when its windowWillPresent handler closed or replaced it: nothing to load into.
        guard let shown = present(windowUUID: windowUUID, title: title, defaultTitle: addressTitle, openingSize: Self.remoteOpeningSize,
                                  isSpinner: true, { try WinUIWindow.load(json: Self.loadingJSON, windowUUID: windowUUID) }) else { return }
        loadCount += 1
        let number = loadCount
        loading[windowUUID] = number
        let started = RemoteFetch.start(url.absoluteString) { [weak self] data, finalURL, failure in
            // Only the newest load of a UUID still wanted (not closed, not presented again since).
            guard let self, self.loading[windowUUID] == number else { return }
            self.loading[windowUUID] = nil
            self.fill(shown, windowUUID: windowUUID, title: title, defaultTitle: addressTitle) {
                guard let data else {
                    throw ActionUIError("\(url.absoluteString) could not be loaded: \(failure ?? "the request failed")")
                }
                return try WinUIWindow.load(data: data, from: url, finalURL: finalURL, windowUUID: windowUUID,
                                            readsWindowGroup: true)
            }
        }
        if !started {
            loading[windowUUID] = nil
            let why = WinUIError.last("fetching \(url.absoluteString)")
            fill(shown, windowUUID: windowUUID, title: title, defaultTitle: addressTitle) { throw ActionUIError("\(why)") }
        }
    }

    /// Shows the tree `load` makes (or the error it throws, as text) in the window that opened with a spinner for
    /// it (presentRemote), in place of the spinner, when that window still shows `windowUUID`. The window keeps the
    /// size it opened at unless its content needs more, as on Apple; it is titled by the JSON's WindowGroup, else
    /// `defaultTitle`, unless the host gave `title`. A server's JSON brings no menu commands (WinUIWindow).
    private func fill(_ shown: Shown, windowUUID: String, title: String?, defaultTitle: String,
                      _ load: @MainActor () throws -> WinUIWindow) {
        guard windows[windowUUID] === shown, !closingByHost.contains(windowUUID),
              // Not into a model that now holds new JSON for the window replacing this one.
              !shown.isAwaitingReplacement else { return }
        let logger = ActionUIModel.shared.logger
        // The size the window has now, which the user may have changed while it loaded: it keeps it. Before the
        // spinner is laid out (none yet), the size it opened at.
        var width = 0.0
        var height = 0.0
        let laidOut = actionUIWinUIWindowContentSize(shown.window.pointer, &width, &height) && width >= 1 && height >= 1
        let wanted = laidOut ? (width: Int(width.rounded()), height: Int(height.rounded())) : Self.remoteOpeningSize
        // Whether the spinner's sizing has shown the window. Not yet (its content had not loaded, as when the fetch
        // could not start), the window is still cloaked and that sizing goes with the spinner's tree: this one shows it.
        let spinnerSized = WinUIWindow.shownRoot(windowUUID: windowUUID) != nil
        // The spinner's tree leaves the model before the ActionUI JSON loads into it (the same WindowModel).
        shown.detachTree()
        let tree: WinUIWindow
        var loaded = true
        do {
            tree = try load()
        } catch {
            loaded = false
            logger.log("WinUIApplication: window \(windowUUID) could not be loaded: \(error)", .error)
            guard let errorTree = WinUIWindow.loadError(error, fileName: nil, windowUUID: windowUUID) else { return }
            tree = errorTree
        }
        guard let content = tree.view, actionUIWinUIWindowSetContent(shown.window.pointer, content.pointer) else {
            logger.log("WinUIApplication: \(WinUIError.last("showing the loaded content of \(windowUUID)"))", .error)
            tree.detach()
            return
        }
        shown.replaceTree(tree)
        shown.showsContent = loaded
        if title == nil, !actionUIWinUIWindowSetTitle(shown.window.pointer, tree.groupTitle ?? defaultTitle) {
            logger.log("WinUIApplication: \(WinUIError.last("titling \(windowUUID)"))", .warning)
        }
        // Not cloaked again once the spinner showed it: the window is on screen already.
        tree.fit(shown.window, wanted: wanted, cloaks: !spinnerSized,
                 extraHeight: { actionUIWinUIWindowHeightAboveContent($0.pointer) },
                 minimumWidth: { [weak mark = shown.mark] _ in mark?.minimumWidth ?? 0 })
    }

    /// Loads `json` into the model of `windowUUID` without showing it: no WinUI object is made, so nothing
    /// in it starts (a WebView's page, an image's fetch). The JSON is the host's. A failed load is logged as
    /// an error, as on Linux, so a host that collects the log sees it. A window still waiting under
    /// `windowUUID` (before the start) is dropped, and so is a load from an address still under way, which
    /// would otherwise overwrite this JSON in the model when it arrives, as on Linux.
    ///
    /// A window already on screen under `windowUUID` shares its WindowModel with the new JSON. It stays on
    /// screen until presentWindow(prepared:) replaces it (closing the last window would end the application;
    /// Linux holds the application open instead), but its old content stops reacting now (its tree leaves
    /// the model), so its controls cannot change the new JSON's values or fire its actions
    /// (Shown.isAwaitingReplacement). Closed before it is replaced, it fires no windowWillClose and leaves the
    /// model to the new window, as on Linux (closeForNewContent).
    public func prepareWindow(json: Data, windowUUID: String) -> PreparedWindow {
        pending.removeAll { $0.windowUUID == windowUUID }
        loading[windowUUID] = nil
        if let shown = windows[windowUUID] {
            ActionUIModel.shared.logger.log("A window \(windowUUID) is already on screen; its content stops reacting until the window showing the prepared JSON replaces it", .warning)
            shown.isAwaitingReplacement = true
            shown.detachTree()
        }
        // Its model is in use again: a removal queued by an earlier window's closing must not take it.
        queuedModelRemovals.remove(windowUUID)
        do {
            try WinUIWindow.loadModel(json: json, windowUUID: windowUUID)
            return PreparedWindow(windowUUID: windowUUID, error: nil, failure: nil)
        } catch {
            ActionUIModel.shared.logger.log("Window \(windowUUID): the JSON could not be loaded: \(error)", .error)
            return PreparedWindow(windowUUID: windowUUID, error: WinUIWindow.loadErrorText(error, fileName: nil),
                                  failure: error)
        }
    }

    /// Shows a prepared window, titled `title` (else the application's name) with `options`.
    public func presentWindow(prepared: PreparedWindow, title: String?, options: WindowOptions = WindowOptions()) {
        guard !prepared.isUsed else {
            ActionUIModel.shared.logger.log("Window \(prepared.windowUUID): a prepared window shows once; prepare it again", .error)
            return
        }
        prepared.isUsed = true
        let failure = prepared.failure
        let windowUUID = prepared.windowUUID
        present(windowUUID: windowUUID, title: title, options: options) {
            if let failure {
                throw failure
            }
            return try WinUIWindow.showing(windowUUID: windowUUID)
        }
    }

    /// Loads the ActionUI JSON in `json` (the host's own) into a new window showing `windowUUID`, titled
    /// `title`, else the application's name.
    public func presentWindow(json: String, windowUUID: String, title: String?) {
        present(windowUUID: windowUUID, title: title) {
            try WinUIWindow.load(json: json, windowUUID: windowUUID, readsWindowGroup: true)
        }
    }

    /// Presents the tree `load` makes in a new window (or the error it throws, as text), at once when the
    /// application has started, else when it starts. A window already showing `windowUUID` is
    /// replaced, with no windowWillClose (as on Linux). The window opens at the options' content size, else
    /// `openingSize`, else its content's. The window shown, unless it waits for the start, could not be made, or
    /// its windowWillPresent handler closed or replaced it.
    @discardableResult
    private func present(windowUUID: String, title: String?, defaultTitle: String? = nil, fileName: String? = nil,
                         options: WindowOptions? = nil, openingSize: (width: Int, height: Int)? = nil, isSpinner: Bool = false,
                         _ load: @escaping @MainActor () throws -> WinUIWindow) -> Shown? {
        guard hasStarted else {
            pending.append((windowUUID, { [weak self] in
                self?.present(windowUUID: windowUUID, title: title, defaultTitle: defaultTitle, fileName: fileName,
                              options: options, openingSize: openingSize, isSpinner: isSpinner, load)
            }))
            return nil
        }
        let wanted = options?.contentSize ?? openingSize
        // A newer presentation replaces a load still under way.
        loading[windowUUID] = nil
        let logger = ActionUIModel.shared.logger
        // The replaced window's tree leaves the model before the new ActionUI JSON loads into it (the
        // same WindowModel); its WinUI window closes only once the new one is up, so the application
        // never has no window in between, which would end it. Out of `windows`, its Closed does nothing.
        let replaced = windows.removeValue(forKey: windowUUID)
        replaced?.detachTree()
        releaseCommands(replaced?.commandsKey)
        defer {
            if let replaced {
                AppPanels.windowClosing(replaced.window)
            }
            if let replaced, !actionUIWinUIWindowClose(replaced.window.pointer) {
                logger.log("WinUIApplication: \(WinUIError.last("closing the replaced window for \(windowUUID)"))", .error)
            }
        }
        // Its model is in use again.
        queuedModelRemovals.remove(windowUUID)
        let tree: WinUIWindow
        var loaded = true
        do {
            tree = try load()
        } catch {
            loaded = false
            logger.log("WinUIApplication: window \(windowUUID) could not be loaded: \(error)", .error)
            guard let errorTree = WinUIWindow.loadError(error, fileName: fileName, windowUUID: windowUUID) else { return nil }
            tree = errorTree
        }
        guard let content = tree.view, let window = WinUIObject(adopting: actionUIWinUIWindowCreate()) else {
            logger.log("WinUIApplication: \(WinUIError.last("making the window for \(windowUUID)"))", .error)
            tree.detach()
            ActionUIModel.shared.removeWindow(windowUUID)
            return nil
        }
        // A WindowGroup's commands join the menu bar before the window's bar is made (once per group).
        let commandsKey = loaded ? tree.groupCommands.map { commands -> String in
            AppCommands.shared.load(json: commands.json, once: commands.key)
            return commands.key
        } : nil
        // The menu bar, when there are commands, above the content: the window opens that much taller, so
        // the content keeps its size.
        let bar = AppCommands.shared.makeMenuBar(windowUUID: windowUUID)
        // A subtitle (a prepared window's) shows before the title: Windows' title bar has one line and cuts
        // a long one at its end, so a long title cannot push the subtitle out of view or come first.
        let shownTitle = title ?? tree.groupTitle ?? defaultTitle ?? name ?? "ActionUI"
        let fullTitle = options?.subtitle.flatMap { $0.isEmpty ? nil : "\($0) - \(shownTitle)" } ?? shownTitle
        // Moved first: the content size is set in the pixels of the monitor the window is on.
        if let place = options?.position {
            var moved = false
            if !actionUIWinUIWindowMoveOnScreen(window.pointer, place.x, place.y, &moved) {
                logger.log("WinUIApplication: \(WinUIError.last("placing the window for \(windowUUID)"))", .warning)
            }
        }
        // The mark above the content, outside its tree (the window's own top bar). The window's first size:
        // the options' content size, side by side, else the content's own; then the content's own once it
        // has loaded in the window (WinUIWindow.fit), where WinUI's controls have their styles.
        let markView = options?.mark.flatMap { MarkView($0) }
        guard actionUIWinUIWindowSetTitle(window.pointer, fullTitle),
              actionUIWinUIWindowSetContent(window.pointer, content.pointer),
              actionUIWinUIWindowSetMenuBar(window.pointer, bar?.pointer),
              actionUIWinUIWindowSetTopBar(window.pointer, markView?.band.pointer),
              case let size = tree.openingSize(wanted: wanted),
              case let barHeight = actionUIWinUIWindowHeightAboveContent(window.pointer), barHeight >= 0,
              actionUIWinUIWindowSetContentSize(window.pointer, max(size.width, markView?.minimumWidth ?? 0), size.height + barHeight) else {
            logger.log("WinUIApplication: \(WinUIError.last("setting up the window for \(windowUUID)"))", .error)
            tree.detach()
            ActionUIModel.shared.removeWindow(windowUUID)
            // Its group's commands, loaded above, leave too: no window would ever release them.
            releaseCommands(commandsKey)
            return nil
        }
        if let letter = options?.mark?.closeKey.map({ $0.uppercased() }), letter.unicodeScalars.count == 1,
           let scalar = letter.unicodeScalars.first, ("A"..."Z").contains(scalar),
           !actionUIWinUIWindowSetCloseKey(window.pointer, Int32(scalar.value), 1) {
            logger.log("WinUIApplication: \(WinUIError.last("giving \(windowUUID) Ctrl+\(letter) to close it"))", .warning)
        }
        if options?.isResizable == false, !actionUIWinUIWindowSetResizable(window.pointer, false) {
            logger.log("WinUIApplication: \(WinUIError.last("fixing the size of \(windowUUID)"))", .warning)
        }
        presentCount += 1
        let shown = Shown(window: window, tree: tree, showsContent: loaded && !isSpinner, order: presentCount)
        shown.commandsKey = commandsKey
        shown.mark = markView
        applyIcon(to: window)
        windows[windowUUID] = shown
        WinUIEvents.connect(window, actionUIWinUIWindowOnClosed, "a window's closing") { [weak self, weak shown] in
            guard let self, let shown else { return }
            self.closed(windowUUID, shown)
        }
        // The user closing the last window asks shouldTerminate first, as on Apple and Linux.
        let decider = Unmanaged.passRetained(CloseBox { [weak self] in
            self?.userMayClose(windowUUID) ?? true
        }).toOpaque()
        if !actionUIWinUIWindowOnClosing(window.pointer, decideClose, decider, releaseClose) {
            logger.log("WinUIApplication: \(WinUIError.last("watching the user's closing of \(windowUUID)"))", .error)
        }
        if let keys = options?.keys {
            keys.watch(window, windowUUID: windowUUID)
        }
        // The window has its content: the handler can set its values before it is sized and shown, as on Apple
        // and Linux.
        handlers.windowWillPresent?(windowUUID)
        // Unless the handler closed or replaced it (closeWindow, a present of the UUID, terminate).
        guard windows[windowUUID] === shown, !closingByHost.contains(windowUUID) else { return nil }
        // Shown cloaked until sized to its loaded content: the user sees it at its size only.
        tree.fit(window, wanted: wanted, cloaks: true,
                 extraHeight: { actionUIWinUIWindowHeightAboveContent($0.pointer) },
                 minimumWidth: { [weak markView] _ in markView?.minimumWidth ?? 0 })
        let shows = options?.activates == false ? actionUIWinUIWindowShowInactive(window.pointer)
                                                : actionUIWinUIWindowActivate(window.pointer)
        if !shows {
            logger.log("WinUIApplication: \(WinUIError.last("showing the window for \(windowUUID)"))", .error)
        } else if options?.activates == false, !actionUIWinUIWindowRaiseInactive(window.pointer) {
            logger.log("WinUIApplication: \(WinUIError.last("bringing the window for \(windowUUID) to the front"))", .warning)
        }
        if options?.focusesFirstTextField == true, !actionUIWinUIWindowFocusFirstTextField(window.pointer) {
            logger.log("WinUIApplication: \(WinUIError.last("giving the focus to the first text field of \(windowUUID)"))", .warning)
        }
        // A window is open now: the active state may change without the foreground leaving the process (an
        // alert's own window before it), which the foreground watch does not report.
        queueActiveCheck()
        return shown
    }

    /// Whether the user may close the window showing `windowUUID`: when it is the last one (no other
    /// window loading from a server either, as on Linux), the shouldTerminate handler decides, as
    /// closing it ends the application.
    private func userMayClose(_ windowUUID: String) -> Bool {
        // The host's own closing (closeWindow, terminate) never asks, should WinUI report it as the user's;
        // nor does the closing of a window awaiting replacement, which does not end the application (closed).
        guard !closingByHost.contains(windowUUID), windows.count == 1, windows[windowUUID]?.isAwaitingReplacement == false,
              loading.keys.allSatisfy({ $0 == windowUUID }),
              let shouldTerminate = handlers.shouldTerminate else { return true }
        return shouldTerminate()
    }

    /// Gives the process the application's AppUserModelID, before it shows any window (see the header).
    private func applyAppUserModelID() {
        guard let identifier = Self.appUserModelID(applicationID: applicationID, name: name) else { return }
        if !actionUIWinUISetAppUserModelID(identifier) {
            ActionUIModel.shared.logger.log("WinUIApplication: \(WinUIError.last("setting the AppUserModelID \(identifier)"))", .warning)
        }
    }

    /// The AppUserModelID for `applicationID` and `name`: the ID when Windows takes it (at most 128 UTF-16
    /// units, no spaces), else "com.abracode.actionui." and the name made valid, as Linux makes an
    /// application ID; nil with neither, so the windows are grouped by program, not with every unnamed
    /// ActionUI application.
    static func appUserModelID(applicationID: String?, name: String?) -> String? {
        if let applicationID, !applicationID.isEmpty {
            if applicationID.utf16.count <= 128, !applicationID.contains(where: \.isWhitespace) { return applicationID }
            ActionUIModel.shared.logger.log("WinUIApplication: '\(applicationID)' is no valid AppUserModelID; using one made from the name", .warning)
        }
        guard let name, !name.isEmpty else { return nil }
        let element = String(name.lowercased().unicodeScalars.map { scalar in
            (scalar.isASCII && (scalar.properties.isAlphabetic || ("0"..."9").contains(scalar))) ? Character(scalar) : "-"
        })
        return String(("com.abracode.actionui." + element).prefix(128))
    }

    /// Gives `window` the application's icon, when one is set: a file at its path, else an image of that
    /// name in the app's Assets folder. A failure is logged once for each icon set.
    private func applyIcon(to window: WinUIObject) {
        guard let icon, !icon.isEmpty else { return }
        let path = actionUIWinUIIsRegularFile(icon) ? icon : AppFolders.asset(icon)
        guard let path, actionUIWinUIWindowSetIconFile(window.pointer, path) else {
            if !reportedIcon {
                reportedIcon = true
                let reason = path == nil ? "no file or Assets image of that name" : "\(WinUIError.last("reading it"))"
                ActionUIModel.shared.logger.log("WinUIApplication: the icon \(icon) is not shown: \(reason)", .warning)
            }
            return
        }
    }

    /// Settles the active state on the main queue's next turn, when the foreground window changed or a
    /// window opened or closed: active while one of the application's windows (or a dialog of it) is in
    /// front and a window is open.
    fileprivate func queueActiveCheck() {
        guard !activeCheckQueued else { return }
        activeCheckQueued = true
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let application = WinUIApplication.shared
                application.activeCheckQueued = false
                guard application.isRunning else { return }
                let active = !application.windows.isEmpty && actionUIWinUIApplicationIsForeground()
                guard active != application.isActive else { return }
                application.isActive = active
                if active {
                    application.handlers.willBecomeActive?()
                    application.handlers.didBecomeActive?()
                } else {
                    application.handlers.willResignActive?()
                    application.handlers.didResignActive?()
                }
            }
        }
    }

    /// The window an alert or a file panel opens over, with its content (where the alert is shown): the
    /// active window, else the one presented last; nil when no window is open.
    func panelOwner() -> (window: WinUIObject, content: WinUIObject)? {
        let shown = windows.values.first { actionUIWinUIWindowIsActive($0.window.pointer) }
            ?? windows.values.max { $0.order < $1.order }
        guard let shown, let content = shown.tree.view else { return nil }
        return (shown.window, content)
    }

    /// Whether the window showing `windowUUID` shows its ActionUI JSON (false: it shows the error the
    /// ActionUI JSON could not be loaded with, or there is no such window), as on Linux.
    public func showsContent(_ windowUUID: String) -> Bool {
        windows[windowUUID]?.showsContent ?? false
    }

    /// Whether the window showing `windowUUID` still waits for its JSON from an http or https address. It has opened by
    /// then, with a spinner; showsContent says afterward whether the JSON could be loaded. False in windowWillPresent,
    /// which comes just before the load starts.
    public func isLoadingJSON(_ windowUUID: String) -> Bool {
        loading[windowUUID] != nil
    }

    /// Whether WinUI has loaded the content of the window showing `windowUUID` into it (false when there is no such
    /// window). A window just presented loads a moment later; until then savePNG has nothing to draw and fails.
    public func windowIsLoaded(_ windowUUID: String) -> Bool {
        guard let content = windows[windowUUID]?.tree.view else { return false }
        return actionUIWinUIElementIsInWindow(content.pointer)
    }

    /// Brings the window showing `windowUUID` to the front, restoring it when it is minimized; false when it is not
    /// on screen, as on Linux. A window loading its JSON from an address is on screen.
    @discardableResult
    public func showWindow(_ windowUUID: String) -> Bool {
        guard let shown = windows[windowUUID] else { return false }
        if !actionUIWinUIWindowActivate(shown.window.pointer) {
            ActionUIModel.shared.logger.log("WinUIApplication: \(WinUIError.last("bringing the window for \(windowUUID) to the front"))", .error)
        }
        return true
    }

    /// The size of the content of the window showing `windowUUID` as it is now laid out, in effective
    /// pixels (below its menu bar, if any); nil when there is no such window or it is not laid out yet.
    public func contentSize(windowUUID: String) -> (width: Double, height: Double)? {
        guard let shown = windows[windowUUID] else { return nil }
        var width = 0.0
        var height = 0.0
        guard actionUIWinUIWindowContentSize(shown.window.pointer, &width, &height), width > 0, height > 0 else { return nil }
        return (width, height)
    }

    /// Where the frame of the window showing `windowUUID` is: its top-left corner in screen pixels (the
    /// primary monitor's top-left at 0, 0), for WindowOptions.position; nil when there is no such window.
    public func position(windowUUID: String) -> (x: Int32, y: Int32)? {
        guard let shown = windows[windowUUID] else { return nil }
        var x: Int32 = 0
        var y: Int32 = 0
        guard actionUIWinUIWindowPosition(shown.window.pointer, &x, &y) else { return nil }
        return (x, y)
    }

    /// `windowUUIDs` in the order their windows are on the screen, from the back to the front. One without a
    /// window comes first.
    public func backToFront(_ windowUUIDs: [String]) -> [String] {
        windowUUIDs.map { id in (id: id, inFront: windows[id].map { actionUIWinUIWindowCountInFront($0.window.pointer) } ?? -1) }
            .map { (id: $0.id, inFront: $0.inFront < 0 ? Int32.max : $0.inFront) }
            .sorted { $0.inFront > $1.inFront }
            .map(\.id)
    }

    /// Saves the window showing `windowUUID` to a PNG at `path` as savePNG does, scaled down so that neither
    /// side is larger than `maxPixels`. Asynchronous; `completion` says whether the file was written.
    public func capturePNG(windowUUID: String, path: String, maxPixels: Int,
                           completion: @escaping @MainActor (Bool) -> Void) {
        guard let shown = windows[windowUUID] else {
            completion(false)
            return
        }
        let box = Unmanaged.passRetained(PNGCompletion(completion)).toOpaque()
        if !actionUIWinUIWindowRenderToPNGWithin(shown.window.pointer, path, UInt32(clamping: max(0, maxPixels)), pngRendered, box) {
            ActionUIModel.shared.logger.log("WinUIApplication: \(WinUIError.last("capturing \(path)"))", .error)
            Unmanaged<PNGCompletion>.fromOpaque(box).release()
            completion(false)
        }
    }

    /// Saves the content of the window showing `windowUUID` alone (no menu bar, no mark, nothing open
    /// over it) as a PNG at `path`. Asynchronous: `completion` says whether the file was written.
    public func captureContentPNG(windowUUID: String, path: String, completion: @escaping @MainActor (Bool) -> Void) {
        guard let shown = windows[windowUUID] else {
            completion(false)
            return
        }
        let box = Unmanaged.passRetained(PNGCompletion(completion)).toOpaque()
        if !actionUIWinUIWindowRenderContentToPNG(shown.window.pointer, path, pngRendered, box) {
            ActionUIModel.shared.logger.log("WinUIApplication: \(WinUIError.last("capturing the content to \(path)"))", .error)
            Unmanaged<PNGCompletion>.fromOpaque(box).release()
            completion(false)
        }
    }

    /// Saves what the window showing `windowUUID` shows below its title bar, the dialogs and menus open
    /// over it included (a popover is in a window of its own, so it is not), as a PNG file at `path`, drawn by WinUI itself (no screen capture). Asynchronous on
    /// Windows: `completion` runs on the main thread with whether the file was written; false at once
    /// when there is no such window.
    public func savePNG(windowUUID: String, path: String, completion: @escaping @MainActor (Bool) -> Void) {
        guard let shown = windows[windowUUID] else {
            completion(false)
            return
        }
        let box = Unmanaged.passRetained(PNGCompletion(completion)).toOpaque()
        if !actionUIWinUIWindowRenderToPNG(shown.window.pointer, path, pngRendered, box) {
            ActionUIModel.shared.logger.log("WinUIApplication: \(WinUIError.last("saving \(path)"))", .error)
            Unmanaged<PNGCompletion>.fromOpaque(box).release()
            completion(false)
        }
    }

    /// Closes the window showing `windowUUID` (its windowWillClose handler fires as it closes).
    public func closeWindow(_ windowUUID: String) {
        // A window still waiting for the start, or for its ActionUI JSON from a server, is dropped, as on Linux.
        pending.removeAll { $0.windowUUID == windowUUID }
        loading[windowUUID] = nil
        guard let shown = windows[windowUUID] else { return }
        closingByHost.insert(windowUUID)
        if !actionUIWinUIWindowClose(shown.window.pointer) {
            ActionUIModel.shared.logger.log("WinUIApplication: \(WinUIError.last("closing the window for \(windowUUID)"))", .error)
            closed(windowUUID, shown)
        }
    }

    /// A window closed: its handler fires (its values still readable), then its model is removed; with
    /// no window left after the user closed it, the application ends.
    private func closed(_ windowUUID: String, _ shown: Shown) {
        // An alert over it returns nil, as on Linux.
        AppPanels.windowClosing(shown.window)
        // Only the window still showing the UUID: a replaced one's closing is its own.
        guard windows[windowUUID] === shown else { return }
        let byHost = closingByHost.remove(windowUUID) != nil
        // Out of `windows` before the handler: a closeWindow of the UUID from it finds nothing to
        // close again, and a present of it opens a new window.
        windows[windowUUID] = nil
        // With no window left the application is not active, though one of its own may still be in front.
        queueActiveCheck()
        // The UUID is closed: a load replacing its window is dropped, as on Linux.
        loading[windowUUID] = nil
        // A window awaiting replacement (prepareWindow loaded new JSON under its UUID): the model and the UUID
        // belong to the window that will show the new JSON. No handler is told, the model stays, and the
        // application waits for that window, as on Linux, where prepareWindow closes the old window and holds
        // the application.
        if shown.isAwaitingReplacement {
            releaseCommands(shown.commandsKey)
            return
        }
        handlers.windowWillClose?(windowUUID)
        shown.detachTree()
        releaseCommands(shown.commandsKey)
        // The model goes after the handler and after the disappear actions the detach queued on the
        // main queue (NodeAppearance), which read the values too, as on Linux; not when a window under
        // the UUID is on screen again by then.
        queuedModelRemovals.insert(windowUUID)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let application = WinUIApplication.shared
                guard application.queuedModelRemovals.remove(windowUUID) != nil, application.windows[windowUUID] == nil else { return }
                ActionUIModel.shared.removeWindow(windowUUID)
            }
        }
        // A window loading from a server is a window: it is in `windows` while it loads.
        if windows.isEmpty, loading.isEmpty, isRunning, !byHost, !keepsRunningWithoutWindows {
            actionUIWinUIQuit()
        }
    }
}

/// The decider of a window's closing by the user, held by the shim (actionUIWinUIWindowOnClosing).
@MainActor private final class CloseBox {
    let decide: @MainActor () -> Bool

    init(_ decide: @escaping @MainActor () -> Bool) {
        self.decide = decide
    }
}

/// The box behind the decider's context, taken before entering the main actor (the raw pointer may not
/// cross).
private func closeBox(_ context: UnsafeMutableRawPointer?) -> CloseBox? {
    context.map { Unmanaged<CloseBox>.fromOpaque($0).takeUnretainedValue() }
}

private let decideClose: ActionUIWinUIWindowCloseDecider = { context in
    let box = closeBox(context)
    return MainActor.assumeIsolated { box?.decide() ?? true }
}

// Gives back the reference passRetained took, once the shim lets go of the decider.
private let releaseClose: ActionUIWinUICallback = { context in
    guard let context else { return }
    Unmanaged<CloseBox>.fromOpaque(context).release()
}

/// The name the About alert shows, held by the shim until the UI thread runs showAbout.
@MainActor private final class AboutRequest {
    let name: String

    init(_ name: String) {
        self.name = name
    }
}

// The About item's alert: on the UI thread, once; gives back the box's reference.
private let showAbout: ActionUIWinUICallback = { context in
    guard let context else { return }
    let address = UInt(bitPattern: context)
    MainActor.assumeIsolated {
        guard let pointer = UnsafeMutableRawPointer(bitPattern: address) else { return }
        let name = Unmanaged<AboutRequest>.fromOpaque(pointer).takeRetainedValue().name
        let request = (try? ActionUIJSON.string(from: ["title": "About \(name)", "message": name, "buttons": ["OK"]])) ?? "{}"
        _ = AppPanels.runAlert(json: request)
    }
}

/// savePNG's completion, held by the shim until the PNG is written.
@MainActor final class PNGCompletion {
    let completion: @MainActor (Bool) -> Void

    init(_ completion: @escaping @MainActor (Bool) -> Void) {
        self.completion = completion
    }
}

// The shim's completion: on the UI thread, once; gives back the box's reference.
let pngRendered: ActionUIWinUICompletion = { context, succeeded in
    guard let context else { return }
    let address = UInt(bitPattern: context)
    MainActor.assumeIsolated {
        guard let pointer = UnsafeMutableRawPointer(bitPattern: address) else { return }
        Unmanaged<PNGCompletion>.fromOpaque(pointer).takeRetainedValue().completion(succeeded)
    }
}

/// The foreground window changed (actionUIWinUIForegroundWatchAdd): the active state is checked.
private let foregroundChanged: ActionUIWinUIFlagCallback = { _, _ in
    MainActor.assumeIsolated {
        WinUIApplication.shared.queueActiveCheck()
    }
}
