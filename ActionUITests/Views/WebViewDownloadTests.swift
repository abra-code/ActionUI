// Tests/Views/WebViewDownloadTests.swift
/*
 WebViewDownloadTests.swift

 A WebView saves a file only where the host's download handler says: a real WKWebView whose page
 starts a download. The rules every renderer shares are in Core/WebViewDownloadRulesTests.swift.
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
