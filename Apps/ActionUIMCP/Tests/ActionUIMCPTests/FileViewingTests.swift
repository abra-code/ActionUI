// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

// show kind "file": which view a file gets by its type and content (FileViewing). The tests of
// FilePreviews are with it, in Add-ons/ActionUIQuickLook.

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import FilePreviews
import Testing
@testable import ActionUIMCP

/// A new folder for one test's files.
private func folder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("file-viewing-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func write(_ bytes: [UInt8], _ name: String, in folder: URL) throws -> String {
    let url = folder.appendingPathComponent(name)
    try Data(bytes).write(to: url)
    return url.path
}

private func write(_ data: Data, _ name: String, in folder: URL) throws -> String {
    try write(Array(data), name, in: folder)
}

private extension PropertyListEncoder {
    static func binary(_ value: [String: String]) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(value)
    }
}

private func write(_ text: String, _ name: String, in folder: URL) throws -> String {
    try write(Array(text.utf8), name, in: folder)
}

private func view(_ path: String) throws -> FileViewing {
    try FileViewing.view(forPath: path, tableViewID: 1, maxTableRows: 50000)
}

@Test func markdownIsShownFormattedWithRichText() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = try write("# Title\n\nSome **bold** text.\n", "notes.md", in: dir)
    let shown = try view(path)
    #expect(shown.view == .markdown)
    let content = shown.root["content"] as? [String: Any]
    #expect(content?["type"] as? String == "RichText")
    #expect((content?["properties"] as? [String: Any])?["markdown"] as? String == "# Title\n\nSome **bold** text.\n")
    #expect((content?["properties"] as? [String: Any])?["remoteImages"] as? String == "on-click", "a file's images load when clicked")
    #expect((content?["properties"] as? [String: Any])?["baseURL"] as? String == path, "its relative image paths are the file's own")
}

@Test func csvAndTsvAreShownAsATableWithTheFirstRecordAsHeader() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let csv = try view(write("name,note\r\nAda,\"likes, commas\"\r\nGrace,\"says \"\"hi\"\"\non two lines\"\r\n", "people.csv", in: dir))
    #expect(csv.view == .table)
    #expect((csv.root["properties"] as? [String: Any])?["columns"] as? [String] == ["name", "note"])
    #expect(csv.rows == [["Ada", "likes, commas"], ["Grace", "says \"hi\"\non two lines"]])
    let tsv = try view(write("a\tb\tc\n1\t2\n", "short.tsv", in: dir))
    #expect(tsv.view == .table)
    #expect(tsv.rows == [["1", "2", ""]], "a short record is padded")
}

@Test func aCsvThatIsNotATableIsShownAsText() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    #expect(try view(write("a,b\n1,2,3\n", "wide.csv", in: dir)).view == .text, "a record wider than the header")
    #expect(try view(write("a,\"open\n", "open.csv", in: dir)).view == .text, "an unclosed quote")
}

@Test func textAndSourceAreShownAsMonospacedText() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    for name in ["notes.txt", "main.swift", "data.json", "server.log", "Makefile"] {
        let shown = try view(write("line one\nline two\n", name, in: dir))
        #expect(shown.view == .text, "\(name)")
        #expect(shown.root["type"] as? String == "TextEditor", "\(name)")
    }
}

@Test func imagesAndMediaGetTheirOwnElements() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let image = try view(write([0x89, 0x50, 0x4E, 0x47], "picture.PNG", in: dir))
    #expect(image.view == .image)
    #expect((image.root["properties"] as? [String: Any])?["filePath"] as? String == dir.appendingPathComponent("picture.PNG").path)
    let movie = try view(write([0, 0, 0, 0], "clip.mp4", in: dir))
    #expect(movie.view == .video)
    #expect(((movie.root["properties"] as? [String: Any])?["url"] as? String)?.hasPrefix("file://") == true)
}

/// What `show` says of a file that ActionUI has no view for.
#if os(Linux) || os(Windows)
private let otherFile = FileView.information
#else
private let otherFile = FileView.quickLook
#endif

@Test func whatIsNotTextGoesToQuickLook() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let binary = try write([0x00, 0x01, 0x02, 0xFF], "data.bin", in: dir)
    let latin1 = try write([0x63, 0x61, 0x66, 0xE9], "cafe.txt", in: dir)
    let shown = try view(binary)
    #expect(shown.view == otherFile, "a NUL byte")
    #expect(shown.root["type"] as? String == "QuickLook")
    #expect((shown.root["properties"] as? [String: Any])?["filePath"] as? String == binary)
    #expect(try view(latin1).view == otherFile, "not UTF-8")
    #expect(try view(write("{\\rtf1 text}", "note.rtf", in: dir)).view == otherFile, "RTF is not shown as its source")
    #expect(try view(write("%PDF-1.4", "doc.pdf", in: dir)).view == .quickLook)
}

@Test func htmlAndSVGAreShownAsAWebPageOfTheFile() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    for name in ["page.html", "page.HTM", "page.xhtml", "logo.svg"] {
        let path = try write("<p>page</p>", name, in: dir)
        let shown = try view(path)
        #expect(shown.view == .web, "\(name)")
        #expect(shown.root["type"] as? String == "WebView")
        #expect((shown.root["properties"] as? [String: Any])?["url"] as? String == URL(fileURLWithPath: path).absoluteString)
    }
}

@Test func kindPDFShowsAPDFFile() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    func show(_ path: String) throws -> ViewerSpec {
        try ViewerSpec(arguments: ["title": "T", "kind": "pdf", "path": .string(path)])
    }
    _ = try show(write("%PDF-1.4", "doc.pdf", in: dir))
    #if os(Linux) || os(Windows)
    let page = try write("<p>page</p>", "page.pdf", in: dir)
    #expect(throws: (any Error).self, "only by its name") { try show(page) }
    let unnamed = try write("%PDF-1.4", "unnamed", in: dir)
    #expect(throws: (any Error).self, "only by its content") { try show(unnamed) }
    #endif
}

private func address(_ shown: FileViewing) -> String? {
    (shown.root["properties"] as? [String: Any])?["url"] as? String
}

@Test func aLinkFileIsShownAsTheWebPageItNames() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict><key>URL</key><string>https://example.com/a?b=1</string></dict></plist>
        """
    let webloc = try view(write(xml, "site.webloc", in: dir))
    #expect(webloc.view == .web)
    #expect(address(webloc) == "https://example.com/a?b=1")
    let binary = try PropertyListEncoder.binary(["URL": "http://example.org/"])
    #expect(address(try view(write(binary, "binary.webloc", in: dir))) == "http://example.org/")
    let shortcut = "[DEFAULT]\r\nBASEURL=https://wrong.example/\r\n[InternetShortcut]\r\nIconIndex=0\r\n url = https://example.net/page \r\n"
    #expect(address(try view(write(shortcut, "page.url", in: dir))) == "https://example.net/page")
    #expect(address(try view(write("\u{FEFF}[InternetShortcut]\nURL=https://example.com/\n", "marked.url", in: dir))) == "https://example.com/",
            "a byte order mark")
}

@Test func aLinkFileToAnythingButAWebAddressIsRefused() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    for target in ["file:///etc/passwd", "javascript:alert(1)", "ssh://host", "https://", "not a url"] {
        let shortcut = "[InternetShortcut]\nURL=\(target)\n"
        #expect(throws: (any Error).self, "\(target)") { try view(write(shortcut, "link.url", in: dir)) }
    }
    #expect(throws: (any Error).self, "no URL line") { try view(write("[InternetShortcut]\nIconIndex=0\n", "none.url", in: dir)) }
    #expect(throws: (any Error).self, "not a property list") { try view(write("https://example.com", "plain.webloc", in: dir)) }
    let large = "[InternetShortcut]\nURL=https://example.com/\n" + String(repeating: ";", count: FileViewing.maxLinkFileBytes)
    #expect(throws: (any Error).self, "over the link file limit") { try view(write(large, "large.url", in: dir)) }
}

@Test func markdownOverItsLimitIsShownAsPlainText() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let markdown = try write(String(repeating: "x", count: FilePreview.maxMarkdownBytes + 1), "big.md", in: dir)
    #expect(try view(markdown).view == .text, "not laid out as Markdown, still shown")
    let text = try write(String(repeating: "x", count: FilePreview.maxTextBytes + 1), "huge.md", in: dir)
    #expect(try view(text).view == otherFile)
}

@Test func onlyARegularFileIsShown() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    #expect(throws: (any Error).self) { try view(dir.path) }
    #expect(throws: (any Error).self) { try view("/dev/zero") }
}
