// Views/LoadableViewRedrawTests.swift
/*
 What a LoadableView loaded stays while its source stays: drawing the LoadableView again, or making its
 view again (a screen reopened, `collapsed` cleared), neither reads the source again nor drops the
 values the app set in the content. viewDidLoadActionID fires once for each load, so an app that
 fills the content from it always gets to fill what is on screen. Each test shows the LoadableView in
 a window and changes it through the public model API.
*/

#if os(macOS)
import XCTest
import SwiftUI
import AppKit
@testable import ActionUI

@MainActor
final class LoadableViewRedrawTests: XCTestCase {
    private static let loadableID = 2
    private static let textID = 800
    private static let otherTextID = 900

    private var windowUUID: String!
    private var folder: URL!
    private var savedFolders: (() -> [String])?
    private var window: NSWindow?
    private var loads = 0

    /// Counts the loads that reached a file or a server's JSON.
    private final class LoadLogger: ActionUILogger, @unchecked Sendable {
        var loads: [String] = []
        var errors: [String] = []
        func log(_ message: String, _ level: LoggerLevel) {
            if message.hasPrefix("Loaded sub-view with element id") { loads.append(message) }
            if level == .error { errors.append(message) }
        }
    }
    private let logger = LoadLogger()

    override func setUp() async throws {
        try await super.setUp()
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
        ActionUIModel.shared.logger = logger
        windowUUID = UUID().uuidString
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("loadable-redraw-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        savedFolders = ActionUIRendererHooks.resourceFolders
        let path = folder.path
        ActionUIRendererHooks.resourceFolders = { [path] }
        try write("First.json", textID: Self.textID, text: "first")
        try write("Second.json", textID: Self.otherTextID, text: "second")
        StubServer.reset()
        URLProtocol.registerClass(StubServer.self)
        ActionUIModel.shared.registerActionHandler(for: "content.loaded") { [weak self] _, _, _, _, _ in self?.loads += 1 }
    }

    override func tearDown() async throws {
        window?.orderOut(nil)
        window = nil
        URLProtocol.unregisterClass(StubServer.self)
        if let savedFolders { ActionUIRendererHooks.resourceFolders = savedFolders }
        try? FileManager.default.removeItem(at: folder)
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
        try await super.tearDown()
    }

    // MARK: Helpers

    private static func json(textID: Int, text: String) -> [String: Any] {
        ["type": "VStack", "id": textID + 1, "children": [["type": "Text", "id": textID, "properties": ["text": text]]]]
    }

    private func write(_ name: String, textID: Int, text: String) throws {
        try JSONSerialization.data(withJSONObject: Self.json(textID: textID, text: text)).write(to: folder.appendingPathComponent(name))
    }

    private func path(_ name: String) -> String { folder.appendingPathComponent(name).path }

    private func rootJSON(_ source: [String: Any]) throws -> Data {
        var properties = source
        properties["viewDidLoadActionID"] = "content.loaded"
        return try JSONSerialization.data(withJSONObject: [
            "type": "VStack", "id": 1,
            "children": [["type": "LoadableView", "id": Self.loadableID, "properties": properties]],
        ] as [String: Any])
    }

    private func show(_ source: [String: Any]) throws {
        let root = FileLoadableView(data: try rootJSON(source), sourceName: "root", windowUUID: windowUUID,
                                    isContentView: true, logger: logger)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 300), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: root.frame(width: 300, height: 300))
        window.orderFrontRegardless()
        self.window = window
        spin()
    }

    private func spin(_ seconds: Double = 0.3) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// Runs the run loop until `condition`, at most `seconds`.
    private func wait(_ seconds: Double = 5, until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline { spin(0.05) }
    }

    private func text(_ id: Int = LoadableViewRedrawTests.textID) -> String? {
        ActionUIModel.shared.getElementValue(windowUUID: windowUUID, viewID: id) as? String
    }

    private func model(_ id: Int) -> ViewModel? { ActionUIModel.shared.windowModels[windowUUID]?.viewModels[id] }

    private func fill(_ value: String) {
        ActionUIModel.shared.setElementValue(windowUUID: windowUUID, viewID: Self.textID, value: value)
        spin(0.1)
    }

    private func setSource(_ source: String) {
        ActionUIModel.shared.setElementValue(windowUUID: windowUUID, viewID: Self.loadableID, value: source)
        spin()
    }

    private func setProperty(_ name: String, _ value: Any) {
        ActionUIModel.shared.setElementProperty(windowUUID: windowUUID, viewID: Self.loadableID, propertyName: name, value: value)
        spin()
    }

    // MARK: Files

    func testDrawingItAgainKeepsTheValuesSetInItsContent() throws {
        try show(["filePath": path("First.json")])
        XCTAssertEqual(loads, 1)
        fill("filled")
        let filled = model(Self.textID)

        for padding in 1...5 { setProperty("padding", Double(padding)) }

        XCTAssertEqual(text(), "filled")
        XCTAssertTrue(model(Self.textID) === filled, "the content was loaded again")
        XCTAssertEqual(logger.loads.count, 1)
        XCTAssertEqual(loads, 1, "viewDidLoadActionID fires once for a load")
    }

    /// The window's load budget counts loads and new views of the content, not redraws: here the first
    /// load, the new view the first padding makes (it wraps the LoadableView), and the second source.
    func testDrawingItAgainSpendsNoLoads() throws {
        ActionUIConfiguration.updateForTesting { $0.limits.loadBudget = ActionUILoadBudget(loads: 3, seconds: 60) }
        defer { ActionUIConfiguration.updateForTesting { $0.limits.loadBudget = ActionUILoadBudget(loads: 256, seconds: 60) } }
        try show(["filePath": path("First.json")])

        for padding in 1...5 { setProperty("padding", Double(padding)) }
        setSource(path("Second.json"))

        XCTAssertNotNil(model(Self.otherTextID), "\(logger.errors)")
    }

    func testMakingItsViewAgainKeepsTheValuesSetInItsContent() throws {
        try show(["filePath": path("First.json")])
        fill("filled")

        setProperty("collapsed", true)
        setProperty("collapsed", false)

        XCTAssertEqual(text(), "filled")
        XCTAssertEqual(logger.loads.count, 1)
        XCTAssertEqual(loads, 1)
    }

    func testAnotherSourceLoadsAndGoingBackLoadsAgain() throws {
        try show(["filePath": path("First.json")])
        fill("filled")

        setSource(path("Second.json"))
        XCTAssertNotNil(model(Self.otherTextID))
        XCTAssertNil(model(Self.textID), "the first content went")
        XCTAssertEqual(loads, 2)

        setSource(path("First.json"))
        XCTAssertNotNil(model(Self.textID))
        XCTAssertNotEqual(text(), "filled", "a source set again loads new content")
        XCTAssertEqual(loads, 3)
    }

    /// Nothing shows in between, so the source that comes back is a new load, which the app hears of.
    func testASourceThatComesBackAfterNoneLoadsAgainAndFires() throws {
        for nothing in ["", path("Missing.json"), "NoSuchResource"] {
            loads = 0
            windowUUID = UUID().uuidString
            try show(["filePath": path("First.json")])
            XCTAssertEqual(loads, 1)
            fill("filled")

            setSource(nothing)
            setSource(path("First.json"))

            XCTAssertNotEqual(text(), "filled", "after '\(nothing)'")
            XCTAssertEqual(loads, 2, "after '\(nothing)'")
            window?.orderOut(nil)
        }
    }

    func testLoadingTheWindowAgainFiresAgain() throws {
        try show(["filePath": path("First.json")])
        fill("filled")
        window?.orderOut(nil)

        try show(["filePath": path("First.json")])

        XCTAssertNotEqual(text(), "filled")
        XCTAssertEqual(loads, 2, "the app fills the window's new content from it")
    }

    func testAWindowRemovedAndMadeAgainFiresAgain() throws {
        try show(["filePath": path("First.json")])
        window?.orderOut(nil)
        window = nil
        ActionUIModel.shared.removeWindow(windowUUID)

        try show(["filePath": path("First.json")])

        XCTAssertEqual(loads, 2)
    }

    /// Content removed from the outside of the LoadableView (its root) is no longer there to show again.
    func testContentWhoseRootIsGoneIsLoadedAgain() throws {
        try show(["filePath": path("First.json")])
        ActionUIModel.shared.windowModels[windowUUID]?.viewModels[Self.textID + 1] = nil

        setProperty("padding", 5.0)

        XCTAssertNotNil(model(Self.textID + 1))
        XCTAssertEqual(logger.loads.count, 2)
    }

    /// What was loaded as trusted is not shown again once the trust policy says otherwise.
    func testContentIsLoadedAgainWhenItsTrustChanges() throws {
        struct Wary: ActionUITrustPolicy {
            func trust(for source: JSONContentOrigin.Source, inside parent: JSONContentOrigin?,
                       byDefault: JSONContentOrigin.Trust) -> JSONContentOrigin.Trust { .lessTrusted }
        }
        try show(["filePath": path("First.json")])
        XCTAssertEqual(ActionUIModel.shared.origin(windowUUID: windowUUID, viewID: Self.textID)?.trust, .trusted)
        let saved = ActionUIModel.shared.trustPolicy
        defer { ActionUIModel.shared.trustPolicy = saved }
        ActionUIModel.shared.trustPolicy = Wary()

        setProperty("padding", 5.0)

        XCTAssertEqual(ActionUIModel.shared.origin(windowUUID: windowUUID, viewID: Self.textID)?.trust, .lessTrusted)
    }

    // MARK: Remote addresses

    /// Answers https://loadable.invalid/<text id>/<seconds> after that many seconds.
    private final class StubServer: URLProtocol, @unchecked Sendable {
        nonisolated(unsafe) private static var counts: [String: Int] = [:]
        private static let lock = NSLock()
        static func reset() { lock.withLock { counts = [:] } }
        static func requests(_ path: String) -> Int { lock.withLock { counts[path] ?? 0 } }

        override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "loadable.invalid" }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            let url = request.url!
            Self.lock.withLock { Self.counts[url.path, default: 0] += 1 }
            let parts = url.path.split(separator: "/")
            if parts.first == "redirect" {
                // https://loadable.invalid/redirect/<rest> redirects to https://loadable.invalid/<rest>.
                let target = URL(string: "https://loadable.invalid/" + parts.dropFirst().joined(separator: "/"))!
                let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1",
                                               headerFields: ["Location": target.absoluteString])!
                client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
                return
            }
            let id = Int(parts[0])!
            Thread.sleep(forTimeInterval: Double(parts[1])!)
            let body = Data(#"{"type":"VStack","id":\#(id + 1),"children":[{"type":"Text","id":\#(id),"properties":{"text":"remote"}}]}"#.utf8)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                                cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    private let first = "https://loadable.invalid/800/0"
    private let second = "https://loadable.invalid/900/0"

    func testARemoteSourceIsFetchedOnceForAllItsRedraws() throws {
        try show(["url": first])
        wait { self.loads == 1 }
        fill("filled")

        setProperty("padding", 5.0)
        setProperty("collapsed", true)
        setProperty("collapsed", false)
        spin(0.5)

        XCTAssertEqual(StubServer.requests("/800/0"), 1)
        XCTAssertEqual(text(), "filled")
        XCTAssertEqual(loads, 1)
    }

    func testAnotherRemoteSourceReplacesTheFirst() throws {
        try show(["url": first])
        wait { self.loads == 1 }

        setSource(second)
        wait { self.loads == 2 }

        XCTAssertEqual(StubServer.requests("/900/0"), 1)
        XCTAssertNotNil(model(Self.otherTextID))
        XCTAssertNil(model(Self.textID))
        XCTAssertEqual(loads, 2)
    }

    /// Content an address redirected to is not shown again once the trust policy refuses that target.
    func testARedirectsTargetIsAskedOfTheTrustPolicyAgain() throws {
        struct NoTarget: ActionUITrustPolicy {
            func allows(_ capability: ActionUICapability, for origin: JSONContentOrigin) -> Bool {
                if case .load(.remote(let url)) = capability, url.path.hasPrefix("/800/") { return false }
                return DefaultTrustPolicy.allowsByDefault(capability, for: origin)
            }
        }
        try show(["url": "https://loadable.invalid/redirect/800/0"])
        wait { self.loads == 1 }
        XCTAssertEqual(StubServer.requests("/800/0"), 1, "redirected")
        let saved = ActionUIModel.shared.trustPolicy
        defer { ActionUIModel.shared.trustPolicy = saved }
        ActionUIModel.shared.trustPolicy = NoTarget()
        logger.errors = []

        setProperty("padding", 5.0)
        wait { !self.logger.errors.isEmpty }

        XCTAssertEqual(StubServer.requests("/redirect/800/0"), 2, "fetched again")
        XCTAssertTrue(logger.errors.contains { $0.contains("redirected") }, "\(logger.errors)")
    }

    /// An answer that comes after a newer source was set is not loaded over the newer content.
    func testALateAnswerDoesNotReplaceANewerSource() throws {
        try show(["url": "https://loadable.invalid/800/1.5"])
        wait { StubServer.requests("/800/1.5") == 1 }

        setSource(path("Second.json"))
        XCTAssertNotNil(model(Self.otherTextID))
        spin(2)

        XCTAssertNotNil(model(Self.otherTextID), "the newer content stays")
        XCTAssertNil(model(Self.textID))
        XCTAssertEqual(loads, 1)
    }
}
#endif
