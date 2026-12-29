// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

// FilePreview.swift - how a file is shown: decided by its name's extension, then by its content. It knows nothing of
// ActionUI. The QuickLook element uses it where the system has no Quick Look, and actionui-mcp for its file windows.

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// What a preview of a file shows.
public enum FilePreview: Equatable, Sendable {
    case image
    /// Sound or video.
    case media
    /// A page or a drawing that a web view draws with its relative images and style sheets.
    case web
    /// A PDF document, for a web view with a PDF viewer. Not on Apple platforms, where Quick Look draws it
    /// (`other(.drawnBySystem)`).
    case pdf
    case markdown(String)
    /// A CSV or TSV file. The first record names the columns.
    case table(columns: [String], rows: [[String]])
    case text(String)
    /// None of the above, and why.
    case other(Reason)

    public enum Reason: Equatable, Sendable {
        /// Text of more than this many bytes.
        case tooLarge(limit: Int)
        case notText
        /// The file's text is only the source of what it describes, which the system or the user's app for it draws.
        case drawnBySystem
    }

    /// A text view lays out the whole text at once.
    public static let maxTextBytes = 4 * 1024 * 1024
    /// Longer Markdown is shown as text.
    public static let maxMarkdownBytes = 1024 * 1024

    static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn", "mdwn"]
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "tif", "tiff", "bmp", "webp", "ico", "heic", "heif"]
    static let webExtensions: Set<String> = ["html", "htm", "xhtml", "svg"]
    /// "%PDF-", with which a PDF file begins.
    private static let pdfMark = Array("%PDF-".utf8)
    static let delimiters: [String: UInt8] = ["csv": UInt8(ascii: ","), "tsv": UInt8(ascii: "\t"), "tab": UInt8(ascii: "\t")]
    #if os(Linux) || os(Windows)
    static let mediaExtensions: Set<String> = ["mp4", "m4v", "mov", "mp3", "m4a", "wav", "aac", "aiff", "aif", "flac",
                                               "webm", "mkv", "ogg", "oga", "ogv", "opus"]
    /// An RTF file is text, but that text is only the source of the document.
    static let extensionsDrawnBySystem: Set<String> = ["rtf"]
    #else
    static let mediaExtensions: Set<String> = ["mp4", "m4v", "mov", "mp3", "m4a", "wav", "aac", "aiff", "aif", "caf", "flac"]
    /// What Quick Look draws as formatted text, a saved page or a document.
    static let extensionsDrawnBySystem: Set<String> = ["rtf", "webarchive", "pdf"]
    #endif

    /// Nil when there is no regular file at `path`, an absolute path. A table with more than `maxTableRows` rows is text.
    public init?(path: String, maxTableRows: Int) {
        guard let size = RegularFile.size(path) else {
            return nil
        }
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        if Self.imageExtensions.contains(ext) {
            self = .image
        } else if Self.mediaExtensions.contains(ext) {
            self = .media
        } else if Self.webExtensions.contains(ext) {
            self = .web
        } else if Self.extensionsDrawnBySystem.contains(ext) {
            self = .other(.drawnBySystem)
        } else if ext == "pdf", RegularFile.beginning(path, count: Self.pdfMark.count) == Self.pdfMark {
            // Another file of that name is what its content says.
            self = .pdf
        } else {
            self = Self.text(path, ext: ext, size: size, maxTableRows: maxTableRows)
        }
    }

    /// Everything else is text when it is valid UTF-8 without a NUL byte.
    private static func text(_ path: String, ext: String, size: Int, maxTableRows: Int) -> FilePreview {
        let isMarkdown = markdownExtensions.contains(ext) && size <= maxMarkdownBytes
        let limit = isMarkdown ? maxMarkdownBytes : maxTextBytes
        guard size <= limit else {
            return .other(.tooLarge(limit: limit))
        }
        guard let text = RegularFile.text(path, limit: limit) else {
            return .other(.notText)
        }
        if isMarkdown {
            return .markdown(text)
        }
        if let delimiter = delimiters[ext], let table = DelimitedText.table(text, delimiter: delimiter, maxRows: maxTableRows) {
            return .table(columns: table.columns, rows: table.rows)
        }
        return .text(text)
    }
}
