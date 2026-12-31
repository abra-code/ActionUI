// Tests/Elements/WebViewRendererTests.swift
/*
 Tests for the WebView renderer on GTK, over WebKitGTK loaded at run time: without the library, a
 placeholder naming its package; an html page loads, and the value, the states and the two actions
 follow it; user scripts from a source, a file and the resource folder run at their injection
 time; the user agent is set, and the back and forward gestures only while the view is shown; URL
 values and the #goBack, #goForward, #reload commands navigate between two local pages in a view
 never shown (where WebKitGTK crashed with the gestures on), and a command with nothing to do puts
 the current URL back; content the trust policy refuses them runs no user scripts, in a view of
 its own ephemeral network session. The page loads need WebKitGTK (package libwebkitgtk-6.0-4) and
 skip without it.
*/

import XCTest
import Glibc
import CAdwaita
@testable import ActionUI

@MainActor
final class WebViewRendererTests: XCTestCase {
    private var windowUUID = ""
    private var windows: [AdwaitaWindow] = []
    private var files: [String] = []
    private var fired: [String] = []

    override func setUp() async throws {
        // No super.setUp(): XCTestCase's does nothing, and on Linux calling it from the main actor
        // sends the non-Sendable test case across actors, which Swift 6 refuses.
        try AdwaitaTestHost.initialize()
        ActionUIRegistry.shared.loadBuiltIns()
        windowUUID = "webview-\(name)"
        fired = []
        for actionID in ["test.url", "test.navigation"] {
            ActionUIModel.shared.registerActionHandler(for: actionID) { [weak self] actionID, _, _, _, _ in
                MainActor.assumeIsolated { self?.fired.append(actionID) }
            }
        }
    }

    override func tearDown() async throws {
        windows = []
        AdwaitaTestHost.drainMainLoop()
        ActionUIModel.shared.windowModels[windowUUID] = nil
        for actionID in ["test.url", "test.navigation"] {
            ActionUIModel.shared.unregisterActionHandler(for: actionID)
        }
        WebKitLibrary.disabledForTesting = false
        ActionUIModel.shared.trustPolicy = DefaultTrustPolicy()
        for file in files {
            try? FileManager.default.removeItem(atPath: file)
        }
        ActionUIRegistry.shared.loadBuiltIns()
    }

    private func render(_ properties: String, origin: JSONContentOrigin? = nil) throws -> RenderNode {
        let json = #"{"type": "WebView", "id": 1, "properties": {"# + properties + "}}"
        _ = try ActionUIModel.shared.loadDescription(from: Data(json.utf8), format: "json", windowUUID: windowUUID, origin: origin)
        let window = AdwaitaWindow(windowModel: try XCTUnwrap(ActionUIModel.shared.windowModels[windowUUID]))
        windows.append(window)
        return try XCTUnwrap(window.root)
    }

    private var model: ViewModel? {
        ActionUIModel.shared.windowModels[windowUUID]?.viewModels[1]
    }

    private func requireWebKit() throws {
        guard WebKitLibrary.shared != nil else {
            throw XCTSkip("WebKitGTK 6.0 is not installed (package \(WebKitLibrary.packageName))")
        }
    }

    /// Runs the main loop until the page with `title` has loaded.
    private func waitForPage(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let loaded = AdwaitaTestHost.runMainLoop(until: {
            model?.states["title"] as? String == title && model?.states["isLoading"] as? Bool == false
        }, timeoutMilliseconds: 20_000)
        XCTAssertTrue(loaded, "page \(title) did not load; title \(String(describing: model?.states["title"]))", file: file, line: line)
    }

    /// A local page with this title, removed after the test.
    private func page(_ title: String) throws -> String {
        let path = NSTemporaryDirectory() + "actionui-webview-\(ProcessInfo.processInfo.processIdentifier)-\(title).html"
        try Data("<html><head><title>\(title)</title></head><body>\(title)</body></html>".utf8).write(to: URL(fileURLWithPath: path))
        files.append(path)
        return URL(fileURLWithPath: path).absoluteString
    }

    func testWithoutWebKitAPlaceholderNamesThePackage() throws {
        WebKitLibrary.disabledForTesting = true
        let node = try render(#""url": "https://example.com""#)
        XCTAssertEqual(swiftString(G_OBJECT_TYPE_NAME_of(node.widget)), "GtkLabel")
        XCTAssertEqual(swiftString(gtk_label_get_text(opaque(node.widget))), "WebView needs WebKitGTK (package libwebkitgtk-6.0-4)")
        ActionUIModel.shared.setElementValue(windowUUID: windowUUID, viewID: 1, value: "#reload")
        AdwaitaTestHost.drainMainLoop()
    }

    func testAUserScriptFileIsReadOnlyWhenItIsARegularFile() throws {
        let path = try TestImages.file(Array("window.answer = 42".utf8), name: "webview-script.js")
        files.append(path)
        XCTAssertEqual(WebView.scriptSource(.init(["filePath": path]), readsFile: { _ in true }), "window.answer = 42")
        for device in ["/dev/zero", "/dev/null", NSTemporaryDirectory()] {
            XCTAssertNil(WebView.scriptSource(.init(["filePath": device]), readsFile: { _ in true }), device)
        }
    }

    func testAnHTMLPageLoadsAndTheStatesFollowIt() throws {
        try requireWebKit()
        let node = try render(#""html": "<title>Hello</title><p>Hi</p>", "valueChangeActionID": "test.url", "navigationActionID": "test.navigation""#)
        XCTAssertEqual(swiftString(G_OBJECT_TYPE_NAME_of(node.widget)), "WebKitWebView")
        XCTAssertNotEqual(gtk_widget_compute_expand(node.widget, GTK_ORIENTATION_HORIZONTAL), 0)
        XCTAssertNotEqual(gtk_widget_compute_expand(node.widget, GTK_ORIENTATION_VERTICAL), 0, "greedy in both axes, as a WKWebView")
        waitForPage("Hello")
        XCTAssertEqual(model?.value as? String, "about:blank", "html without a baseURL")
        XCTAssertEqual(model?.states["estimatedProgress"] as? Double, 1)
        XCTAssertEqual(model?.states["canGoBack"] as? Bool, false)
        XCTAssertTrue(fired.contains("test.url"))
        XCTAssertGreaterThanOrEqual(fired.filter { $0 == "test.navigation" }.count, 2, "loading started and finished")
    }

    func testUserScriptsRunAtTheirTimeFromEachSource() throws {
        try requireWebKit()
        // documentStart scripts set window values before the page's own script reads them;
        // documentEnd ones see the finished page. The page title gathers what each script did.
        let file = NSTemporaryDirectory() + "actionui-webview-\(ProcessInfo.processInfo.processIdentifier)-file.js"
        try Data("window.fromFile = 'file';".utf8).write(to: URL(fileURLWithPath: file))
        files.append(file)
        let folder = NSTemporaryDirectory() + "actionui-webview-\(ProcessInfo.processInfo.processIdentifier)-resources"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        files.append(folder)
        try Data("document.title = document.title + ' ' + window.fromFile + ' resource';".utf8)
            .write(to: URL(fileURLWithPath: folder + "/ending.js"))
        let previousFolder = ActionUIResourceFolder.path
        ActionUIConfiguration.updateForTesting { $0.resourceFolder = folder }
        defer { ActionUIConfiguration.updateForTesting { $0.resourceFolder = previousFolder } }
        _ = try render(#"""
            "html": "<title>Page</title><script>document.title += ' ' + window.fromSource</script>",
            "userScripts": [
                {"injectionTime": "documentStart", "source": "window.fromSource = 'source';"},
                {"injectionTime": "documentStart", "filePath": "\#(file)"},
                {"injectionTime": "documentEnd", "resourceName": "ending"},
                {"injectionTime": "documentEnd", "resourceName": "missing.js"}
            ]
            """#)
        waitForPage("Page source file resource")
    }

    /// Refuses a WebView's user scripts and the app's data store, and keeps what it was asked.
    private final class PrivateWebViews: ActionUITrustPolicy, @unchecked Sendable {
        var asked: [String] = []
        func allows(_ capability: ActionUICapability, for origin: JSONContentOrigin) -> Bool {
            asked.append("\(capability)")
            return capability != .webViewUserScripts && capability != .webViewPersistentData
        }
    }

    /// Whether the web view's network session keeps its data in memory only, from WebKitGTK itself.
    private func isEphemeral(_ view: WidgetPointer) throws -> Bool {
        typealias Session = @convention(c) (WidgetPointer?) -> OpaquePointer?
        typealias IsEphemeral = @convention(c) (OpaquePointer?) -> gboolean
        let library = try XCTUnwrap(dlopen("libwebkitgtk-6.0.so.4", RTLD_NOW | RTLD_NOLOAD))
        let session = unsafeBitCast(try XCTUnwrap(dlsym(library, "webkit_web_view_get_network_session")), to: Session.self)
        let ephemeral = unsafeBitCast(try XCTUnwrap(dlsym(library, "webkit_network_session_is_ephemeral")), to: IsEphemeral.self)
        return ephemeral(session(view)) != 0
    }

    func testContentThePolicyRefusesRunsNoUserScriptsAndKeepsAPrivateStore() throws {
        try requireWebKit()
        let trusted = try render(#""html": "<title>Shared</title>""#)
        XCTAssertFalse(try isEphemeral(trusted.widget), "trusted content keeps the app's data store")
        windows = []
        ActionUIModel.shared.windowModels[windowUUID] = nil
        let policy = PrivateWebViews()
        ActionUIModel.shared.trustPolicy = policy
        let node = try render(#"""
            "html": "<title>Page</title><script>document.title += ' ' + (window.fromSource || 'no script')</script>",
            "userScripts": [{"injectionTime": "documentStart", "source": "window.fromSource = 'script';"}]
            """#)
        XCTAssertEqual(swiftString(G_OBJECT_TYPE_NAME_of(node.widget)), "WebKitWebView")
        XCTAssertTrue(try isEphemeral(node.widget), "a private data store")
        waitForPage("Page no script")
        XCTAssertTrue(policy.asked.contains("webViewUserScripts") && policy.asked.contains("webViewPersistentData"), "\(policy.asked)")
    }

    /// Keeps every message, so a test can wait for a refusal.
    private final class CapturingLogger: ActionUILogger, @unchecked Sendable {
        var messages: [String] = []
        func log(_ message: String, _ level: LoggerLevel) { messages.append(message) }
    }

    func testALessTrustedPageOpensNoAppWithoutAClickAndDownloadsNothing() throws {
        try requireWebKit()
        let logger = CapturingLogger()
        let savedLogger = ActionUIModel.shared.logger
        ActionUIModel.shared.logger = logger
        defer { ActionUIModel.shared.logger = savedLogger }
        var opened: [String] = []
        let savedOpen = WebView.openURI
        WebView.openURI = { uri, _ in opened.append(uri) }
        defer { WebView.openURI = savedOpen }
        let remote = JSONContentOrigin(source: .remote(URL(string: "https://example.com/v.json")!), trust: .lessTrusted, parentID: nil)
        func refused(_ text: String) -> Bool {
            AdwaitaTestHost.runMainLoop(until: { logger.messages.contains { $0.contains(text) } }, timeoutMilliseconds: 10_000)
        }

        // A script's navigation to a mail address: another app, which a page may open only from a click.
        _ = try render(#""html": "<title>Mail</title><script>setTimeout(() => location.href = 'mailto:someone@example.com', 0)</script>""#,
                       origin: remote)
        XCTAssertTrue(refused("did not open it from a click"), "\(logger.messages.suffix(5))")
        XCTAssertEqual(opened, [], "no app was opened")

        // A response the view cannot show would be downloaded.
        windows = []
        ActionUIModel.shared.windowModels[windowUUID] = nil
        _ = try render(#""html": "<title>File</title><script>setTimeout(() => location.href = 'data:application/octet-stream;base64,YWJj', 0)</script>""#,
                       origin: remote)
        XCTAssertTrue(refused("WebView not downloading"), "\(logger.messages.suffix(5))")
    }

    /// WebKitGTK alone saves these into the user's Downloads folder without asking.
    func testATrustedPageDownloadsNothingEither() throws {
        try requireWebKit()
        let logger = CapturingLogger()
        let savedLogger = ActionUIModel.shared.logger
        ActionUIModel.shared.logger = logger
        defer { ActionUIModel.shared.logger = savedLogger }
        func refused(_ text: String) -> Bool {
            AdwaitaTestHost.runMainLoop(until: { logger.messages.contains { $0.contains(text) } }, timeoutMilliseconds: 10_000)
        }

        // A response the view cannot show.
        _ = try render(#""html": "<title>File</title><script>setTimeout(() => location.href = 'data:application/octet-stream;base64,YWJj', 0)</script>""#)
        XCTAssertTrue(refused("WebView not downloading data:application/octet-stream"), "\(logger.messages.suffix(5))")

        // A link with the download attribute, which starts a download with no response to decide: the
        // name is one no other test or user has, so a file left in Downloads would be this test's.
        windows = []
        ActionUIModel.shared.windowModels[windowUUID] = nil
        logger.messages = []
        let name = "actionui-test-\(UUID().uuidString).txt"
        _ = try render(#""html": "<title>Link</title><a id='a' download='\#(name)' href='data:text/plain,abc'>save</a><script>setTimeout(() => document.getElementById('a').click(), 0)</script>""#)
        XCTAssertTrue(refused("WebView not downloading data:text/plain"), "\(logger.messages.suffix(5))")
        _ = AdwaitaTestHost.runMainLoop(until: { false }, timeoutMilliseconds: 500)
        for folder in ["Downloads", ""] {
            let saved = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(folder).appendingPathComponent(name)
            XCTAssertFalse(FileManager.default.fileExists(atPath: saved.path), "saved \(saved.path)")
        }
    }

    /// Answers each download with a path in `folder`, or cancels when it has none.
    private final class DownloadHandler: ActionUIWebViewDownloadHandler {
        var folder: String?
        var asked: [ActionUIWebViewDownload] = []
        var ended: [(path: String, error: String?)] = []
        /// When set, the answer is kept here for the test to give later.
        var keepsAnswer = false
        var kept: (@MainActor (ActionUIWebViewDownloadDecision) -> Void)?

        func webViewDownload(_ download: ActionUIWebViewDownload,
                             decide: @escaping @MainActor (ActionUIWebViewDownloadDecision) -> Void) {
            asked.append(download)
            if keepsAnswer {
                kept = decide
                return
            }
            decide(folder.map { .save(toPath: $0 + "/" + download.suggestedFilename) } ?? .cancel)
        }

        func webViewDownloadEnded(_ download: ActionUIWebViewDownload, path: String, error: String?) {
            ended.append((path, error))
        }
    }

    func testWithAHandlerAPageDownloadIsSavedWhereItSays() throws {
        try requireWebKit()
        let folder = NSTemporaryDirectory() + "actionui-webview-download-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let handler = DownloadHandler()
        handler.folder = folder
        ActionUIModel.shared.webViewDownloadHandler = handler
        defer { ActionUIModel.shared.webViewDownloadHandler = nil }
        func wait(_ done: @escaping () -> Bool) -> Bool {
            AdwaitaTestHost.runMainLoop(until: done, timeoutMilliseconds: 10_000)
        }

        // A link with the download attribute: no response decision, the download just starts.
        let name = "actionui-test-\(UUID().uuidString).txt"
        _ = try render(#""html": "<title>Link</title><a id='a' download='\#(name)' href='data:text/plain,abc'>save</a><script>setTimeout(() => document.getElementById('a').click(), 0)</script>""#)
        XCTAssertTrue(wait { !handler.ended.isEmpty }, "the download should end")
        XCTAssertEqual(handler.asked.count, 1)
        XCTAssertEqual(handler.asked.first?.suggestedFilename, name)
        XCTAssertEqual(handler.asked.first?.address, "data:text/plain")
        XCTAssertEqual(handler.asked.first?.isTrusted, true, "the host's own content")
        XCTAssertNil(handler.ended.first?.error)
        XCTAssertEqual(handler.ended.first?.path, folder + "/" + name)
        XCTAssertEqual(try String(contentsOfFile: folder + "/" + name, encoding: .utf8), "abc")
        let inDownloads = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads").appendingPathComponent(name)
        XCTAssertFalse(FileManager.default.fileExists(atPath: inDownloads.path), "and nowhere else")

        // A server's response the view cannot show becomes a download, and is asked about too.
        let server = try TestImageServer(png: [])
        defer { server.stop() }
        servedBigSize = 3
        windows = []
        ActionUIModel.shared.windowModels[windowUUID] = nil
        handler.asked = []
        handler.ended = []
        _ = try render(#""html": "<title>File</title><script>setTimeout(() => location.href = '\#(server.base)/big.bin', 0)</script>""#)
        XCTAssertTrue(wait { !handler.ended.isEmpty }, "the second download should end")
        XCTAssertEqual(handler.asked.first?.address, server.base + "/big.bin")
        XCTAssertEqual(handler.asked.first?.suggestedFilename, "big.bin")
        XCTAssertEqual(handler.asked.first?.expectedLength, 3)
        XCTAssertNil(handler.ended.first?.error)
        XCTAssertEqual(handler.ended.first?.path, folder + "/big.bin")
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: folder + "/big.bin")), Data([0, 0, 0]))
    }

    func testAnAnswerGivenLaterStillSavesTheFile() throws {
        try requireWebKit()
        let folder = NSTemporaryDirectory() + "actionui-webview-download-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let handler = DownloadHandler()
        handler.keepsAnswer = true
        ActionUIModel.shared.webViewDownloadHandler = handler
        defer { ActionUIModel.shared.webViewDownloadHandler = nil }
        let name = "actionui-test-\(UUID().uuidString).txt"
        _ = try render(#""html": "<title>Link</title><a id='a' download='\#(name)' href='data:text/plain,abc'>save</a><script>setTimeout(() => document.getElementById('a').click(), 0)</script>""#)
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { handler.kept != nil }, timeoutMilliseconds: 10_000), "the handler should be asked")
        // The signal's handler has returned; the download waits for its path.
        _ = AdwaitaTestHost.runMainLoop(until: { false }, timeoutMilliseconds: 300)
        XCTAssertTrue(handler.ended.isEmpty)
        handler.kept?(.save(toPath: folder + "/" + name))
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { !handler.ended.isEmpty }, timeoutMilliseconds: 10_000), "the download should end")
        XCTAssertNil(handler.ended.first?.error)
        XCTAssertEqual(try String(contentsOfFile: folder + "/" + name, encoding: .utf8), "abc")
        let inDownloads = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads").appendingPathComponent(name)
        XCTAssertFalse(FileManager.default.fileExists(atPath: inDownloads.path), "and nowhere else")
    }

    /// A response turned into a download starts as one a moment later: a view closed in between must
    /// not leave it to WebKitGTK, which would save it into the user's Downloads folder.
    func testAViewClosedBeforeItsDownloadStartsSavesNothing() throws {
        try requireWebKit()
        let logger = CapturingLogger()
        let savedLogger = ActionUIModel.shared.logger
        ActionUIModel.shared.logger = logger
        defer { ActionUIModel.shared.logger = savedLogger }
        let handler = DownloadHandler()
        ActionUIModel.shared.webViewDownloadHandler = handler
        defer { ActionUIModel.shared.webViewDownloadHandler = nil }
        let server = try TestImageServer(png: [])
        defer { server.stop() }
        servedBigSize = 3
        let saved = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads").appendingPathComponent("big.bin")
        try XCTSkipIf(FileManager.default.fileExists(atPath: saved.path), "a big.bin is in Downloads already")
        _ = try render(#""html": "<title>File</title><script>setTimeout(() => location.href = '\#(server.base)/big.bin', 0)</script>""#)
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { logger.messages.contains { $0.contains("downloading it, the host says where") } },
                                                  timeoutMilliseconds: 10_000), "the response should become a download")
        windows = []
        ActionUIModel.shared.windowModels[windowUUID] = nil
        _ = AdwaitaTestHost.runMainLoop(until: { false }, timeoutMilliseconds: 2_000)
        XCTAssertFalse(FileManager.default.fileExists(atPath: saved.path), "saved \(saved.path)")
        XCTAssertTrue(handler.ended.isEmpty)
    }

    func testAHandlersCancelSavesNothingAndALessTrustedPageIsReportedAsSuch() throws {
        try requireWebKit()
        let handler = DownloadHandler()
        ActionUIModel.shared.webViewDownloadHandler = handler
        defer { ActionUIModel.shared.webViewDownloadHandler = nil }
        let remote = JSONContentOrigin(source: .remote(URL(string: "https://example.com/v.json")!), trust: .lessTrusted, parentID: nil)
        let name = "actionui-test-\(UUID().uuidString).txt"
        _ = try render(#""html": "<title>Link</title><a id='a' download='\#(name)' href='data:text/plain,abc'>save</a><script>setTimeout(() => document.getElementById('a').click(), 0)</script>""#,
                       origin: remote)
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { !handler.asked.isEmpty }, timeoutMilliseconds: 10_000), "the handler should be asked")
        _ = AdwaitaTestHost.runMainLoop(until: { false }, timeoutMilliseconds: 500)
        XCTAssertEqual(handler.asked.first?.isTrusted, false)
        XCTAssertTrue(handler.ended.isEmpty, "a canceled download has no end to report")
        for folder in ["Downloads", ""] {
            let saved = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(folder).appendingPathComponent(name)
            XCTAssertFalse(FileManager.default.fileExists(atPath: saved.path), "saved \(saved.path)")
        }
    }

    func testALessTrustedPageGetsNoScriptDialogsPrintDialogOrFullscreen() throws {
        try requireWebKit()
        let logger = CapturingLogger()
        let savedLogger = ActionUIModel.shared.logger
        ActionUIModel.shared.logger = logger
        defer { ActionUIModel.shared.logger = savedLogger }
        let remote = JSONContentOrigin(source: .remote(URL(string: "https://example.com/v.json")!), trust: .lessTrusted, parentID: nil)
        // Each returns at once, with WebKit's default answer: a confirm no, a prompt nothing; and the
        // Fullscreen API is off, as on Apple.
        _ = try render(#"""
            "html": "<title>Before</title><script>window.print(); alert('a'); const c = confirm('b'); const p = prompt('c', 'd'); document.title = 'After ' + c + ' ' + p + ' ' + (document.fullscreenEnabled === true || document.webkitFullscreenEnabled === true)</script>"
            """#, origin: remote)
        waitForPage("After false null false")
        XCTAssertTrue(logger.messages.contains { $0.contains("WebView not printing") }, "\(logger.messages.suffix(5))")
    }

    func testTheUserAgentAndGesturesAreSet() throws {
        try requireWebKit()
        let webKit = try XCTUnwrap(WebKitLibrary.shared)
        let custom = try render(#""html": "<p>x</p>", "customUserAgent": "ActionUITest/1.0", "backForwardNavigationGestures": false"#)
        let settings = Gtk.Widget(typed(try XCTUnwrap(webKit.settings(custom.widget))))
        XCTAssertEqual(settings[PropertyKey<String?>("user-agent")], "ActionUITest/1.0")
        XCTAssertEqual(settings[PropertyKey<Bool>("enable-back-forward-navigation-gestures")], false)
        ActionUIModel.shared.windowModels[windowUUID] = nil
        let plain = try render(#""html": "<p>x</p>""#)
        let defaults = Gtk.Widget(typed(try XCTUnwrap(webKit.settings(plain.widget))))
        let gestures = PropertyKey<Bool>("enable-back-forward-navigation-gestures")
        XCTAssertEqual(defaults[gestures], false, "off while not shown: WebKitGTK crashes snapshotting a page it does not show")
        let window = gtk_window_new()!
        defer { gtk_window_destroy(typed(window)) }
        gtk_window_set_child(typed(window), plain.outerWidget)
        defer { gtk_window_set_child(typed(window), nil) }
        gtk_window_present(typed(window))
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { gtk_widget_get_mapped(plain.widget) != 0 }))
        XCTAssertEqual(defaults[gestures], true, "on by default while shown, as on Apple")
        gtk_widget_set_visible(window, 0)
        XCTAssertEqual(defaults[gestures], false, "off again when hidden")
        XCTAssertNotEqual(defaults[PropertyKey<String?>("user-agent")], "ActionUITest/1.0")
    }

    func testURLValuesAndCommandsNavigate() throws {
        try requireWebKit()
        let one = try page("One")
        let two = try page("Two")
        _ = try render(#""url": "\#(one)""#)
        waitForPage("One")
        XCTAssertEqual(model?.value as? String, one)

        ActionUIModel.shared.setElementValue(windowUUID: windowUUID, viewID: 1, value: two)
        waitForPage("Two")
        XCTAssertEqual(model?.value as? String, two)
        XCTAssertEqual(model?.states["canGoBack"] as? Bool, true)

        ActionUIModel.shared.setElementValue(windowUUID: windowUUID, viewID: 1, value: "#goBack")
        waitForPage("One")
        XCTAssertEqual(model?.value as? String, one)
        XCTAssertEqual(model?.states["canGoForward"] as? Bool, true)

        ActionUIModel.shared.setElementValue(windowUUID: windowUUID, viewID: 1, value: "#goForward")
        waitForPage("Two")
        XCTAssertEqual(model?.value as? String, two)

        ActionUIModel.shared.setElementValue(windowUUID: windowUUID, viewID: 1, value: "#reload")
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { model?.value as? String == two }), "the command is replaced by the URL")
        waitForPage("Two")

        ActionUIModel.shared.setElementValue(windowUUID: windowUUID, viewID: 1, value: "#goForward")
        XCTAssertTrue(AdwaitaTestHost.runMainLoop(until: { model?.value as? String == two }), "nothing forward: the URL comes back")
    }
}
