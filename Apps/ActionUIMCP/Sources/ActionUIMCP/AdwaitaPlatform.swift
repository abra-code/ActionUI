// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

// AdwaitaPlatform.swift - the windows on Linux, through ActionUI's GTK application. The runtime sizes
// each window; this layer starts each window's title with who asked (windowTitle), the provenance
// line then showing only where the title is out of sight and in sheets, and adds the mark under the
// header bar, a bar with the source, time and Save on `show` windows. A window takes the keyboard focus when it opens,
// whatever `activate` says: Wayland has no request to leave the focus where it was.

#if os(Linux)
import FoundationEssentials
import ActionUI
import ActionUIAdwaitaApplication
import ActionUICachedImage
import ActionUIDiff
import ActionUIQuickLook
import ActionUIRichText
import ActionUISwiftAdapter
import MCPStdio

@MainActor
final class AdwaitaPlatform: WindowPlatform {
    typealias Content = AdwaitaApplication.PreparedWindow
    typealias FileType = String

    nonisolated static let systemName = "Linux"
    nonisolated static let shownContent = "report, file, image, PDF, video, web page, diff, table, or chart"
    nonisolated static let noticeDescription = """
        Show a short desktop notification, for example that a long job finished. Returns {shown} \
        once the desktop took it. It does not take focus; the desktop places and styles it, may \
        hide it sooner than duration_s, and holds it back in do-not-disturb mode. Markdown keeps \
        bold and italic only. It is gone after duration_s; nothing comes back from it.
        """
    nonisolated static let verifierPlatform = "linux"
    nonisolated static let keepsWindows = true
    /// A kept window's styleMask (KeptWindowState): it resizes.
    nonisolated static let resizableStyle: UInt = 1
    /// The runtime removes a closed window's model itself, after the disappear actions that read it.
    nonisolated static let removesClosedWindowModels = true
    /// How long a capture waits for a window that just opened to be drawn, in tries of 50 ms.
    private static let captureTries = 40

    weak var host: WindowHost?
    private let application = AdwaitaApplication.shared
    /// The open windows' titles, for a keeper: the runtime does not hand them out.
    private var titles: [String: String] = [:]

    init() {
        application.handlers.windowWillClose = { [weak self] windowID in
            self?.titles[windowID] = nil
            self?.host?.windowClosed(windowID)
        }
    }

    static func registerAddOns() {
        ActionUICachedImage.register()
        ActionUIDiff.register()
        ActionUIRichText.register()
        ActionUIQuickLook.register()
        // A window that an agent asked for shows a file, but does not open it in an app.
        ActionUIQuickLook.offersOpen = false
    }

    /// A server runs with no window much of the time, and over SSH with no display at all. A keeper
    /// is an ordinary application: it ends when the user closes its last window, and Ctrl+Q ends it,
    /// as its Quit does on macOS. The server's Ctrl+Q goes, as the server has no Quit on macOS: it
    /// would end the client's server, and closing the windows is enough.
    /// The application ID is the desktop entry's (DesktopEntry.swift), which gives the windows their
    /// icon and name on GNOME; the icon set here is the windows' own, which some desktops show without
    /// one. The name, version and copyright line are what the About item of the windows' menu shows,
    /// as the About panel does on macOS (where the name and copyright come from Info.plist).
    /// The menu has Save..., a `show` window's Save (LinuxShowFooter.pressSave), as macOS's File menu
    /// does. Its shortcut, Ctrl+S, is each Save button's own (not the application's, which would
    /// take Ctrl+S from every window), so the menu shows none. Its action goes to a handler of the
    /// server's own, never to an agent's events; a show_ui Button firing the same ID names its own
    /// window, which has no Save.
    static func prepareApplication(isKeeper: Bool) {
        AdwaitaApplication.shared.name = DesktopEntry.name
        AdwaitaApplication.shared.version = serverVersion
        AdwaitaApplication.shared.copyright = "Copyright \u{00A9} 2026 Abracode. All rights reserved."
        AdwaitaApplication.shared.applicationID = DesktopEntry.applicationID
        if let icon = DesktopEntry.iconPath {
            AdwaitaApplication.shared.icon = icon
        }
        AdwaitaApplication.shared.keepsRunningWithoutWindows = !isKeeper
        AdwaitaApplication.shared.runsWithoutDisplay = !isKeeper
        ActionUISwift.registerActionHandler(actionID: LinuxShowFooter.saveActionID) { _, windowUUID, _, _, _ in
            MainActor.assumeIsolated { LinuxShowFooter.pressSave(windowID: windowUUID) }
        }
        let save = #"{"type": "CommandGroup", "properties": {"placementTarget": "saveItem"}, "children": [{"type": "Button", "properties": {"title": "Save\#u{2026}", "actionID": "\#(LinuxShowFooter.saveActionID)"}}]}"#
        let noQuit = #"{"type": "CommandGroup", "properties": {"placementTarget": "appTermination", "placement": "replacing"}}"#
        AdwaitaApplication.shared.loadMenuBar(json: "[" + (isKeeper ? [save] : [save, noQuit]).joined(separator: ", ") + "]")
    }

    static func runApplication() {
        AdwaitaApplication.shared.run()
    }

    /// Notices end with the session, as on macOS: the desktop would otherwise show the ones still
    /// queued after the server is gone.
    static func terminateApplication() {
        DesktopNotifications.closeAll()
        AdwaitaApplication.shared.terminate()
    }

    var hasGraphicalSession: Bool {
        application.hasDisplay
    }

    /// Only loads: building the widgets starts a WebView's page and an AsyncImage's fetch, which a
    /// window that is only checked, or is refused, must not do. So the renderer's warnings come
    /// from `present`, and validate_ui does not see them.
    func loadContent(file: URL, windowID: String) -> Content {
        application.prepareWindow(json: (try? Data(contentsOf: file)) ?? Data(), windowUUID: windowID)
    }

    func present(_ content: Content, windowID: String, title: String, subtitle: String, sizing: WindowHost.Sizing,
                 activate: Bool, mark: WindowMark, footer: ShowFooter?) {
        var options = AdwaitaApplication.WindowOptions(subtitle: subtitle)
        switch sizing {
        case .fitting(let resizable):
            options.isResizable = resizable
        case .fixed(let size):
            options.contentSize = (Int(size.width), Int(size.height))
        }
        Self.addChrome(to: &options, mark: mark, footer: footer, windowID: windowID, isDialog: activate)
        // The agent's own title, for a keeper, which puts the window's title together again.
        titles[windowID] = title
        application.presentWindow(prepared: content, title: windowTitle(title, provenance: subtitle), options: options)
    }

    /// The yellow and black mark under the header bar, for a `show` window the bar with its source,
    /// time and Save (AdwaitaPlatform+HazardStrip.swift, AdwaitaPlatform+ShowFooter.swift), as on
    /// macOS; it adds its height to the window's, not to its content's. The title starts with who
    /// asked, so the provenance line shows only where the title is out of sight, and in sheets.
    /// The mark carries the window's Ctrl+W (LinuxWindowMark.closesWindow).
    static func addChrome(to options: inout AdwaitaApplication.WindowOptions, mark: WindowMark, footer: ShowFooter?, windowID: String,
                          isDialog: Bool = false) {
        options.topBar = { LinuxWindowMark.closesWindow(LinuxWindowMark.widget(mark, footer: footer, windowID: windowID), isDialog: isDialog) }
        options.titleCarriesSubtitle = true
    }

    func close(_ windowID: String) {
        application.closeWindow(windowID)
    }

    /// Linux has no Dock icon or menu bar to bring and take away.
    func setShowsInterface(_ shows: Bool) {}

    func capture(_ windowID: String) async throws -> CapturedImage {
        let file = HostSupport.sessionFolder.appendingPathComponent("capture-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        for _ in 0..<Self.captureTries {
            if let size = application.capturePNG(windowUUID: windowID, path: file.path, maxPixels: WindowHost.maxScreenshotPixels) {
                return CapturedImage(png: try Data(contentsOf: file), pixelWidth: size.width, pixelHeight: size.height)
            }
            try await Task.sleep(nanoseconds: 50_000_000)
            guard host?.windows.contains(windowID) == true else {
                throw MCPToolError("window \(windowID) was closed before it could be captured")
            }
        }
        throw MCPToolError("the window was not drawn in time to be captured")
    }

    /// In a window that is never presented, so the compositor never hears of it and the focus
    /// stays with the user (OffscreenWindow). The widgets are built here, so what the renderers log
    /// is captured here, as `present` does for a shown window. Titled "Preview", as on macOS.
    func renderOffscreen(_ content: Content, size: ContentSize?, delay: Double) async throws -> (image: CapturedImage, warnings: [String]) {
        var options = AdwaitaApplication.WindowOptions()
        if let size {
            options.contentSize = (Int(size.width), Int(size.height))
        }
        let built: (result: AdwaitaApplication.OffscreenWindow?, entries: [HostLogger.Entry])
        if let logger = host?.logger {
            built = logger.capture { application.renderOffscreen(prepared: content, title: "Preview", options: options) }
        } else {
            built = (application.renderOffscreen(prepared: content, title: "Preview", options: options), [])
        }
        var warnings = built.entries.filter { $0.level == .warning || $0.level == .error }.map(\.message)
        guard let render = built.result else {
            throw MCPToolError("the ActionUI JSON could not be rendered" + (warnings.isEmpty ? "" : ":\n" + warnings.prefix(20).joined(separator: "\n")))
        }
        defer { render.close() }
        try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        if render.showsWebView {
            warnings.append("A WebView's page is not drawn in ActionUI JSON rendered without showing it on Linux; open it with show_ui and screenshot that window to see the page")
        }
        let file = HostSupport.sessionFolder.appendingPathComponent("render-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        guard let pixels = render.capturePNG(path: file.path, maxPixels: WindowHost.maxScreenshotPixels) else {
            throw MCPToolError("the ActionUI JSON could not be drawn")
        }
        return (CapturedImage(png: try Data(contentsOf: file), pixelWidth: pixels.width, pixelHeight: pixels.height), warnings)
    }

    /// A desktop notification from "ActionUI MCP" with the provenance line as its summary, then the
    /// title and the message. GNOME's banner shows the summary first and cuts the body to one
    /// line, so a long message or title cannot push the provenance line out of view.
    func showNotice(title: String?, message: String, subtitle: String, duration: Double) async throws {
        let error: String? = await withCheckedContinuation { continuation in
            DesktopNotifications.show(appName: DesktopEntry.name, desktopEntry: DesktopEntry.applicationID, summary: subtitle,
                                      heading: title, markdown: message,
                                      seconds: duration) { error in
                continuation.resume(returning: error)
            }
        }
        if let error {
            throw MCPToolError("the notice could not be shown: \(error)")
        }
    }

    nonisolated static func fileType(named name: String) -> String? {
        AppPanels.knowsFileType(name) ? name : nil
    }

    func beginPanel(_ spec: PanelSpec, completion: @escaping @MainActor ([String]?) -> Void) -> @MainActor () -> Void {
        var settings: [String: JSONValue] = [:]
        // A GTK file dialog has a title and no message.
        let message = spec.message.map { oneLine($0, limit: maxAgentTitleLength) }
        // The provenance first, as the macOS panel shows it: the agent's text after it cannot push
        // it out of the header bar or reverse it.
        let heading = [spec.provenance, spec.title, message].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " - ")
        if !heading.isEmpty { settings["title"] = .string(heading) }
        if let directory = spec.directory { settings["directoryURL"] = .string(directory.path) }
        if !spec.allowedTypes.isEmpty && spec.kind != .folder {
            settings["allowedContentTypes"] = .array(spec.allowedTypes.map { .string($0) })
        }
        if spec.kind == .save {
            if let name = spec.defaultName { settings["nameFieldStringValue"] = .string(name) }
            let panel = AppPanels.beginSavePanel(json: JSONValue.object(settings).serialized()) { path in
                completion(path.map { [$0] })
            }
            return { panel.cancel() }
        }
        settings["canChooseFiles"] = .bool(spec.kind == .file)
        settings["canChooseDirectories"] = .bool(spec.kind == .folder)
        settings["allowsMultipleSelection"] = .bool(spec.multiple)
        let panel = AppPanels.beginOpenPanel(json: JSONValue.object(settings).serialized()) { paths in
            completion(paths)
        }
        return { panel.cancel() }
    }

    /// Wayland tells neither where a window is nor the order of windows, so the frame is 0, 0 and
    /// the content's size (below the bars, as the runtime's WindowOptions takes it), and the order
    /// is the given one. A window not laid out yet (it opened a moment ago) gets 0 for its size and
    /// opens again at its content size.
    func keptWindowStates(_ ids: [String]) -> [KeptWindowState] {
        ids.compactMap { id in
            guard let title = titles[id] else { return nil }
            let options = application.windowOptions(windowUUID: id)
            let size = options?.contentSize ?? (0, 0)
            return KeptWindowState(id: id, title: title, subtitle: options?.subtitle ?? "",
                                   frame: [0, 0, Double(size.width), Double(size.height)],
                                   styleMask: options?.isResizable == false ? 0 : Self.resizableStyle)
        }
    }
}
#endif
