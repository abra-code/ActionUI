// Core/MadeContentTests.swift
/*
 Tests for content that an add-on's element makes itself (WindowModel.loadMadeSubView): its view models replace those of
 the content before it, have the origin given, take rows, and are not counted as a load; and a WebView that shows the
 element's one file is judged as a read of that file (ActionUIModel.allows).
*/

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import XCTest
@testable import ActionUI

/// Keeps what it was asked, and lets `readable` be read.
private final class AskedPolicy: ActionUITrustPolicy, @unchecked Sendable {
    var asked: [ActionUICapability] = []
    let readable: String
    init(readable: String) { self.readable = readable }

    func allows(_ capability: ActionUICapability, for origin: JSONContentOrigin) -> Bool {
        asked.append(capability)
        if case .readLocalFile(let path) = capability { return path == readable }
        return DefaultTrustPolicy.allowsByDefault(capability, for: origin)
    }
}

@MainActor
final class MadeContentTests: XCTestCase {
    private var windowUUID: String!
    private var window: WindowModel!
    private let lessTrusted = JSONContentOrigin(source: .file("/folder/view.json"), trust: .lessTrusted, parentID: 9)

    override func setUp() async throws {
        // No super.setUp(): see ActionUIContentLoaderTests.
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
        windowUUID = UUID().uuidString
        _ = try ActionUIModel.shared.loadDescription(from: Data(#"{"type": "VStack", "id": 1}"#.utf8), format: "json", windowUUID: windowUUID)
        window = try XCTUnwrap(ActionUIModel.shared.windowModels[windowUUID])
    }

    override func tearDown() async throws {
        ActionUIModel.resetForTesting()
    }

    func testTheContentReplacesTheOneBefore() throws {
        let first = try window.loadMadeSubView(from: ["type": "VStack", "children": [["type": "Text"], ["type": "Text"]]],
                                               rows: nil, file: nil, parentID: 1, origin: nil)
        XCTAssertEqual(window.viewModels.count, 4)
        XCTAssertEqual(ActionUIModel.shared.origin(windowUUID: windowUUID, viewID: first.id), .host)
        let table = try window.loadMadeSubView(from: ["type": "Table", "properties": ["columns": ["x"]]], rows: [["1"], ["2"]],
                                               file: nil, parentID: 1, origin: lessTrusted)
        XCTAssertEqual(Set(window.viewModels.keys), [1, table.id])
        XCTAssertEqual(window.viewModels[table.id]?.states["content"] as? [[String]], [["1"], ["2"]])
        XCTAssertEqual(ActionUIModel.shared.origin(windowUUID: windowUUID, viewID: table.id), lessTrusted)
        XCTAssertThrowsError(try window.loadMadeSubView(from: [:], rows: nil, file: nil, parentID: 1, origin: nil))
        XCTAssertEqual(Set(window.viewModels.keys), [1], "what cannot be shown leaves nothing")
        XCTAssertNoThrow(try window.spendLoad(), "none of them is a load")
        XCTAssertEqual(window.element?.id, 1, "the window's own root stays")
    }

    func testAWebViewOfTheOneFileIsAskedAboutAsARead() throws {
        let file = URL(fileURLWithPath: "/folder/a page.html")
        let policy = AskedPolicy(readable: file.path)
        ActionUIModel.shared.trustPolicy = policy
        let page = try window.loadMadeSubView(from: ["type": "WebView", "properties": ["url": file.absoluteString]], rows: nil,
                                              file: file.path, parentID: 1, origin: lessTrusted)
        func allows(_ capability: ActionUICapability) -> Bool {
            ActionUIModel.shared.allows(capability, windowUUID: windowUUID, viewID: page.id)
        }
        XCTAssertTrue(allows(.webView(file)))
        XCTAssertEqual(policy.asked, [.readLocalFile(file.path)])
        XCTAssertFalse(allows(.webView(URL(fileURLWithPath: "/folder/other.html"))))
        XCTAssertFalse(allows(.webView(try XCTUnwrap(URL(string: "file://server/folder/a%20page.html")))), "another computer's")
        XCTAssertTrue(allows(.webView(try XCTUnwrap(URL(string: "https://example.com")))))
        XCTAssertFalse(allows(.webViewUserScripts))
        XCTAssertFalse(allows(.openLink(file)), "a link is no page")
        // Without the file named, the page is judged as any other.
        let plain = try window.loadMadeSubView(from: ["type": "WebView"], rows: nil, file: nil, parentID: 1, origin: lessTrusted)
        XCTAssertFalse(ActionUIModel.shared.allows(.webView(file), windowUUID: windowUUID, viewID: plain.id))
        // A file that the element may not read.
        let secret = try window.loadMadeSubView(from: ["type": "WebView"], rows: nil, file: "/secret.html", parentID: 1, origin: lessTrusted)
        XCTAssertFalse(ActionUIModel.shared.allows(.webView(URL(fileURLWithPath: "/secret.html")), windowUUID: windowUUID, viewID: secret.id))
    }
}
