// ActionUIAdwaitaApplication/AdwaitaApplication.swift
/*
 The application on Linux: an AdwApplication, its windows and its lifecycle, which the
 actionUIApp* C functions drive (on Apple, ActionUIAppKitApplication does this with NSApplication).
 Public, for them and for Swift programs, which can use it directly.

 - run() starts GTK's main loop (with MainLoopBridge, so main-actor work runs) and returns when
   the application ends. It runs once at a time.
 - Windows presented before the application has started wait, and appear when it starts, after
   the willFinishLaunching handler and before didFinishLaunching, as the spike found GTK needs.
 - A window holds ActionUI JSON: AdwApplicationWindow > AdwToolbarView (an AdwHeaderBar
   on top, with the title) > the root element's box. It opens at its content's ideal size (the
   root frame's ideal, else its content's natural size; 480 x 320 when that is under 10 x 10, as
   on Apple), no wider than 900 unless its minimum needs more (SwiftUI's WindowGroup opens 900
   wide), and never larger than the monitor: GTK's renderers fail on windows far larger than the
   screen. Content whose minimum is larger than the monitor scrolls.
 - WindowOptions change that. A content size opens the window at that size (the content's, without
   the bars), still no larger than the monitor and no smaller than its content's minimum. A window
   that is not resizable keeps its size. A subtitle shows in a line of its own, whatever the
   JSON does (WindowSubtitle).
 - ActionUI JSON that cannot be loaded is logged and shown as its error text in the window, as on
   Apple.
 - renderOffscreen builds a prepared window the same way and draws it without showing
   it (OffscreenWindow).
 - A window from an http or https URL opens at once, as on Apple: at 900 x 418 (the content size a
   SwiftUI WindowGroup opens at; a content size in the options wins), with a spinner, and
   windowWillPresent fires then, before its JSON is there. The JSON loads (URLLoader, without
   blocking the main loop) into that window, which keeps its size, or the error shows there when it
   could not be loaded. Closing the window (closeWindow, or by hand) while it loads drops the load;
   presenting the UUID again replaces the window and the load.
 - Resources: the app's bundle (resourceFolder, AppBundle) and each window's JSON folder, where
   LoadableView names and image resources are found.
 - A WindowGroup in ActionUI JSON (a SwiftUI app's window scene on Apple): its content is the window's
   content, its title the window's, and its commands join the primary menu (windowGroup) when
   the JSON is the app's own: JSON the host passes, or a file in its resource folder (the folder
   the host set, else the program's resource folder, AppBundle.defaultFolder). If the host set a
   resource folder, a file opened from the program's resource folder is not the app's own
   (WindowAddress). On
   Apple JSON cannot add menu commands at all (an app's scenes are compiled in), so the
   commands of JSON from an address or from a file elsewhere are dropped with a warning:
   they would add items and shortcuts to every window for the life of the process. A group's
   commands leave the menu when its last window closes, and a CommandGroup replacing
   appTermination (Quit) is ignored, with a warning, even in the app's own JSON.
 - Commands: the CommandMenu and CommandGroup elements loaded (loadMenuBar) in a primary menu at
   the end of the window's header bar, their shortcuts working in every window (AppCommands).
 - Presentations: each window shows its model's modal, alert, confirmation dialog and toast
   (WindowPresenter); toasts in an AdwToastOverlay around the content, below the header bar.
 - Closing: GTK ends an application when its last window goes, AppKit does not (an AppKit
   application with no window keeps running until it is told to terminate). ActionUI follows
   AppKit for the host and GTK for the user:
   - The host closing its last window (closeWindow, preparing JSON under its UUID, or
     dropping the load of its last JSON) leaves the application running, held open with no
     window until the host presents another or calls terminate(), which asks the shouldTerminate
     handler, as on Apple. A host may close one window before it presents the next (a wizard's
     steps, say); with GTK's rule the application would end in between.
   - The user closing the last window by hand ends the application, after asking the
     shouldTerminate handler (false keeps the window open). Here the platforms differ on
     purpose: an application with no window has no Dock icon or menu bar on Linux to quit it
     from, so it would be left running out of reach.
   A host with no use for a window of its own (a server whose clients ask for windows) sets
   keepsRunningWithoutWindows: the user's close of the last window then leaves the application
   running as the host's does, and asks nothing.
   A window that is not the last one just closes. windowWillClose fires for each window that
   closes.
   Presenting a window again under the same UUID replaces it, with no windowWillClose (on Apple
   nothing closes then). An application with no window yet when it has started waits for its
   first one, as on Apple, where JSON may load later.
 - Active state: the application is active while one of its windows is. GTK has no "will"
   events, so willBecomeActive and willResignActive fire just before their "did" events. The
   state is settled after the main loop's current events, so moving between the application's
   own windows changes nothing.
 - The application ID (reverse DNS, as GApplication needs) is the one set, else one made from
   the name, as Apple's bundle identifier for an unbundled process is.
*/

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import CAdwaita
import ActionUI
import ActionUIAppServices
import Dispatch

@MainActor
public final class AdwaitaApplication {
    public static let shared = AdwaitaApplication()

    /// The lifecycle callbacks of the host, all optional.
    public struct Handlers {
        public var willFinishLaunching: (() -> Void)?
        public var didFinishLaunching: (() -> Void)?
        public var willBecomeActive: (() -> Void)?
        public var didBecomeActive: (() -> Void)?
        public var willResignActive: (() -> Void)?
        public var didResignActive: (() -> Void)?
        public var willTerminate: (() -> Void)?
        /// Asked before the application ends by the user's hand or terminate(); false cancels.
        public var shouldTerminate: (() -> Bool)?
        public var windowWillPresent: ((String) -> Void)?
        public var windowWillClose: ((String) -> Void)?
    }

    /// How a window opens, besides its JSON and title.
    public struct WindowOptions: Sendable {
        /// A line shown in the window whatever its JSON does; nil or empty: none.
        public var subtitle: String?
        /// The size of the window's content, below the window's bars (the JSON's own header bars
        /// count as content); nil opens it at its content's own size. A width or height of zero or
        /// less keeps the content's own size for that side.
        public var contentSize: (width: Int, height: Int)?
        /// Whether the user can resize the window.
        public var isResizable: Bool
        /// A host's own bar under the window's bars (the subtitle line and the header bar), and one
        /// under the content: each called once for the window and returning a new GtkWidget, which
        /// the window then owns. They are outside the ActionUI JSON, which can neither remove nor
        /// cover them (a sheet covers them, as it covers the window). Not part of `contentSize`.
        /// windowOptions(windowUUID:) does not return them.
        public var topBar: (@MainActor @Sendable () -> UnsafeMutableRawPointer)?
        public var bottomBar: (@MainActor @Sendable () -> UnsafeMutableRawPointer)?
        /// The window's title already says what the subtitle says (a host that starts its titles
        /// with it): the subtitle's own line then shows only while the header bar does not show the
        /// title (the JSON's principal toolbar items take its place, or the JSON brings its own
        /// header bars), and in sheets, which cover the window. False: the line always shows.
        /// windowOptions(windowUUID:) does not return it.
        public var titleCarriesSubtitle: Bool

        public init(subtitle: String? = nil, contentSize: (width: Int, height: Int)? = nil, isResizable: Bool = true,
                    topBar: (@MainActor @Sendable () -> UnsafeMutableRawPointer)? = nil,
                    bottomBar: (@MainActor @Sendable () -> UnsafeMutableRawPointer)? = nil,
                    titleCarriesSubtitle: Bool = false) {
            self.subtitle = subtitle
            self.contentSize = contentSize
            self.isResizable = isResizable
            self.topBar = topBar
            self.bottomBar = bottomBar
            self.titleCarriesSubtitle = titleCarriesSubtitle
        }
    }

    /// The opening sizes, from WindowAssembly (the renderer), which both ActionUI's windows and a host's use.
    static let fallbackSize = WindowAssembly.fallbackSize
    /// The widest a window opens unless its content's minimum needs more: SwiftUI's WindowGroup
    /// opens 900 points wide on macOS (measured on macOS 27, whatever the content), so a long
    /// line of text does not open a window as wide as the monitor.
    static let openingWidth = WindowAssembly.openingWidth
    /// The least a window opens tall when its content grows vertically (a List, a ScrollView, a
    /// Table, a Color): SwiftUI's WindowGroup gives its content 418 points (macOS 27), so an
    /// empty List waiting for its rows does not open as a strip.
    static let openingHeight: Int32 = WindowAssembly.openingHeight

    public var handlers = Handlers()
    /// The application's name: window titles default to it, and the default application ID.
    public var name: String? {
        didSet {
            // GLib keeps the first name a process sets and warns at every later one.
            if let name, !Self.glibNameSet {
                Self.glibNameSet = true
                g_set_application_name(name)
            }
        }
    }
    private static var glibNameSet = false
    /// The reverse-DNS application ID; nil: the bundle's Info.plist gives it at run
    /// (CFBundleIdentifier), else one is made from the name. The name and icon also come from
    /// Info.plist when unset.
    public var applicationID: String? {
        // The app's folders are named after it (ActionUIAppServices).
        didSet { AppPlaces.applicationID = applicationID }
    }
    /// The folder of the app's resources (AppBundle): unless set, the running program's folder, or
    /// `Contents/Resources` when the program is in `Contents/Linux` of the macOS layout (a
    /// host whose program is not in its bundle, such as python3, sets its own; nil: back to the
    /// program's, ActionUIResourceFolder). LoadableView names and Image resourceName and assetName
    /// are looked up there.
    public var resourceFolder: String? {
        get { AppBundle.folder }
        set { ActionUIResourceFolder.path = newValue }
    }
    /// The version the About dialog shows (Info.plist's CFBundleShortVersionString or
    /// CFBundleVersion when unset); nil: none. Set before run.
    public var version: String?
    /// The copyright line the About dialog shows (Info.plist's NSHumanReadableCopyright when
    /// unset); nil: none. Set before run.
    public var copyright: String?
    /// The windows' icon: an icon theme name (an image of that name in the Assets folder of the
    /// app's bundle counts), or the path of an image file.
    public var icon: String? {
        didSet { applyIcon() }
    }
    /// Whether the application keeps running when the user closes its last window: false ends it,
    /// after asking the shouldTerminate handler. See "Closing" above.
    public var keepsRunningWithoutWindows = false
    /// For a host with work to do when no window can show, such as a server over SSH: with no
    /// display, run keeps the main loop going until terminate, where GTK would end the process. No
    /// window can open then, and no handler fires. Check hasDisplay before presenting.
    public var runsWithoutDisplay = false
    /// The main loop of a run with no display.
    private var displaylessLoop: OpaquePointer?

    /// Whether windows can show here: GTK can open a display.
    public var hasDisplay: Bool {
        _ = gtk_init_check()
        // Not gtk_init_check's answer: a second call after a failed one says yes.
        return gdk_display_get_default() != nil
    }

    private var application: UnsafeMutablePointer<AdwApplication>?
    private(set) var hasStarted = false
    private var pendingWindows: [PendingWindow] = []
    private var windows: [String: PresentedWindow] = [:]
    /// The windows whose http or https JSON is loading, each with its load's number: a newer
    /// presentWindow or a closeWindow makes an older load drop its result. Each load holds the
    /// application, as the window it stands for would.
    private var remoteLoads: [String: Int] = [:]
    private var remoteLoadCounter = 0
    /// The closed windows whose models go after this turn of the main loop (windowWillClose);
    /// prepareWindow takes a UUID out, as its model is in use again.
    private var queuedModelRemovals: Set<String> = []
    private var isActive = false
    private var activeCheckQueued = false
    /// Whether the application is held open while it has no window: until its first window, and
    /// after the host closed its last one, until its next (GApplication ends with no window and
    /// no hold). See "Closing" above.
    private var holdsWhileWindowless = false
    /// Icon folders already in the icon theme's search path.
    private var iconFolders: Set<String> = []

    /// A window asked for before the application started.
    private struct PendingWindow {
        let source: WindowSource
        let windowUUID: String
        let title: String?
        let options: WindowOptions
    }

    /// Where a window's JSON comes from.
    enum WindowSource {
        case url(String)
        case json(Data)
        /// An http or https URL's ActionUI JSON, loaded (nil: it could not be), with the address it
        /// finally came from after redirects (nil: the URL itself).
        case fetched(String, Data?, finalURL: String?)
        /// The JSON prepareWindow loaded.
        case prepared(PreparedWindow)
    }

    /// JSON loaded, not on screen (prepareWindow). Dropping it leaves the window's model in
    /// place: removing that is the caller's, as is a load on Apple.
    @MainActor
    public final class PreparedWindow {
        public let windowUUID: String
        /// Why the JSON could not be loaded; nil when it was.
        public let error: String?
        fileprivate let defaultTitle: String?
        fileprivate let commands: (json: String, key: String)?
        fileprivate var isUsed = false

        fileprivate init(windowUUID: String, error: String?, defaultTitle: String?, commands: (json: String, key: String)?) {
            self.windowUUID = windowUUID
            self.error = error
            self.defaultTitle = defaultTitle
            self.commands = commands
        }
    }

    /// A window on screen: its GTK window and its render tree.
    private final class PresentedWindow {
        let window: UnsafeMutablePointer<GtkWindow>
        /// Nil while the window waits for its JSON from an address, and when the JSON could not be loaded.
        var renderTree: AdwaitaWindow?
        /// The window's toolbar view, and the host's bars in it (WindowOptions), made once for the window: the JSON
        /// from an address moves them to the toolbar view it is shown in (fill).
        var toolbar: WidgetPointer?
        var hostBars: (top: WidgetPointer?, bottom: WidgetPointer?) = (nil, nil)
        /// Set while the host closes the window, which then asks no handler.
        var closingByHost = false
        /// The WindowGroup whose commands this window brought to the menu, if any: they go when the
        /// group's last window closes.
        var commandsKey: String?

        init(window: UnsafeMutablePointer<GtkWindow>, renderTree: AdwaitaWindow?) {
            self.window = window
            self.renderTree = renderTree
        }
    }

    /// The UUIDs of the windows on screen.
    var windowUUIDs: [String] { Array(windows.keys) }

    /// The GTK window showing `windowUUID`, if it is on screen.
    func gtkWindow(_ windowUUID: String) -> UnsafeMutablePointer<GtkWindow>? {
        windows[windowUUID]?.window
    }

    /// The JSON's content in the window showing `windowUUID`, if it is on screen with its
    /// JSON: the root element's widget, without the window's header bar and toast overlay.
    func contentWidget(_ windowUUID: String) -> WidgetPointer? {
        windows[windowUUID]?.renderTree?.contentWidget
    }

    /// The modals, dialogs and toasts of the window showing `windowUUID`, if it is on screen with
    /// its JSON.
    func presenter(_ windowUUID: String) -> WindowPresenter? {
        windows[windowUUID]?.renderTree?.presenter
    }

    /// Whether the window showing `windowUUID` holds its JSON, false when it shows why the
    /// JSON could not be loaded (or is not on screen).
    public func showsContent(_ windowUUID: String) -> Bool {
        windows[windowUUID]?.renderTree?.root != nil
    }

    /// Whether the window showing `windowUUID` still waits for its JSON from an http or https address. It has opened by
    /// then, with a spinner; showsContent says afterward whether the JSON could be loaded. False in windowWillPresent,
    /// which comes just before the load starts.
    public func isLoadingJSON(_ windowUUID: String) -> Bool {
        remoteLoads[windowUUID] != nil
    }

    /// Saves what the window showing `windowUUID` draws, header bar included, as a PNG file at
    /// `path`, drawn by the window's own renderer: no screen capture, so it needs no permission
    /// and works on a locked screen. False when the window is not on screen and drawn yet, or the
    /// file cannot be written.
    public func savePNG(windowUUID: String, path: String) -> Bool {
        capturePNG(windowUUID: windowUUID, path: path) != nil
    }

    /// As savePNG, with the image scaled down to `maxPixels` on its longest side, redrawn at that
    /// size rather than resampled. With `contentOnly`, the content between the window's bars
    /// alone. Returns the image's size in pixels; nil where savePNG is false.
    public func capturePNG(windowUUID: String, path: String, maxPixels: Int? = nil, contentOnly: Bool = false) -> (width: Int, height: Int)? {
        guard let window = windows[windowUUID]?.window, gtk_widget_get_mapped(typed(window)) != 0 else { return nil }
        var widget: WidgetPointer = typed(window)
        if contentOnly {
            guard let toolbar = adw_application_window_get_content(typed(window)),
                  let content = adw_toolbar_view_get_content(OpaquePointer(toolbar)) else { return nil }
            widget = content
        }
        let width = gtk_widget_get_width(widget)
        let height = gtk_widget_get_height(widget)
        guard width > 0, height > 0, let renderer = gtk_native_get_renderer(OpaquePointer(window)) else { return nil }
        let scale = maxPixels.map { min(1, Double(max($0, 1)) / Double(max(width, height))) } ?? 1
        let paintable = OwnedObject(adopting: gtk_widget_paintable_new(widget)!)
        let snapshot = gtk_snapshot_new()!
        if scale < 1 {
            gtk_snapshot_scale(snapshot, Float(scale), Float(scale))
        }
        gdk_paintable_snapshot(paintable.opaquePointer, snapshot, Double(width), Double(height))
        guard let node = gtk_snapshot_free_to_node(snapshot) else { return nil }
        defer { gsk_render_node_unref(node) }
        var viewport = graphene_rect_t(origin: graphene_point_t(x: 0, y: 0),
                                       size: graphene_size_t(width: Float((Double(width) * scale).rounded()),
                                                             height: Float((Double(height) * scale).rounded())))
        guard let rendered = gsk_renderer_render_texture(renderer, node, &viewport) else { return nil }
        let texture = OwnedObject(adopting: rendered)
        guard gdk_texture_save_to_png(texture.opaquePointer, path) != 0 else { return nil }
        return (Int(gdk_texture_get_width(texture.opaquePointer)), Int(gdk_texture_get_height(texture.opaquePointer)))
    }

    /// The options that open the window showing `windowUUID` again as it is now: its subtitle, the
    /// size of its content (below the bars, as WindowOptions takes it) and whether it resizes. Nil
    /// when the window is not on screen and laid out yet. Where the window is, the system does not
    /// tell (Wayland), so a window opened again goes where the compositor puts it.
    public func windowOptions(windowUUID: String) -> WindowOptions? {
        guard let window = windows[windowUUID]?.window, gtk_widget_get_mapped(typed(window)) != 0,
              let toolbar = adw_application_window_get_content(typed(window)),
              let content = adw_toolbar_view_get_content(OpaquePointer(toolbar)) else { return nil }
        let width = Int(gtk_widget_get_width(content))
        let height = Int(gtk_widget_get_height(content))
        guard width > 0, height > 0 else { return nil }
        return WindowOptions(subtitle: WindowSubtitle.subtitle(of: window), contentSize: (width, height),
                             isResizable: gtk_window_get_resizable(window) != 0)
    }

    // MARK: Running

    /// Runs the application until it ends; returns GApplication's exit status. A second call
    /// while it runs is refused (logged, returns 1).
    @discardableResult
    public func run() -> Int32 {
        guard application == nil, displaylessLoop == nil else {
            ActionUIModel.shared.logger.log("The application is already running; a second run is refused", .error)
            return 1
        }
        MainLoopBridge.install()
        if runsWithoutDisplay, !hasDisplay {
            let loop = g_main_loop_new(nil, 0)!
            displaylessLoop = loop
            g_main_loop_run(loop)
            displaylessLoop = nil
            g_main_loop_unref(loop)
            return 0
        }
        applyBundleInfo()
        // Released when run returns, after the windows are gone.
        let app = OwnedObject(adopting: adw_application_new(resolvedApplicationID(), applicationNonUnique)!)
        application = app.typed()
        connectSignal(app.pointer, "activate", .instanceOnly) { [weak self] in self?.started() }
        connectSignal(app.pointer, "shutdown", .instanceOnly) { [weak self] in self?.handlers.willTerminate?() }
        let status = g_application_run(app.typed(), 0, nil)
        // A run that ended with its last window closed, not through terminate, leaves the panels
        // that do not wait on screen.
        AppPanels.cancelAll()
        // An application that quits (terminate) leaves its windows open, each holding the
        // application; they go here, with no handler asked or told.
        for (windowUUID, presented) in windows {
            presented.closingByHost = true
            presented.renderTree?.detach()
            WindowRegistry.shared.unregister(windowUUID, window: presented.window)
            gtk_window_destroy(presented.window)
        }
        windows = [:]
        pendingWindows = []
        // A load still running is dropped; its hold went with the application.
        remoteLoads = [:]
        hasStarted = false
        isActive = false
        holdsWhileWindowless = false
        AppCommands.shared.stop()
        AppCommands.shared.quitHandler = nil
        application = nil
        return status
    }

    /// Adds the CommandMenu and CommandGroup elements in `json` (a JSON array) to the
    /// application's primary menu (AppCommands); nil only makes sure the menu is there. Returns
    /// false for JSON that is not such an array.
    @discardableResult
    public func loadMenuBar(json: String?) -> Bool {
        AppCommands.shared.load(json: json)
    }

    /// The window a panel is modal to: the active one, nil when there is none.
    func activeWindow() -> UnsafeMutablePointer<GtkWindow>? {
        guard let application else { return nil }
        return gtk_application_get_active_window(typed(OpaquePointer(application)))
    }

    /// The UUID of the active window ("" when none of the application's windows is active), the
    /// window a menu command acts on.
    func activeWindowUUID() -> String {
        guard let application, let active = gtk_application_get_active_window(typed(OpaquePointer(application))) else { return "" }
        return windows.first { $0.value.window == active }?.key ?? ""
    }

    /// Ends the application, unless the shouldTerminate handler says no.
    public func terminate() {
        guard application != nil || displaylessLoop != nil else { return }
        if let shouldTerminate = handlers.shouldTerminate, !shouldTerminate() { return }
        if let displaylessLoop {
            g_main_loop_quit(displaylessLoop)
            return
        }
        guard let application else { return }
        // An alert or file panel up runs a nested main loop, which quitting would not end: each
        // call returns nil, and the run ends after them.
        AppPanels.cancelAll()
        g_application_quit(typed(application))
    }

    /// "activate": the application has started.
    private func started() {
        // GApplication activates again when a second instance is launched; nothing to do then.
        guard !hasStarted else { return }
        hasStarted = true
        applyIcon()
        if let application {
            // Ctrl+Q asks shouldTerminate, as the user's other ways to quit do.
            AppCommands.shared.quitHandler = { [weak self] in self?.terminate() }
            AppCommands.shared.start(application, name: name ?? ProcessInfo.processInfo.processName,
                                     version: version, copyright: copyright)
        }
        handlers.willFinishLaunching?()
        let pending = pendingWindows
        pendingWindows = []
        for window in pending {
            present(window.source, windowUUID: window.windowUUID, title: window.title, options: window.options)
        }
        if windows.isEmpty {
            holdWhileWindowless()
        }
        handlers.didFinishLaunching?()
    }

    /// Takes the name, application ID, icon, version and copyright the host did not set from the
    /// bundle's Info.plist (AppBundle), as Apple's bundles give them.
    private func applyBundleInfo() {
        guard let info = AppBundle.info(in: AppBundle.folder) else { return }
        if name == nil, let infoName = info.name { name = infoName }
        if applicationID == nil { applicationID = info.applicationID }
        if icon == nil, let infoIcon = info.iconValue() { icon = infoIcon }
        if version == nil { version = info.version }
        if copyright == nil { copyright = info.copyright }
    }

    /// The ID set, else "com.abracode.actionui." and the name made valid, else a fixed one.
    private func resolvedApplicationID() -> String {
        if let applicationID {
            if g_application_id_is_valid(applicationID) != 0 { return applicationID }
            ActionUIModel.shared.logger.log("'\(applicationID)' is not a valid application ID; using one made from the name", .warning)
        }
        let fallback = "com.abracode.actionui.app"
        guard let name, !name.isEmpty else { return fallback }
        let element = String(name.lowercased().unicodeScalars.map { scalar in
            (scalar.isASCII && (scalar.properties.isAlphabetic || ("0"..."9").contains(scalar))) ? Character(scalar) : "-"
        })
        let made = "com.abracode.actionui." + (element.first?.isNumber == true ? "app-" + element : element)
        return g_application_id_is_valid(made) != 0 ? made : fallback
    }

    /// The default icon of the application's windows: a file (a path, or a name a file has in
    /// the current folder, as on Apple, which takes a path) is found through its folder, added
    /// once to the icon theme's search path, and its name; anything else is a theme name. GTK
    /// reads unthemed icons from PNG and SVG files only.
    private func applyIcon() {
        guard let icon, let display = gdk_display_get_default() else { return }
        guard icon.contains("/") || g_file_test(icon, fileTestIsRegular) != 0 else {
            // A theme name, or an image of that name in the Assets folder of the app's bundle.
            AppBundle.addToIconTheme()
            gtk_window_set_default_icon_name(icon)
            return
        }
        guard let path = takeGString(g_canonicalize_filename(icon, nil)) else { return }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        let folder = parts.dropLast().joined(separator: "/")
        var name = String(parts.last ?? "")
        // GTK matches the suffixes ".png" and ".svg" exactly: ".PNG" or none is not found.
        if !name.hasSuffix(".png") && !name.hasSuffix(".svg") {
            ActionUIModel.shared.logger.log("The icon \(path) does not end in .png or .svg, which GTK needs; it may not show", .warning)
        }
        if let dot = name.lastIndex(of: "."), dot != name.startIndex {
            name = String(name[..<dot])
        }
        let searchFolder = folder.isEmpty ? "/" : folder
        if iconFolders.insert(searchFolder).inserted {
            gtk_icon_theme_add_search_path(gtk_icon_theme_get_for_display(display), searchFolder)
        }
        gtk_window_set_default_icon_name(name)
    }

    // MARK: Windows

    /// Loads ActionUI JSON from `urlString` (a file URL or path, or an http or https URL) and shows it
    /// in a new window titled `title`, else the file's name. Before the application starts, the
    /// window waits; a window for http or https JSON opens at once with a spinner and its JSON loads into it.
    public func presentWindow(url urlString: String, windowUUID: String, title: String?, options: WindowOptions = WindowOptions()) {
        present(.url(urlString), windowUUID: windowUUID, title: title, options: options)
    }

    /// Loads the JSON in `json` and shows it in a new window titled `title`, else the
    /// application's name. Before the application starts, the window waits.
    public func presentWindow(json: Data, windowUUID: String, title: String?, options: WindowOptions = WindowOptions()) {
        present(.json(json), windowUUID: windowUUID, title: title, options: options)
    }

    /// Loads the JSON in `json` into the model and shows nothing, so a host can read what the
    /// load logged, and refuse the JSON, before the user sees a window. It needs no display. No
    /// widget is built until the window is presented: building starts a WebView's page and an
    /// AsyncImage's fetch, which JSON that is only checked must not do. A window under
    /// `windowUUID` closes, as for presentWindow, or is dropped if it is still waiting. A UUID has
    /// one prepared window at a time: the model holds the last JSON loaded under it, and that
    /// is what shows. The JSON's commands join the primary menu when it is presented, not here.
    public func prepareWindow(json: Data, windowUUID: String) -> PreparedWindow {
        pendingWindows.removeAll { $0.windowUUID == windowUUID }
        queuedModelRemovals.remove(windowUUID)
        let replacesWindow = windows[windowUUID] != nil || remoteLoads[windowUUID] != nil
        dropRemoteLoad(windowUUID)
        closeForNewContent(windowUUID)
        // No window need follow, unlike in present: the host closed this one (see "Closing" above).
        if replacesWindow, windows.isEmpty, remoteLoads.isEmpty {
            holdWhileWindowless()
        }
        let loaded = load(.json(json), windowUUID: windowUUID)
        return PreparedWindow(windowUUID: windowUUID, error: loaded.error, defaultTitle: loaded.defaultTitle, commands: loaded.commands)
    }

    /// Shows prepared JSON in a new window titled `title`, else the application's name, or
    /// its load error when `prepared.error` is set. Each prepared window shows once. Before the
    /// application starts, the window waits.
    public func presentWindow(prepared: PreparedWindow, title: String?, options: WindowOptions = WindowOptions()) {
        guard !prepared.isUsed else {
            ActionUIModel.shared.logger.log("Window \(prepared.windowUUID): a prepared window shows once; prepare it again", .error)
            return
        }
        prepared.isUsed = true
        present(.prepared(prepared), windowUUID: prepared.windowUUID, title: title, options: options)
    }

    /// Closes the window under `windowUUID`, with no handler asked or told: new JSON is
    /// taking its model.
    private func closeForNewContent(_ windowUUID: String) {
        guard let existing = windows[windowUUID] else { return }
        ActionUIModel.shared.logger.log("A window \(windowUUID) is already on screen; closing it for the new one", .warning)
        existing.closingByHost = true
        existing.renderTree?.detach()
        gtk_window_destroy(existing.window)
    }

    private func present(_ source: WindowSource, windowUUID: String, title: String?, options: WindowOptions) {
        guard let application, hasStarted else {
            pendingWindows.append(PendingWindow(source: source, windowUUID: windowUUID, title: title, options: options))
            return
        }
        dropRemoteLoad(windowUUID)
        closeForNewContent(windowUUID)
        if case .url(let text) = source, Self.isRemote(text) {
            // As on Apple: the window opens at once, at a SwiftUI WindowGroup's default size unless the options
            // give one, with a spinner, and its JSON loads into it (loadRemote).
            let spinner = adw_spinner_new()!
            gtk_widget_set_size_request(spinner, 32, 32)
            gtk_widget_set_halign(spinner, GTK_ALIGN_CENTER)
            gtk_widget_set_valign(spinner, GTK_ALIGN_CENTER)
            // A side of zero or less keeps the opening one: the spinner's own would open the window 32 wide.
            let given = options.contentSize ?? (width: 0, height: 0)
            let size = (width: given.width > 0 ? given.width : WindowAssembly.openingWidth,
                        height: given.height > 0 ? given.height : Int(WindowAssembly.openingHeight))
            // Nil when its windowWillPresent handler replaced it: nothing to load into.
            guard let presented = openWindow(windowUUID: windowUUID, title: title ?? Self.addressTitle(text), content: spinner, renderTree: nil,
                                             commandsKey: nil, contentSize: size, options: options, application: application) else { return }
            loadRemote(text, into: presented, windowUUID: windowUUID, title: title, options: options, application: application)
            return
        }
        let loaded = load(source, windowUUID: windowUUID)
        // Only now: JSON prepared and refused adds nothing to the user's menu.
        if let commands = loaded.commands {
            AppCommands.shared.load(json: commands.json, once: commands.key)
        }
        let renderTree = loaded.error == nil ? AdwaitaWindow.forWindow(windowUUID) : nil
        let content = renderTree?.contentWidget ?? WindowAssembly.errorContent(loaded.error ?? "The ActionUI JSON has no content")
        openWindow(windowUUID: windowUUID, title: title ?? loaded.defaultTitle ?? name ?? ProcessInfo.processInfo.processName,
                   content: content, renderTree: renderTree, commandsKey: loaded.commands?.key, contentSize: options.contentSize,
                   options: options, application: application)
    }

    /// Makes, registers and presents the window showing `windowUUID`, with `content` (the JSON's, its error, or a
    /// window's spinner while its JSON loads), at `contentSize` when given, else at its content's size. Nil when
    /// its windowWillPresent handler replaced it (a present or prepareWindow of the UUID destroyed it).
    @discardableResult
    private func openWindow(windowUUID: String, title: String, content: WidgetPointer, renderTree: AdwaitaWindow?, commandsKey: String?,
                            contentSize: (width: Int, height: Int)?, options: WindowOptions,
                            application: UnsafeMutablePointer<AdwApplication>) -> PresentedWindow? {
        let window: UnsafeMutablePointer<GtkWindow> = typed(adw_application_window_new(typed(application))!)
        gtk_window_set_title(window, title)
        // Each made once for the window, as WindowOptions says.
        let hostBars = (top: options.topBar.map { $0().assumingMemoryBound(to: GtkWidget.self) },
                        bottom: options.bottomBar.map { $0().assumingMemoryBound(to: GtkWidget.self) })
        let (size, toolbar) = assemble(window, content: content, renderTree: renderTree, windowUUID: windowUUID, contentSize: contentSize,
                                       options: options, hostBars: hostBars)
        gtk_window_set_default_size(window, size.width, size.height)
        gtk_window_set_resizable(window, options.isResizable ? 1 : 0)

        let presented = PresentedWindow(window: window, renderTree: renderTree)
        presented.commandsKey = commandsKey
        presented.toolbar = toolbar
        presented.hostBars = hostBars
        windows[windowUUID] = presented
        WindowRegistry.shared.register(windowUUID, window: window, renderTree: renderTree, barsHeight: size.barsHeight)
        connectBooleanSignal(window, "close-request") { [weak self, weak presented] in
            guard let self, let presented else { return false }
            return !self.windowWillClose(windowUUID, presented)
        }
        connectSignal(window, "destroy", .instanceOnly) { [weak self, weak presented] in
            guard let self, let presented, self.windows[windowUUID] === presented else { return }
            presented.renderTree?.detach()
            self.windows[windowUUID] = nil
            WindowRegistry.shared.unregister(windowUUID, window: presented.window)
            AppBundle.setContentFolder(nil, window: windowUUID)
            self.removeCommandsIfLast(presented)
        }
        connectSignal(window, "notify::is-active", .instanceAndArgument) { [weak self] in
            self?.queueActiveCheck()
        }
        handlers.windowWillPresent?(windowUUID)
        // A handler that replaced the window destroyed it, and GTK freed it: presenting it would use freed memory.
        guard windows[windowUUID] === presented else { return nil }
        gtk_window_present(window)
        if holdsWhileWindowless {
            // The window holds the application now.
            holdsWhileWindowless = false
            g_application_release(typed(application))
        }
        return presented
    }

    /// Puts `content` in `window`, in a new toolbar view (a header bar with the primary menu unless the JSON brings its
    /// own, the host's bars, toasts over the content) that becomes the window's content, replacing what it showed;
    /// the size the window opens at for it (WindowAssembly.assemble), and the toolbar view.
    private func assemble(_ window: UnsafeMutablePointer<GtkWindow>, content: WidgetPointer, renderTree: AdwaitaWindow?, windowUUID: String,
                          contentSize: (width: Int, height: Int)?, options: WindowOptions,
                          hostBars: (top: WidgetPointer?, bottom: WidgetPointer?))
        -> (size: (width: Int32, height: Int32, barsHeight: Int32), toolbar: WidgetPointer) {
        let toolbar = adw_toolbar_view_new()!
        adw_application_window_set_content(typed(window), toolbar)
        let size = WindowAssembly.assemble(window, toolbar: toolbar, content: content, renderTree: renderTree, windowUUID: windowUUID,
                                           subtitle: options.subtitle, contentSize: contentSize, presents: true,
                                           titleCarriesSubtitle: options.titleCarriesSubtitle, topBar: hostBars.top, bottomBar: hostBars.bottom)
        return (size, toolbar)
    }

    /// Shows the JSON fetched for a window that opened with a spinner (loadRemote) in that window, or the error it
    /// could not be loaded with. The window keeps its size, as on Apple; it is titled by the JSON's WindowGroup, else
    /// the address, unless the host gave a title.
    private func fill(_ presented: PresentedWindow, with source: WindowSource, windowUUID: String, title: String?, options: WindowOptions) {
        let loaded = load(source, windowUUID: windowUUID)
        if let commands = loaded.commands {
            AppCommands.shared.load(json: commands.json, once: commands.key)
        }
        let renderTree = loaded.error == nil ? AdwaitaWindow.forWindow(windowUUID) : nil
        let content = renderTree?.contentWidget ?? WindowAssembly.errorContent(loaded.error ?? "The ActionUI JSON has no content")
        if title == nil, let shown = loaded.defaultTitle {
            gtk_window_set_title(presented.window, shown)
        }
        // The host's bars move from the spinner's toolbar view to the new one, held while they are in neither.
        let bars = [presented.hostBars.top, presented.hostBars.bottom].compactMap { $0 }
        // Taking the bars out of the window takes the focus out of them (the user typing in one while the JSON
        // loads): it goes back once they are in the new toolbar view.
        let barFocus = gtk_window_get_focus(presented.window).flatMap { focus in
            bars.contains { focus == $0 || gtk_widget_is_ancestor(focus, $0) != 0 } ? focus : nil
        }
        barFocus.map { _ = g_object_ref($0) }
        for bar in bars {
            g_object_ref(bar)
            if let old = presented.toolbar {
                adw_toolbar_view_remove(OpaquePointer(old), bar)
            }
        }
        let (size, toolbar) = assemble(presented.window, content: content, renderTree: renderTree, windowUUID: windowUUID, contentSize: nil,
                                       options: options, hostBars: presented.hostBars)
        bars.forEach { g_object_unref($0) }
        presented.toolbar = toolbar
        presented.renderTree = renderTree
        presented.commandsKey = loaded.commands?.key
        WindowRegistry.shared.register(windowUUID, window: presented.window, renderTree: renderTree, barsHeight: size.barsHeight)
        if let barFocus {
            // A text widget keeps what the user typed unselected.
            if g_type_check_instance_is_a(typed(barFocus), gtk_text_get_type()) != 0 {
                _ = gtk_text_grab_focus_without_selecting(typed(barFocus))
            } else {
                _ = gtk_widget_grab_focus(barFocus)
            }
            g_object_unref(barFocus)
        } else {
            // GTK gives a window its first focus as it shows it, and the spinner's window had only its header
            // bar to give it to: the loaded content's first control takes it now, as in a window that opened
            // with its JSON. Content with no control leaves the focus where it is.
            _ = gtk_widget_child_focus(content, GTK_DIR_TAB_FORWARD)
        }
    }

    /// Builds a prepared window as presentWindow would, titled `title`, and draws it
    /// without presenting it: the compositor never hears of the window, so nothing shows and the
    /// focus stays where it is. The JSON's commands do not join the primary menu, and its
    /// modals, dialogs and toasts do not show. Nil, and logged, when there is no display, the
    /// application has not started, or the JSON could not be loaded. Each prepared window
    /// shows or renders once.
    public func renderOffscreen(prepared: PreparedWindow, title: String?, options: WindowOptions = WindowOptions()) -> OffscreenWindow? {
        guard !prepared.isUsed else {
            ActionUIModel.shared.logger.log("Window \(prepared.windowUUID): a prepared window shows once; prepare it again", .error)
            return nil
        }
        prepared.isUsed = true
        guard hasStarted, application != nil else {
            ActionUIModel.shared.logger.log("Window \(prepared.windowUUID): the application has not started; nothing to render with", .error)
            return nil
        }
        guard prepared.error == nil, let renderTree = AdwaitaWindow.forWindow(prepared.windowUUID) else {
            ActionUIModel.shared.logger.log("Window \(prepared.windowUUID): the ActionUI JSON could not be loaded; nothing to render", .error)
            return nil
        }
        guard let content = renderTree.contentWidget else { return nil }
        // Not an application window: GTK would count it among the application's windows.
        let window: UnsafeMutablePointer<GtkWindow> = typed(adw_window_new()!)
        gtk_window_set_title(window, title ?? prepared.defaultTitle ?? name ?? ProcessInfo.processInfo.processName)
        let toolbar = adw_toolbar_view_new()!
        adw_window_set_content(typed(window), toolbar)
        let size = WindowAssembly.assemble(window, toolbar: toolbar, content: content, renderTree: renderTree, windowUUID: prepared.windowUUID,
                            subtitle: options.subtitle, contentSize: options.contentSize, presents: false,
                            titleCarriesSubtitle: options.titleCarriesSubtitle, topBar: options.topBar.map { $0().assumingMemoryBound(to: GtkWidget.self) },
                            bottomBar: options.bottomBar.map { $0().assumingMemoryBound(to: GtkWidget.self) })
        // The toolbars join the header bar in the scheduler's next flush; now, so the window is
        // complete when this returns and what its renderers log is logged here.
        SyncScheduler.shared.flush()
        return OffscreenWindow(window: window, toolbar: toolbar, renderTree: renderTree, width: size.width, height: size.height)
    }

    /// Holds the application open with no window (see "Closing" above), once; presenting a window
    /// releases the hold.
    private func holdWhileWindowless() {
        guard !holdsWhileWindowless, let application else { return }
        holdsWhileWindowless = true
        g_application_hold(typed(application))
    }

    /// Brings the window showing `windowUUID` to the front; false when it is not on screen.
    @discardableResult
    public func showWindow(_ windowUUID: String) -> Bool {
        guard let window = windows[windowUUID]?.window else { return false }
        gtk_window_present(window)
        return true
    }

    /// Closes the window showing `windowUUID`; windowWillClose fires, shouldTerminate is not
    /// asked. A window still waiting for the application to start, or for its JSON to load, is
    /// dropped. The application keeps running when that was its last window (see "Closing" above).
    public func closeWindow(_ windowUUID: String) {
        pendingWindows.removeAll { $0.windowUUID == windowUUID }
        // The load was the last thing holding the application: it stays open without it.
        if hasStarted, windows.isEmpty, remoteLoads[windowUUID] != nil, remoteLoads.count == 1 {
            holdWhileWindowless()
        }
        dropRemoteLoad(windowUUID)
        guard let presented = windows[windowUUID] else { return }
        presented.closingByHost = true
        // AdwDialogHost answers a close request while a dialog is up by closing that dialog, not
        // the window (as for the user's close): the presentations come down first.
        presented.renderTree?.presenter?.stop()
        presented.renderTree?.root?.takeDownPresentations()
        gtk_window_close(presented.window)
        // GTK closes nothing for a window not realized yet or already closing; a later close by
        // the user must ask again, and the presentations (window-level and the elements') come back.
        if windows[windowUUID] === presented {
            presented.closingByHost = false
            presented.renderTree?.presenter?.resume()
            presented.renderTree?.root?.restorePresentations()
        }
    }

    /// A window that has left `windows`: its WindowGroup's commands leave the menu with the group's
    /// last window.
    private func removeCommandsIfLast(_ presented: PresentedWindow) {
        guard let key = presented.commandsKey, !windows.values.contains(where: { $0.commandsKey == key }) else { return }
        AppCommands.shared.removeWindowGroup(key)
    }

    /// "close-request": whether the window closes. The user's close of the last window (no other
    /// window loading either) asks shouldTerminate first, and ends the application; the host's
    /// close of the last window, and the user's with keepsRunningWithoutWindows, hold the application
    /// open instead (see "Closing" above). A load replacing the window is dropped.
    private func windowWillClose(_ windowUUID: String, _ presented: PresentedWindow) -> Bool {
        let isLast = windows.count == 1 && remoteLoads.keys.allSatisfy { $0 == windowUUID }
        let keepsRunning = presented.closingByHost || keepsRunningWithoutWindows
        if !keepsRunning, isLast, let shouldTerminate = handlers.shouldTerminate, !shouldTerminate() {
            return false
        }
        if keepsRunning, isLast {
            holdWhileWindowless()
        }
        if windows[windowUUID] === presented {
            windows[windowUUID] = nil
            WindowRegistry.shared.unregister(windowUUID, window: presented.window)
            dropRemoteLoad(windowUUID)
            AppBundle.setContentFolder(nil, window: windowUUID)
            removeCommandsIfLast(presented)
        }
        handlers.windowWillClose?(windowUUID)
        presented.renderTree?.detach()
        // The window's ActionUI model goes after the handler, which may read its values, and the
        // rest of this turn of the main loop; an app that opens and closes windows for a long time
        // would otherwise keep every one. Through the main queue, behind the disappear actions the
        // detach above queued there (NodeAppearance), which read the values too. Not when a window
        // under the same UUID is on screen, loading or prepared again by then (the client reopened
        // it): that window's model is in use.
        queuedModelRemovals.insert(windowUUID)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.queuedModelRemovals.remove(windowUUID) != nil,
                  self.windows[windowUUID] == nil, self.remoteLoads[windowUUID] == nil,
                  !self.pendingWindows.contains(where: { $0.windowUUID == windowUUID }) else { return }
            ActionUIModel.shared.removeWindow(windowUUID)
        }
        return true
    }

    /// The JSON of a window: loaded into the model under `windowUUID`, or why it is not, the
    /// title a file gives, and a WindowGroup's commands for the primary menu: one that fails to load
    /// brings none, as on Apple, where it has no scene.
    private func load(_ source: WindowSource, windowUUID: String) -> (error: String?, defaultTitle: String?, commands: (json: String, key: String)?) {
        let logger = ActionUIModel.shared.logger
        // A file's folder is where its LoadableViews find their names; other JSON has none.
        AppBundle.setContentFolder(nil, window: windowUUID)
        switch source {
        case .json(let data):
            let group = windowGroup(data, format: "json")
            do {
                try loadContent(group, format: "json", windowUUID: windowUUID)
                return (nil, group.title, group.commands)
            } catch {
                logger.log("Window \(windowUUID): the JSON could not be loaded: \(error)", .error)
                return ("The ActionUI JSON could not be loaded: \(error)", group.title, nil)
            }
        case .fetched(let text, let data, let finalText):
            let url = URL(string: text)
            let title = url.map { $0.deletingPathExtension().lastPathComponent }.flatMap { $0.isEmpty || $0 == "/" ? nil : $0 }
            guard let url, let data else {
                logger.log("Window \(windowUUID): \(text) could not be loaded", .error)
                return ("\(text) could not be loaded", title, nil)
            }
            // Where it finally came from decides its origin: a trusted server's redirect elsewhere
            // does not make the other server's JSON trusted.
            // One Foundation cannot read is not loaded, rather than passing for `url`.
            let finalURL: URL
            if let finalText {
                guard let parsed = URL(string: finalText) else {
                    logger.log("Window \(windowUUID): \(text) was redirected to \(finalText), an address that cannot be read", .error)
                    return ("\(text) could not be loaded", title, nil)
                }
                finalURL = parsed
            } else {
                finalURL = url
            }
            let format = AppBundle.contentFormat(of: url)
            let group = windowGroup(data, format: format)
            do {
                try loadContent(group, format: format, windowUUID: windowUUID, from: finalURL)
                // No commands from a server, trusted or not: as on Apple, where a WindowGroup's
                // commands come only from the app's own scenes, never from a window loaded at run time.
                return (nil, group.title ?? title, ownCommands(group, from: text, isAppResource: false))
            } catch {
                logger.log("Window \(windowUUID): \(text) could not be loaded: \(error)", .error)
                return ("\(text) could not be loaded: \(error)", group.title ?? title, nil)
            }
        case .url(let text):
            let url: URL
            if text.lowercased().hasPrefix("file://"), let fileURL = URL(string: text) {
                url = fileURL
            } else {
                url = URL(fileURLWithPath: text)
            }
            var title = url.deletingPathExtension().lastPathComponent
            do {
                let format = AppBundle.contentFormat(of: url)
                let group = windowGroup(try Data(contentsOf: url), format: format)
                title = group.title ?? title
                AppBundle.setContentFolder(url.deletingLastPathComponent().path, window: windowUUID)
                try loadContent(group, format: format, windowUUID: windowUUID, from: url)
                return (nil, title, ownCommands(group, from: url.path, isAppResource: Self.isInResourceFolder(url)))
            } catch {
                logger.log("Window \(windowUUID): \(url.path) could not be loaded: \(error)", .error)
                return ("\(url.path) could not be loaded: \(error)", title, nil)
            }
        case .prepared(let prepared):
            return (prepared.error, prepared.defaultTitle, prepared.commands)
        }
    }

    /// A WindowGroup in ActionUI JSON (on Apple, the window scene of a SwiftUI app) as a window:
    /// its content is the window's JSON and its title the window's default title, and its
    /// commands join the primary menu when its window shows, once per group (by windowGroupID,
    /// else title, as Apple names the group); one with no content cannot be loaded, as Apple shows
    /// "No content provided". Any other JSON comes back as it is. JSON only: a property list has no
    /// WindowGroup scene. One larger than the cap comes back unread, for the load to refuse: its
    /// content alone could be under the cap.
    func windowGroup(_ data: Data, format: String) -> WindowContent {
        guard format == "json", data.count <= ActionUIModel.maximumJSONSize,
              let parsed = (try? ActionUIJSON.value(from: String(decoding: data, as: UTF8.self))) as? [String: Any],
              parsed["type"] as? String == "WindowGroup" else { return WindowContent(data: data) }
        // Its platform overrides ("title:linux" and the like) resolved first, as Core resolves them
        // in the whole JSON on Apple.
        let filter = PlatformFilter(active: PlatformFilter.runtimeActiveSet, logger: ActionUIModel.shared.logger)
        let root = filter.filter(parsed) as? [String: Any] ?? parsed
        let properties = root["properties"] as? [String: Any] ?? [:]
        let title = (properties["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        var group = WindowContent(data: data, title: title)
        if let commands = root["commands"] as? [Any], let json = try? ActionUIJSON.string(from: commands) {
            let key = (properties["windowGroupID"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? title ?? json
            group.commands = (json, key)
        }
        guard let content = root["content"], let json = try? ActionUIJSON.string(from: content) else {
            // As Apple's WindowGroup shows "No content provided".
            group.error = "the WindowGroup has no content"
            return group
        }
        group.data = Data(json.utf8)
        return group
    }

    /// A WindowGroup's commands when its JSON is the app's own (`isAppResource`), else none, with
    /// a warning naming where the JSON came from. Host JSON does not come through here: the
    /// host passed it, so its commands are the host's.
    private func ownCommands(_ group: WindowContent, from source: String, isAppResource: Bool) -> (json: String, key: String)? {
        guard let commands = group.commands else { return nil }
        if isAppResource { return commands }
        ActionUIModel.shared.logger.log("WindowGroup commands from \(source) are ignored: only JSON in the app's resource folder, or JSON the host passes, adds menu commands", .warning)
        return nil
    }

    /// Whether `url` names a file inside the app's resource folder (AppBundle.folder), after
    /// symbolic links in both are resolved, so a link placed there cannot point elsewhere.
    static func isInResourceFolder(_ url: URL) -> Bool {
        guard let folder = AppBundle.folder else { return false }
        return ActionUIResourceFolder.isFile(url, inside: folder)
    }

    /// A window's JSON as windowGroup leaves it: what to load, its default title, the commands
    /// to add once it shows, or why it cannot be.
    struct WindowContent {
        var data: Data
        var title: String? = nil
        var commands: (json: String, key: String)? = nil
        var error: String? = nil
    }

    private struct ContentError: Error, CustomStringConvertible {
        let description: String
    }

    /// Loads `group` into the model under `windowUUID`.
    /// `url`: the file or http address the JSON was read from (its origin), nil for host JSON.
    private func loadContent(_ group: WindowContent, format: String, windowUUID: String, from url: URL? = nil) throws {
        if let error = group.error {
            throw ContentError(description: error)
        }
        try ActionUIModel.shared.loadWindowContent(group.data, format: format, windowUUID: windowUUID, from: url)
    }

    /// Whether `text` is an http or https URL, which loads after its window opens.
    private static func isRemote(_ text: String) -> Bool {
        let lowered = text.lowercased()
        return lowered.hasPrefix("http://") || lowered.hasPrefix("https://")
    }

    /// Loads http or https JSON, then shows it in `presented` (fill; the error when it could not
    /// be loaded), unless a newer presentWindow or a closeWindow for the UUID came meanwhile.
    private func loadRemote(_ text: String, into presented: PresentedWindow, windowUUID: String, title: String?, options: WindowOptions,
                            application: UnsafeMutablePointer<AdwApplication>) {
        remoteLoadCounter &+= 1
        let load = remoteLoadCounter
        remoteLoads[windowUUID] = load
        g_application_hold(typed(application))
        URLLoader.fetch(text, maximumSize: URLLoader.maximumJSONFetchSize) { [weak self] bytes in
            guard let self, self.remoteLoads[windowUUID] == load else { return }
            // The window holds the application now.
            self.dropRemoteLoad(windowUUID)
            guard self.windows[windowUUID] === presented else { return }
            self.fill(presented, with: .fetched(text, bytes?.data, finalURL: bytes?.url), windowUUID: windowUUID, title: title, options: options)
        }
    }

    /// The title a window loading from the address `text` opens with: the address's file name without its
    /// extension, else the whole address ("https://example.com/").
    static func addressTitle(_ text: String) -> String {
        let lastPart = URL(string: text)?.deletingPathExtension().lastPathComponent ?? ""
        return lastPart.isEmpty || lastPart == "/" ? text : lastPart
    }

    /// Ends `windowUUID`'s load, if one is running: its result is dropped, its hold released.
    private func dropRemoteLoad(_ windowUUID: String) {
        guard remoteLoads.removeValue(forKey: windowUUID) != nil, let application else { return }
        g_application_release(typed(application))
    }

    // MARK: Active state

    private func queueActiveCheck() {
        guard !activeCheckQueued else { return }
        activeCheckQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.activeCheckQueued = false
            let active = self.windows.values.contains { gtk_window_is_active($0.window) != 0 }
            guard active != self.isActive else { return }
            self.isActive = active
            if active {
                self.handlers.willBecomeActive?()
                self.handlers.didBecomeActive?()
            } else {
                self.handlers.willResignActive?()
                self.handlers.didResignActive?()
            }
        }
    }
}
