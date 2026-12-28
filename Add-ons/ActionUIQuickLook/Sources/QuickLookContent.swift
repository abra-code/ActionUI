// Add-ons/ActionUIQuickLook/Sources/QuickLookContent.swift
//
// How the element shows a file where the system has no Quick Look: with ActionUI's own elements, by the type and the
// content of the file (FilePreviews).

#if os(Linux) || os(Windows)

import FilePreviews
import FoundationEssentials

/// The content for RenderNode.showContent.
struct QuickLookContent {
    let description: [String: Any]
    var rows: [[String]]?
    /// The file, when a WebView shows it.
    var file: String?

    static let maxTableRows = 50_000

    /// What a preview of the file at `path` shows; nil when there is no file.
    static func preview(_ path: String) -> FilePreview? {
        let preview = FilePreview(path: path, maxTableRows: maxTableRows)
        // An RTF file is text, but that text is only the source of the document.
        if case .text = preview, URL(fileURLWithPath: path).pathExtension.lowercased() == "rtf" {
            return .other(.drawnBySystem)
        }
        return preview
    }

    /// Whether a WebView shows such a file.
    static func isInWebView(_ preview: FilePreview) -> Bool {
        preview == .web || preview == .pdf
    }

    /// The content for the file at `path`; nil for one that no element shows. `showsMarkdown`: the RichText add-on is there;
    /// else Markdown is shown as its text.
    init?(_ preview: FilePreview, path: String, showsMarkdown: Bool) {
        let fill: [String: Any] = ["maxWidth": "infinity", "maxHeight": "infinity"]
        switch preview {
        case .image:
            description = ["type": "Image", "properties": ["filePath": path, "resizable": true, "contentMode": "fit", "frame": fill]]
        case .media:
            description = ["type": "VideoPlayer", "properties": ["url": URL(fileURLWithPath: path).absoluteString, "frame": fill]]
        case .web, .pdf:
            description = ["type": "WebView", "properties": ["url": URL(fileURLWithPath: path).absoluteString, "frame": fill]]
            file = path
        case .markdown(let text) where showsMarkdown:
            // The file can come from anywhere, so its remote pictures wait for a click: showing it tells no server that it
            // was opened. Its relative paths start from its folder.
            let properties: [String: Any] = ["markdown": text, "padding": 20, "remoteImages": "on-click", "baseURL": path]
            description = ["type": "ScrollView", "properties": ["frame": fill], "content": ["type": "RichText", "properties": properties]]
        case .table(let columns, let rows):
            description = ["type": "Table", "properties": ["columns": columns, "frame": fill]]
            self.rows = rows
        case .markdown(let text), .text(let text):
            description = ["type": "TextEditor", "properties": ["text": text, "readOnly": true, "frame": fill,
                                                                "font": ["size": 12, "design": "monospaced"]]]
        case .other:
            return nil
        }
    }
}

#endif
