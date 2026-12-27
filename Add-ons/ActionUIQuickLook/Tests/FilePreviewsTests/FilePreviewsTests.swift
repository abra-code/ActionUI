// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

// What a file is shown as, by its name and its content.

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import Testing
@testable import FilePreviews
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// A new folder for one test's files.
private func folder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("file-previews-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func write(_ bytes: [UInt8], _ name: String, in folder: URL) throws -> String {
    let url = folder.appendingPathComponent(name)
    try Data(bytes).write(to: url)
    return url.path
}

private func write(_ text: String, _ name: String, in folder: URL) throws -> String {
    try write(Array(text.utf8), name, in: folder)
}

private func preview(_ path: String) -> FilePreview? {
    FilePreview(path: path, maxTableRows: 10)
}

@Test func theNameDecidesFirst() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let kinds: [(FilePreview, [String])] = [
        (.image, ["a.png", "a.JPG", "a.heic"]), (.media, ["a.mp4", "a.mp3", "a.FLAC"]), (.web, ["a.html", "a.HTM", "a.xhtml", "a.svg"]),
        (.markdown("x,y"), ["a.md", "a.Markdown"]), (.table(columns: ["x", "y"], rows: []), ["a.csv"]),
        (.table(columns: ["x,y"], rows: []), ["a.tsv", "a.tab"]), (.text("x,y"), ["a.txt", "a.swift", "a", ".hidden", "a.unknown"]),
    ]
    for (kind, names) in kinds {
        for name in names {
            #expect(preview(try write("x,y", name, in: dir)) == kind, "\(name)")
        }
    }
}

@Test func theContentDecidesWhatIsText() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    #expect(preview(try write([0x61, 0x00, 0x62], "nul.txt", in: dir)) == .other(.notText))
    #expect(preview(try write([0x63, 0x61, 0x66, 0xE9], "latin1.md", in: dir)) == .other(.notText), "also under a name of Markdown")
    #expect(preview(try write("", "empty.txt", in: dir)) == .text(""))
    #expect(preview(try write("a,b\n1,2,3\n", "wide.csv", in: dir)) == .text("a,b\n1,2,3\n"), "no table")
    let many = "a\n" + String(repeating: "1\n", count: 11)
    #expect(preview(try write(many, "long.csv", in: dir)) == .text(many), "more rows than a table may have")
}

@Test func aLargeFileIsNotLaidOut() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let long = String(repeating: "x", count: FilePreview.maxMarkdownBytes)
    #expect(preview(try write(long, "at.md", in: dir)) == .markdown(long))
    #expect(preview(try write(long + "x", "over.md", in: dir)) == .text(long + "x"))
    let huge = [UInt8](repeating: 0x78, count: FilePreview.maxTextBytes + 1)
    #expect(preview(try write(huge, "over.txt", in: dir)) == .other(.tooLarge(limit: FilePreview.maxTextBytes)))
    #expect(preview(try write(huge, "over.png", in: dir)) == .image, "the limit is one for text")
}

@Test func theSystemDrawsWhatItCan() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = try write("{\\rtf1 text}", "note.rtf", in: dir)
    #if os(Linux) || os(Windows)
    #expect(preview(path) == .text("{\\rtf1 text}"))
    #else
    #expect(preview(path) == .other(.drawnBySystem))
    #endif
}

@Test func aPDFBeginsLikeOne() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let real = try write(Array("%PDF-1.7\n".utf8) + [0, 0xE9], "real.PDF", in: dir)
    let page = try write("<script></script>", "page.pdf", in: dir)
    #if os(Linux) || os(Windows)
    #expect(preview(real) == .pdf)
    #expect(preview(page) == .text("<script></script>"))
    #expect(preview(try write("", "empty.pdf", in: dir)) == .text(""))
    #else
    #expect(preview(real) == .other(.drawnBySystem) && preview(page) == .other(.drawnBySystem))
    #endif
    #expect(RegularFile.beginning(real, count: 4) == Array("%PDF".utf8))
    #expect(RegularFile.beginning(real, count: 100)?.count == 11, "the whole file")
    #expect(RegularFile.beginning(dir.path, count: 4) == nil)
}

@Test func onlyARegularFileHasAPreview() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    #expect(preview(dir.path) == nil)
    #expect(preview("/dev/zero") == nil)
    #expect(preview(dir.appendingPathComponent("missing.txt").path) == nil)
    #expect(preview(try write("x", "a.txt", in: dir) + "\0.png") == nil, "a name with a NUL byte")
}

@Test func theCsvReaderHandlesTheEdgesOfTheFormat() throws {
    let comma = UInt8(ascii: ",")
    let atLimit = DelimitedText.table("a\n1\n2\n", delimiter: comma, maxRows: 2)
    #expect(atLimit?.rows == [["1"], ["2"]], "maxRows data rows, the header not counted")
    #expect(DelimitedText.table("a\n1\n2\n3\n", delimiter: comma, maxRows: 2) == nil, "more rows than allowed")
    let lines = DelimitedText.table("\u{FEFF}a,b\r1,2\r\n\n3,4", delimiter: comma, maxRows: 10)
    #expect(lines?.columns == ["a", "b"], "a byte order mark is dropped")
    #expect(lines?.rows == [["1", "2"], ["3", "4"]], "CR alone ends a record, an empty line is none, the last needs no newline")
    let quotes = DelimitedText.table("a,b\n5\" disk,\"x\r\ny\"\n", delimiter: comma, maxRows: 10)
    #expect(quotes?.rows == [["5\" disk", "x\r\ny"]], "a quote inside an unquoted field is kept; a quoted line break too")
    let empty = DelimitedText.table(",\n,\n", delimiter: comma, maxRows: 10)
    #expect(empty?.columns == ["Column 1", "Column 2"], "an empty header cell gets a name")
    #expect(empty?.rows == [["", ""]])
}

@Test func readingTextStopsAtTheLimitAndNeverWaitsOnAPipe() throws {
    let dir = try folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let text = try write("12345", "five.txt", in: dir)
    #expect(RegularFile.text(text, limit: 5) == "12345")
    #expect(RegularFile.text(text, limit: 4) == nil, "a file that grew past the limit since its size was checked")
    #expect(RegularFile.bytes(text, limit: .max)?.count == 5, "no limit")
    #expect(RegularFile.bytes(text, limit: -1) == nil)
    #if !os(Windows)
    // Windows has no mkfifo.
    let pipe = dir.appendingPathComponent("pipe.txt").path
    #expect(mkfifo(pipe, 0o600) == 0)
    #expect(RegularFile.text(pipe, limit: 5) == nil, "a pipe put in place of the file")
    #expect(preview(pipe) == nil)
    #endif
}
