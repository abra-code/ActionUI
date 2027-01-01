// ActionUITests/Core/WebViewDownloadRulesTests.swift
/*
 The rules every renderer shares for the files that WebViews save (ActionUIWebViewDownloads): the
 reported name and address, what a destination must meet, and how the host's handler is asked.
*/

import XCTest
@testable import ActionUI
import Foundation

@MainActor
final class WebViewDownloadRulesTests: XCTestCase {
    private var logger: XCTestLogger!
    private var folder: String!

    /// Answers each download with `answer`, twice.
    private final class Handler: ActionUIWebViewDownloadHandler {
        var answer: (ActionUIWebViewDownload) -> ActionUIWebViewDownloadDecision = { _ in .cancel }

        func webViewDownload(_ download: ActionUIWebViewDownload,
                             decide: @escaping @MainActor (ActionUIWebViewDownloadDecision) -> Void) {
            decide(answer(download))
            decide(.cancel)   // a second answer does nothing
        }
    }

    override func setUp() async throws {
        // No super.setUp(): XCTestCase's does nothing, and on Linux calling it from the main actor
        // sends the non-Sendable test case across actors, which Swift 6 refuses.
        logger = XCTestLogger(maxLevel: .verbose)
        ActionUIModel.resetForTesting()
        ActionUIModel.shared.webViewDownloadHandler = nil
        folder = NSTemporaryDirectory() + "actionui-webview-download-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        ActionUIModel.shared.webViewDownloadHandler = nil
        ActionUIModel.resetForTesting()
        try? FileManager.default.removeItem(atPath: folder)
        logger = nil
    }

    // MARK: - The reported name

    func testASuggestedNameBecomesOneSafeFileName() {
        let safe = ActionUIWebViewDownloads.safeFilename
        XCTAssertEqual(safe("report.pdf"), "report.pdf")
        XCTAssertEqual(safe("../../.ssh/authorized_keys"), "authorized_keys", "only the last component")
        XCTAssertEqual(safe("..\\..\\boot.ini"), "boot.ini", "by either separator")
        XCTAssertEqual(safe("/etc/"), "etc")
        XCTAssertEqual(safe(".bashrc"), "bashrc", "never hidden")
        XCTAssertEqual(safe("..."), "download")
        XCTAssertEqual(safe(""), "download")
        XCTAssertEqual(safe("  name.txt . "), "name.txt", "no spaces or dots at the ends")
        XCTAssertEqual(safe("a:b*c?.txt"), "a_b_c_.txt")
        XCTAssertEqual(safe("line\nbreak\u{0}.txt"), "line_break_.txt")
        XCTAssertEqual(safe("photo\u{202E}gpj.exe"), "photo_gpj.exe", "no mark that shows another extension")
        XCTAssertEqual(safe("CON"), "_CON")
        XCTAssertEqual(safe("nul.txt"), "_nul.txt")
        XCTAssertEqual(safe("console.txt"), "console.txt")
        XCTAssertEqual(safe("con .txt"), "_con .txt", "Windows ignores the space")
        XCTAssertEqual(safe("COM\u{B9}.txt"), "_COM\u{B9}.txt")
        XCTAssertEqual(safe("a\u{85}b\u{61C}c.txt"), "a_b_c.txt")
    }

    func testACombiningMarkHidesNoDotOrReservedName() {
        // "." and the mark after it are one character, so these are compared by Unicode scalars.
        let hidden = ActionUIWebViewDownloads.safeFilename(".\u{301}bashrc")
        XCTAssertEqual(Array(hidden.unicodeScalars), Array("\u{301}bashrc".unicodeScalars))
        let device = ActionUIWebViewDownloads.safeFilename("con.\u{301}txt")
        XCTAssertEqual(device.unicodeScalars.first, "_")
        let separator = ActionUIWebViewDownloads.safeFilename("a/\u{301}b")
        XCTAssertFalse(separator.unicodeScalars.contains("/"))
    }

    func testACutLeavesNoReservedName() {
        let name = "con" + String(repeating: " ", count: 300) + "x.txt"
        XCTAssertEqual(ActionUIWebViewDownloads.safeFilename(name), "_con.txt")
        let long = ActionUIWebViewDownloads.safeFilename("con." + String(repeating: "a", count: 300))
        XCTAssertEqual(long.utf8.count, ActionUIWebViewDownloads.maximumFilenameBytes)
        XCTAssertTrue(long.hasPrefix("_con."))
    }

    func testALongNameIsCutAndKeepsItsExtension() {
        let long = String(repeating: "a", count: 400) + ".pdf"
        let cut = ActionUIWebViewDownloads.safeFilename(long)
        XCTAssertEqual(cut.utf8.count, ActionUIWebViewDownloads.maximumFilenameBytes)
        XCTAssertTrue(cut.hasSuffix(".pdf"))
        let wide = String(repeating: "\u{1F600}", count: 100) + ".txt"
        let cutWide = ActionUIWebViewDownloads.safeFilename(wide)
        XCTAssertLessThanOrEqual(cutWide.utf8.count, ActionUIWebViewDownloads.maximumFilenameBytes)
        XCTAssertTrue(cutWide.hasSuffix(".txt"), "cut at a character, not inside one")
        XCTAssertEqual(cutWide.unicodeScalars.filter { $0.value == 0x1F600 }.count, 62)
    }

    // MARK: - The reported address

    func testADataAddressIsReportedWithoutItsData() {
        let report: (String) -> String = ActionUIWebViewDownloads.reportedAddress
        XCTAssertEqual(report("https://example.com/a.zip"), "https://example.com/a.zip")
        XCTAssertEqual(report("data:text/plain;base64,aGVsbG8="), "data:text/plain;base64")
        XCTAssertEqual(report("DATA:,x"), "DATA:")
        XCTAssertEqual(report("https://example.com/?" + String(repeating: "q", count: 5000)).count,
                       ActionUIWebViewDownloads.maximumAddressLength)
        XCTAssertEqual(ActionUIWebViewDownloads.reportedAddress(nil as URL?), "")
    }

    // MARK: - The destination

    func testADestinationMustBeAbsoluteNewAndInAFolderThatExists() throws {
        let decide = ActionUIWebViewDownloads.destination
        XCTAssertNil(decide(.cancel).path)
        XCTAssertNil(decide(.cancel).refusal, "a cancel is no refusal")
        XCTAssertEqual(decide(.save(toPath: folder + "/new.txt")).path, folder + "/new.txt")
        XCTAssertNotNil(decide(.save(toPath: "new.txt")).refusal, "a relative path")
        XCTAssertNotNil(decide(.save(toPath: folder + "/new.txt/")).refusal, "a path that ends as a folder's does")
        XCTAssertNotNil(decide(.save(toPath: folder + "/missing/new.txt")).refusal, "a folder that is not there")

        let taken = folder + "/taken.txt"
        try "old".write(toFile: taken, atomically: true, encoding: .utf8)
        XCTAssertNotNil(decide(.save(toPath: taken)).refusal, "a file that is there")
        XCTAssertNotNil(decide(.save(toPath: taken + "/inside.txt")).refusal, "a file is no folder")

        let link = folder + "/link.txt"
        #if os(Windows)
        // Windows lets only administrators and developers make a link.
        guard (try? FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: folder + "/nowhere")) != nil else { return }
        #else
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: folder + "/nowhere")
        #endif
        XCTAssertNotNil(decide(.save(toPath: link)).refusal, "a link that leads nowhere is still something there")
    }

    #if os(Windows)
    func testAWindowsDestinationHasItsDriveOrItsServer() throws {
        let decide = ActionUIWebViewDownloads.destination
        let backslashes = String(folder.map { $0 == "/" ? "\\" : $0 })
        XCTAssertEqual(decide(.save(toPath: backslashes + "\\new.txt")).path, backslashes + "\\new.txt")
        XCTAssertNotNil(decide(.save(toPath: backslashes + "\\missing\\new.txt")).refusal, "a folder that is not there")
        XCTAssertNotNil(decide(.save(toPath: backslashes + "\\new.txt\\")).refusal, "a path that ends as a folder's does")
        try "old".write(toFile: folder + "/taken.txt", atomically: true, encoding: .utf8)
        XCTAssertNotNil(decide(.save(toPath: backslashes + "\\taken.txt")).refusal, "a file that is there")

        let withoutDrive = String(backslashes.dropFirst(2))
        let notAbsolute = "the path is not absolute"
        for path in [withoutDrive + "\\new.txt", folder.dropFirst(2) + "/new.txt", backslashes.prefix(2) + "new.txt", "new.txt"] {
            XCTAssertEqual(decide(.save(toPath: path)).refusal, notAbsolute, path)
        }
        // A drive's root is a folder too, and so is a share's.
        XCTAssertEqual(decide(.save(toPath: backslashes.prefix(3) + "actionui-no-such-file.txt")).refusal, nil)
        let share = "\\\\localhost\\" + backslashes.prefix(1) + "$" + withoutDrive
        guard FileManager.default.fileExists(atPath: share) else { return }
        XCTAssertEqual(decide(.save(toPath: share + "\\new.txt")).path, share + "\\new.txt")
        XCTAssertNotNil(decide(.save(toPath: share + "\\taken.txt")).refusal, "a file that is on the share")
    }
    #endif

    func testWithNoHandlerNothingIsSaved() {
        var answers: [String?] = []
        ActionUIWebViewDownloads.ask(download(), logger: logger) { answers.append($0) }
        XCTAssertEqual(answers, [nil])
    }

    func testTheHandlerIsHeardOnce() {
        let handler = Handler()
        handler.answer = { [folder] _ in .save(toPath: folder! + "/once.txt") }
        ActionUIModel.shared.webViewDownloadHandler = handler
        var answers: [String?] = []
        ActionUIWebViewDownloads.ask(download(), logger: logger) { answers.append($0) }
        XCTAssertEqual(answers, [folder + "/once.txt"], "the second answer the handler gives does nothing")
    }

    /// Keeps `decide` and never calls it.
    private final class SilentHandler: ActionUIWebViewDownloadHandler {
        var waiting: [@MainActor (ActionUIWebViewDownloadDecision) -> Void] = []

        func webViewDownload(_ download: ActionUIWebViewDownload,
                             decide: @escaping @MainActor (ActionUIWebViewDownloadDecision) -> Void) {
            waiting.append(decide)
        }
    }

    @MainActor private final class Answers {
        var list: [String?] = []
    }

    func testAHandlerReleasedWithoutAnAnswerCancels() async throws {
        ActionUIModel.shared.webViewDownloadHandler = SilentHandler()
        let answers = Answers()
        ActionUIWebViewDownloads.ask(download(), logger: logger) { answers.list.append($0) }
        XCTAssertEqual(answers.list, [], "the download waits")

        ActionUIModel.shared.webViewDownloadHandler = nil
        try await wait("the download to be canceled") { !answers.list.isEmpty }
        XCTAssertEqual(answers.list, [nil])
    }

    // MARK: - Helpers

    private func download() -> ActionUIWebViewDownload {
        ActionUIWebViewDownload(address: "https://example.com/a.txt", suggestedFilename: "a.txt", mimeType: "text/plain",
                                expectedLength: 5, windowUUID: "w", viewID: 7, origin: nil)
    }

    private func wait(_ what: String, seconds: Double = 15, until done: @MainActor () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            if Date() > end {
                XCTFail("Timed out waiting for \(what)")
                throw CancellationError()
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }
}
