// Core/ActionUIContentLoaderTests.swift
/*
 Tests for ActionUIContentLoader: where a LoadableView's text points (with a stub bundle), the
 format of a file or URL, loading a description as content or as a sub-view (from data, and from a
 stub fetch), viewDidLoad once per source, and the origin each loaded element is given (trusted
 for the host and the app's resources, less trusted for remote JSON, files elsewhere and all
 they load).
*/

import XCTest
@testable import ActionUI

/// A policy that trusts every local file, lowers the app's resources, and refuses links to less-
/// trusted content, recording what it was asked.
private final class TestPolicy: ActionUITrustPolicy, @unchecked Sendable {
    var asked: [(source: JSONContentOrigin.Source, parent: JSONContentOrigin?, byDefault: JSONContentOrigin.Trust)] = []
    var capabilities: [(ActionUICapability, JSONContentOrigin)] = []

    func trust(for source: JSONContentOrigin.Source, inside parent: JSONContentOrigin?, byDefault: JSONContentOrigin.Trust) -> JSONContentOrigin.Trust {
        asked.append((source, parent, byDefault))
        switch source {
        case .file: return .trusted
        case .resource: return .lessTrusted
        default: return byDefault
        }
    }

    func allows(_ capability: ActionUICapability, for origin: JSONContentOrigin) -> Bool {
        capabilities.append((capability, origin))
        if case .openLink = capability { return origin.trust == .trusted }
        return true
    }
}

// Records messages without failing the test, for a load that logs an id conflict on purpose.
private final class RecordingLogger: ActionUILogger, @unchecked Sendable {
    private(set) var errors: [String] = []
    func log(_ message: String, _ level: LoggerLevel) {
        if level == .error { errors.append(message) }
    }
}

@MainActor
final class ActionUIContentLoaderTests: XCTestCase {
    private var windowUUID: String!
    private var logger: XCTestLogger!

    override func setUp() async throws {
        // No super.setUp(): XCTestCase's does nothing, and on Linux calling it from the main actor
        // sends the non-Sendable test case across actors, which Swift 6 refuses.
        logger = XCTestLogger(maxLevel: .verbose)
        ActionUIModel.shared.logger = logger
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
        windowUUID = UUID().uuidString
    }

    override func tearDown() async throws {
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
        windowUUID = nil
        logger = nil
    }

    /// A bundle holding "panel.json", "settings.plist" and "both.json" and "both.plist".
    private func bundleURL(_ name: String, _ ext: String) -> URL? {
        let files = ["panel.json", "settings.plist", "both.json", "both.plist"]
        let file = "\(name).\(ext)"
        return files.contains(file) ? URL(fileURLWithPath: "/bundle/" + file) : nil
    }

    private func source(_ value: String) -> Result<ActionUIContentLoader.Source, ActionUIContentLoader.SourceError> {
        ActionUIContentLoader.source(for: value, bundleURL: bundleURL, logger: logger)
    }

    func testOnlyARegularFileIsRead() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("regular-file-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.json")
        try Data("{}".utf8).write(to: file)
        let link = folder.appendingPathComponent("link.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        let deviceLink = folder.appendingPathComponent("zero.json")
        try FileManager.default.createSymbolicLink(at: deviceLink, withDestinationURL: URL(fileURLWithPath: "/dev/zero"))

        XCTAssertEqual(try ActionUIContentLoader.readRegularFile(file), Data("{}".utf8))
        XCTAssertEqual(try ActionUIContentLoader.readRegularFile(link), Data("{}".utf8), "a link to a regular file is read")
        // Devices are /dev's on Unix; Windows has no /dev (there the paths do not exist, and reading them
        // fails as a missing file), so it checks the folder and the link.
#if os(Windows)
        let refused = [folder.path, deviceLink.path]
#else
        let refused = ["/dev/zero", "/dev/null", folder.path, deviceLink.path]
#endif
        for path in refused {
            XCTAssertThrowsError(try ActionUIContentLoader.readRegularFile(URL(fileURLWithPath: path)), path) { error in
                XCTAssertTrue(error is ActionUIContentLoader.NotARegularFile, "\(path): \(error)")
            }
        }
        // A missing file keeps the system's own error (LoadableView shows "no such file").
        XCTAssertThrowsError(try ActionUIContentLoader.readRegularFile(folder.appendingPathComponent("missing.json"))) { error in
            XCTAssertFalse(error is ActionUIContentLoader.NotARegularFile, "\(error)")
            XCTAssertEqual((error as? CocoaError)?.code, .fileReadNoSuchFile, "\(error)")
        }
    }

    func testRegularFilePathFollowsLinksAndRefusesEverythingElse() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("regular-path-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.png")
        try Data([0]).write(to: file)
        let link = folder.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)

        XCTAssertEqual(ActionUIContentLoader.regularFilePath(file), file.resolvingSymlinksInPath().path)
        XCTAssertEqual(ActionUIContentLoader.regularFilePath(link), file.resolvingSymlinksInPath().path,
                       "a link gives the path of the file it names")
        for path in ["/dev/zero", "/dev/null", folder.path, folder.appendingPathComponent("missing.png").path] {
            XCTAssertNil(ActionUIContentLoader.regularFilePath(URL(fileURLWithPath: path)), path)
        }
    }

    func testTheNestingRuleRefusesARepeatAndADeepChain() {
        XCTAssertNil(ActionUIContentLoader.nestingRefusal("b", inside: ["a"]))
        XCTAssertEqual(ActionUIContentLoader.nestingRefusal("a", inside: ["a", "b"]), "it includes itself")
        let deep = (0..<16).map { "doc\($0)" }
        XCTAssertEqual(ActionUIContentLoader.nestingRefusal("next", inside: deep), "LoadableViews are nested more than 16 deep")
        XCTAssertNil(ActionUIContentLoader.nestingRefusal("next", inside: Array(deep.dropLast())))
    }

    func testANestingKeyNamesAFileByItsResolvedPath() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("nesting-key-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.json")
        try Data("{}".utf8).write(to: file)
        let link = folder.appendingPathComponent("link.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
        let dotted = URL(fileURLWithPath: folder.path + "/./sub/../a.json")
        let key = ActionUIContentLoader.nestingKey(for: .file(file))
        XCTAssertEqual(ActionUIContentLoader.nestingKey(for: .file(link)), key)
        XCTAssertEqual(ActionUIContentLoader.nestingKey(for: .file(dotted)), key)
        let remote = URL(string: "https://example.com/a.json?x=1")!
        XCTAssertEqual(ActionUIContentLoader.nestingKey(for: .remote(remote)), remote.absoluteString)
    }

    func testRemoteURLs() {
        XCTAssertEqual(source("https://example.com/a.json"), .success(.remote(URL(string: "https://example.com/a.json")!)))
        XCTAssertEqual(source("HTTP://example.com/a"), .success(.remote(URL(string: "HTTP://example.com/a")!)))
        XCTAssertEqual(source("http://exa mple.com"), .failure(.init(message: "Invalid URL: http://exa mple.com")))
    }

    func testFileURLsAndPaths() {
        XCTAssertEqual(source("file:///tmp/a.json"), .success(.file(URL(string: "file:///tmp/a.json")!)))
        XCTAssertEqual(source("file://"), .failure(.init(message: "Invalid file URL: file://")))
        XCTAssertEqual(source("/tmp/a.json"), .success(.file(URL(fileURLWithPath: "/tmp/a.json"))))
        XCTAssertEqual(source("dir/a.plist"), .success(.file(URL(fileURLWithPath: "dir/a.plist"))))
    }

    func testBundledResources() {
        XCTAssertEqual(source("panel"), .success(.file(URL(fileURLWithPath: "/bundle/panel.json"))))
        XCTAssertEqual(source("panel.json"), .success(.file(URL(fileURLWithPath: "/bundle/panel.json"))))
        XCTAssertEqual(source("settings"), .success(.file(URL(fileURLWithPath: "/bundle/settings.plist"))), "json, then plist")
        XCTAssertEqual(source("settings.json"), .success(.file(URL(fileURLWithPath: "/bundle/settings.plist"))))
        XCTAssertEqual(source("panel.plist"), .success(.file(URL(fileURLWithPath: "/bundle/panel.json"))), "plist, then json")
        XCTAssertEqual(source("both"), .success(.file(URL(fileURLWithPath: "/bundle/both.json"))))
        XCTAssertEqual(source("both.plist"), .success(.file(URL(fileURLWithPath: "/bundle/both.plist"))))
        XCTAssertEqual(source("panel.JSON"), .failure(.init(message: "Bundle resource 'panel.JSON' not found")),
                       "an extension not in lower case stays in the name (panel.JSON.json), as before")
        XCTAssertEqual(source("missing"), .failure(.init(message: "Bundle resource 'missing' not found")))
    }

    func testFormat() {
        XCTAssertEqual(ActionUIContentLoader.format(of: URL(fileURLWithPath: "/a/b.plist")), "plist")
        XCTAssertEqual(ActionUIContentLoader.format(of: URL(string: "https://x/b.PLIST")!), "plist")
        XCTAssertEqual(ActionUIContentLoader.format(of: URL(fileURLWithPath: "/a/b.json")), "json")
        XCTAssertEqual(ActionUIContentLoader.format(of: URL(fileURLWithPath: "/a/b")), "json")
    }

    private let root = Data(#"{ "id": 1, "type": "VStack", "children": [ { "id": 100, "type": "LoadableView", "properties": {} } ] }"#.utf8)
    private let panel = Data(#"{ "id": 200, "type": "Text", "properties": { "text": "Panel" } }"#.utf8)

    func testLoadAsContentAndAsSubView() throws {
        let content = try ActionUIContentLoader.load(data: root, format: "json", windowUUID: windowUUID, isContentView: true, parentID: 0, source: nil)
        XCTAssertEqual(content.id, 1)
        let sub = try ActionUIContentLoader.load(data: panel, format: "json", windowUUID: windowUUID, isContentView: false, parentID: 100, source: nil)
        XCTAssertEqual(sub.id, 200)
        XCTAssertNotNil(ActionUIModel.shared.windowModels[windowUUID]?.viewModels[200])
        XCTAssertNotNil(ActionUIModel.shared.windowModels[windowUUID]?.viewModels[1], "a sub-view keeps the content")
    }

    func testLoadRemoteFetchesAndLoads() async throws {
        let url = URL(string: "https://example.com/root.json")!
        var fetched: [URL] = []
        let data = root
        let element = try await ActionUIContentLoader.loadRemote(
            url: url, windowUUID: windowUUID, isContentView: true, parentID: 0, logger: logger
        ) { url in
            fetched.append(url)
            return (data, url)
        }
        XCTAssertEqual(fetched, [url])
        XCTAssertEqual(element.id, 1)
    }

    func testLoadRemotePassesTheFetchErrorOn() async {
        struct Offline: Error {}
        do {
            _ = try await ActionUIContentLoader.loadRemote(
                url: URL(string: "https://example.com/a.json")!, windowUUID: windowUUID, isContentView: true, parentID: 0, logger: logger
            ) { _ in throw Offline() }
            XCTFail("expected the fetch error")
        } catch {
            XCTAssertTrue(error is Offline)
        }
    }

    // MARK: Origin

    /// A new folder with a "resources" folder (holding "inside.json"), an "outside.json" beside it,
    /// a link in the resources to the outside file, and a sibling folder named "resources2".
    private func originFolders() throws -> (root: URL, resources: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("actionui-origin-\(UUID().uuidString)")
        let resources = root.appendingPathComponent("resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("resources2"), withIntermediateDirectories: true)
        try panel.write(to: resources.appendingPathComponent("inside.json"))
        try panel.write(to: root.appendingPathComponent("outside.json"))
        try panel.write(to: root.appendingPathComponent("resources2/sibling.json"))
        try FileManager.default.createSymbolicLink(at: resources.appendingPathComponent("link.json"),
                                                   withDestinationURL: root.appendingPathComponent("outside.json"))
        return (root, resources)
    }

    func testAFileIsInsideAFolderOnlyBelowIt() throws {
        let (root, resources) = try originFolders()
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertTrue(ActionUIResourceFolder.isFile(resources.appendingPathComponent("inside.json"), inside: resources.path))
        XCTAssertTrue(ActionUIResourceFolder.isFile(resources.appendingPathComponent("inside.json"), inside: resources.path + "/"))
        XCTAssertFalse(ActionUIResourceFolder.isFile(root.appendingPathComponent("outside.json"), inside: resources.path))
        XCTAssertFalse(ActionUIResourceFolder.isFile(root.appendingPathComponent("resources2/sibling.json"), inside: resources.path),
                       "a sibling whose name starts with the folder's")
        XCTAssertFalse(ActionUIResourceFolder.isFile(resources.appendingPathComponent("link.json"), inside: resources.path),
                       "a link in the folder to a file outside it")
        XCTAssertFalse(ActionUIResourceFolder.isFile(resources.appendingPathComponent("../outside.json"), inside: resources.path))
        XCTAssertFalse(ActionUIResourceFolder.isFile(resources.appendingPathComponent("inside.json"), inside: "/"), "the root holds nothing")
        XCTAssertFalse(ActionUIResourceFolder.isFile(resources.appendingPathComponent("inside.json"), inside: ""))
    }

    func testTheOriginOfASource() throws {
        let (root, resources) = try originFolders()
        defer { try? FileManager.default.removeItem(at: root) }
        let folders = [resources.path]
        func origin(_ source: ActionUIContentLoader.Source, inside parent: JSONContentOrigin? = nil) -> JSONContentOrigin {
            ActionUIContentLoader.origin(for: source, inside: parent, parentID: 7, resourceFolders: folders)
        }
        let remoteURL = URL(string: "https://example.com/a.json")!
        let remote = origin(.remote(remoteURL))
        XCTAssertEqual(remote, JSONContentOrigin(source: .remote(remoteURL), trust: .lessTrusted, parentID: 7))
        let inside = origin(.file(resources.appendingPathComponent("inside.json")))
        XCTAssertEqual(inside.trust, .trusted)
        guard case .resource(let path) = inside.source else { return XCTFail("\(inside)") }
        XCTAssertTrue(path.hasSuffix("/resources/inside.json"), path)
        let outside = origin(.file(root.appendingPathComponent("outside.json")))
        XCTAssertEqual(outside.trust, .lessTrusted)
        guard case .file = outside.source else { return XCTFail("\(outside)") }
        XCTAssertEqual(origin(.file(resources.appendingPathComponent("link.json"))).trust, .lessTrusted, "a link out of the resources")
        XCTAssertEqual(origin(.file(resources.appendingPathComponent("inside.json")), inside: remote).trust, .lessTrusted,
                       "a bundled file that remote JSON names stays less trusted")
        XCTAssertEqual(origin(.file(resources.appendingPathComponent("inside.json")), inside: .host).trust, .trusted)
        XCTAssertEqual(ActionUIContentLoader.origin(for: .file(resources.appendingPathComponent("inside.json")), inside: nil,
                                                     parentID: 7, resourceFolders: []).trust,
                       .lessTrusted, "no resource folders: no file is the app's")
    }

    #if canImport(Darwin)
    // On Apple the hooks' default already holds the app bundle's resources, so a screen an app loads from
    // its bundle before anything starts the registry (ActionUISwift.loadView(from:) in its first view) is
    // the app's own, trusted: the registry installs no resource folders there.
    func testABundledScreenIsTrustedWithoutTheRegistry() throws {
        let bundle = try XCTUnwrap(Bundle.main.resourcePath)
        XCTAssertTrue(ActionUIRendererHooks.defaultResourceFolders().contains(bundle))
        let screen = URL(fileURLWithPath: bundle).appendingPathComponent("Screen.json")
        let origin = ActionUIContentLoader.origin(for: .file(screen), inside: nil, parentID: nil,
                                                   resourceFolders: ActionUIRendererHooks.defaultResourceFolders())
        XCTAssertEqual(origin.trust, .trusted)
        guard case .resource = origin.source else { return XCTFail("\(origin)") }
        // The SwiftUI registry installs no folders of its own: a hook set before it starts survives its start.
        let saved = ActionUIRendererHooks.resourceFolders
        defer { ActionUIRendererHooks.resourceFolders = saved }
        ActionUIRendererHooks.resourceFolders = { ["/sentinel"] }
        ActionUIRegistry.shared.resetForTesting()
        XCTAssertEqual(ActionUIRendererHooks.appResourceFolders(), ["/sentinel"])
    }
    #endif

    func testEachLoadedElementKeepsItsOrigin() throws {
        let (root, resources) = try originFolders()
        defer { try? FileManager.default.removeItem(at: root) }
        let savedFolders = ActionUIRendererHooks.resourceFolders
        defer { ActionUIRendererHooks.resourceFolders = savedFolders }
        ActionUIRendererHooks.resourceFolders = { [resources.path] }
        // The window takes the logger it is made with: the conflicts below are logged as errors.
        let recording = RecordingLogger()
        ActionUIModel.shared.logger = recording

        // The window's root, from a file in the resources: trusted, no parent.
        _ = try ActionUIContentLoader.load(data: self.root, format: "json", windowUUID: windowUUID, isContentView: true, parentID: 0,
                                            source: .file(resources.appendingPathComponent("inside.json")))
        let rootOrigin = try XCTUnwrap(ActionUIModel.shared.origin(windowUUID: windowUUID, viewID: 1))
        XCTAssertEqual(rootOrigin.trust, .trusted)
        XCTAssertNil(rootOrigin.parentID)
        XCTAssertTrue(ActionUIModel.shared.origin(windowUUID: windowUUID, viewID: 100) === rootOrigin, "one object for the whole load")

        // Remote JSON in the LoadableView 100, with a LoadableView 300 of its own.
        let remote = Data(#"{ "id": 200, "type": "VStack", "children": [ { "id": 300, "type": "LoadableView", "properties": {} } ] }"#.utf8)
        let remoteURL = URL(string: "https://example.com/panel.json")!
        _ = try ActionUIContentLoader.load(data: remote, format: "json", windowUUID: windowUUID, isContentView: false, parentID: 100,
                                            source: .remote(remoteURL))
        XCTAssertEqual(ActionUIModel.shared.origin(windowUUID: windowUUID, viewID: 200),
                       JSONContentOrigin(source: .remote(remoteURL), trust: .lessTrusted, parentID: 100))
        XCTAssertEqual(ActionUIModel.shared.origin(windowUUID: windowUUID, viewID: 300)?.trust, .lessTrusted)
        XCTAssertTrue(recording.errors.isEmpty, "\(recording.errors)")

        // Less-trusted JSON that reuses a trusted element's id (1, the root's) is refused
        // whole: its element would be drawn with the root's view model and read as trusted.
        let colliding = Data(#"{ "id": 350, "type": "VStack", "children": [ { "id": 1, "type": "LoadableView", "properties": {} } ] }"#.utf8)
        XCTAssertThrowsError(try ActionUIContentLoader.load(data: colliding, format: "json", windowUUID: windowUUID, isContentView: false,
                                                             parentID: 300, source: .remote(remoteURL))) { error in
            XCTAssertEqual("\(error)", "id conflict: 1 already in the window")
        }
        XCTAssertTrue(ActionUIModel.shared.origin(windowUUID: windowUUID, viewID: 1) === rootOrigin, "the root's element is untouched")
        XCTAssertNil(ActionUIModel.shared.origin(windowUUID: windowUUID, viewID: 350), "nothing of it is loaded")
        XCTAssertEqual(recording.errors, ["Not loading a less-trusted sub-view for parent 300: id 1 is already in the window"])

        // A bundled file the remote JSON names: less trusted, as the content around it.
        let inner = Data(#"{ "id": 400, "type": "Text", "properties": { "text": "Inner" } }"#.utf8)
        _ = try ActionUIContentLoader.load(data: inner, format: "json", windowUUID: windowUUID, isContentView: false, parentID: 300,
                                            source: .file(resources.appendingPathComponent("inside.json")))
        let nested = try XCTUnwrap(ActionUIModel.shared.origin(windowUUID: windowUUID, viewID: 400))
        XCTAssertEqual(nested.trust, .lessTrusted)
        XCTAssertEqual(nested.parentID, 300)
        guard case .resource = nested.source else { return XCTFail("\(nested)") }

        // Data the host holds, loaded in place of the remote JSON: the host's, and the remote
        // JSON's elements (and what they loaded) are gone with their origins.
        let hostPanel = Data(#"{ "id": 500, "type": "Text", "properties": {} }"#.utf8)
        _ = try ActionUIContentLoader.load(data: hostPanel, format: "json", windowUUID: windowUUID, isContentView: false, parentID: 100, source: nil)
        XCTAssertTrue(ActionUIModel.shared.origin(windowUUID: windowUUID, viewID: 500) === JSONContentOrigin.host)
        XCTAssertNil(ActionUIModel.shared.origin(windowUUID: windowUUID, viewID: 200))
        XCTAssertNil(ActionUIModel.shared.origin(windowUUID: windowUUID, viewID: 400))
        XCTAssertTrue(ActionUIModel.shared.origin(windowUUID: windowUUID, viewID: 1) === rootOrigin)
        XCTAssertNil(ActionUIModel.shared.origin(windowUUID: "no-such-window", viewID: 1))

        // A conflict in trusted JSON is skipped, as before: the rest loads, the id keeps its own.
        let trustedColliding = Data(#"{ "id": 600, "type": "VStack", "children": [ { "id": 1, "type": "Text", "properties": {} } ] }"#.utf8)
        _ = try ActionUIContentLoader.load(data: trustedColliding, format: "json", windowUUID: windowUUID, isContentView: false, parentID: 100,
                                            source: .file(resources.appendingPathComponent("inside.json")))
        XCTAssertEqual(ActionUIModel.shared.origin(windowUUID: windowUUID, viewID: 600)?.trust, .trusted)
        XCTAssertTrue(ActionUIModel.shared.origin(windowUUID: windowUUID, viewID: 1) === rootOrigin, "a conflicting id keeps its own origin")
        XCTAssertEqual(recording.errors.last, "ID conflict for sub-view 1; skipping merge")
    }

    func testALoadableViewWithNoViewModelLoadsLessTrustedContent() throws {
        let (root, resources) = try originFolders()
        defer { try? FileManager.default.removeItem(at: root) }
        let savedFolders = ActionUIRendererHooks.resourceFolders
        defer { ActionUIRendererHooks.resourceFolders = savedFolders }
        ActionUIRendererHooks.resourceFolders = { [resources.path] }
        // A remote window root whose LoadableView 600 is in a template: a blueprint, with no view
        // model, as a template row's LoadableView loads into.
        let remote = Data(#"{ "id": 1, "type": "VStack", "template": { "id": 600, "type": "LoadableView", "properties": {} } }"#.utf8)
        _ = try ActionUIContentLoader.load(data: remote, format: "json", windowUUID: windowUUID, isContentView: true, parentID: 0,
                                            source: .remote(URL(string: "https://example.com/list.json")!))
        XCTAssertNil(ActionUIModel.shared.windowModels[windowUUID]?.viewModels[600])
        _ = try ActionUIContentLoader.load(data: panel, format: "json", windowUUID: windowUUID, isContentView: false, parentID: 600,
                                            source: .file(resources.appendingPathComponent("inside.json")))
        let origin = try XCTUnwrap(ActionUIModel.shared.origin(windowUUID: windowUUID, viewID: 200))
        XCTAssertEqual(origin.trust, .lessTrusted, "a parent with no known trust is not the host's")
        XCTAssertEqual(origin.parentID, 600)
        guard case .resource = origin.source else { return XCTFail("\(origin)") }
    }

    func testTheHostsTrustPolicyHasTheLastWord() throws {
        let (root, resources) = try originFolders()
        defer { try? FileManager.default.removeItem(at: root) }
        let savedFolders = ActionUIRendererHooks.resourceFolders
        defer { ActionUIRendererHooks.resourceFolders = savedFolders }
        ActionUIRendererHooks.resourceFolders = { [resources.path] }
        let policy = TestPolicy()
        ActionUIModel.shared.trustPolicy = policy

        // A file outside the resources, as the window's root: the policy raises it.
        _ = try ActionUIContentLoader.load(data: self.root, format: "json", windowUUID: windowUUID, isContentView: true, parentID: 0,
                                            source: .file(root.appendingPathComponent("outside.json")))
        XCTAssertEqual(ActionUIModel.shared.origin(windowUUID: windowUUID, viewID: 1)?.trust, .trusted)
        XCTAssertEqual(policy.asked.count, 1)
        XCTAssertNil(policy.asked[0].parent, "a window's root has no parent")
        XCTAssertEqual(policy.asked[0].byDefault, .lessTrusted, "what ActionUI would decide")

        // A resource file in the LoadableView 100: the policy lowers it, and is told the parent.
        _ = try ActionUIContentLoader.load(data: panel, format: "json", windowUUID: windowUUID, isContentView: false, parentID: 100,
                                            source: .file(resources.appendingPathComponent("inside.json")))
        XCTAssertEqual(ActionUIModel.shared.origin(windowUUID: windowUUID, viewID: 200)?.trust, .lessTrusted)
        XCTAssertEqual(policy.asked.last?.parent?.trust, .trusted)
        XCTAssertEqual(policy.asked.last?.byDefault, .trusted)

        // allows: the element's origin goes to the policy; an element with no view model (a
        // template row's, or none) is less trusted.
        XCTAssertFalse(ActionUIModel.shared.allows(.openLink(URL(string: "https://example.com")!), windowUUID: windowUUID, viewID: 200))
        XCTAssertTrue(ActionUIModel.shared.allows(.openLink(URL(string: "https://example.com")!), windowUUID: windowUUID, viewID: 1))
        XCTAssertFalse(ActionUIModel.shared.allows(.openLink(URL(string: "https://example.com")!), windowUUID: windowUUID, viewID: 999))
        XCTAssertEqual(policy.capabilities.last?.1.trust, .lessTrusted)

        // A LoadableView with no view model (a template row's, id 999): a less-trusted parent, not
        // none (which means a window's root), and less trusted by default, so a policy that keeps
        // the default, or that trusts "no parent and my file", stays safe.
        _ = try ActionUIContentLoader.load(data: Data(#"{ "id": 700, "type": "Text", "properties": {} }"#.utf8), format: "json",
                                            windowUUID: windowUUID, isContentView: false, parentID: 999,
                                            source: .remote(URL(string: "https://example.com/row.json")!))
        XCTAssertEqual(policy.asked.last?.parent?.trust, .lessTrusted)
        XCTAssertEqual(policy.asked.last?.byDefault, .lessTrusted)
    }

    func testALoadableViewInATemplateRowIsJudgedByItsRowAndMayNotBorrowAnID() async throws {
        let (folders, resources) = try originFolders()
        defer { try? FileManager.default.removeItem(at: folders) }
        let savedFolders = ActionUIRendererHooks.resourceFolders
        defer { ActionUIRendererHooks.resourceFolders = savedFolders }
        ActionUIRendererHooks.resourceFolders = { [resources.path] }
        _ = try ActionUIContentLoader.load(data: root, format: "json", windowUUID: windowUUID, isContentView: true, parentID: 0, source: nil)
        _ = try ActionUIContentLoader.load(data: panel, format: "json", windowUUID: windowUUID, isContentView: false, parentID: 100,
                                            source: .remote(URL(string: "https://example.com/panel.json")!))
        // A template row's LoadableView in the remote panel (container 200): the remote content's trust.
        let row = ViewModel()
        row.templateContext = TemplateContext(parentID: 200, rowIndex: 0, row: [])
        let around = try XCTUnwrap(ActionUIContentLoader.templateSurroundings(windowUUID: windowUUID, model: row))
        XCTAssertEqual(around.trust, .lessTrusted)
        XCTAssertNil(ActionUIContentLoader.templateSurroundings(windowUUID: windowUUID, model: ViewModel()), "not in a template row")
        let unknownRow = ViewModel()
        unknownRow.templateContext = TemplateContext(parentID: 4242, rowIndex: 0, row: [])
        XCTAssertEqual(ActionUIContentLoader.templateSurroundings(windowUUID: windowUUID, model: unknownRow)?.trust, .lessTrusted,
                       "a container the window does not have")
        // Its content is classified inside that, whatever id it carries: a bundled file stays less trusted.
        let inside = ActionUIContentLoader.Source.file(resources.appendingPathComponent("inside.json"))
        XCTAssertEqual(ActionUIContentLoader.resolvedOrigin(for: inside, windowUUID: windowUUID, isContentView: false, parentID: 100).trust,
                       .trusted, "the host's LoadableView 100 would make it trusted")
        let resourceOrigin = ActionUIContentLoader.resolvedOrigin(for: inside, windowUUID: windowUUID,
                                                                   isContentView: false, parentID: 100, around: around)
        XCTAssertEqual(resourceOrigin.trust, .lessTrusted, "not the host's LoadableView 100's trust")
        // The load capability is asked with that origin too, before the load and about a redirect's address.
        struct RefusesLessTrustedLoads: ActionUITrustPolicy {
            func allows(_ capability: ActionUICapability, for origin: JSONContentOrigin) -> Bool {
                if case .load = capability { return origin.trust == .trusted }
                return true
            }
        }
        ActionUIModel.shared.trustPolicy = RefusesLessTrustedLoads()
        let address = ActionUIContentLoader.Source.remote(URL(string: "https://example.com/row.json")!)
        XCTAssertNil(ActionUIContentLoader.loadRefusal(address, windowUUID: windowUUID, parentID: 100, logger: logger))
        XCTAssertNotNil(ActionUIContentLoader.loadRefusal(address, windowUUID: windowUUID, parentID: 100, around: around, logger: logger))
        let data = Data(#"{ "id": 700, "type": "Text", "properties": {} }"#.utf8)
        do {
            _ = try await ActionUIContentLoader.loadRemote(url: URL(string: "https://example.com/row.json")!, windowUUID: windowUUID,
                                                            isContentView: false, parentID: 100, around: around, logger: logger) { _ in
                (data, URL(string: "https://example.com/moved.json")!)
            }
            XCTFail("the redirect's address is refused inside the row's content")
        } catch {
            XCTAssertTrue("\(error)".contains("the trust policy refuses it"), "\(error)")
        }
        ActionUIModel.shared.trustPolicy = DefaultTrustPolicy()
        // It may not carry the id of an element the window has (100, the host's LoadableView), whose
        // content its own would replace; an id nothing has is fine, and outside a template row the rule
        // does not apply.
        XCTAssertEqual(ActionUIContentLoader.templateIDRefusal(windowUUID: windowUUID, viewID: 100, model: row, logger: logger),
                       "id 100 is another element's in the window")
        XCTAssertNil(ActionUIContentLoader.templateIDRefusal(windowUUID: windowUUID, viewID: 9999, model: row, logger: logger))
        let registered = try XCTUnwrap(ActionUIModel.shared.windowModels[windowUUID]?.viewModels[100])
        XCTAssertNil(ActionUIContentLoader.templateIDRefusal(windowUUID: windowUUID, viewID: 100, model: registered, logger: logger))
    }

    func testTheDefaultPolicyLetsALocalJSONFileReadWhatLiesBesideIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        let own = folder.appendingPathComponent("view")
        try FileManager.default.createDirectory(at: own.appendingPathComponent("images"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["view/a.png", "view/images/b.png", "secret.png", "viewer.png"] {
            try Data("x".utf8).write(to: folder.appendingPathComponent(name))
        }
        try FileManager.default.createSymbolicLink(at: own.appendingPathComponent("link.png"), withDestinationURL: folder.appendingPathComponent("secret.png"))
        let origin = ActionUIContentLoader.origin(for: .file(own.appendingPathComponent("view.json")), inside: nil, parentID: 1, resourceFolders: [])
        XCTAssertEqual(origin.trust, .lessTrusted)
        func reads(_ name: String, _ origin: JSONContentOrigin) -> Bool {
            DefaultTrustPolicy().allows(.readLocalFile(folder.path + "/" + name), for: origin)
        }
        XCTAssertTrue(reads("view/a.png", origin))
        for name in ["view/images/b.png", "secret.png", "viewer.png", "view/../secret.png", "view/link.png"] {
            XCTAssertFalse(reads(name, origin), name)
        }
        XCTAssertFalse(DefaultTrustPolicy().allows(.webViewScriptFile(own.path + "/a.js"), for: origin), "a script runs")
        XCTAssertFalse(DefaultTrustPolicy().allows(.load(.file(own.path + "/other.json")), for: origin))
        let atRoot = JSONContentOrigin(source: .file("/view.json"), trust: .lessTrusted, parentID: 1)
        XCTAssertFalse(reads("view/a.png", atRoot), "beside a file in the root would be every file")
        let remote = JSONContentOrigin(source: .remote(URL(string: "https://example.com/a.json")!), trust: .lessTrusted, parentID: 1)
        XCTAssertFalse(reads("view/a.png", remote))
    }

    func testRelativePathsStartFromTheFolderOfTheJSON() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let windowUUID = UUID().uuidString
        let json = Data("""
        {"type": "VStack", "id": 1, "children": [
          {"type": "Image", "id": 2, "properties": {"filePath": "photo.png"}},
          {"type": "Image", "id": 3, "properties": {"filePath": "/abs/photo.png", "resourceName": "photo.png"}},
          {"type": "Canvas", "id": 4, "properties": {"operations": [{"type": "image", "filePath": "../logo.png"}, {"type": "layer", "operations": [{"type": "image", "filePath": "in.png"}]}]}},
          {"type": "List", "id": 5, "template": {"type": "Image", "id": 6, "properties": {"filePath": "$1"}}},
          {"type": "LoadableView", "id": 7, "properties": {"name": "other"}},
          {"type": "LoadableView", "id": 8, "properties": {"url": "views/other.json"}},
          {"type": "WebView", "id": 9, "properties": {"baseURL": "docs/", "userScripts": [{"filePath": "a.js"}]}}]}
        """.utf8)
        func properties(_ element: ActionUIElement, _ id: Int) -> [String: Any]? {
            (element.subviews?["children"] as? [ActionUIElement])?.first { $0.id == id }?.properties
        }
        let source = ActionUIContentLoader.Source.file(folder.appendingPathComponent("view.json"))
        let element = try ActionUIContentLoader.load(data: json, format: "json", windowUUID: windowUUID, isContentView: true, parentID: 0, source: source)
        defer { ActionUIModel.shared.removeWindow(windowUUID) }
        XCTAssertEqual(properties(element, 2)?["filePath"] as? String, folder.path + "/photo.png")
        XCTAssertTrue(ActionUIModel.shared.readsLocalFile(folder.path + "/photo.png", windowUUID: windowUUID, viewID: 2), "beside its JSON")
        XCTAssertEqual(properties(element, 3)?["filePath"] as? String, "/abs/photo.png")
        XCTAssertEqual(properties(element, 3)?["resourceName"] as? String, "photo.png", "a bundled resource's name")
        XCTAssertEqual((properties(element, 4)?["operations"] as? [[String: Any]])?.first?["filePath"] as? String, folder.path + "/../logo.png")
        let layer = (properties(element, 4)?["operations"] as? [[String: Any]])?.last?["operations"] as? [[String: Any]]
        XCTAssertEqual(layer?.first?["filePath"] as? String, folder.path + "/in.png")
        let list = (element.subviews?["children"] as? [ActionUIElement])?.first { $0.id == 5 }
        XCTAssertEqual((list?.subviews?["template"] as? ActionUIElement)?.properties["filePath"] as? String, "$1", "the row fills it in")
        XCTAssertEqual(properties(element, 7)?["name"] as? String, "other")
        XCTAssertEqual(properties(element, 8)?["url"] as? String, folder.path + "/views/other.json")
        XCTAssertEqual(properties(element, 9)?["baseURL"] as? String, "docs/", "an address")
        XCTAssertEqual((properties(element, 9)?["userScripts"] as? [[String: Any]])?.first?["filePath"] as? String, folder.path + "/a.js")

        // The host's own text and a server's JSON have no folder.
        for source in [nil, ActionUIContentLoader.Source.remote(URL(string: "https://example.com/view.json")!)] {
            let element = try ActionUIContentLoader.load(data: json, format: "json", windowUUID: windowUUID, isContentView: true, parentID: 0, source: source)
            XCTAssertEqual(properties(element, 2)?["filePath"] as? String, "photo.png")
        }
        // The app's own WindowGroup is the host's content, read from a file.
        let group = try ActionUIModel.shared.loadDescription(from: json, format: "json", windowUUID: windowUUID, file: folder.appendingPathComponent("group.json"))
        XCTAssertEqual(properties(group, 2)?["filePath"] as? String, folder.path + "/photo.png")
    }

    func testWhichPathsAreRelative() {
        for path in ["/a.png", "\\\\server\\a.png", "C:\\a.png", "C:a.png", "file:///a.png", "https://example.com/a.png", "~/a.png", "$1", ""] {
            XCTAssertEqual(RelativeFilePaths.absolute(path, in: "/views"), path)
        }
        XCTAssertEqual(RelativeFilePaths.absolute("a.png", in: "/views"), "/views/a.png")
        XCTAssertEqual(RelativeFilePaths.absolute("./a:b.png", in: "/"), "/./a:b.png")
        let richText: [String: Any] = ["type": "RichText", "properties": ["baseURL": "docs/README.md"]]
        let resolved = RelativeFilePaths.resolved(richText, in: "/views") as? [String: Any]
        XCTAssertEqual((resolved?["properties"] as? [String: Any])?["baseURL"] as? String, "/views/docs/README.md")
    }

    func testTheDefaultPolicyLetsLessTrustedLinksOpenOnlyWebAndMail() {
        let lessTrusted = JSONContentOrigin(source: .remote(URL(string: "https://example.com/a.json")!), trust: .lessTrusted, parentID: 1)
        let capabilities: [ActionUICapability] = [
            .load(.remote(URL(string: "https://example.com/b.json")!)), .openLink(URL(string: "https://example.com")!),
            .webView(nil),
            .menuCommands, .action("a"),
        ]
        for capability in capabilities {
            XCTAssertTrue(DefaultTrustPolicy().allows(capability, for: lessTrusted), "\(capability)")
            XCTAssertTrue(DefaultTrustPolicy().allows(capability, for: .host), "\(capability)")
        }
        for address in ["file:///etc/hosts", "smb://server/share", "someapp://run", "javascript:alert(1)", "example.com"] {
            let url = try! XCTUnwrap(URL(string: address))
            XCTAssertFalse(DefaultTrustPolicy().allows(.openLink(url), for: lessTrusted), address)
            XCTAssertTrue(DefaultTrustPolicy().allows(.openLink(url), for: .host), "\(address): the host's content opens anything")
        }
        XCTAssertFalse(DefaultTrustPolicy().allows(.readLocalFile("/tmp/a.png"), for: lessTrusted), "a file outside the app's resources")
        XCTAssertFalse(DefaultTrustPolicy().allows(.webViewScriptFile("/tmp/a.js"), for: lessTrusted), "a script file outside them")
        XCTAssertTrue(DefaultTrustPolicy().allows(.webViewScriptFile("/tmp/a.js"), for: .host))
        XCTAssertFalse(DefaultTrustPolicy().allows(.windowTitle, for: lessTrusted))
        XCTAssertFalse(DefaultTrustPolicy().allows(.presentModal, for: lessTrusted))
        XCTAssertTrue(DefaultTrustPolicy().allows(.windowTitle, for: .host))
        XCTAssertTrue(DefaultTrustPolicy().allows(.presentModal, for: .host))
        XCTAssertTrue(DefaultTrustPolicy().allows(.readLocalFile("/tmp/a.png"), for: .host))
        XCTAssertFalse(DefaultTrustPolicy().allows(.webViewUserScripts, for: lessTrusted), "no user scripts")
        XCTAssertFalse(DefaultTrustPolicy().allows(.webViewPersistentData, for: lessTrusted), "a private data store")
        XCTAssertTrue(DefaultTrustPolicy().allows(.webViewUserScripts, for: .host))
        XCTAssertTrue(DefaultTrustPolicy().allows(.webViewPersistentData, for: .host))
        XCTAssertFalse(DefaultTrustPolicy().allows(.hostSurface("viewport"), for: lessTrusted), "no host surface")
        XCTAssertTrue(DefaultTrustPolicy().allows(.hostSurface("viewport"), for: .host))
        for address in ["https://example.com/v.mp4", "HTTP://example.com/v.mp4"] {
            XCTAssertTrue(DefaultTrustPolicy().allows(.playMedia(URL(string: address)!), for: lessTrusted), address)
        }
        for address in ["smb://server/share/v.mp4", "sftp://host/v.mp4", "trash:///v.mp4", "rtsp://host/v"] {
            XCTAssertFalse(DefaultTrustPolicy().allows(.playMedia(URL(string: address)!), for: lessTrusted), address)
            XCTAssertTrue(DefaultTrustPolicy().allows(.playMedia(URL(string: address)!), for: .host), "\(address): the host's content plays anything")
        }
        for address in ["HTTPS://example.com", "mailto:someone@example.com"] {
            XCTAssertTrue(DefaultTrustPolicy().allows(.openLink(URL(string: address)!), for: lessTrusted), address)
        }
        XCTAssertEqual(DefaultTrustPolicy().trust(for: .file("/tmp/a.json"), inside: nil, byDefault: .lessTrusted), .lessTrusted)
    }

    func testLessTrustedContentLoadsNoLocalFileOutsideTheAppsResources() {
        let lessTrusted = JSONContentOrigin(source: .remote(URL(string: "https://example.com/a.json")!), trust: .lessTrusted, parentID: 1)
        XCTAssertFalse(DefaultTrustPolicy().allows(.load(.file("/Users/someone/.config/panel.json")), for: lessTrusted))
        XCTAssertFalse(DefaultTrustPolicy().allows(.load(.file("/Volumes/share/panel.json")), for: lessTrusted), "a network share")
        XCTAssertTrue(DefaultTrustPolicy().allows(.load(.resource("/app/Resources/panel.json")), for: lessTrusted), "the app's own resource")
        XCTAssertTrue(DefaultTrustPolicy().allows(.load(.remote(URL(string: "https://example.com/b.json")!)), for: lessTrusted))
        XCTAssertTrue(DefaultTrustPolicy().allows(.load(.file("/Users/someone/panel.json")), for: .host), "the host's content loads any file")
    }

    func testAnAddressLessTrustedContentNamesIsFetchedPrivately() {
        let remote = JSONContentOrigin(source: .remote(URL(string: "https://example.com/a.json")!), trust: .lessTrusted, parentID: 1)
        func named(_ isContentView: Bool, _ parentID: Int, _ around: JSONContentOrigin?) -> Bool {
            ActionUIContentLoader.isNamedByLessTrustedContent(windowUUID: windowUUID, isContentView: isContentView, parentID: parentID, around: around)
        }
        XCTAssertFalse(named(true, 0, nil), "a window's root: the host named it")
        XCTAssertFalse(named(false, 0, nil), "the host's own loader")
        XCTAssertFalse(named(false, 5, .host), "inside trusted content")
        XCTAssertTrue(named(false, 5, remote), "inside less-trusted content")
        XCTAssertTrue(named(false, 77, nil), "a LoadableView of unknown surroundings")
    }

    #if canImport(SwiftUI)
    /// The private session's delegate declines the server's sign-in challenges and leaves the server
    /// certificate check and a proxy's sign-in to the system.
    func testThePrivateSessionDeclinesTheServersSignIn() {
        let session = RemoteJSONFetch.privateSession
        XCTAssertNil(session.configuration.httpCookieStorage)
        XCTAssertFalse(session.configuration.httpShouldSetCookies)
        XCTAssertNil(session.configuration.urlCredentialStorage)
        XCTAssertTrue(session.delegate is RemoteJSONFetch.NoSignIn)
        for selector in ["URLSession:didReceiveChallenge:completionHandler:", "URLSession:task:didReceiveChallenge:completionHandler:"] {
            XCTAssertTrue(session.delegate?.responds(to: NSSelectorFromString(selector)) == true, selector)
        }
        final class NoSender: NSObject, URLAuthenticationChallengeSender {
            func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
            func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
            func cancel(_ challenge: URLAuthenticationChallenge) {}
        }
        func answer(_ method: String, proxy: Bool = false) -> URLSession.AuthChallengeDisposition {
            let space = proxy
                ? URLProtectionSpace(proxyHost: "proxy.example.com", port: 8080, type: NSURLProtectionSpaceHTTPProxy, realm: nil, authenticationMethod: method)
                : URLProtectionSpace(host: "example.com", port: 443, protocol: "https", realm: nil, authenticationMethod: method)
            let challenge = URLAuthenticationChallenge(protectionSpace: space, proposedCredential: nil, previousFailureCount: 0,
                                                       failureResponse: nil, error: nil, sender: NoSender())
            return RemoteJSONFetch.NoSignIn.answer(challenge).0
        }
        for method in [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodNegotiate, NSURLAuthenticationMethodClientCertificate] {
            XCTAssertEqual(answer(method), .rejectProtectionSpace, method)
        }
        XCTAssertEqual(answer(NSURLAuthenticationMethodServerTrust), .performDefaultHandling)
        XCTAssertEqual(answer(NSURLAuthenticationMethodHTTPBasic, proxy: true), .performDefaultHandling, "a proxy's sign-in is the network's")
    }
    #endif

    func testTheSessionFollowsTheContentAroundALoadableViewByItsID() throws {
        let remote = Data(#"{ "id": 1, "type": "VStack", "children": [ { "id": 600, "type": "LoadableView", "properties": {} } ] }"#.utf8)
        _ = try ActionUIContentLoader.load(data: remote, format: "json", windowUUID: windowUUID, isContentView: true, parentID: 0,
                                            source: .remote(URL(string: "https://example.com/list.json")!))
        XCTAssertTrue(ActionUIContentLoader.isNamedByLessTrustedContent(windowUUID: windowUUID, isContentView: false, parentID: 600, around: nil),
                      "LoadableView 600 is in remote content")
        let host = Data(#"{ "id": 1, "type": "VStack", "children": [ { "id": 700, "type": "LoadableView", "properties": {} } ] }"#.utf8)
        let hostWindow = UUID().uuidString
        defer { ActionUIModel.shared.windowModels[hostWindow] = nil }
        _ = try ActionUIContentLoader.load(data: host, format: "json", windowUUID: hostWindow, isContentView: true, parentID: 0, source: nil)
        XCTAssertFalse(ActionUIContentLoader.isNamedByLessTrustedContent(windowUUID: hostWindow, isContentView: false, parentID: 700, around: nil),
                       "LoadableView 700 is in the host's own content")
    }

    func testALessTrustedLoadableViewIsRefusedALocalFileOutsideTheResources() throws {
        let (root, resources) = try originFolders()
        defer { try? FileManager.default.removeItem(at: root) }
        let savedFolders = ActionUIRendererHooks.resourceFolders
        defer { ActionUIRendererHooks.resourceFolders = savedFolders }
        ActionUIRendererHooks.resourceFolders = { [resources.path] }
        let remote = Data(#"{ "id": 1, "type": "VStack", "children": [ { "id": 600, "type": "LoadableView", "properties": {} } ] }"#.utf8)
        _ = try ActionUIContentLoader.load(data: remote, format: "json", windowUUID: windowUUID, isContentView: true, parentID: 0,
                                            source: .remote(URL(string: "https://example.com/list.json")!))
        let outside = root.appendingPathComponent("outside.json")
        XCTAssertEqual(ActionUIContentLoader.loadRefusal(.file(outside), windowUUID: windowUUID, parentID: 600, logger: ActionUIModel.shared.logger),
                       "the trust policy refuses it")
        XCTAssertNil(ActionUIContentLoader.loadRefusal(.file(resources.appendingPathComponent("inside.json")), windowUUID: windowUUID,
                                                        parentID: 600, logger: ActionUIModel.shared.logger), "the app's resources load")
        XCTAssertEqual(ActionUIContentLoader.loadRefusal(.file(resources.appendingPathComponent("link.json")), windowUUID: windowUUID,
                                                          parentID: 600, logger: ActionUIModel.shared.logger),
                       "the trust policy refuses it", "a link inside the resources to a file outside them")
    }

    func testAWindowsLoadsAreCappedPerSpanOfTime() throws {
        let recording = RecordingLogger()
        ActionUIModel.shared.logger = recording
        // A long span while counting, so a slow machine cannot let a load expire in the middle.
        ActionUIConfiguration.updateForTesting { $0.limits.loadBudget = ActionUILoadBudget(loads: 3, seconds: 60) }
        _ = try ActionUIContentLoader.load(data: root, format: "json", windowUUID: windowUUID, isContentView: true, parentID: 0, source: nil)
        for _ in 0..<3 {
            _ = try ActionUIContentLoader.load(data: panel, format: "json", windowUUID: windowUUID, isContentView: false, parentID: 100, source: nil)
        }
        XCTAssertThrowsError(try ActionUIContentLoader.load(data: panel, format: "json", windowUUID: windowUUID, isContentView: false,
                                                             parentID: 100, source: nil)) { error in
            XCTAssertEqual("\(error)", "too many loads in this window")
        }
        XCTAssertNotNil(ActionUIModel.shared.windowModels[windowUUID]?.viewModels[200], "the content loaded before stays")
        XCTAssertEqual(recording.errors.count, 1)
        // The window's own reload does not reset the count; another window has its own.
        _ = try ActionUIContentLoader.load(data: root, format: "json", windowUUID: windowUUID, isContentView: true, parentID: 0, source: nil)
        XCTAssertThrowsError(try ActionUIContentLoader.load(data: panel, format: "json", windowUUID: windowUUID, isContentView: false,
                                                             parentID: 100, source: nil))
        let other = UUID().uuidString
        _ = try ActionUIContentLoader.load(data: root, format: "json", windowUUID: other, isContentView: true, parentID: 0, source: nil)
        XCTAssertNoThrow(try ActionUIContentLoader.load(data: panel, format: "json", windowUUID: other, isContentView: false, parentID: 100, source: nil))
        // Once the span has passed, loads go on (the span read at each load, shortened here).
        ActionUIConfiguration.updateForTesting { $0.limits.loadBudget = ActionUILoadBudget(loads: 3, seconds: 0.2) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertNoThrow(try ActionUIContentLoader.load(data: panel, format: "json", windowUUID: windowUUID, isContentView: false, parentID: 100, source: nil))
    }

    func testAHugeLoadBudgetSpanCountsLoadsWithoutCrashing() throws {
        // Larger than Duration.seconds can hold (about 1.7e20 s); the configuration takes any finite span.
        ActionUIModel.shared.logger = RecordingLogger()
        defer { ActionUIConfiguration.updateForTesting { $0.limits.loadBudget = ActionUILoadBudget(loads: 256, seconds: 60) } }
        ActionUIConfiguration.updateForTesting { $0.limits.loadBudget = ActionUILoadBudget(loads: 1, seconds: 1e30) }
        _ = try ActionUIContentLoader.load(data: root, format: "json", windowUUID: windowUUID, isContentView: true, parentID: 0, source: nil)
        _ = try ActionUIContentLoader.load(data: panel, format: "json", windowUUID: windowUUID, isContentView: false, parentID: 100, source: nil)
        XCTAssertThrowsError(try ActionUIContentLoader.load(data: panel, format: "json", windowUUID: windowUUID, isContentView: false,
                                                             parentID: 100, source: nil))
    }

    func testJSONLargerThanTheCapIsRefused() throws {
        let recording = RecordingLogger()
        ActionUIModel.shared.logger = recording
        let saved = WindowModel.maximumJSONSize
        defer { ActionUIConfiguration.updateForTesting { $0.limits.maximumJSONSize = saved } }
        ActionUIConfiguration.updateForTesting { $0.limits.maximumJSONSize = root.count }
        _ = try ActionUIContentLoader.load(data: root, format: "json", windowUUID: windowUUID, isContentView: true, parentID: 0, source: nil)
        ActionUIConfiguration.updateForTesting { $0.limits.maximumJSONSize = root.count - 1 }
        XCTAssertThrowsError(try ActionUIContentLoader.load(data: root, format: "json", windowUUID: windowUUID, isContentView: true,
                                                             parentID: 0, source: nil)) { error in
            XCTAssertEqual("\(error)", "the ActionUI JSON is larger than 0 MB")
        }
        ActionUIConfiguration.updateForTesting { $0.limits.maximumJSONSize = panel.count - 1 }
        XCTAssertThrowsError(try ActionUIContentLoader.load(data: panel, format: "json", windowUUID: windowUUID, isContentView: false,
                                                             parentID: 100, source: nil))
        XCTAssertThrowsError(try ActionUIModel.shared.windowModels[windowUUID]?.loadModalDescription(from: panel, format: "json"))
        XCTAssertEqual(recording.errors.count, 3)
        XCTAssertEqual(saved, 16 * 1024 * 1024, "16 MB")
    }

    func testAFileLargerThanTheCapIsNotRead() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("actionui-big-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let exact = folder.appendingPathComponent("exact.json")
        let over = folder.appendingPathComponent("over.json")
        try Data(count: ActionUIContentLoader.maximumFileSize).write(to: exact)
        try Data(count: ActionUIContentLoader.maximumFileSize + 1).write(to: over)
        XCTAssertEqual(try ActionUIContentLoader.readRegularFile(exact).count, ActionUIContentLoader.maximumFileSize)
        XCTAssertThrowsError(try ActionUIContentLoader.readRegularFile(over)) { error in
            XCTAssertEqual("\(error)", "over.json is larger than 16 MB")
        }
    }

    func testALessTrustedWebViewShowsOnlyWebAddressesAndItsOwnOriginAsABase() throws {
        let address = try XCTUnwrap(URL(string: "https://example.com/app/view.json"))
        let remote = JSONContentOrigin(source: .remote(address), trust: .lessTrusted, parentID: 1)
        let file = JSONContentOrigin(source: .file("/tmp/view.json"), trust: .lessTrusted, parentID: 1)
        let policy = DefaultTrustPolicy()
        func url(_ text: String) -> URL { URL(string: text)! }
        XCTAssertTrue(policy.allows(.webView(url("https://example.com/page")), for: remote))
        XCTAssertTrue(policy.allows(.webView(url("http://other.example/page")), for: remote))
        XCTAssertFalse(policy.allows(.webView(url("file:///etc/hosts")), for: remote))
        XCTAssertFalse(policy.allows(.webView(url("someapp://run")), for: remote))
        XCTAssertTrue(policy.allows(.webView(nil), for: remote), "inline html")
        XCTAssertTrue(policy.allows(.webView(url("file:///etc/hosts")), for: .host), "the host's content shows anything")
        // A base of the JSON's own origin only.
        XCTAssertTrue(policy.allows(.webViewBaseURL(url("https://example.com/assets/")), for: remote))
        XCTAssertTrue(policy.allows(.webViewBaseURL(url("HTTPS://Example.com:443/")), for: remote), "the default port, any case")
        XCTAssertFalse(policy.allows(.webViewBaseURL(url("https://example.com:8443/")), for: remote), "another port")
        XCTAssertFalse(policy.allows(.webViewBaseURL(url("http://example.com/")), for: remote), "another scheme")
        XCTAssertFalse(policy.allows(.webViewBaseURL(url("https://bank.example/")), for: remote), "another site")
        XCTAssertFalse(policy.allows(.webViewBaseURL(url("file:///Users/")), for: remote))
        XCTAssertFalse(policy.allows(.webViewBaseURL(url("https://example.com/")), for: file), "a local file has no origin to keep")
        XCTAssertTrue(policy.allows(.webViewBaseURL(url("file:///Users/")), for: .host))

        let recording = RecordingLogger()
        let refuseAll: (ActionUICapability) -> Bool = { _ in false }
        let allowAll: (ActionUICapability) -> Bool = { _ in true }
        XCTAssertEqual(WebViewTrust.base(url("https://bank.example/"), allows: refuseAll, logger: recording), WebViewTrust.blankBase)
        XCTAssertEqual(WebViewTrust.base(url("https://example.com/"), allows: allowAll, logger: recording), url("https://example.com/"))
        XCTAssertEqual(WebViewTrust.base(nil, allows: refuseAll, logger: recording), WebViewTrust.blankBase, "no base: nothing to ask")
        XCTAssertFalse(WebViewTrust.showsAddress(url("file:///etc/hosts"), allows: refuseAll, logger: recording))
        XCTAssertTrue(WebViewTrust.showsAddress(url("https://example.com/"), allows: allowAll, logger: recording))
        XCTAssertEqual(recording.errors, [], "refusals are warnings")
        let page = WebViewTrust.blockedPage(url("https://example.com/?a=<b>&c=\"d\""))
        XCTAssertTrue(page.contains("Blocked: https://example.com/?a=%3Cb%3E&amp;c=%22d%22") || page.contains("&lt;b&gt;"), page)
        XCTAssertFalse(page.contains("<b>"), "the address is escaped")
    }

    func testALessTrustedWebViewsPageGoesOnlyToWebAddressesOrAllowedLinks() {
        let lessTrusted = JSONContentOrigin(source: .remote(URL(string: "https://example.com/v.json")!), trust: .lessTrusted, parentID: 1)
        let allows: (ActionUICapability) -> Bool = { DefaultTrustPolicy().allows($0, for: lessTrusted) }
        let recording = RecordingLogger()
        func decide(_ text: String, mainFrame: Bool = true) -> WebViewTrust.Navigation {
            WebViewTrust.navigation(URL(string: text)!, isMainFrame: mainFrame, allows: allows, logger: recording)
        }
        XCTAssertEqual(decide("https://example.com/next"), .load)
        XCTAssertEqual(decide("http://other.example/"), .load)
        XCTAssertEqual(decide("about:blank"), .load)
        XCTAssertEqual(decide("data:text/html,hi"), .load)
        XCTAssertEqual(decide("blob:https://example.com/1234"), .load)
        XCTAssertEqual(decide("mailto:a@example.com"), .open, "an allowed link goes to the system")
        XCTAssertEqual(decide("mailto:a@example.com", mainFrame: false), .refuse, "a frame opens no other app")
        XCTAssertEqual(decide("someapp://run"), .refuse, "an app's own scheme")
        XCTAssertEqual(decide("file:///etc/hosts"), .refuse)
        XCTAssertEqual(decide("smb://server/share"), .refuse)
        // A host policy that keeps a page on its own site: other web addresses are refused for the
        // page itself, while a frame in it still loads.
        let ownSiteOnly: (ActionUICapability) -> Bool = { capability in
            if case .webView(let url?) = capability { return url.host == "example.com" }
            return allows(capability)
        }
        XCTAssertEqual(WebViewTrust.navigation(URL(string: "https://other.example/")!, isMainFrame: true, allows: ownSiteOnly, logger: recording), .refuse)
        XCTAssertEqual(WebViewTrust.navigation(URL(string: "https://other.example/")!, isMainFrame: false, allows: ownSiteOnly, logger: recording), .load)
        // A host policy that lets the WebView show a local file: its own load is not refused.
        let fileAllowed: (ActionUICapability) -> Bool = { capability in
            if case .webView(let url?) = capability, url.isFileURL { return true }
            return allows(capability)
        }
        XCTAssertEqual(WebViewTrust.navigation(URL(fileURLWithPath: "/tmp/page.html"), isMainFrame: true, allows: fileAllowed, logger: recording), .load)
        XCTAssertEqual(recording.errors, [], "refusals are warnings")
    }

    /// Less-trusted content that shares an id with other less-trusted content is not shown again once a
    /// trusted element has that id: it would be drawn with the trusted element's view model.
    func testLessTrustedContentIsNotShownAgainOnceItsIDIsATrustedElements() throws {
        let recording = RecordingLogger()
        ActionUIModel.shared.logger = recording
        let window = Data(#"{ "id": 1, "type": "VStack", "children": [ { "id": 100, "type": "LoadableView" }, { "id": 101, "type": "LoadableView" } ] }"#.utf8)
        _ = try ActionUIContentLoader.load(data: window, format: "json", windowUUID: windowUUID, isContentView: true, parentID: 0, source: nil)
        func load(_ json: String, into parentID: Int, from source: ActionUIContentLoader.Source?) throws {
            _ = try ActionUIContentLoader.load(data: Data(json.utf8), format: "json", windowUUID: windowUUID, isContentView: false,
                                                parentID: parentID, source: source)
        }
        let first = ActionUIContentLoader.Source.remote(URL(string: "https://one.example/a.json")!)
        let second = ActionUIContentLoader.Source.remote(URL(string: "https://two.example/b.json")!)
        try load(#"{ "id": 200, "type": "Text" }"#, into: 100, from: first)
        try load(#"{ "id": 300, "type": "VStack", "children": [ { "id": 200, "type": "Text" } ] }"#, into: 101, from: second)
        XCTAssertNotNil(ActionUIContentLoader.loadedContent(from: second, windowUUID: windowUUID, parentID: 101))

        // The host's own content takes the place of the first, with the same id.
        try load(#"{ "id": 200, "type": "Text" }"#, into: 100, from: nil)

        XCTAssertNil(ActionUIContentLoader.loadedContent(from: second, windowUUID: windowUUID, parentID: 101))
    }

    func testViewDidLoadFiresOncePerLoad() throws {
        _ = try ActionUIContentLoader.load(data: root, format: "json", windowUUID: windowUUID, isContentView: true, parentID: 0, source: nil)
        var fired: [Int] = []
        ActionUIModel.shared.setDefaultActionHandler { actionID, _, viewID, viewPartID, _ in
            XCTAssertEqual(actionID, "loaded")
            XCTAssertEqual(viewPartID, 0)
            fired.append(viewID)
        }
        func load(_ name: String) throws {
            let content = Data(#"{ "id": 200, "type": "Text", "properties": { "text": "Content" } }"#.utf8)
            _ = try ActionUIContentLoader.load(data: content, format: "json", windowUUID: windowUUID, isContentView: false, parentID: 100,
                                                source: .file(URL(fileURLWithPath: "/" + name)))
        }
        func fire(_ actionID: String? = "loaded", window: String? = nil, parentID: Int = 100) {
            ActionUIContentLoader.fireViewDidLoad(windowUUID: window ?? windowUUID, parentID: parentID, actionID: actionID)
        }
        fire()
        XCTAssertEqual(fired, [], "nothing is loaded yet")
        try load("a.json")
        fire()
        fire()
        XCTAssertEqual(fired, [100], "one load fires once")
        try load("b.json")
        fire()
        try load("a.json")
        fire()
        XCTAssertEqual(fired, [100, 100, 100], "a different source fires, and so does the first one again")
        try load("a.json")
        fire()
        XCTAssertEqual(fired.count, 4, "the same source loaded again fires: its content is new")
        try load("c.json")
        fire(nil)
        fire(parentID: 999)
        fire(window: "no-such-window")
        XCTAssertEqual(fired.count, 4, "no action, no such element, no such window")
        fire()
        XCTAssertEqual(fired.count, 5, "a call that did not fire records nothing")
    }
}
