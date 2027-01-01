// Core/Common/ActionUIWebViewDownload.swift
/*
 A WebView saves a file only when the host says where.

 A page can ask its WebView to save a file: a link with a download attribute, a reply sent as an
 attachment, a reply of a type the WebView cannot show. ActionUI never chooses a place for it.
 With no handler set (ActionUIModel.shared.webViewDownloadHandler) nothing is saved, on any
 platform. With one, each such file is put to the handler, which answers with a path or cancels.

 The handler is told whether the WebView's content is trusted (the app's own) or less trusted
 (loaded from elsewhere). A page of either kind can start a download without a click, so a handler
 that saves should ask the person, or at least choose the folder and the name itself.
 */

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// A file a WebView's page asks to save, as put to the host's ActionUIWebViewDownloadHandler.
public struct ActionUIWebViewDownload: Sendable, Equatable {
    /// Where the file comes from. For a data: address only the part before the data itself
    /// ("data:text/plain;base64"), and nothing longer than 2048 characters: the rest is cut.
    public let address: String
    /// The name the page or the server suggests, made safe to use as a file name in any folder:
    /// one path component, no separators or control characters, never empty (see
    /// ActionUIWebViewDownloads.safeFilename). It is still the page's choice, so a handler that
    /// saves without asking should not let it decide the file's type by its extension.
    public let suggestedFilename: String
    /// The media type the server gave, when it gave one.
    public let mimeType: String?
    /// The length in bytes the server announced, when it announced one. A server can send more.
    public let expectedLength: Int64?
    /// The window the WebView is in.
    public let windowUUID: String
    /// The WebView element's id.
    public let viewID: Int
    /// The origin of the WebView's content; nil when the element has none recorded, which a
    /// handler treats as less trusted.
    public let origin: JSONContentOrigin?

    /// Whether the WebView's content is trusted (the host's own, or the app's resources).
    public var isTrusted: Bool { origin?.trust == .trusted }

    public init(address: String, suggestedFilename: String, mimeType: String?, expectedLength: Int64?,
                windowUUID: String, viewID: Int, origin: JSONContentOrigin?) {
        self.address = address
        self.suggestedFilename = suggestedFilename
        self.mimeType = mimeType
        self.expectedLength = expectedLength
        self.windowUUID = windowUUID
        self.viewID = viewID
        self.origin = origin
    }
}

/// The host's answer about one download.
public enum ActionUIWebViewDownloadDecision: Sendable, Equatable {
    /// Save nothing.
    case cancel
    /// Save the file at this absolute path. Its folder must exist, and nothing may be at the path
    /// yet: a host that replaces a file removes the old one before it answers. An answer that
    /// breaks either rule saves nothing.
    case save(toPath: String)
}

/// The host's say over the files WebViews save, set on ActionUIModel.shared.webViewDownloadHandler.
/// One object serves every window. With none set, no WebView saves a file.
public protocol ActionUIWebViewDownloadHandler: AnyObject {
    /// A WebView's page asks to save `download`. Call `decide` once, now or later (after a save
    /// panel, say); the download waits for it. Calls after the first do nothing.
    @MainActor func webViewDownload(_ download: ActionUIWebViewDownload,
                                    decide: @escaping @MainActor (ActionUIWebViewDownloadDecision) -> Void)

    /// A download the handler gave a path ended: the file is complete at `path` (`error` nil), or
    /// it failed or was canceled (`error` says why; the file may be missing or partial). The
    /// default implementation does nothing.
    @MainActor func webViewDownloadEnded(_ download: ActionUIWebViewDownload, path: String, error: String?)
}

extension ActionUIWebViewDownloadHandler {
    @MainActor public func webViewDownloadEnded(_ download: ActionUIWebViewDownload, path: String, error: String?) {}
}

/// What every renderer does with a download, so that the platforms agree: the name it reports, the
/// address it reports, the rules a destination must meet, and the asking itself.
public enum ActionUIWebViewDownloads {
    /// The longest address reported to the handler, in characters.
    public static let maximumAddressLength = 2048

    /// The longest file name reported, in UTF-8 bytes (the limit of the common file systems).
    public static let maximumFilenameBytes = 255

    /// The name used when the suggested one has nothing usable in it.
    public static let fallbackFilename = "download"

    /// Device names Windows reserves, with or without an extension.
    private static let reservedNames: Set<String> = [
        "con", "prn", "aux", "nul", "conin$", "conout$",
        "com1", "com2", "com3", "com4", "com5", "com6", "com7", "com8", "com9",
        "lpt1", "lpt2", "lpt3", "lpt4", "lpt5", "lpt6", "lpt7", "lpt8", "lpt9",
        // Windows takes the superscript digits 1, 2 and 3 for the plain ones here.
        "com\u{B9}", "com\u{B2}", "com\u{B3}", "lpt\u{B9}", "lpt\u{B2}", "lpt\u{B3}",
    ]

    /// Characters that are not kept in a file name: path separators, the characters Windows
    /// refuses, and control characters.
    private static func isRefused(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value) { return true }
        // Line and paragraph separators, and the marks that reorder text (a name could show
        // another extension than the one it has).
        if scalar.value == 0x2028 || scalar.value == 0x2029 { return true }
        if (0x202A...0x202E).contains(scalar.value) || (0x2066...0x2069).contains(scalar.value) { return true }
        if scalar.value == 0x200E || scalar.value == 0x200F || scalar.value == 0x061C { return true }
        switch scalar {
        case "/", "\\", ":", "*", "?", "\"", "<", ">", "|": return true
        default: return false
        }
    }

    /// `suggested` as one safe file name: the last path component, refused characters replaced by
    /// "_", no spaces or dots at either end (so never hidden, never "." or ".."), a reserved
    /// device name prefixed with "_", at most maximumFilenameBytes long with its extension kept,
    /// and fallbackFilename when nothing is left.
    public static func safeFilename(_ suggested: String) -> String {
        // By Unicode scalars, not characters: a "." followed by a combining mark is another
        // character than ".", but the file system still sees a name that starts with a dot.
        // The last component by either separator, before anything is replaced.
        guard let component = suggested.unicodeScalars.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last else {
            return fallbackFilename
        }
        var scalars = String.UnicodeScalarView()
        for scalar in component {
            scalars.append(isRefused(scalar) ? "_" : scalar)
        }
        let trimmed = scalars.drop(while: { $0 == " " || $0 == "." })
        guard let last = trimmed.lastIndex(where: { $0 != " " && $0 != "." }) else { return fallbackFilename }

        // Shortened first: a cut can leave a reserved name.
        let name = shortened(String(trimmed[...last]))
        return isReserved(name) ? shortened("_" + name) : name
    }

    /// Whether Windows takes `name` for a device: a reserved name before the first dot, spaces
    /// between the two ignored.
    private static func isReserved(_ name: String) -> Bool {
        var stem = String(name.unicodeScalars.prefix(while: { $0 != "." }))
        while stem.last == " " { stem.removeLast() }
        return reservedNames.contains(stem.lowercased())
    }

    /// `name` cut to maximumFilenameBytes, at a character boundary, keeping a short extension.
    private static func shortened(_ name: String) -> String {
        guard name.utf8.count > maximumFilenameBytes else { return name }
        var stem = name
        var ending = ""
        if let dot = name.lastIndex(of: "."), dot != name.startIndex {
            let candidate = String(name[dot...])
            if candidate.utf8.count <= 32 {
                ending = candidate
                stem = String(name[..<dot])
            }
        }
        while !stem.isEmpty, stem.utf8.count + ending.utf8.count > maximumFilenameBytes { stem.removeLast() }
        while let last = stem.last, last == " " || last == "." { stem.removeLast() }
        let result = stem + ending
        return stem.isEmpty ? fallbackFilename : result
    }

    /// The address reported for `url`: its text, without a data: address's data, cut to
    /// maximumAddressLength; empty for no address.
    public static func reportedAddress(_ url: URL?) -> String {
        guard let url else { return "" }
        return reportedAddress(url.absoluteString)
    }

    /// The same for an address held as text (a renderer whose engine gives it as text).
    public static func reportedAddress(_ text: String) -> String {
        var address = text
        if address.prefix(5).lowercased() == "data:",let comma = address.firstIndex(of: ",") {
            address = String(address[..<comma])
        }
        if address.count > maximumAddressLength { address = String(address.prefix(maximumAddressLength)) }
        return address
    }

    /// The place `decision` names, when it may be used; else nil with the reason.
    public static func destination(for decision: ActionUIWebViewDownloadDecision) -> (path: String?, refusal: String?) {
        guard case .save(let path) = decision else { return (nil, nil) }
        guard isAbsolute(path) else {
            return (nil, "the path is not absolute")
        }
        // A folder's name: the check for something already there would look inside it.
        guard !path.hasSuffix("/"), !path.hasSuffix("\\") else {
            return (nil, "the path names a folder")
        }
        let url = URL(fileURLWithPath: path)
        let folder = url.deletingLastPathComponent().path
        // FoundationEssentials takes a Bool here, not an ObjCBool (which it does not have).
        #if canImport(Darwin)
        var isDirectory: ObjCBool = false
        let isFolder = FileManager.default.fileExists(atPath: folder, isDirectory: &isDirectory) && isDirectory.boolValue
        #else
        var isDirectory = false
        let isFolder = FileManager.default.fileExists(atPath: folder, isDirectory: &isDirectory) && isDirectory
        #endif
        guard isFolder else { return (nil, "its folder does not exist") }
        // attributesOfItem does not follow a link: a link that leads nowhere is also something there.
        if (try? FileManager.default.attributesOfItem(atPath: path)) != nil {
            return (nil, "something is already at that path")
        }
        return (path, nil)
    }

    /// Whether `path` names one place whatever the current folder: "/..."; on Windows "C:\..." or "C:/...", or a
    /// share's "\\server\..." ("/..." there is a place on the current drive, and "C:file" one in a drive's own
    /// current folder).
    private static func isAbsolute(_ path: String) -> Bool {
        #if os(Windows)
        if path.hasPrefix("\\\\") { return true }
        let scalars = Array(path.unicodeScalars.prefix(3))
        guard scalars.count == 3 else { return false }
        let letter = scalars[0].value
        let isLetter = (0x41...0x5A).contains(letter) || (0x61...0x7A).contains(letter)
        return isLetter && scalars[1] == ":" && (scalars[2] == "\\" || scalars[2] == "/")
        #else
        return path.hasPrefix("/")
        #endif
    }

    /// Puts `download` to the host's handler and calls `completion` once with the path to save at,
    /// or nil to save nothing: with no handler set, when the handler cancels, or when its path
    /// breaks the rules of ActionUIWebViewDownloadDecision.save. A handler that lets go of `decide`
    /// without calling it (or is itself released while a download waits) saves nothing: WebKit
    /// raises an exception when it gets no answer at all. A renderer calls this for every
    /// download, whatever the trust.
    @MainActor
    public static func ask(_ download: ActionUIWebViewDownload, logger: any ActionUILogger,
                           completion: @escaping @MainActor (String?) -> Void) {
        guard let handler = ActionUIModel.shared.webViewDownloadHandler else {
            logger.log("WebView not downloading \(download.address): the host has set no download handler", .warning)
            completion(nil)
            return
        }
        let pending = PendingAnswer(completion)
        handler.webViewDownload(download) { decision in
            guard let completion = pending.take() else { return }
            let (path, refusal) = destination(for: decision)
            if let refusal {
                logger.log("WebView not downloading \(download.address): \(refusal)", .warning)
            }
            completion(path)
        }
    }

    /// The completion of one `ask`, called once: by the first answer, else with nil when the last
    /// reference to the handler's `decide` goes away.
    @MainActor
    private final class PendingAnswer {
        private var completion: (@MainActor (String?) -> Void)?

        init(_ completion: @escaping @MainActor (String?) -> Void) {
            self.completion = completion
        }

        /// The completion, the first time; nil after that.
        func take() -> (@MainActor (String?) -> Void)? {
            defer { completion = nil }
            return completion
        }

        deinit {
            guard let completion else { return }
            // The last reference can go away on any thread.
            Task { @MainActor in completion(nil) }
        }
    }

    /// Tells the handler that a download it gave a path has ended.
    @MainActor
    public static func ended(_ download: ActionUIWebViewDownload, path: String, error: String?, logger: any ActionUILogger) {
        if let error {
            logger.log("WebView download of \(download.address) failed: \(error)", .warning)
        }
        ActionUIModel.shared.webViewDownloadHandler?.webViewDownloadEnded(download, path: path, error: error)
    }
}
