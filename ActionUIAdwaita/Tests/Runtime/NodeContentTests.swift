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

    /// The title of the page once it is one of `titles`, else the one it has.
    private func title(_ page: RenderNode, _ titles: [String], timeoutMilliseconds: Int = 20_000) -> String? {
        _ = AdwaitaTestHost.runMainLoop(until: {
            titles.contains(page.model.states["title"] as? String ?? "")
        }, timeoutMilliseconds: timeoutMilliseconds)
        return page.model.states["title"] as? String
    }

    private func requireWebKit() throws {
        guard WebKitLibrary.shared != nil else {
            throw XCTSkip("WebKitGTK 6.0 is not installed (package \(WebKitLibrary.packageName))")
        }
    }

    /// A folder with a page that says in its title what it could load, and a file beside the folder.
    private func pageFolder() throws -> String {
        let parent = NSTemporaryDirectory() + "actionui-shown-\(ProcessInfo.processInfo.processIdentifier)"
        try FileManager.default.createDirectory(atPath: parent + "/folder/with space", withIntermediateDirectories: true)
        files.append(parent)
        for (name, text) in ["outside.js": "loaded.push('outside')", "folder/with space/inside.js": "loaded.push('inside')",
                             "folder/module.js": "export const name = 'module'", "folder/style.css": "body { color: rgb(1, 2, 3) }",
                             "folder/other.html": "<title>other</title>",
                             "folder/a page#1.html": """
                             <title>page</title><link rel="stylesheet" href="style.css"><body><script>const loaded = []</script>
                             <script src="with%20space/inside.js"></script><script src="../outside.js"></script>
                             <script src="%2e%2e/outside.js"></script><script src="link.js"></script>
                             <script src="\(URL(fileURLWithPath: parent + "/outside.js").absoluteString)"></script>
                             <script type="module">
                             import { name } from "./module.js"; loaded.push(name)
                             if (getComputedStyle(document.body).color === "rgb(1, 2, 3)") loaded.push("style")
                             await fetch("http://127.0.0.1:1/").then(() => loaded.push("web"), () => {})
                             document.title = "loaded " + loaded.join(" ")
                             </script>
                             """] {
            try Data(text.utf8).write(to: URL(fileURLWithPath: parent + "/" + name))
        }
        try FileManager.default.createSymbolicLink(atPath: parent + "/folder/link.js", withDestinationPath: parent + "/outside.js")
        return parent + "/folder"
    }

    func testAPageRunsItsScriptsAndHasTheFilesOfItsFolderOnly() throws {
        try requireWebKit()
        let file = try pageFolder() + "/a page#1.html"
        FixtureFrame.contents["page"] = .init(["type": "WebView", "properties": ["url": URL(fileURLWithPath: file).absoluteString]], file: file)
        let expected = "loaded inside module style"
        let node = try render(#"{"type": "FixtureFrame", "id": 1, "properties": {"shows": "page"}}"#)
        XCTAssertEqual(title(try XCTUnwrap(node.childNodes.values.first), [expected]), expected, "in trusted content")
    }

    func testAPageRunsItsScriptsInLessTrustedContent() throws {
        try requireWebKit()
        let file = try TestImages.file(Array("<title>page</title><script>document.title = 'script'</script>".utf8), name: "script.html")
        files.append(file)
        XCTAssertEqual(title(try lessTrusted(showing: file), ["script"]), "script")
    }

    func testAPageStaysInItsFolder() throws {
        try requireWebKit()
        let folder = try pageFolder()
        let open = WebView.openURI
        var opened: [String] = []
        WebView.openURI = { address, _ in opened.append(address) }
        defer { WebView.openURI = open }
        let file = folder + "/leaving.html"
        // Without a click neither opens the browser. The last one is a page of the folder.
        try Data("""
            <title>page</title><script>
            window.open("http://127.0.0.1:1/window")
            setTimeout(() => location = "http://127.0.0.1:1/?stolen", 50)
            setTimeout(() => location = "file:///etc/hosts", 300)
            setTimeout(() => location = "other.html", 600)
            </script>
            """.utf8).write(to: URL(fileURLWithPath: file))
        FixtureFrame.contents["page"] = .init(["type": "WebView", "properties": ["url": URL(fileURLWithPath: file).absoluteString]], file: file)
        let node = try render(#"{"type": "FixtureFrame", "id": 1, "properties": {"shows": "page"}}"#)
        let page = try XCTUnwrap(node.childNodes.values.first)
        XCTAssertEqual(title(page, ["other"]), "other")
        XCTAssertEqual(page.model.value as? String, "actionui-file://page/other.html")
        XCTAssertEqual(opened, [])
    }

    func testTheFilesOfAShownFolder() throws {
        let folder = try pageFolder()
        let shown = ShownFolder(page: folder + "/a page#1.html")
        XCTAssertEqual(shown.pageAddress, "actionui-file://page/a%20page%231.html")
        XCTAssertNotNil(shown.file("/a%20page%231.html"))
        XCTAssertNotNil(shown.file("/with%20space/../with%20space/inside.js"))
        for path in ["", "/", "/with%20space", "/missing.js", "/../outside.js", "/%2e%2e%2foutside.js", "/link.js", "/style.css%00", "/../folder"] {
            XCTAssertNil(shown.file(path), path)
        }
        // Two folders whose names Swift's String takes for one: "caf\u{e9}" and "cafe" with a combining accent.
        let end = try XCTUnwrap(folder.lastIndex(of: "/"))
        let parent = String(folder[..<end])
        try FileManager.default.createDirectory(atPath: parent + "/caf\u{e9}", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: parent + "/cafe\u{301}", withIntermediateDirectories: true)
        try Data("secret".utf8).write(to: URL(fileURLWithPath: parent + "/cafe\u{301}/secret.txt"))
        let accented = ShownFolder(page: parent + "/caf\u{e9}/page.html")
        XCTAssertNil(accented.file("/..%2Fcafe%CC%81%2Fsecret.txt"), "the folder beside it")
        let link = folder + "/../link.html"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: folder + "/other.html")
        XCTAssertNotNil(ShownFolder(page: link).file("/other.html"), "a linked page")
        XCTAssertEqual(ShownFolder(page: link).pageAddress, "actionui-file://page/other.html")
        XCTAssertNil(ShownFolder(page: "/no such folder/page.html").file("/page.html"))
        XCTAssertNotNil(ShownFolder(page: "/page.html").file("/etc/hosts"), "a page of the root folder has them all")
    }

    func testOnlyAClickedWebOrMailLinkLeavesAPage() throws {
        func navigation(_ address: String, isOwn: Bool = false, isMainFrame: Bool = true, isNewWindow: Bool = false, isClick: Bool = true,
                        allowed: Bool = true) -> WebViewTrust.Navigation {
            WebViewTrust.shownFileNavigation(URL(string: address)!, isOwn: isOwn, isMainFrame: isMainFrame, isNewWindow: isNewWindow, isClick: isClick,
                                             allows: { _ in allowed }, logger: ActionUIModel.shared.logger)
        }
        XCTAssertEqual(navigation("https://example.com"), .open)
        XCTAssertEqual(navigation("mailto:someone@example.com"), .open)
        XCTAssertEqual(navigation("https://example.com", isClick: false), .refuse)
        XCTAssertEqual(navigation("https://example.com", isMainFrame: false), .refuse)
        XCTAssertEqual(navigation("https://example.com", allowed: false), .refuse, "the host's policy has the last word")
        XCTAssertEqual(navigation("file:///etc/hosts"), .refuse)
        XCTAssertEqual(navigation("tel:1"), .refuse)
        XCTAssertEqual(navigation("actionui-file://page/other.html", isOwn: true, isClick: false), .load)
        XCTAssertEqual(navigation("about:blank", isClick: false), .load)
        XCTAssertEqual(navigation("about:blank", isNewWindow: true), .refuse, "it would take the page's place")
        XCTAssertEqual(navigation("actionui-file://page/other.html", isOwn: true, isNewWindow: true), .load)
        XCTAssertEqual(navigation("https://example.com", isNewWindow: true), .open)
        XCTAssertTrue(WebViewTrust.isShownFile(URL(string: "file:///tmp/a%20b.pdf#page=2")!, "/tmp/a b.pdf"))
        XCTAssertFalse(WebViewTrust.isShownFile(URL(string: "file://server/tmp/a%20b.pdf")!, "/tmp/a b.pdf"), "another computer")
        for address in ["file://server/share/a%20b.pdf", "file:////server/share/a%20b.pdf"] {
            XCTAssertTrue(WebViewTrust.isShownFile(URL(string: address)!, "//Server/share/a b.pdf"), address)
            XCTAssertFalse(WebViewTrust.isShownFile(URL(string: address)!, "//other/share/a b.pdf"), address)
            XCTAssertFalse(WebViewTrust.isShownFile(URL(string: address)!, "/share/a b.pdf"), address)
        }
        XCTAssertFalse(WebViewTrust.isShownFile(URL(string: "file:///tmp/c.pdf")!, "/tmp/a b.pdf"))
    }

    func testAPageNamedAsAPDFIsNotShownAsAPage() throws {
        try requireWebKit()
        XCTAssertNil(RenderNode.webViewNeeds)
        let file = try TestImages.file(Array("<title>page</title><script>document.title = 'script'</script>".utf8), name: "document.PDF")
        files.append(file)
        let shown = title(try lessTrusted(showing: file), ["page", "script"], timeoutMilliseconds: 2_000)
        XCTAssertFalse(["page", "script"].contains(shown ?? ""), "it is shown as a page")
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
