// ActionUISwiftUIApplicationTests/GuestAppTests.swift
// The SwiftUI App shell's C functions (ActionUIApp.h): the guest's windows, its start, and its
// lifecycle handlers, called as a guest calls them. The scenes themselves are checked in the
// simulator by the example guest app.

import XCTest
import SwiftUI
@testable import ActionUI
@testable import ActionUISwiftUIApplication

/// What the C handlers saw, in order. C function pointers cannot capture, so they write here.
nonisolated(unsafe) private var events: [String] = []

private final class RecordingLogger: ActionUILogger, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []
    var messages: [String] { lock.withLock { recorded } }
    func log(_ message: String, _ level: LoggerLevel) {
        lock.withLock { recorded.append(message) }
    }
}

@MainActor
final class GuestAppTests: XCTestCase {
    private var logger: RecordingLogger!
    private var savedResourceFolder: String?

    override func setUp() async throws {
        try await super.setUp()
        logger = RecordingLogger()
        ActionUIModel.shared.logger = logger
        savedResourceFolder = ActionUIResourceFolder.path
        ActionUIGuestApp.shared.resetForTesting()
        events = []
    }

    override func tearDown() async throws {
        ActionUIGuestApp.shared.resetForTesting()
        ActionUIResourceFolder.path = savedResourceFolder
        try await super.tearDown()
    }

    private var windows: [ActionUIGuestApp.Window] { ActionUIGuestApp.shared.windows }

    func testAWindowFromJSONIsPresentedAndReplacedByItsUUID() {
        actionUIAppLoadAndPresentWindowFromJSON(#"{"type": "Text", "id": 1}"#, "main", "Tides")
        actionUIAppLoadAndPresentWindowFromJSON(#"{"type": "Text", "id": 2}"#, "second", nil)
        XCTAssertEqual(windows.map(\.id), ["main", "second"])
        XCTAssertEqual(windows[0].title, "Tides")
        XCTAssertNil(windows[1].title)
        // The same UUID again replaces that window in its place: the first stays the main scene's.
        actionUIAppLoadAndPresentWindowFromJSON(#"{"type": "Text", "id": 3}"#, "main", "Tides 2")
        XCTAssertEqual(windows.map(\.id), ["main", "second"])
        XCTAssertEqual(windows[0].source, .json(#"{"type": "Text", "id": 3}"#))
        XCTAssertEqual(windows[0].title, "Tides 2")
    }

    func testAWindowByNameIsAFileAmongTheAppsResources() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("guest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let root = folder.appendingPathComponent("Root.json")
        try Data(#"{"type": "Text", "id": 1}"#.utf8).write(to: root)
        actionUIAppSetResourceFolder(folder.path)

        actionUIAppLoadAndPresentWindow("Root.json", "main", nil)
        XCTAssertEqual(windows.first?.source, .url(root))
        actionUIAppLoadAndPresentWindow(root.path, "byPath", nil)
        XCTAssertEqual(windows.last?.source, .url(root), "an absolute path is a file")
        actionUIAppLoadAndPresentWindow("https://example.com/ui.json", "remote", nil)
        XCTAssertEqual(windows.last?.source, .url(URL(string: "https://example.com/ui.json")!))

        actionUIAppLoadAndPresentWindow("Missing.json", "missing", nil)
        XCTAssertFalse(windows.contains { $0.id == "missing" })
        XCTAssertTrue(logger.messages.contains { $0.contains("'Missing.json' is not an address") }, "\(logger.messages)")
    }

    func testClosingAWindowTellsTheGuestFirst() {
        actionUIAppSetWindowWillCloseHandler { uuid in
            events.append("close " + String(cString: uuid!))
        }
        actionUIAppLoadAndPresentWindowFromJSON(#"{"type": "Text", "id": 1}"#, "main", nil)
        actionUIAppLoadAndPresentWindowFromJSON(#"{"type": "Text", "id": 2}"#, "second", nil)
        // As a scene leaves it: asked to open, or not shown on a one-window device.
        ActionUIGuestApp.shared.opening.insert("second")
        ActionUIGuestApp.shared.notShown.insert("second")
        actionUIAppCloseWindow("second")
        XCTAssertEqual(windows.map(\.id), ["main"])
        XCTAssertEqual(events, ["close second"])
        XCTAssertFalse(ActionUIGuestApp.shared.opening.contains("second"), "opened again, it opens anew")
        XCTAssertFalse(ActionUIGuestApp.shared.notShown.contains("second"), "opened again, it is warned about anew")
        actionUIAppCloseWindow("second")
        XCTAssertEqual(events, ["close second"], "a window closed already is not closed again")
        XCTAssertTrue(logger.messages.contains { $0.contains("no window 'second'") }, "\(logger.messages)")
    }

    func testAWindowTheCloseHandlerOpensAgainStays() {
        actionUIAppSetWindowWillCloseHandler { uuid in
            events.append("close " + String(cString: uuid!))
            actionUIAppLoadAndPresentWindowFromJSON(#"{"type": "Text", "id": 2}"#, "second", nil)
        }
        actionUIAppLoadAndPresentWindowFromJSON(#"{"type": "Text", "id": 1}"#, "main", nil)
        actionUIAppLoadAndPresentWindowFromJSON(#"{"type": "Text", "id": 2}"#, "second", nil)
        actionUIAppCloseWindow("second")
        XCTAssertEqual(events, ["close second"])
        XCTAssertEqual(windows.map(\.id), ["main", "second"])
    }

    func testAClosedWindowsModelGoesAfterTheTurnUnlessOpenedAgain() async {
        let json = #"{"type": "Text", "id": 1}"#
        // The model a window's view makes as it loads (not by loading: that fixes the configuration,
        // and the resource folder could not be set in the tests after this one).
        func load(_ uuid: String) {
            ActionUIModel.shared.windowModels[uuid] = WindowModel(windowUUID: uuid, logger: logger)
        }
        for uuid in ["closed", "reopened"] {
            actionUIAppLoadAndPresentWindowFromJSON(json, uuid, nil)
            load(uuid)
            actionUIAppCloseWindow(uuid)
            XCTAssertTrue(ActionUIModel.shared.hasWindow(uuid), "the model stays for this turn")
        }
        actionUIAppLoadAndPresentWindowFromJSON(json, "reopened", nil)
        let turn = expectation(description: "the next turn of the main queue")
        DispatchQueue.main.async { turn.fulfill() }
        await fulfillment(of: [turn], timeout: 5)
        XCTAssertFalse(ActionUIModel.shared.hasWindow("closed"))
        XCTAssertTrue(ActionUIModel.shared.hasWindow("reopened"), "the window opened again keeps its model")
        ActionUIModel.shared.removeWindow("reopened")
    }

    func testTheGuestStartsOnceThenWillFinishLaunching() {
        ActionUIGuestApp.start {
            events.append("start")
            actionUIAppSetWillFinishLaunchingHandler { events.append("willFinishLaunching") }
            actionUIAppSetDidFinishLaunchingHandler { events.append("didFinishLaunching") }
        }
        XCTAssertEqual(events, ["start", "willFinishLaunching"])
        ActionUIGuestApp.start { events.append("start again") }
        XCTAssertEqual(events, ["start", "willFinishLaunching"])
        XCTAssertTrue(logger.messages.contains { $0.contains("started already") }, "\(logger.messages)")
        // The first scene finishes the launch, once.
        ActionUIGuestApp.shared.sceneAppeared()
        ActionUIGuestApp.shared.sceneAppeared()
        XCTAssertEqual(events, ["start", "willFinishLaunching", "didFinishLaunching"])
    }

    func testTheLaunchFinishesBeforeTheAppFirstBecomesActive() {
        actionUIAppSetDidFinishLaunchingHandler { events.append("didFinishLaunching") }
        actionUIAppSetDidBecomeActiveHandler { events.append("didBecomeActive") }
        // On macOS the scene can be active before its first view appears.
        ActionUIGuestApp.shared.phaseChanged(from: .inactive, to: .active)
        ActionUIGuestApp.shared.sceneAppeared()
        XCTAssertEqual(events, ["didFinishLaunching", "didBecomeActive"])
    }

    func testTheScenePhaseReachesTheLifecycleHandlers() {
        actionUIAppSetWillBecomeActiveHandler { events.append("willBecomeActive") }
        actionUIAppSetDidBecomeActiveHandler { events.append("didBecomeActive") }
        actionUIAppSetWillResignActiveHandler { events.append("willResignActive") }
        actionUIAppSetDidResignActiveHandler { events.append("didResignActive") }
        let app = ActionUIGuestApp.shared
        app.phaseChanged(from: .background, to: .inactive)
        XCTAssertEqual(events, [], "coming back is active only once it is active")
        app.phaseChanged(from: .inactive, to: .active)
        XCTAssertEqual(events, ["willBecomeActive", "didBecomeActive"])
        events = []
        app.phaseChanged(from: .active, to: .inactive)
        XCTAssertEqual(events, ["willResignActive", "didResignActive"])
        events = []
        app.phaseChanged(from: .inactive, to: .background)
        XCTAssertEqual(events, [], "the background has no handler of its own")
        app.phaseChanged(from: .active, to: .background)
        XCTAssertEqual(events, ["willResignActive", "didResignActive"])
    }

    func testWhatTheShellDoesNotDoSaysSo() {
        actionUIAppRun()
        XCTAssertNil(actionUIAppRunAlert(nil))
        XCTAssertFalse(actionUIAppStartRemoteServer(nil))
        XCTAssertTrue(logger.messages.contains { $0.contains("actionUIAppRun: the SwiftUI App runs the app") }, "\(logger.messages)")
        XCTAssertTrue(logger.messages.contains { $0.contains("use actionUIPresentAlert") }, "\(logger.messages)")
    }
}
