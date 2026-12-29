// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

// FileViewing.swift - how show kind "file" shows a file: with ActionUI's own views when its type
// allows (Markdown formatted, CSV and TSV as a table, images, audio and video, HTML and SVG as a web
// page, a link file's address as that web page, any other UTF-8 text as monospaced text), else with
// Quick Look. FilePreview decides, so it works the same on every system. Linux and Windows have no Quick Look: the
// QuickLook element shows a PDF there, and of a file that ActionUI has no view for its icon, name, kind and size.

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import FilePreviews
import MCPStdio

/// The view a file is shown with, as `show` reports it in `shown_as`.
enum FileView: String {
    case markdown, table, image, video, web, text
    case quickLook = "quicklook"
    /// Linux and Windows: what is known about the file, whose content no view shows.
    case information
}

struct FileViewing {
    let view: FileView
    /// The window's root element.
    let root: [String: Any]
    /// For a table: its rows (Table takes them as state, set once the window exists).
    let rows: [[String]]?

    /// Link files: a .webloc (a property list) or a .url (an Internet Shortcut) names a web address,
    /// shown in a WebView. At most this many bytes are read from one.
    static let linkExtensions: Set<String> = ["webloc", "url"]
    static let maxLinkFileBytes = 64 * 1024

    /// How to show the regular file at `path` (absolute, already checked to exist).
    static func view(forPath path: String, tableViewID: Int, maxTableRows: Int) throws -> FileViewing {
        let fill: [String: Any] = ["maxWidth": "infinity", "maxHeight": "infinity"]
        let fileURL = URL(fileURLWithPath: path)
        let name = fileURL.lastPathComponent
        let ext = fileURL.pathExtension.lowercased()
        guard RegularFile.size(path) != nil else {
            throw MCPToolError("cannot show \(path): not a regular file")
        }
        if linkExtensions.contains(ext) {
            return web(try linkAddress(path, name: name, ext: ext), fill: fill)
        }
        guard let preview = FilePreview(path: path, maxTableRows: maxTableRows) else {
            throw MCPToolError("cannot show \(path): not a regular file")
        }
        switch preview {
        case .image:
            return FileViewing(view: .image, root: ["type": "Image", "properties": ["filePath": path, "resizable": true,
                                                                                     "contentMode": "fit", "padding": 12, "frame": fill]],
                               rows: nil)
        case .media:
            return FileViewing(view: .video, root: ["type": "VideoPlayer", "properties": ["url": fileURL.absoluteString,
                                                                                          "frame": fill]],
                               rows: nil)
        case .web:
            return web(fileURL.absoluteString, fill: fill)
        case .markdown(let text):
            // A file can come from anywhere (a cloned repository's README, say): its remote images
            // load only when clicked, so showing it does not tell their servers it was opened.
            return FileViewing(view: .markdown, root: ["type": "ScrollView", "properties": ["frame": fill],
                                                       "content": ["type": "RichText", "properties": ["markdown": text, "padding": 20,
                                                                                                      "remoteImages": "on-click",
                                                                                                      // Its relative image paths are the file's own.
                                                                                                      "baseURL": path]]],
                               rows: nil)
        case .table(let columns, let rows):
            return FileViewing(view: .table, root: ["type": "Table", "id": tableViewID,
                                                    "properties": ["columns": columns, "frame": fill]],
                               rows: rows)
        case .text(let text):
            return FileViewing(view: .text, root: ["type": "TextEditor", "properties": ["text": text, "readOnly": true, "frame": fill,
                                                                                        "font": ["size": 12, "design": "monospaced"]]],
                               rows: nil)
        case .pdf:
            return quickLook(path, as: .quickLook, fill: fill)
        case .other:
            #if os(Linux) || os(Windows)
            return quickLook(path, as: .information, fill: fill)
            #else
            return quickLook(path, as: .quickLook, fill: fill)
            #endif
        }
    }

    private static func quickLook(_ path: String, as view: FileView, fill: [String: Any]) -> FileViewing {
        FileViewing(view: view, root: ["type": "QuickLook", "properties": ["filePath": path, "frame": fill]], rows: nil)
    }

    private static func web(_ address: String, fill: [String: Any]) -> FileViewing {
        FileViewing(view: .web, root: ["type": "WebView", "properties": ["url": address, "frame": fill]], rows: nil)
    }

    /// The http or https address a link file names. A .webloc is a property list (XML or binary)
    /// whose URL key holds it; a .url is an Internet Shortcut, a URL= line in its [InternetShortcut]
    /// section. Other schemes are refused: a link file can name a local file, another app's scheme
    /// or script, which a web page window should not open.
    static func linkAddress(_ path: String, name: String, ext: String) throws -> String {
        guard let bytes = RegularFile.bytes(path, limit: maxLinkFileBytes) else {
            throw MCPToolError("cannot show \(name): it cannot be read as a link file of at most \(maxLinkFileBytes / 1024) KB")
        }
        let found: String?
        if ext == "webloc" {
            struct WebLocation: Decodable { let URL: String }
            found = try? PropertyListDecoder().decode(WebLocation.self, from: Data(bytes)).URL
        } else {
            found = internetShortcutAddress(String(decoding: bytes, as: UTF8.self))
        }
        guard let found else {
            throw MCPToolError("cannot show \(name): it holds no web address")
        }
        let address = trimmed(found)
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host?.isEmpty == false else {
            let shown = address.count > 200 ? address.prefix(200) + "..." : address[...]
            throw MCPToolError("cannot show \(name): it links to \(shown), and only http and https links are opened")
        }
        return url.absoluteString
    }

    /// The URL= value in the [InternetShortcut] section of a .url file, else nil. Keys and section
    /// names are matched without regard to case, as Windows does; a leading byte order mark is
    /// skipped.
    static func internetShortcutAddress(_ text: String) -> String? {
        var inSection = false
        let body = text.hasPrefix("\u{FEFF}") ? text.dropFirst() : text[...]
        for rawLine in body.split(whereSeparator: \.isNewline) {
            let line = trimmed(rawLine)
            if line.hasPrefix("[") {
                inSection = line.lowercased() == "[internetshortcut]"
            } else if inSection, let equals = line.firstIndex(of: "="),
                      trimmed(line[..<equals]).lowercased() == "url" {
                return String(line[line.index(after: equals)...])
            }
        }
        return nil
    }

    private static func trimmed(_ text: Substring) -> String {
        String(text.drop(while: \.isWhitespace).reversed().drop(while: \.isWhitespace).reversed())
    }

    private static func trimmed(_ text: String) -> String { trimmed(text[...]) }
}
