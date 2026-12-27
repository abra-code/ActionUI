// Tests/Runtime/NodeContentTests.swift
/*
 Tests for ActionUI content in an add-on's own widget (RenderNode.showContent), through FixtureFrame: the content is
 shown, replaced and removed with its view models, takes rows, has the origin of the element, and a WebView in it shows
 the element's one file and no other, when the policy lets the element read it.
*/

import XCTest
import CAdwaita
import ActionUIAdwaitaAddOnFixture
@testable import ActionUI

/// Lets nothing be read.
private struct ReadsNothing: ActionUITrustPolicy {
    func allows(_ capability: ActionUICapability, for origin: JSONContentOrigin) -> Bool {
        if case .readLocalFile = capability { return false }
        return DefaultTrustPolicy.allowsByDefault(capability, for: origin)
    }
}

@MainActor
final class NodeContentTests: XCTestCase {
    private var windowUUID = ""
    private var window: AdwaitaWindow?
    private var files: [String] = []

    override func setUp() async throws {
        // No super.setUp(): see AdwaitaElementTests.
        try AdwaitaTestHost.initialize()
        ActionUIRegistry.shared.loadBuiltIns()
        FixtureFrame.register()
        FixtureFrame.contents = [
            "text": .init(["type": "Text", "properties": ["text": "first"]]),
            "stack": .init(["type": "VStack", "children": [["type": "Text", "properties": ["text": "a"]],
                                                           ["type": "Text", "properties": ["text": "b"]]]]),
            "table": .init(["type": "Table", "properties": ["columns": ["x", "y"]]], rows: [["1", "2"], ["3", "4"]]),
            "broken": .init(["properties": ["text": "no type"]]),
        ]
        windowUUID = "node-content-\(name)"
    }

    override func tearDown() async throws {
        window = nil
        AdwaitaTestHost.drainMainLoop()
        ActionUIModel.shared.windowModels[windowUUID] = nil
        ActionUIModel.shared.trustPolicy = DefaultTrustPolicy()
        ActionUIRegistry.shared.loadBuiltIns()
        for file in files {
            try? FileManager.default.removeItem(atPath: file)
        }
    }

    private func render(_ json: String) throws -> RenderNode {
        _ = try ActionUIModel.shared.loadDescription(from: Data(json.utf8), format: "json", windowUUID: windowUUID)
        let window = AdwaitaWindow(windowModel: try XCTUnwrap(ActionUIModel.shared.windowModels[windowUUID]))
        self.window = window
        return try XCTUnwrap(window.root)
    }

    private func show(_ name: String, in id: Int = 1) {
        ActionUIModel.shared.setElementValue(windowUUID: windowUUID, viewID: id, value: name)
        SyncScheduler.shared.flush()
    }

    private func models() -> Int {
        ActionUIModel.shared.windowModels[windowUUID]?.viewModels.count ?? 0
    }

    private func text(_ node: RenderNode?) -> String? {
        node.flatMap { swiftString(gtk_label_get_text(opaque($0.widget))) }
    }

    private let frame = #"{"type": "FixtureFrame", "id": 1, "properties": {"shows": "text"}}"#

    func testTheContentIsShownReplacedAndRemoved() throws {
        let node = try render(frame)
        let first = try XCTUnwrap(node.childNodes.values.first)
        XCTAssertEqual(text(first), "first")
        XCTAssertNotEqual(gtk_widget_is_ancestor(first.outerWidget, node.widget), 0, "inside the element's own widget")
        XCTAssertEqual(models(), 2)
        show("stack")
        XCTAssertEqual(node.childNodes.count, 1)
        XCTAssertFalse(first.isAttached)
        XCTAssertEqual(node.childNodes.values.first?.childNodes.count, 2)
        XCTAssertEqual(models(), 4, "the view models of the first content are gone")
        show("no such content")
        XCTAssertTrue(node.childNodes.isEmpty)
        XCTAssertEqual(models(), 1)
        show("text")
        XCTAssertEqual(text(node.childNodes.values.first), "first", "shown again")
    }

    func testTheRowsAreTheTablesRows() throws {
        let node = try render(frame)
        show("table")
        let table = try XCTUnwrap(node.childNodes.values.first)
        XCTAssertEqual(table.element.type, "Table")
        XCTAssertEqual(table.model.states["content"] as? [[String]], [["1", "2"], ["3", "4"]])
    }

    func testADescriptionThatIsNoElementIsAnErrorAndShowsNothing() throws {
        let node = try render(frame)
        show("broken")
        XCTAssertEqual(FixtureFrame.errors, ["Missing type"])
        XCTAssertTrue(node.childNodes.isEmpty)
        XCTAssertEqual(models(), 1)
    }

    func testManyContentsAreNoManyLoads() throws {
        let node = try render(frame)
        for index in 0...ActionUIConfiguration.current.limits.loadBudget.loads {
            show(index.isMultiple(of: 2) ? "stack" : "text")
        }
        XCTAssertEqual(FixtureFrame.errors, [])
        XCTAssertEqual(node.childNodes.count, 1)
    }

    /// The frame `id` in JSON from a file, which is less trusted, with `file` in a WebView.
    private func lessTrusted(showing file: String) throws -> RenderNode {
        FixtureFrame.contents["page"] = .init(["type": "WebView", "properties": ["url": URL(fileURLWithPath: file).absoluteString]],
                                              file: file)
        let json = try TestImages.file(Array(#"{"type": "FixtureFrame", "id": 40, "properties": {"shows": "page"}}"#.utf8),
                                       name: "node-content.json")
        files.append(json)
        let root = try render(#"{"type": "LoadableView", "id": 2, "properties": {"filePath": "\#(json)"}}"#)
        let page = try XCTUnwrap(root.childNodes[40]?.childNodes.values.first)
        XCTAssertEqual(LinkTrust.origin(page).trust, .lessTrusted, "the element's own")
        return page
    }

    func testAWebViewOfLessTrustedContentShowsTheOneFile() throws {
        let file = try TestImages.file(Array("<p>page</p>".utf8), name: "node content.html")
        files.append(file)
        let page = try lessTrusted(showing: file)
        let url = URL(fileURLWithPath: file)
        XCTAssertTrue(LinkTrust.allows(.webView(url), page), "beside its JSON, so the element may read it")
        XCTAssertTrue(LinkTrust.allows(.webView(try XCTUnwrap(URL(string: url.absoluteString + "#part"))), page))
        XCTAssertFalse(LinkTrust.allows(.webView(URL(fileURLWithPath: file + ".other")), page))
        XCTAssertFalse(LinkTrust.allows(.webView(try XCTUnwrap(URL(string: "file://server" + url.path(percentEncoded: true)))), page),
                       "another computer's file of that path")
        XCTAssertFalse(LinkTrust.allows(.webViewUserScripts, page))
        ActionUIModel.shared.trustPolicy = ReadsNothing()
        XCTAssertFalse(LinkTrust.allows(.webView(url), page), "the host's policy has the last word")
    }

    func testTheOneFileRunsItsScriptsOnlyInTrustedContent() throws {
        guard WebKitLibrary.shared != nil else {
            throw XCTSkip("WebKitGTK 6.0 is not installed (package \(WebKitLibrary.packageName))")
        }
        let file = try TestImages.file(Array("<title>page</title><script>document.title = 'script'</script>".utf8), name: "script.html")
        files.append(file)
        /// The title of the page once it has loaded.
        func title(_ page: RenderNode) -> String? {
            _ = AdwaitaTestHost.runMainLoop(until: {
                page.model.states["isLoading"] as? Bool == false && page.model.states["title"] as? String != nil
            }, timeoutMilliseconds: 20_000)
            return page.model.states["title"] as? String
        }
        XCTAssertEqual(title(try lessTrusted(showing: file)), "page")
        let node = try render(#"{"type": "FixtureFrame", "id": 1, "properties": {"shows": "page"}}"#)
        XCTAssertEqual(title(try XCTUnwrap(node.childNodes.values.first)), "script")
    }

    func testInLessTrustedContentOnlyTheViewerForPDFRunsScripts() throws {
        guard WebKitLibrary.shared != nil else {
            throw XCTSkip("WebKitGTK 6.0 is not installed (package \(WebKitLibrary.packageName))")
        }
        XCTAssertNil(RenderNode.webViewNeeds)
        func runsScripts(_ node: RenderNode) -> Bool {
            var value = GValue()
            g_value_init(&value, g_type_from_name("gboolean"))
            defer { g_value_unset(&value) }
            guard let settings = WebKitLibrary.shared?.settings(node.widget) else { return false }
            g_object_get_property(UnsafeMutableRawPointer(settings).assumingMemoryBound(to: GObject.self), "enable-javascript", &value)
            return g_value_get_boolean(&value) != 0
        }
        let html = "<title>page</title><script>document.title = 'script'</script>"
        let names = ["document.html", "document.PDF"]
        let pages = try names.map { try TestImages.file(Array(html.utf8), name: $0) }
        files += pages
        XCTAssertFalse(runsScripts(try lessTrusted(showing: pages[0])))
        // WebKit's viewer for PDF is a script.
        let other = try lessTrusted(showing: pages[1])
        XCTAssertTrue(runsScripts(other))
        XCTAssertFalse(AdwaitaTestHost.runMainLoop(until: {
            ["page", "script"].contains(other.model.states["title"] as? String ?? "")
        }, timeoutMilliseconds: 2_000), "it is shown as a page")
    }

    func testAFileThatTheContentMayNotReadIsNotShown() throws {
        let page = try lessTrusted(showing: "/etc/hosts")
        XCTAssertFalse(LinkTrust.allows(.webView(URL(fileURLWithPath: "/etc/hosts")), page))
    }

    func testEachTemplateRowHasItsOwnContent() throws {
        let node = try render(#"{"type": "VStack", "id": 5, "template": {"type": "FixtureFrame", "id": 6, "properties": {"shows": "$1"}}}"#)
        let before = models()
        ActionUIModel.shared.setElementRows(windowUUID: windowUUID, viewID: 5, rows: [["text"], ["stack"]])
        SyncScheduler.shared.flush()
        XCTAssertEqual(models(), before + 4, "one for the text, three for the stack")
        ActionUIModel.shared.setElementRows(windowUUID: windowUUID, viewID: 5, rows: [["text"]])
        SyncScheduler.shared.flush()
        XCTAssertEqual(models(), before + 1)
        ActionUIModel.shared.setElementRows(windowUUID: windowUUID, viewID: 5, rows: [])
        SyncScheduler.shared.flush()
        XCTAssertEqual(models(), before)
        XCTAssertTrue(node.isAttached)
    }

    func testATemplateRowsContentIsDrawnWithItsOwnViewModels() throws {
        let node = try render(#"{"type": "VStack", "id": 5, "template": {"type": "FixtureFrame", "id": 6, "properties": {"shows": "$1"}}}"#)
        FixtureFrame.contents["dollar"] = .init(["type": "Text", "properties": ["text": "$1"]])
        ActionUIModel.shared.setElementRows(windowUUID: windowUUID, viewID: 5, rows: [["table"], ["dollar"]])
        SyncScheduler.shared.flush()
        let rows = templateRowNodes(node.widget)
        XCTAssertEqual(rows.count, 2)
        let table = try XCTUnwrap(rows.first?.childNodes.values.first)
        XCTAssertTrue(table.windowModel.viewModels[table.element.id] === table.model, "the content's own, not a row's")
        XCTAssertEqual(table.model.states["content"] as? [[String]], [["1", "2"], ["3", "4"]])
        XCTAssertEqual(text(rows.last?.childNodes.values.first), "$1", "the row's data is not put in the content")
    }
}
