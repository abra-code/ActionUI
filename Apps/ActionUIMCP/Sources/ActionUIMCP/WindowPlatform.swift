// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

// WindowPlatform.swift - what the window host needs from the windowing system. WindowHost and its
// extensions hold what works the same everywhere: the event queue, waiters, dialog sessions, values,
// updates and the handoff of kept windows. Behind this protocol, a layer for each windowing system
// opens, closes and captures the windows. Each layer is in files of its own; HostPlatform names the
// one this build uses.

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

#if canImport(AppKit)
typealias HostPlatform = AppKitPlatform
#elseif os(Windows)
typealias HostPlatform = WinUIPlatform
#else
typealias HostPlatform = AdwaitaPlatform
#endif

/// How a window shows that an agent asked for it, besides who asked at the start of its title:
/// `show` windows have a yellow and black strip under the title bar (on macOS a bar holding the
/// window's source, time and Save), the others a thin striped line there.
enum WindowMark: String, Codable, Sendable {
    case strip, line
}

/// A size in points.
struct ContentSize: Sendable, Equatable {
    var width: Double
    var height: Double
}

/// A window drawn to a PNG, no more than WindowHost.maxScreenshotPixels on its longest side.
struct CapturedImage {
    let png: Data
    let pixelWidth: Int
    let pixelHeight: Int
}

/// What a keeper process needs to show an open window again.
struct KeptWindowState {
    let id: String
    let title: String
    let subtitle: String
    /// x, y, width, height of the window frame, in screen coordinates. A system that does not
    /// tell applications where their windows are gives 0 for x and y, and may give the content's
    /// size instead of the frame's: only that system's keeper reads it back.
    let frame: [Double]
    /// The layer's own description of the window's style; only that layer reads it back.
    let styleMask: UInt
}

@MainActor
protocol WindowPlatform: AnyObject {
    /// Content built and ready to show.
    associatedtype Content
    /// A file type a panel can be limited to.
    associatedtype FileType: Sendable

    /// The system's name, in what the tools tell an agent.
    nonisolated static var systemName: String { get }
    /// What `show` presents, in what the server tells an agent.
    nonisolated static var shownContent: String { get }
    /// How a notice shows, in the notify tool's description: its first sentences, up to "nothing
    /// comes back from it".
    nonisolated static var noticeDescription: String { get }
    /// The platform ActionUI JSON is verified for.
    nonisolated static var verifierPlatform: String { get }
    /// Whether windows opened with `keep` can outlive the session.
    nonisolated static var keepsWindows: Bool { get }
    /// Whether the layer removes a closed window's ActionUI model itself. Otherwise the host does.
    nonisolated static var removesClosedWindowModels: Bool { get }

    /// Registers the add-ons this system has. Before any ActionUI JSON loads.
    static func registerAddOns()
    /// Sets up the application, before the first window. A keeper serves no one.
    static func prepareApplication(isKeeper: Bool)
    /// Runs the main loop until the application ends.
    static func runApplication()
    static func terminateApplication()

    /// The layer tells the host when a window closes, whoever closed it, and may use it to load
    /// ActionUI JSON of its own.
    var host: WindowHost? { get set }

    /// False when no window can appear (no graphical session); a dialog would then wait forever.
    var hasGraphicalSession: Bool { get }

    /// Loads the ActionUI JSON in `file`, as far as can be done with no window and no network: the host
    /// calls this inside its log capture to refuse bad ActionUI JSON, and to check JSON that never
    /// shows. The file can go once this returns.
    func loadContent(file: URL, windowID: String) -> Content

    /// Opens a window showing `content`. `activate` takes the keyboard focus (a dialog needs an
    /// answer); otherwise the window leaves it with the user where the system allows that.
    func present(_ content: Content, windowID: String, title: String, subtitle: String, sizing: WindowHost.Sizing,
                 activate: Bool, mark: WindowMark, footer: ShowFooter?)

    /// Closes the window, and calls `host.windowClosed` once it is going. A window not ready to
    /// close yet still closes: the host has told the agent it did.
    func close(_ windowID: String)

    /// Called when anything of the server comes on screen or the last of it goes.
    func setShowsInterface(_ shows: Bool)

    /// Draws an open window, which may have opened a moment ago and not be drawn yet.
    func capture(_ windowID: String) async throws -> CapturedImage

    /// Draws `content` where the user never sees it, after `delay` seconds. With `size` nil, at
    /// its own size. Returns the image, with the warnings and errors of a layer that
    /// builds the content only here, and what the image leaves out.
    func renderOffscreen(_ content: Content, size: ContentSize?, delay: Double) async throws -> (image: CapturedImage, warnings: [String])

    /// Shows a short notice for `duration` seconds, without taking the focus. Returns once the
    /// system took it.
    func showNotice(title: String?, message: String, subtitle: String, duration: Double) async throws

    /// The file type for `name`, an extension or a type identifier, without a leading dot. nil
    /// when there is no such type.
    nonisolated static func fileType(named name: String) -> FileType?

    /// Shows a file panel and returns at once with a closure that cancels it. Other tool calls
    /// are served meanwhile. `completion` runs once, with the chosen paths, or nil when the panel
    /// was canceled.
    func beginPanel(_ spec: PanelSpec, completion: @escaping @MainActor ([String]?) -> Void) -> @MainActor () -> Void

    /// The state of the windows in `ids` (in the order they were opened), back to front where the system tells
    /// the order, else in the order of `ids`.
    func keptWindowStates(_ ids: [String]) -> [KeptWindowState]
}
