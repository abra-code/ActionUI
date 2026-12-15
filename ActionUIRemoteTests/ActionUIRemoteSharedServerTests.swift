// ActionUIRemoteTests/ActionUIRemoteSharedServerTests.swift
//
// The process-wide server: the API a host actually calls (OMC calls exactly this; the AppKit
// application adapter wraps it for its Python and Node bindings). These tests touch real
// process state - one singleton and one environment variable - so every one of them restores
// both, and the end-to-end case pumps the main run loop for the same reason as
// ActionUIRemoteServerTests: the server hops every request to the main queue.

#if os(macOS) || os(Linux)

import XCTest
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
@testable import ActionUI
@testable import ActionUIRemote

private final class ResultBox<T>: @unchecked Sendable {
    var value: T?
}

/// What the C host method below saw. Main thread only: the server calls host methods there.
private final class CHostMethodRecorder: @unchecked Sendable {
    var calls: [String] = []
}

private func cReply(_ text: String) -> UnsafeMutablePointer<CChar>? {
    return strdup(text)
}

/// The string a C function wrote into `buffer`, up to its terminating zero. truncatingIfNeeded,
/// not bitPattern: CChar is unsigned on Linux arm64.
private func string(fromCBuffer buffer: [CChar]) -> String {
    String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(truncatingIfNeeded: $0) }, as: UTF8.self)
}

/// A C method policy that records "method|label" and refuses actionui.listWindows.
private let cPolicyForTests: ActionUIRemoteMethodPolicyCallback = { context, method, paramsJSON, tokenLabel in
    let name = String(cString: method)
    if let context {
        let recorder = Unmanaged<CHostMethodRecorder>.fromOpaque(context).takeUnretainedValue()
        recorder.calls.append(name + "|" + (tokenLabel.map { String(cString: $0) } ?? "none"))
    }
    return name != "actionui.listWindows"
}

/// One C function for every test method, answering by name, as a C host would write it.
private let cHostMethodForTests: ActionUIRemoteMethodCallback = { context, method, paramsJSON in
    let name = String(cString: method)
    if let context {
        let recorder = Unmanaged<CHostMethodRecorder>.fromOpaque(context).takeUnretainedValue()
        recorder.calls.append(name)
    }
    switch name {
    case "host.echo":
        let params = String(cString: paramsJSON)
        return cReply(#"{"result":{"method":"host.echo","params":"# + params + "}}")
    case "host.fail":
        return cReply(#"{"error":{"code":1004,"message":"refused on purpose","data":{"why":"test"}}}"#)
    case "host.null":
        return cReply(#"{"result":null}"#)
    case "host.noReply":
        return nil
    case "host.notJSON":
        return cReply("this is not JSON")
    case "host.notObject":
        return cReply("[1,2]")
    case "host.neither":
        return cReply(#"{"answer":1}"#)
    case "host.badError":
        return cReply(#"{"error":{"code":"1004","message":"code is a string"}}"#)
    default:
        return cReply(#"{"error":{"code":-32601,"message":"unexpected"}}"#)
    }
}

@MainActor
final class ActionUIRemoteSharedServerTests: XCTestCase {

    private var savedEndpoint: String?
    private var savedToken: String?
    private let clientQueue = DispatchQueue(label: "test.shared.client")

    override func setUp() async throws {
        // No super.setUp(): XCTestCase's does nothing, and on Linux calling it from the main actor
        // sends the non-Sendable test case across actors, which Swift 6 refuses.
        ActionUIModel.resetForRemoteTests()
        let logger = QuietLogger(maxLevel: .warning)
        ActionUIModel.shared.logger = logger
        savedEndpoint = Self.environmentEndpoint()
        savedToken = Self.environmentToken()
        ActionUIRemoteServer.stopShared()          // no test may inherit a running server
    }

    override func tearDown() async throws {
        ActionUIRemoteServer.stopShared()
        if let savedEndpoint {
            setenv(ActionUIRemoteEnvironment.endpoint, savedEndpoint, 1)
        } else {
            unsetenv(ActionUIRemoteEnvironment.endpoint)
        }
        if let savedToken {
            setenv(ActionUIRemoteEnvironment.token, savedToken, 1)
        } else {
            unsetenv(ActionUIRemoteEnvironment.token)
        }
        ActionUIModel.resetForRemoteTests()
        // No super.tearDown(), for the reason in setUp.
    }

    /// getenv, not ProcessInfo.environment, which is a snapshot taken at first use.
    private static func environmentEndpoint() -> String? {
        guard let raw = getenv(ActionUIRemoteEnvironment.endpoint) else { return nil }
        return String(cString: raw)
    }

    private static func environmentToken() -> String? {
        guard let raw = getenv(ActionUIRemoteEnvironment.token) else { return nil }
        return String(cString: raw)
    }

    /// The token the shared server exported, quoted for splicing into a raw JSON request.
    private func tokenParam() throws -> String {
        let token = try XCTUnwrap(Self.environmentToken(), "startShared should have exported a token")
        return "\"token\":\"\(token)\""
    }

    private func temporarySocketPath() -> String {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("aui-shared-\(getpid())-\(UInt32.random(in: 0...UInt32.max)).sock").path
    }

    // MARK: - Lifecycle

    func testStartSharedBindsExportsAndReportsItsPath() throws {
        let path = try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath(),
                                                        host: .init(name: "SharedHost", version: "1.0"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        XCTAssertEqual(ActionUIRemoteServer.sharedEndpoint, path)
        XCTAssertNotNil(ActionUIRemoteServer.shared)
        XCTAssertEqual(Self.environmentEndpoint(), path,
                       "children spawned after the start must inherit the endpoint")
    }

    #if os(Linux)
    /// Runs `body` with XDG_RUNTIME_DIR and TMPDIR set as given (nil: unset), then restores both.
    private func withEnvironment(runtime: String?, temporary: String?, _ body: () throws -> Void) rethrows {
        let names: [String] = ["XDG_RUNTIME_DIR", "TMPDIR"]
        let saved = names.map { name in (name, getenv(name).map { String(cString: $0) }) }
        defer {
            for (name, value) in saved {
                if let value { setenv(name, value, 1) } else { unsetenv(name) }
            }
        }
        let given: [(String, String?)] = [("XDG_RUNTIME_DIR", runtime), ("TMPDIR", temporary)]
        for (name, value) in given {
            if let value { setenv(name, value, 1) } else { unsetenv(name) }
        }
        try body()
    }

    private func mode(_ path: String) -> mode_t {
        var status = stat()
        XCTAssertEqual(lstat(path, &status), 0, path)
        return status.st_mode & 0o777
    }

    func testOnLinuxTheDefaultPathIsInADirectoryNobodyElseCanEnter() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("remote-path-\(UUID().uuidString)").path
        XCTAssertEqual(mkdir(base, 0o755), 0)
        defer { try? FileManager.default.removeItem(atPath: base) }
        let name = "actionui-\(getpid()).sock"

        // A runtime directory others can enter is passed over, as the XDG specification requires.
        let runtime = base + "/runtime"
        XCTAssertEqual(mkdir(runtime, 0o755), 0)
        try withEnvironment(runtime: runtime, temporary: base) {
            let own = base + "/actionui-\(getuid())"
            XCTAssertEqual(ActionUIRemoteServer.defaultSocketPath(), own + "/" + name)
            XCTAssertEqual(mode(own), 0o700, "made private")
        }
        // A private runtime directory is used as it is.
        XCTAssertEqual(chmod(runtime, 0o700), 0)
        try withEnvironment(runtime: runtime, temporary: base) {
            XCTAssertEqual(ActionUIRemoteServer.defaultSocketPath(), runtime + "/" + name)
        }
        // A directory of the per-user name that others can enter is not used: a new one is made.
        XCTAssertEqual(chmod(base + "/actionui-\(getuid())", 0o755), 0)
        try withEnvironment(runtime: nil, temporary: base) {
            let path = ActionUIRemoteServer.defaultSocketPath()
            let folder = (path as NSString).deletingLastPathComponent
            XCTAssertTrue(folder.hasPrefix(base + "/actionui-"), path)
            XCTAssertNotEqual(folder, base + "/actionui-\(getuid())", path)
            XCTAssertEqual(mode(folder), 0o700, path)
            XCTAssertEqual((path as NSString).lastPathComponent, name)
        }
        // A TMPDIR others may rename entries in is passed over: they could swap the checked
        // directory for their own. Sticky, it is used.
        let shared = base + "/shared"
        XCTAssertEqual(mkdir(shared, 0o755), 0)
        XCTAssertEqual(chmod(shared, 0o777), 0)
        try withEnvironment(runtime: nil, temporary: shared) {
            XCTAssertTrue(ActionUIRemoteServer.defaultSocketPath().hasPrefix("/tmp/actionui-"))
        }
        XCTAssertEqual(chmod(shared, 0o1777), 0)
        try withEnvironment(runtime: nil, temporary: shared) {
            XCTAssertEqual(ActionUIRemoteServer.defaultSocketPath(), shared + "/actionui-\(getuid())/" + name)
        }
        // A TMPDIR too long for the socket path to fit sun_path is passed over.
        let long = base + "/" + String(repeating: "d", count: 60)
        XCTAssertEqual(mkdir(long, 0o700), 0)
        try withEnvironment(runtime: nil, temporary: long) {
            let path = ActionUIRemoteServer.defaultSocketPath()
            XCTAssertTrue(path.hasPrefix("/tmp/actionui-"), path)
            XCTAssertLessThanOrEqual(path.utf8.count, 103, path)
        }
    }

    func testOnLinuxARandomNameFolderIsRemovedAtStop() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("remote-stop-\(UUID().uuidString)").path
        XCTAssertEqual(mkdir(base, 0o755), 0)
        defer { try? FileManager.default.removeItem(atPath: base) }
        // The per-user folder is taken (others can enter it), so the start makes a random one.
        XCTAssertEqual(mkdir(base + "/actionui-\(getuid())", 0o755), 0)
        try withEnvironment(runtime: nil, temporary: base) {
            let path = try ActionUIRemoteServer.startShared()
            let folder = (path as NSString).deletingLastPathComponent
            XCTAssertTrue(folder.hasPrefix(base + "/actionui-"), path)
            XCTAssertNotEqual(folder, base + "/actionui-\(getuid())", path)
            ActionUIRemoteServer.stopShared()
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder), "the random-name folder goes with the socket")
            XCTAssertTrue(FileManager.default.fileExists(atPath: base + "/actionui-\(getuid())"),
                          "a folder it did not make stays")
        }
    }
    #endif

    func testTheDefaultPathIsOnePerProcessAndFitsSunPath() throws {
        let expected = ActionUIRemoteServer.defaultSocketPath()
        XCTAssertTrue(expected.contains("\(getpid())"), "one socket per process: \(expected)")
        XCTAssertLessThanOrEqual(expected.utf8.count, 103, "sun_path holds 103 bytes")

        let path = try ActionUIRemoteServer.startShared()
        XCTAssertEqual(path, expected)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
    }

    func testStartingTwiceIsRefusedAndLeavesTheFirstServing() throws {
        let path = try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath())
        let first = ActionUIRemoteServer.shared

        XCTAssertThrowsError(try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath())) { error in
            guard case UnixSocketServerError.alreadyStarted = error else {
                return XCTFail("expected alreadyStarted, got \(error)")
            }
        }
        XCTAssertIdentical(ActionUIRemoteServer.shared, first, "the running server is untouched")
        XCTAssertEqual(ActionUIRemoteServer.sharedEndpoint, path)
        XCTAssertEqual(Self.environmentEndpoint(), path)
    }

    func testStopSharedRemovesTheSocketAndTheVariable() throws {
        let path = try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath())
        ActionUIRemoteServer.stopShared()

        XCTAssertNil(ActionUIRemoteServer.shared)
        XCTAssertNil(ActionUIRemoteServer.sharedEndpoint)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path), "the socket file is removed")
        XCTAssertNil(Self.environmentEndpoint())
    }

    func testStoppingWhenNothingRunsKeepsAnInheritedEndpoint() {
        // A host that is itself a remote child inherited this variable from its parent. Stopping
        // a server this process never started must not take it away.
        setenv(ActionUIRemoteEnvironment.endpoint, "/inherited/from/a/parent.sock", 1)
        ActionUIRemoteServer.stopShared()
        XCTAssertEqual(Self.environmentEndpoint(), "/inherited/from/a/parent.sock")
    }

    func testStartAfterStopWorksAndRepointsTheVariable() throws {
        let first = try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath())
        ActionUIRemoteServer.stopShared()
        let second = try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath())

        XCTAssertNotEqual(first, second)
        XCTAssertEqual(Self.environmentEndpoint(), second)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second))
    }

    func testAFailedStartLeavesNothingBehind() {
        let tooLong = "/tmp/" + String(repeating: "x", count: 200) + ".sock"
        XCTAssertThrowsError(try ActionUIRemoteServer.startShared(socketPath: tooLong))
        XCTAssertNil(ActionUIRemoteServer.shared, "no half-started server")
        XCTAssertNil(Self.environmentEndpoint(), "nothing exported")
        // The claim flag was released, so a good path still starts.
        XCTAssertNoThrow(try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath()))
    }

    func testCurrentProcessHostNamesSomething() {
        let host = ActionUIRemoteServer.currentProcessHost()
        XCTAssertFalse(host.name.isEmpty)
        XCTAssertFalse(host.version.isEmpty)
    }

    func testTheEnvironmentContractIsTheProtocolsNames() {
        XCTAssertEqual(ActionUIRemoteEnvironment.endpoint, "ACTIONUI_REMOTE_ENDPOINT")
        XCTAssertEqual(ActionUIRemoteEnvironment.windowUUID, "ACTIONUI_WINDOW_UUID")
    }

    // MARK: - The C face (what OMC calls)

    func testTheCEntryPointsDriveTheSameServer() throws {
        XCTAssertFalse(actionUIRemoteServerIsRunning())
        XCTAssertNil(actionUIRemoteServerEndpoint())

        let path = temporarySocketPath()
        let started = path.withCString { pathC in
            "COMCHost".withCString { nameC in
                "3.1".withCString { versionC in
                    actionUIRemoteStartServer(pathC, nameC, versionC)
                }
            }
        }
        XCTAssertTrue(started)
        XCTAssertTrue(actionUIRemoteServerIsRunning())
        XCTAssertEqual(actionUIRemoteServerEndpoint().map { String(cString: $0) }, path)
        XCTAssertEqual(ActionUIRemoteServer.sharedEndpoint, path, "the C face drives the shared server")
        XCTAssertEqual(ActionUIRemoteServer.shared?.host.name, "COMCHost")
        XCTAssertEqual(ActionUIRemoteServer.shared?.host.version, "3.1")
        XCTAssertEqual(Self.environmentEndpoint(), path)

        // Starting twice is refused through C too, as false rather than a throw.
        XCTAssertFalse(path.withCString { actionUIRemoteStartServer($0, nil, nil) })

        actionUIRemoteStopServer()
        XCTAssertFalse(actionUIRemoteServerIsRunning())
        XCTAssertNil(actionUIRemoteServerEndpoint())
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    func testTheCStartFallsBackToTheProcessHostAndDefaultPath() {
        XCTAssertTrue(actionUIRemoteStartServer(nil, nil, nil))
        XCTAssertEqual(actionUIRemoteServerEndpoint().map { String(cString: $0) },
                       ActionUIRemoteServer.defaultSocketPath())
        XCTAssertEqual(ActionUIRemoteServer.shared?.host.name,
                       ActionUIRemoteServer.currentProcessHost().name)
        actionUIRemoteStopServer()
    }

    // MARK: - It really serves

    func testTheSharedServerAnswersAndCarriesTheHostsOwnMethods() throws {
        let path = try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath(),
                                                        host: .init(name: "SharedHost", version: "2.5"),
                                                        logger: QuietLogger(maxLevel: .warning))
        // A host registers its methods on the shared instance; this is how OMC adds `omc.*`.
        let shared = try XCTUnwrap(ActionUIRemoteServer.shared)
        shared.register(method: "host.ping") { params in
            return ["pong": params["value"] ?? NSNull()]
        }

        // startShared requires a token now, so a raw client has to present one exactly as the
        // Python client does from the environment.
        let token = try tokenParam()
        let client = try TestSocketClient(path: path, timeoutSeconds: 10)
        let hello = try XCTUnwrap(exchangeJSON(client,
            #"{"jsonrpc":"2.0","id":1,"method":"actionui.hello","params":{"# + token + "}}"))
        let result = try XCTUnwrap(hello["result"] as? [String: Any])
        XCTAssertEqual((result["host"] as? [String: String])?["name"], "SharedHost")
        XCTAssertEqual((result["host"] as? [String: String])?["version"], "2.5")
        XCTAssertTrue((result["methods"] as? [String] ?? []).contains("host.ping"))

        // No token on this one: the connection authenticated above and is remembered, which is
        // what keeps the per-request cost at zero for a long-lived client.
        let ping = try XCTUnwrap(exchangeJSON(client, #"{"jsonrpc":"2.0","id":2,"method":"host.ping","params":{"value":7}}"#))
        XCTAssertEqual((ping["result"] as? [String: Any])?["pong"] as? Int, 7)
    }

    // MARK: - The token

    func testStartSharedMintsAndExportsAToken() throws {
        try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath())
        let token = try XCTUnwrap(Self.environmentToken())
        XCTAssertGreaterThanOrEqual(token.count, 32, "a guessable token is not a token")
        XCTAssertEqual(ActionUIRemoteServer.shared?.requiresToken, true)
        XCTAssertEqual(ActionUIRemoteServer.shared?.tokenLabels, ["host"])
    }

    func testOptingOutServesWithoutATokenAndExportsNone() throws {
        try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath(), requireToken: false)
        XCTAssertEqual(ActionUIRemoteServer.shared?.requiresToken, false)
        XCTAssertNil(Self.environmentToken(), "a host that requires none must export none")
    }

    func testOptingOutClearsAnInheritedToken() throws {
        // A child of a token-using host that starts its own open server must not leave the
        // parent's token in its environment, where its own children would send it onward.
        setenv(ActionUIRemoteEnvironment.token, "inherited-from-a-parent", 1)
        try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath(), requireToken: false)
        XCTAssertNil(Self.environmentToken())
    }

    func testStopSharedUnsetsTheToken() throws {
        try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath())
        XCTAssertNotNil(Self.environmentToken())
        ActionUIRemoteServer.stopShared()
        XCTAssertNil(Self.environmentToken())
    }

    func testARequestWithNoTokenIsRefused() throws {
        let path = try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath(),
                                                        logger: QuietLogger(maxLevel: .warning))
        let client = try TestSocketClient(path: path, timeoutSeconds: 10)
        let reply = try XCTUnwrap(exchangeJSON(client, #"{"jsonrpc":"2.0","id":1,"method":"actionui.hello"}"#))
        XCTAssertEqual((reply["error"] as? [String: Any])?["code"] as? Int, 1006)
        XCTAssertNil(reply["result"], "a refused request must not also answer")
    }

    func testAWrongTokenIsRefused() throws {
        let path = try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath(),
                                                        logger: QuietLogger(maxLevel: .warning))
        let client = try TestSocketClient(path: path, timeoutSeconds: 10)
        let reply = try XCTUnwrap(exchangeJSON(client,
            #"{"jsonrpc":"2.0","id":1,"method":"actionui.hello","params":{"token":"not-the-token"}}"#))
        XCTAssertEqual((reply["error"] as? [String: Any])?["code"] as? Int, 1006)
    }

    func testTheTokenNeverReachesAMethodHandler() throws {
        let path = try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath(),
                                                        logger: QuietLogger(maxLevel: .warning))
        let seen = ResultBox<[String]>()
        let shared = try XCTUnwrap(ActionUIRemoteServer.shared)
        shared.register(method: "host.echoParams") { params in
            seen.value = params.keys.sorted()
            return true
        }

        let token = try tokenParam()
        let client = try TestSocketClient(path: path, timeoutSeconds: 10)
        _ = exchangeJSON(client,
            #"{"jsonrpc":"2.0","id":1,"method":"host.echoParams","params":{"a":1,"# + token + "}}")

        // A host extension is third-party code; it has no business seeing a credential that was
        // not addressed to it.
        XCTAssertEqual(seen.value, ["a"], "the token must be stripped before dispatch")
    }

    func testRevokingATokenStopsANewConnection() throws {
        let path = try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath(),
                                                        logger: QuietLogger(maxLevel: .warning))
        let token = try XCTUnwrap(Self.environmentToken())
        let param = try tokenParam()

        let first = try TestSocketClient(path: path, timeoutSeconds: 10)
        let before = try XCTUnwrap(exchangeJSON(first,
            #"{"jsonrpc":"2.0","id":1,"method":"actionui.hello","params":{"# + param + "}}"))
        XCTAssertNotNil(before["result"])

        ActionUIRemoteServer.shared?.revokeToken(token)
        XCTAssertEqual(ActionUIRemoteServer.shared?.tokenLabels, [])

        let second = try TestSocketClient(path: path, timeoutSeconds: 10)
        let after = try XCTUnwrap(exchangeJSON(second,
            #"{"jsonrpc":"2.0","id":1,"method":"actionui.hello","params":{"# + param + "}}"))
        XCTAssertEqual((after["error"] as? [String: Any])?["code"] as? Int, 1006)
    }

    func testAnUnauthenticatedNotificationIsDroppedWithoutAReply() throws {
        // A notification asks for no reply, so refusing it must not invent one - a client that
        // sent a notification and then a real request would read the refusal as the reply to
        // the request and mismatch every id after it.
        let path = try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath(),
                                                        logger: QuietLogger(maxLevel: .warning))
        let token = try tokenParam()
        let client = try TestSocketClient(path: path, timeoutSeconds: 10)

        let reply = try XCTUnwrap(exchangeAfterNotification(
            client,
            notification: #"{"jsonrpc":"2.0","method":"actionui.listWindows"}"#,
            then: #"{"jsonrpc":"2.0","id":9,"method":"actionui.hello","params":{"# + token + "}}"))
        XCTAssertEqual(reply["id"] as? Int, 9, "the only line back is the answer to the request")
        XCTAssertNotNil(reply["result"])
    }

    func testATokenOnTheFirstBatchEntryCoversTheWholeBatch() throws {
        let path = try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath(),
                                                        logger: QuietLogger(maxLevel: .warning))
        let token = try tokenParam()
        let client = try TestSocketClient(path: path, timeoutSeconds: 10)

        let batch = "[" + #"{"jsonrpc":"2.0","id":1,"method":"actionui.hello","params":{"# + token + "}},"
                        + #"{"jsonrpc":"2.0","id":2,"method":"actionui.listWindows"}"# + "]"
        let raw = try XCTUnwrap(exchangeRaw(client, batch))
        let replies = try XCTUnwrap(raw as? [[String: Any]])
        XCTAssertEqual(replies.count, 2)
        for reply in replies {
            XCTAssertNil(reply["error"], "the whole batch rides the token on its first entry")
        }
    }

    func testAnUnauthenticatedBatchIsRefusedEntryByEntry() throws {
        let path = try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath(),
                                                        logger: QuietLogger(maxLevel: .warning))
        let client = try TestSocketClient(path: path, timeoutSeconds: 10)
        let batch = "[" + #"{"jsonrpc":"2.0","id":1,"method":"actionui.hello"},"#
                        + #"{"jsonrpc":"2.0","id":2,"method":"actionui.listWindows"}"# + "]"
        let raw = try XCTUnwrap(exchangeRaw(client, batch))
        let replies = try XCTUnwrap(raw as? [[String: Any]])
        XCTAssertEqual(replies.count, 2)
        for reply in replies {
            XCTAssertEqual((reply["error"] as? [String: Any])?["code"] as? Int, 1006)
        }
    }

    func testARestartedServerDoesNotInheritAuthentication() throws {
        // Connection ids are per socket server and restart at 1. A stopped server's connections
        // may never deliver onClose - it holds its server weakly - so without clearing the set
        // on start, connection 1 of the second run would arrive already authenticated.
        let server = ActionUIRemoteServer(host: .init(name: "Restart", version: "1"))
        server.logger = QuietLogger(maxLevel: .warning)
        server.requiresToken = true
        server.addToken("the-token", label: "test")

        let firstPath = temporarySocketPath()
        try server.start(socketPath: firstPath)
        do {
            // Scoped so the client's deinit closes the descriptor before the restart below.
            let first = try TestSocketClient(path: firstPath, timeoutSeconds: 10)
            let authenticated = try XCTUnwrap(exchangeJSON(first,
                #"{"jsonrpc":"2.0","id":1,"method":"actionui.hello","params":{"token":"the-token"}}"#))
            XCTAssertNotNil(authenticated["result"], "connection 1 of the first run authenticates")
        }
        server.stop()

        let secondPath = temporarySocketPath()
        try server.start(socketPath: secondPath)
        defer { server.stop() }
        let second = try TestSocketClient(path: secondPath, timeoutSeconds: 10)
        let reply = try XCTUnwrap(exchangeJSON(second,
            #"{"jsonrpc":"2.0","id":1,"method":"actionui.hello"}"#))
        XCTAssertEqual((reply["error"] as? [String: Any])?["code"] as? Int, 1006,
                       "connection 1 of the second run must start unauthenticated")
    }

    func testATokenIsStrippedEvenWhenNoneIsRequired() throws {
        // The not-required path strips too: a stray token must never reach a handler, and that
        // branch had no coverage.
        let server = ActionUIRemoteServer(host: .init(name: "Open", version: "1"))
        server.logger = QuietLogger(maxLevel: .warning)
        XCTAssertFalse(server.requiresToken)
        let seen = ResultBox<[String]>()
        server.register(method: "host.echoParams") { params in
            seen.value = params.keys.sorted()
            return true
        }
        let path = temporarySocketPath()
        try server.start(socketPath: path)
        defer { server.stop() }

        let client = try TestSocketClient(path: path, timeoutSeconds: 10)
        _ = exchangeJSON(client,
            #"{"jsonrpc":"2.0","id":1,"method":"host.echoParams","params":{"a":1,"token":"stray"}}"#)
        XCTAssertEqual(seen.value, ["a"])
    }

    func testAWrongTokenThenTheRightOneOnTheSameConnection() throws {
        let path = try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath(),
                                                        logger: QuietLogger(maxLevel: .warning))
        let client = try TestSocketClient(path: path, timeoutSeconds: 10)
        let refused = try XCTUnwrap(exchangeJSON(client,
            #"{"jsonrpc":"2.0","id":1,"method":"actionui.hello","params":{"token":"wrong"}}"#))
        XCTAssertEqual((refused["error"] as? [String: Any])?["code"] as? Int, 1006)

        // A refusal must not poison the connection: the client may simply try again.
        let accepted = try XCTUnwrap(exchangeJSON(client,
            #"{"jsonrpc":"2.0","id":2,"method":"actionui.hello","params":{"# + (try tokenParam()) + "}}"))
        XCTAssertNotNil(accepted["result"])
    }

    func testTheCAccessorAgreesWithTheEnvironment() throws {
        // A binding whose runtime snapshots the environment at startup - CPython does - cannot
        // read the token from os.environ. This is how it gets an exact answer instead.
        XCTAssertNil(actionUIRemoteServerToken(), "nothing running, nothing to report")

        let path = temporarySocketPath()
        XCTAssertTrue(path.withCString { actionUIRemoteStartServer($0, nil, nil) })
        let fromC = try XCTUnwrap(actionUIRemoteServerToken().map { String(cString: $0) })
        XCTAssertEqual(fromC, Self.environmentToken())
        XCTAssertGreaterThanOrEqual(fromC.count, 32)

        actionUIRemoteStopServer()
        XCTAssertNil(actionUIRemoteServerToken(), "stopping clears it")
    }

    func testTheCopyingAccessorAgreesWithThePointerOne() throws {
        // What the language bindings call. The pointer accessor hands back the buffer this
        // target owns and releases the lock before the caller reads it, so a stop on another
        // thread can free it underneath - and ActionUIPython documents stopping from a worker
        // thread. This one copies while it still holds the lock.
        var buffer = [CChar](repeating: 0, count: 128)
        XCTAssertFalse(actionUIRemoteCopyServerToken(&buffer, buffer.count),
                       "nothing running, nothing to copy")

        let path = temporarySocketPath()
        XCTAssertTrue(path.withCString { actionUIRemoteStartServer($0, nil, nil) })
        XCTAssertTrue(actionUIRemoteCopyServerToken(&buffer, buffer.count))
        let terminator = buffer.firstIndex(of: 0) ?? buffer.count
        let copied = String(decoding: buffer[..<terminator].map { UInt8(bitPattern: $0) }, as: UTF8.self)
        XCTAssertEqual(copied, actionUIRemoteServerToken().map { String(cString: $0) })
        XCTAssertEqual(copied, Self.environmentToken())

        // A buffer smaller than the token is a failure, never a truncation, and writes nothing.
        var tooSmall = [CChar](repeating: 0x7f, count: 8)
        XCTAssertFalse(actionUIRemoteCopyServerToken(&tooSmall, tooSmall.count))
        XCTAssertTrue(tooSmall.allSatisfy { $0 == 0x7f }, "nothing may be written on failure")

        actionUIRemoteStopServer()
        XCTAssertFalse(actionUIRemoteCopyServerToken(&buffer, buffer.count), "stopping clears it")
    }

    // MARK: - The C face for per-unit-of-work tokens

    /// The buffer OMC passes. 128 is what the entry point's documentation promises is enough.
    private func mintToken(label: String) -> String? {
        var buffer = [CChar](repeating: 0, count: 128)
        let minted = label.withCString { labelC in
            actionUIRemoteMintToken(labelC, &buffer, buffer.count)
        }
        guard minted else { return nil }
        let terminator = buffer.firstIndex(of: 0) ?? buffer.count
        return String(decoding: buffer[..<terminator].map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    func testMintingThroughTheCFaceProducesATokenTheServerAccepts() throws {
        let path = try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath(),
                                                        logger: QuietLogger(maxLevel: .warning))
        let minted = try XCTUnwrap(mintToken(label: "command-A"), "a server is running")
        XCTAssertEqual(minted.count, 64, "32 bytes, hex encoded")
        XCTAssertNotEqual(minted, Self.environmentToken(), "a fresh grant, not the host's")

        // The point of the whole exercise: a token OMC minted for one command authenticates.
        let client = try TestSocketClient(path: path, timeoutSeconds: 10)
        let accepted = try XCTUnwrap(exchangeJSON(client,
            #"{"jsonrpc":"2.0","id":1,"method":"actionui.hello","params":{"token":"\#(minted)"}}"#))
        XCTAssertNotNil(accepted["result"], "the minted token was accepted")
        XCTAssertNil(accepted["error"])
    }

    func testMintedTokensAreDistinctAndRevokeByLabel() throws {
        let path = try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath(),
                                                        logger: QuietLogger(maxLevel: .warning))
        let first = try XCTUnwrap(mintToken(label: "command-A"))
        let second = try XCTUnwrap(mintToken(label: "command-B"))
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(ActionUIRemoteServer.shared?.tokenLabels, ["command-A", "command-B", "host"])

        "command-A".withCString { actionUIRemoteRevokeTokensWithLabel($0) }
        XCTAssertEqual(ActionUIRemoteServer.shared?.tokenLabels, ["command-B", "host"])

        // Assert the positive first, so a broken connection cannot make the refusal vacuous.
        let live = try TestSocketClient(path: path, timeoutSeconds: 10)
        XCTAssertNotNil(try XCTUnwrap(exchangeJSON(live,
            #"{"jsonrpc":"2.0","id":1,"method":"actionui.hello","params":{"token":"\#(second)"}}"#))["result"],
                        "command-B's grant still works")

        let revoked = try TestSocketClient(path: path, timeoutSeconds: 10)
        let refused = try XCTUnwrap(exchangeJSON(revoked,
            #"{"jsonrpc":"2.0","id":1,"method":"actionui.hello","params":{"token":"\#(first)"}}"#))
        XCTAssertEqual((refused["error"] as? [String: Any])?["code"] as? Int, 1006,
                       "command-A's grant was withdrawn")
    }

    func testRevokingATokenEndsTheAuthenticationOfItsConnections() throws {
        let path = try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath(),
                                                        logger: QuietLogger(maxLevel: .warning))
        let first = try XCTUnwrap(mintToken(label: "command-A"))
        let second = try XCTUnwrap(mintToken(label: "command-B"))
        let hello = #"{"jsonrpc":"2.0","id":2,"method":"actionui.hello"}"#

        // Each connection authenticates once, then sends no token, as a long-lived client may.
        let revoked = try TestSocketClient(path: path, timeoutSeconds: 10)
        XCTAssertNotNil(try XCTUnwrap(exchangeJSON(revoked,
            #"{"jsonrpc":"2.0","id":1,"method":"actionui.hello","params":{"token":"\#(first)"}}"#))["result"])
        XCTAssertNotNil(try XCTUnwrap(exchangeJSON(revoked, hello))["result"], "remembered without the token")
        let kept = try TestSocketClient(path: path, timeoutSeconds: 10)
        XCTAssertNotNil(try XCTUnwrap(exchangeJSON(kept,
            #"{"jsonrpc":"2.0","id":1,"method":"actionui.hello","params":{"token":"\#(second)"}}"#))["result"])

        "command-A".withCString { actionUIRemoteRevokeTokensWithLabel($0) }

        XCTAssertNotNil(try XCTUnwrap(exchangeJSON(kept, hello))["result"], "command-B's connection keeps working")
        let refused = try XCTUnwrap(exchangeJSON(revoked, hello))
        XCTAssertEqual((refused["error"] as? [String: Any])?["code"] as? Int, 1006,
                       "command-A's connection is no longer authenticated")
        let again = try XCTUnwrap(exchangeJSON(revoked,
            #"{"jsonrpc":"2.0","id":3,"method":"actionui.hello","params":{"token":"\#(first)"}}"#))
        XCTAssertEqual((again["error"] as? [String: Any])?["code"] as? Int, 1006, "nor with the withdrawn token")
        let renewed = try XCTUnwrap(exchangeJSON(revoked,
            #"{"jsonrpc":"2.0","id":4,"method":"actionui.hello","params":{"token":"\#(second)"}}"#))
        XCTAssertNotNil(renewed["result"], "a live token authenticates the same connection again")

        // revokeToken, one token by value, does the same.
        ActionUIRemoteServer.shared?.revokeToken(second)
        let afterOne = try XCTUnwrap(exchangeJSON(kept, hello))
        XCTAssertEqual((afterOne["error"] as? [String: Any])?["code"] as? Int, 1006)
    }

    func testLimitsSetThroughCReachTheNextSharedServer() throws {
        let defaults = ActionUIRemoteServer.sharedLimits
        defer {
            _ = actionUIRemoteSetLimits(defaults.connections, defaults.authenticationTimeout, defaults.unauthenticatedLargeLines)
        }
        XCTAssertEqual(defaults.connections, 64)
        XCTAssertEqual(defaults.authenticationTimeout, 30)
        XCTAssertEqual(defaults.unauthenticatedLargeLines, 8)
        XCTAssertFalse(actionUIRemoteSetLimits(0, 30, 8), "at least one connection")
        XCTAssertFalse(actionUIRemoteSetLimits(64, -1, 8), "no negative timeout")
        XCTAssertFalse(actionUIRemoteSetLimits(64, .nan, 8), "no timeout that is not a number")
        XCTAssertFalse(actionUIRemoteSetLimits(64, 30, -1), "no negative count")
        XCTAssertEqual(ActionUIRemoteServer.sharedLimits.connections, 64, "a refusal changes nothing")

        XCTAssertTrue(actionUIRemoteSetLimits(5, 2.5, 1))
        try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath(), logger: QuietLogger(maxLevel: .warning))
        let shared = try XCTUnwrap(ActionUIRemoteServer.shared)
        XCTAssertEqual(shared.connectionLimit, 5)
        XCTAssertEqual(shared.authenticationTimeout, 2.5)
        XCTAssertEqual(shared.unauthenticatedLargeLineLimit, 1)
    }

    func testThePolicyIsToldWhichTokenACallCameWith() throws {
        let path = try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath(),
                                                        logger: QuietLogger(maxLevel: .warning))
        let job = try XCTUnwrap(mintToken(label: "job-1"))
        final class Labels { var values: [String] = [] }
        let labels = Labels()
        ActionUIRemoteServer.shared?.setMethodPolicy { call in
            labels.values.append(call.tokenLabel ?? "none")
            return call.tokenLabel != "job-1" || call.method == "actionui.hello"
        }
        let client = try TestSocketClient(path: path, timeoutSeconds: 10)
        let hello = try XCTUnwrap(exchangeJSON(client,
            #"{"jsonrpc":"2.0","id":1,"method":"actionui.hello","params":{"token":"\#(job)"}}"#))
        XCTAssertNotNil(hello["result"])
        let windows = try XCTUnwrap(exchangeJSON(client, #"{"jsonrpc":"2.0","id":2,"method":"actionui.listWindows"}"#))
        XCTAssertEqual((windows["error"] as? [String: Any])?["code"] as? Int, 1004, "this job's token may only say hello")
        XCTAssertEqual(labels.values, ["job-1", "job-1"])
    }

    func testAScopedTokenReachesOnlyItsWindowsAndThePreset() throws {
        let path = try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath(),
                                                        logger: QuietLogger(maxLevel: .warning))
        let mine = UUID().uuidString
        let other = UUID().uuidString
        for uuid in [mine, other] {
            _ = try ActionUIModel.shared.loadDescription(from: ["id": 1, "type": "VStack", "children": [
                ["id": 2, "type": "TextField", "properties": ["title": "Name"]]]], windowUUID: uuid)
        }
        defer {
            ActionUIModel.shared.removeWindow(mine)
            ActionUIModel.shared.removeWindow(other)
        }
        var buffer = [CChar](repeating: 0, count: 128)
        XCTAssertFalse("job".withCString { label in #"{"not":"a list"}"#.withCString { actionUIRemoteMintScopedToken(label, $0, true, &buffer, buffer.count) } },
                       "the windows must be a JSON array of strings")
        let windowsJSON = #"[""# + mine + #""]"#
        XCTAssertTrue("job".withCString { label in windowsJSON.withCString { actionUIRemoteMintScopedToken(label, $0, true, &buffer, buffer.count) } })
        let scoped = string(fromCBuffer: buffer)

        let client = try TestSocketClient(path: path, timeoutSeconds: 10)
        let hello = try XCTUnwrap(exchangeJSON(client,
            #"{"jsonrpc":"2.0","id":1,"method":"actionui.hello","params":{"token":"\#(scoped)"}}"#))
        XCTAssertEqual((hello["result"] as? [String: Any])?["windows"] as? [String], [mine], "hello lists only its window")
        let windows = try XCTUnwrap(exchangeJSON(client, #"{"jsonrpc":"2.0","id":2,"method":"actionui.listWindows"}"#))
        XCTAssertEqual(windows["result"] as? [String], [mine])
        let theirs = try XCTUnwrap(exchangeJSON(client,
            #"{"jsonrpc":"2.0","id":3,"method":"actionui.getValue","params":{"window":"\#(other)","viewID":2}}"#))
        XCTAssertEqual((theirs["error"] as? [String: Any])?["code"] as? Int, 1001, "another window is unknown to it")
        let ours = try XCTUnwrap(exchangeJSON(client,
            #"{"jsonrpc":"2.0","id":4,"method":"actionui.setValue","params":{"window":"\#(mine)","viewID":2,"value":"set"}}"#))
        XCTAssertEqual(ours["result"] as? Bool, true)
        let insert = try XCTUnwrap(exchangeJSON(client,
            #"{"jsonrpc":"2.0","id":5,"method":"actionui.insertElement","params":{"window":"\#(mine)","parentID":1,"element":{"type":"Text"}}}"#))
        XCTAssertEqual((insert["error"] as? [String: Any])?["code"] as? Int, 1004, "outside the preset")

        // The host's start-up token has no scope: it sees both windows.
        let host = try TestSocketClient(path: path, timeoutSeconds: 10)
        let all = try XCTUnwrap(exchangeJSON(host,
            #"{"jsonrpc":"2.0","id":1,"method":"actionui.listWindows","params":{"#  + (try tokenParam()) + "}}"))
        let listed = Set(all["result"] as? [String] ?? [])
        XCTAssertTrue(listed.isSuperset(of: [mine, other]), "\(listed)")

        // A scope of windows only: the full method set, in its own window.
        XCTAssertTrue("job-w".withCString { label in windowsJSON.withCString { actionUIRemoteMintScopedToken(label, $0, false, &buffer, buffer.count) } })
        let windowsOnly = string(fromCBuffer: buffer)
        let structural = try TestSocketClient(path: path, timeoutSeconds: 10)
        let insertOwn = try XCTUnwrap(exchangeJSON(structural,
            #"{"jsonrpc":"2.0","id":1,"method":"actionui.insertElement","params":{"token":"\#(windowsOnly)","window":"\#(mine)","parentID":1,"element":{"type":"Text","id":9}}}"#))
        XCTAssertNil(insertOwn["error"], "\(insertOwn)")
        let insertOther = try XCTUnwrap(exchangeJSON(structural,
            #"{"jsonrpc":"2.0","id":2,"method":"actionui.insertElement","params":{"window":"\#(other)","parentID":1,"element":{"type":"Text","id":9}}}"#))
        XCTAssertEqual((insertOther["error"] as? [String: Any])?["code"] as? Int, 1001)
        // An empty set reaches no window.
        XCTAssertTrue("job-none".withCString { label in "[]".withCString { actionUIRemoteMintScopedToken(label, $0, false, &buffer, buffer.count) } })
        let nothing = string(fromCBuffer: buffer)
        let empty = try TestSocketClient(path: path, timeoutSeconds: 10)
        let none = try XCTUnwrap(exchangeJSON(empty,
            #"{"jsonrpc":"2.0","id":1,"method":"actionui.listWindows","params":{"token":"\#(nothing)"}}"#))
        XCTAssertEqual(none["result"] as? [String], [])

        // Revoking the scoped token takes its scope with it.
        "job".withCString { actionUIRemoteRevokeTokensWithLabel($0) }
        let after = try XCTUnwrap(exchangeJSON(client, #"{"jsonrpc":"2.0","id":6,"method":"actionui.listWindows"}"#))
        XCTAssertEqual((after["error"] as? [String: Any])?["code"] as? Int, 1006)
    }

    func testTheCMethodPolicyAndPreset() throws {
        XCTAssertFalse(actionUIRemoteSetMethodPolicy(cPolicyForTests, nil), "no server")
        XCTAssertFalse(actionUIRemoteSetMethodPolicyValuesOnly(), "no server")
        let client = try startedServerAndClient()
        let recorder = CHostMethodRecorder()
        XCTAssertTrue(actionUIRemoteSetMethodPolicy(cPolicyForTests, Unmanaged.passUnretained(recorder).toOpaque()))
        let refused = try XCTUnwrap(exchangeJSON(client, #"{"jsonrpc":"2.0","id":1,"method":"actionui.listWindows"}"#))
        XCTAssertEqual((refused["error"] as? [String: Any])?["code"] as? Int, 1004)
        XCTAssertNotNil(try XCTUnwrap(exchangeJSON(client, #"{"jsonrpc":"2.0","id":2,"method":"actionui.hello"}"#))["result"])
        XCTAssertEqual(recorder.calls, ["actionui.listWindows|host", "actionui.hello|host"])

        XCTAssertTrue(actionUIRemoteSetMethodPolicyValuesOnly())
        XCTAssertNotNil(try XCTUnwrap(exchangeJSON(client, #"{"jsonrpc":"2.0","id":3,"method":"actionui.listWindows"}"#))["result"])
        let insert = try XCTUnwrap(exchangeJSON(client,
            #"{"jsonrpc":"2.0","id":4,"method":"actionui.insertElement","params":{"window":"none","parentID":1,"element":{"type":"Text"}}}"#))
        XCTAssertEqual((insert["error"] as? [String: Any])?["code"] as? Int, 1004)
        XCTAssertTrue("actionui.getValue".withCString { actionUIRemoteIsValuesOnlyMethod($0) })
        XCTAssertFalse("actionui.insertElement".withCString { actionUIRemoteIsValuesOnlyMethod($0) })
        XCTAssertFalse(actionUIRemoteIsValuesOnlyMethod(nil))

        XCTAssertTrue(actionUIRemoteSetMethodPolicy(nil, nil))
        let open = try XCTUnwrap(exchangeJSON(client,
            #"{"jsonrpc":"2.0","id":5,"method":"actionui.insertElement","params":{"window":"none","parentID":1,"element":{"type":"Text"}}}"#))
        XCTAssertNotEqual((open["error"] as? [String: Any])?["code"] as? Int, 1004, "no policy: it reaches the method (which reports the unknown window)")
    }

    func testTheCFaceRefusesWhatItCannotHonor() throws {
        // Nothing running: every entry point reports failure rather than pretending.
        XCTAssertNil(mintToken(label: "command-A"))
        XCTAssertFalse("t".withCString { token in "l".withCString { actionUIRemoteAddToken(token, $0) } })
        XCTAssertFalse(actionUIRemoteSetRequiresToken(true))
        "command-A".withCString { actionUIRemoteRevokeTokensWithLabel($0) }   // must not crash

        try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath(),
                                             logger: QuietLogger(maxLevel: .warning))
        XCTAssertNil(mintToken(label: ""), "a grant nothing can name is a grant nothing can withdraw")
        XCTAssertFalse("".withCString { token in "l".withCString { actionUIRemoteAddToken(token, $0) } })
        XCTAssertFalse("t".withCString { token in "".withCString { actionUIRemoteAddToken(token, $0) } })
        XCTAssertEqual(ActionUIRemoteServer.shared?.tokenLabels, ["host"], "nothing was registered")

        // A buffer smaller than the token is a failure, never a truncation.
        var tooSmall = [CChar](repeating: 0x7f, count: 64)
        XCTAssertFalse("command-A".withCString { actionUIRemoteMintToken($0, &tooSmall, tooSmall.count) })
        XCTAssertTrue(tooSmall.allSatisfy { $0 == 0x7f }, "nothing was written")
        XCTAssertEqual(ActionUIRemoteServer.shared?.tokenLabels, ["host"], "and nothing was registered")
    }

    func testAddTokenRegistersWhatTheCallerMinted() throws {
        let path = try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath(),
                                                        logger: QuietLogger(maxLevel: .warning))
        let mine = "a-token-of-my-own"
        XCTAssertTrue(mine.withCString { token in
            "command-A".withCString { actionUIRemoteAddToken(token, $0) }
        })
        let client = try TestSocketClient(path: path, timeoutSeconds: 10)
        XCTAssertNotNil(try XCTUnwrap(exchangeJSON(client,
            #"{"jsonrpc":"2.0","id":1,"method":"actionui.hello","params":{"token":"\#(mine)"}}"#))["result"])
    }

    func testSetRequiresTokenTurnsTheRequirementOff() throws {
        let path = try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath(),
                                                        logger: QuietLogger(maxLevel: .warning))
        // Prove the requirement is on before turning it off, or the second half proves nothing.
        let refused = try TestSocketClient(path: path, timeoutSeconds: 10)
        XCTAssertEqual((try XCTUnwrap(exchangeJSON(refused,
            #"{"jsonrpc":"2.0","id":1,"method":"actionui.hello","params":{}}"#))["error"]
                        as? [String: Any])?["code"] as? Int, 1006)

        XCTAssertTrue(actionUIRemoteSetRequiresToken(false))
        let allowed = try TestSocketClient(path: path, timeoutSeconds: 10)
        XCTAssertNotNil(try XCTUnwrap(exchangeJSON(allowed,
            #"{"jsonrpc":"2.0","id":1,"method":"actionui.hello","params":{}}"#))["result"])
    }

    func testUnexportTokenLeavesTheGrantButEmptiesTheEnvironment() throws {
        // Through the C entry point, because that is the pair OMC uses and only that path
        // captures the minted token where actionUIRemoteServerToken() can still find it.
        let path = temporarySocketPath()
        XCTAssertTrue(path.withCString { actionUIRemoteStartServer($0, nil, nil) })
        let exported = try XCTUnwrap(Self.environmentToken(), "starting exports one")

        XCTAssertTrue(actionUIRemoteUnexportToken(), "there was a variable to remove")
        XCTAssertNil(Self.environmentToken(), "nothing spawned afterwards inherits it")
        XCTAssertFalse(actionUIRemoteUnexportToken(), "and there is nothing left to remove")

        // The grant survives, and the C accessor is the only way left to read it - which is
        // exactly why OMC may unexport without losing its own handle on the host token.
        XCTAssertEqual(actionUIRemoteServerToken().map { String(cString: $0) }, exported)
        let client = try TestSocketClient(path: path, timeoutSeconds: 10)
        XCTAssertNotNil(try XCTUnwrap(exchangeJSON(client,
            #"{"jsonrpc":"2.0","id":1,"method":"actionui.hello","params":{"token":"\#(exported)"}}"#))["result"])
    }

    func testMakeTokenIsRandomAndLongEnough() {
        let tokens = (0..<64).map { _ in ActionUIRemoteServer.makeToken() }
        XCTAssertEqual(Set(tokens).count, tokens.count, "64 tokens, 64 distinct values")
        for token in tokens {
            XCTAssertEqual(token.count, 64, "32 bytes, hex encoded")
            XCTAssertNil(token.rangeOfCharacter(from: CharacterSet(charactersIn: "0123456789abcdef").inverted))
        }
    }

    func testManyTokensAreLiveAtOnceAndRevokeIndependently() throws {
        try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath())
        let shared = try XCTUnwrap(ActionUIRemoteServer.shared)
        // The shape OMC needs: one grant per command, withdrawn when that command ends.
        for index in 0..<4 {
            shared.addToken(ActionUIRemoteServer.makeToken(), label: "command\(index)")
        }
        XCTAssertEqual(shared.tokenLabels, ["command0", "command1", "command2", "command3", "host"])
        shared.revokeTokens(label: "command2")
        XCTAssertEqual(shared.tokenLabels, ["command0", "command1", "command3", "host"])
    }

    // MARK: - The C face for host extension methods

    /// Start a server and return a client already authenticated with the start-up token.
    private func startedServerAndClient() throws -> TestSocketClient {
        let path = try ActionUIRemoteServer.startShared(socketPath: temporarySocketPath(),
                                                        logger: QuietLogger(maxLevel: .warning))
        let client = try TestSocketClient(path: path, timeoutSeconds: 10)
        let token = try tokenParam()
        let hello = try XCTUnwrap(exchangeJSON(client,
            #"{"jsonrpc":"2.0","id":0,"method":"actionui.hello","params":{"# + token + "}}"))
        XCTAssertNotNil(hello["result"], "the client should be authenticated")
        return client
    }

    func testACHostMethodIsServedWithItsParamsAndContext() throws {
        let client = try startedServerAndClient()
        let recorder = CHostMethodRecorder()
        let context = Unmanaged.passUnretained(recorder).toOpaque()
        XCTAssertTrue("host.echo".withCString { actionUIRemoteRegisterMethod($0, cHostMethodForTests, context) })

        let hello = try XCTUnwrap(exchangeJSON(client, #"{"jsonrpc":"2.0","id":1,"method":"actionui.hello"}"#))
        let methods = (hello["result"] as? [String: Any])?["methods"] as? [String] ?? []
        XCTAssertTrue(methods.contains("host.echo"), "a C method is listed like any other: \(methods)")

        // Sending the token again on this request also checks that it is removed before the C
        // method sees the params.
        let token = try tokenParam()
        let reply = try XCTUnwrap(exchangeJSON(client,
            #"{"jsonrpc":"2.0","id":2,"method":"host.echo","params":{"a":[1,"two",null],"# + token + "}}"))
        let result = try XCTUnwrap(reply["result"] as? [String: Any], "reply: \(reply)")
        XCTAssertEqual(result["method"] as? String, "host.echo")
        let echoed = try XCTUnwrap(result["params"] as? [String: Any])
        XCTAssertEqual(echoed.keys.sorted(), ["a"], "the token must not reach a C method")
        let list = try XCTUnwrap(echoed["a"] as? [Any])
        XCTAssertEqual(list.count, 3)
        XCTAssertEqual(list[0] as? Int, 1)
        XCTAssertEqual(list[1] as? String, "two")
        XCTAssertTrue(list[2] is NSNull)

        XCTAssertEqual(recorder.calls, ["host.echo"], "recorded through the context, so it came back unchanged")

        let noParams = try XCTUnwrap(exchangeJSON(client, #"{"jsonrpc":"2.0","id":3,"method":"host.echo"}"#))
        XCTAssertEqual(((noParams["result"] as? [String: Any])?["params"] as? [String: Any])?.count, 0,
                       "no params arrive as an empty object")
    }

    func testACHostMethodAnswersWithItsErrorOrANullResult() throws {
        let client = try startedServerAndClient()
        let recorder = CHostMethodRecorder()
        let context = Unmanaged.passUnretained(recorder).toOpaque()
        XCTAssertTrue("host.fail".withCString { actionUIRemoteRegisterMethod($0, cHostMethodForTests, context) })
        XCTAssertTrue("host.null".withCString { actionUIRemoteRegisterMethod($0, cHostMethodForTests, context) })

        let failed = try XCTUnwrap(exchangeJSON(client, #"{"jsonrpc":"2.0","id":1,"method":"host.fail"}"#))
        let error = try XCTUnwrap(failed["error"] as? [String: Any])
        XCTAssertEqual(error["code"] as? Int, 1004)
        XCTAssertEqual(error["message"] as? String, "refused on purpose")
        XCTAssertEqual((error["data"] as? [String: Any])?["why"] as? String, "test")
        XCTAssertNil(failed["result"])

        let null = try XCTUnwrap(exchangeJSON(client, #"{"jsonrpc":"2.0","id":2,"method":"host.null"}"#))
        XCTAssertTrue(null.keys.contains("result"))
        XCTAssertTrue(null["result"] is NSNull)
        XCTAssertNil(null["error"])
    }

    func testAMalformedCReplyIsAnInternalError() throws {
        let client = try startedServerAndClient()
        let recorder = CHostMethodRecorder()
        let context = Unmanaged.passUnretained(recorder).toOpaque()
        let malformed = ["host.noReply", "host.notJSON", "host.notObject", "host.neither", "host.badError"]
        for name in malformed {
            XCTAssertTrue(name.withCString { actionUIRemoteRegisterMethod($0, cHostMethodForTests, context) })
        }
        for (index, name) in malformed.enumerated() {
            let reply = try XCTUnwrap(exchangeJSON(client,
                #"{"jsonrpc":"2.0","id":\#(index),"method":"\#(name)"}"#))
            XCTAssertEqual((reply["error"] as? [String: Any])?["code"] as? Int, -32603, "\(name): \(reply)")
            XCTAssertNil(reply["result"], name)
        }
        XCTAssertEqual(recorder.calls, malformed, "each was called, once")
    }

    func testCRegistrationRefusesReservedAndBareNamesAndANullCallback() throws {
        // Nothing running: nothing to register on.
        XCTAssertFalse("host.early".withCString { actionUIRemoteRegisterMethod($0, cHostMethodForTests, nil) })
        XCTAssertFalse("host.early".withCString { actionUIRemoteUnregisterMethod($0) })

        let client = try startedServerAndClient()
        for name in ["actionui.hello", "actionui.newThing", "bare", ".x", "x.", ""] {
            XCTAssertFalse(name.withCString { actionUIRemoteRegisterMethod($0, cHostMethodForTests, nil) }, name)
            XCTAssertFalse(name.withCString { actionUIRemoteUnregisterMethod($0) }, name)
        }
        XCTAssertFalse(actionUIRemoteRegisterMethod(nil, cHostMethodForTests, nil))
        XCTAssertFalse("host.nil".withCString { actionUIRemoteRegisterMethod($0, nil, nil) })
        XCTAssertFalse(actionUIRemoteUnregisterMethod(nil))

        // The built-in is untouched by the refused attempts.
        let hello = try XCTUnwrap(exchangeJSON(client, #"{"jsonrpc":"2.0","id":1,"method":"actionui.hello"}"#))
        XCTAssertEqual((hello["result"] as? [String: Any])?["protocolVersion"] as? Int,
                       ActionUIRemoteServer.protocolVersion)
        let nilMethod = try XCTUnwrap(exchangeJSON(client, #"{"jsonrpc":"2.0","id":2,"method":"host.nil"}"#))
        XCTAssertEqual((nilMethod["error"] as? [String: Any])?["code"] as? Int, -32601)
    }

    func testAnUnregisteredCMethodIsNotFoundAndAStopDropsTheRest() throws {
        let client = try startedServerAndClient()
        XCTAssertTrue("host.null".withCString { actionUIRemoteRegisterMethod($0, cHostMethodForTests, nil) })
        XCTAssertTrue("host.null".withCString { actionUIRemoteUnregisterMethod($0) })
        XCTAssertTrue("host.never".withCString { actionUIRemoteUnregisterMethod($0) },
                      "removing a name nothing has is not an error")
        let gone = try XCTUnwrap(exchangeJSON(client, #"{"jsonrpc":"2.0","id":1,"method":"host.null"}"#))
        XCTAssertEqual((gone["error"] as? [String: Any])?["code"] as? Int, -32601)

        XCTAssertTrue("host.null".withCString { actionUIRemoteRegisterMethod($0, cHostMethodForTests, nil) })
        actionUIRemoteStopServer()
        let fresh = try startedServerAndClient()
        let afterRestart = try XCTUnwrap(exchangeJSON(fresh, #"{"jsonrpc":"2.0","id":2,"method":"host.null"}"#))
        XCTAssertEqual((afterRestart["error"] as? [String: Any])?["code"] as? Int, -32601,
                       "a restarted server starts without the host's methods")
    }

    /// A request already queued for the main thread when the host stops the server must not
    /// reach the C method: the host may free the context as soon as the stop returns.
    func testACMethodIsNotCalledAfterAStopOnTheMainThread() throws {
        let client = try startedServerAndClient()
        let recorder = CHostMethodRecorder()
        let context = Unmanaged.passUnretained(recorder).toOpaque()
        XCTAssertTrue("host.echo".withCString { actionUIRemoteRegisterMethod($0, cHostMethodForTests, context) })

        // The main thread is busy here, so the request waits on the main queue.
        client.write(#"{"jsonrpc":"2.0","id":1,"method":"host.echo"}"# + "\n")
        usleep(300_000)
        actionUIRemoteStopServer()

        let drained = expectation(description: "main queue ran")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { drained.fulfill() }
        wait(for: [drained], timeout: 5)
        XCTAssertEqual(recorder.calls, [], "the method ran after the server stopped")
    }

    /// Send a notification, then a request, and return the single line that comes back.
    private func exchangeAfterNotification(_ client: TestSocketClient,
                                           notification: String, then request: String) -> [String: Any]? {
        let box = ResultBox<String>()
        let done = expectation(description: "reply")
        clientQueue.async {
            client.write(notification + "\n")
            client.write(request + "\n")
            box.value = client.readLine()
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        guard let text = box.value, let data = text.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// Like exchangeJSON but returns whatever JSON came back, array or object.
    private func exchangeRaw(_ client: TestSocketClient, _ line: String) -> Any? {
        let box = ResultBox<String>()
        let done = expectation(description: "reply")
        clientQueue.async {
            client.write(line + "\n")
            box.value = client.readLine()
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        guard let text = box.value, let data = text.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    /// Send one line and read the reply, with the client on a background queue while the main
    /// run loop is pumped: the server hops every request to the main queue, so a blocking read
    /// on main would starve it and every request would come back 1005.
    private func exchangeJSON(_ client: TestSocketClient, _ line: String) -> [String: Any]? {
        let box = ResultBox<String>()
        let done = expectation(description: "reply")
        clientQueue.async {
            client.write(line + "\n")
            box.value = client.readLine()
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        guard let text = box.value, let data = text.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}

#endif
