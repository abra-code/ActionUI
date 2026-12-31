// Tests/Views/WebViewDownloadTests.swift
/*
 WebViewDownloadTests.swift

 A WebView saves a file only where the host's download handler says: the pure rules every renderer
 shares (the reported name and address, what a destination must meet), and a real WKWebView whose
 page starts a download.
*/

import XCTest
import WebKit
@testable import ActionUI

@MainActor
final class WebViewDownloadTests: XCTestCase {
    private var logger: XCTestLogger!
    private var folder: String!

    /// Records what it is asked and answers with `answer`.
    private final class Handler: ActionUIWebViewDownloadHandler {
        var answer: (ActionUIWebViewDownload) -> ActionUIWebViewDownloadDecision = { _ in .cancel }
        var asked: [ActionUIWebViewDownload] = []
        var ended: [(path: String, error: String?)] = []

        func webViewDownload(_ download: ActionUIWebViewDownload,
                             decide: @escaping @MainActor (ActionUIWebViewDownloadDecision) -> Void) {
            asked.append(download)
            let decision = answer(download)
            decide(decision)
            decide(.cancel)   // a second answer does nothing
        }

        func webViewDownloadEnded(_ download: ActionUIWebViewDownload, path: String, error: String?) {
            ended.append((path, error))
        }
    }

    override func setUp() async throws {
        try await super.setUp()
        logger = XCTestLogger(maxLevel: .verbose)
        ActionUIModel.shared.logger = logger
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
        ActionUIModel.shared.webViewDownloadHandler = nil
        folder = NSTemporaryDirectory() + "actionui-webview-download-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        ActionUIModel.shared.webViewDownloadHandler = nil
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
        try? FileManager.default.removeItem(atPath: folder)
        logger = nil
        try await super.tearDown()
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
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: folder + "/nowhere")
        XCTAssertNotNil(decide(.save(toPath: link)).refusal, "a link that leads nowhere is still something there")
    }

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

    // MARK: - A real WKWebView

    func testWebKitLoadsThePageSchemesItself() {
        // The addresses trusted content keeps loading once a handler is set.
        for address in ["about:blank", "data:text/plain,x", "blob:null/x", "file:///tmp/x", "https://example.com/"] {
            let url = URL(string: address)!
            XCTAssertTrue(WKWebView.handlesURLScheme(url.scheme!) || NSURLConnection.canHandle(URLRequest(url: url)), address)
        }
    }

    func testADownloadIsStillReportedAfterItsViewIsGone() async throws {
        let handler = Handler()
        handler.answer = { [folder] _ in .save(toPath: folder! + "/late.txt") }
        ActionUIModel.shared.webViewDownloadHandler = handler
        var page: (webView: WKWebView, coordinator: WKWebViewRepresentable.Coordinator)? = try await makePage(windowUUID: try hostWindow())

        try await clickDownloadLink(page!.webView)
        try await wait("the handler to be asked") { !handler.asked.isEmpty }
        page?.coordinator.invalidate()
        page = nil

        try await wait("the download to end") { !handler.ended.isEmpty }
        XCTAssertEqual(handler.ended.first?.path, folder + "/late.txt")
    }

    func testAPageDownloadIsSavedWhereTheHandlerSays() async throws {
        let handler = Handler()
        handler.answer = { [folder] in .save(toPath: folder! + "/saved-" + $0.suggestedFilename) }
        ActionUIModel.shared.webViewDownloadHandler = handler
        let page = try await makePage(windowUUID: try hostWindow())

        try await clickDownloadLink(page.webView)
        try await wait("the download to end") { !handler.ended.isEmpty }

        XCTAssertEqual(handler.asked.count, 1)
        let asked = try XCTUnwrap(handler.asked.first)
        XCTAssertEqual(asked.suggestedFilename, "hello.txt")
        XCTAssertEqual(asked.address, "data:text/plain")
        XCTAssertEqual(asked.viewID, 7)
        XCTAssertTrue(asked.isTrusted, "the host's own content")
        XCTAssertNil(handler.ended.first?.error)
        XCTAssertEqual(handler.ended.first?.path, folder + "/saved-hello.txt")
        XCTAssertEqual(try String(contentsOfFile: folder + "/saved-hello.txt", encoding: .utf8), "hello")
        _ = page.coordinator
    }

    func testALessTrustedPageIsReportedAsSuchAndACancelSavesNothing() async throws {
        let handler = Handler()
        ActionUIModel.shared.webViewDownloadHandler = handler
        let window = UUID().uuidString
        _ = try ActionUIContentLoader.load(data: Self.json, format: "json", windowUUID: window, isContentView: true, parentID: 0,
                                            source: .remote(URL(string: "https://example.com/v.json")!))
        let page = try await makePage(windowUUID: window)

        try await clickDownloadLink(page.webView)
        try await wait("the handler to be asked") { !handler.asked.isEmpty }
        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertEqual(handler.asked.first?.isTrusted, false)
        XCTAssertTrue(handler.ended.isEmpty, "a canceled download has no end to report")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder), [])
        _ = page.coordinator
    }

    func testWithNoHandlerAPageDownloadSavesNothing() async throws {
        let page = try await makePage(windowUUID: try hostWindow())
        XCTAssertNil(page.webView.navigationDelegate, "trusted content with no handler keeps WebKit's own handling")

        try await clickDownloadLink(page.webView)
        try await Task.sleep(nanoseconds: 700_000_000)

        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder), [])
        _ = page.coordinator
    }

    // MARK: - Helpers

    private static let json = Data(#"{"id": 7, "type": "WebView", "properties": {}}"#.utf8)

    private func download() -> ActionUIWebViewDownload {
        ActionUIWebViewDownload(address: "https://example.com/a.txt", suggestedFilename: "a.txt", mimeType: "text/plain",
                                expectedLength: 5, windowUUID: "w", viewID: 7, origin: nil)
    }

    /// A window whose content is the host's own, with the WebView element 7.
    private func hostWindow() throws -> String {
        let window = UUID().uuidString
        _ = try ActionUIContentLoader.load(data: Self.json, format: "json", windowUUID: window, isContentView: true, parentID: 0, source: nil)
        return window
    }

    /// A WKWebView with its coordinator attached, showing a page with one download link.
    private func makePage(windowUUID: String) async throws -> (webView: WKWebView, coordinator: WKWebViewRepresentable.Coordinator) {
        let element = try ActionUIElement(from: ["id": 7, "type": "WebView", "properties": [String: Any]()], logger: logger)
        let coordinator = WKWebViewRepresentable.Coordinator(model: ViewModel(), props: WebView.Props([:]), element: element,
                                                             windowUUID: windowUUID, logger: logger)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 240), configuration: WKWebViewConfiguration())
        coordinator.attach(to: webView)
        webView.loadHTMLString(#"<a id="a" download="hello.txt" href="data:text/plain,hello">save</a>"#, baseURL: nil)
        try await wait("the page to load") { !webView.isLoading }
        return (webView, coordinator)
    }

    private func clickDownloadLink(_ webView: WKWebView) async throws {
        _ = try await webView.evaluateJavaScript("document.getElementById('a').click(); 1")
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
