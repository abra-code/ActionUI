// Tests/Runtime/LinkOpenerTests.swift
/*
 Tests for opening an address in another app on GTK (LinkOpener): the app is started with an
 environment without the remote server's address and token; a Link and a link in a Text open
 through it, and only what the trust policy allows; a host can name more variables.
*/

import XCTest
import CAdwaita
import Glibc
@testable import ActionUI

@MainActor
final class LinkOpenerTests: XCTestCase {
    private var windowUUID = ""
    private var windows: [AdwaitaWindow] = []
    private var opened: [String] = []
    private var leftToGTK = 0
    private var savedLaunch: (@MainActor (String, WidgetPointer) -> Void)?
    private var savedNames: Set<String> = []

    override func setUp() async throws {
        try AdwaitaTestHost.initialize()
        ActionUIRegistry.shared.loadBuiltIns()
        windowUUID = "link-opener-\(name)"
        opened = []
        leftToGTK = 0
        savedLaunch = LinkOpener.launch
        savedNames = LinkOpener.environmentNotPassedOn
        LinkOpener.launch = { [weak self] uri, _ in self?.opened.append(uri) }
    }

    override func tearDown() async throws {
        if let savedLaunch { LinkOpener.launch = savedLaunch }
        LinkOpener.environmentNotPassedOn = savedNames
        ActionUIModel.shared.trustPolicy = DefaultTrustPolicy()
        windows = []
        AdwaitaTestHost.drainMainLoop()
        ActionUIModel.shared.windowModels[windowUUID] = nil
        ActionUIRegistry.shared.loadBuiltIns()
    }

    private func render(_ json: String) throws -> RenderNode {
        _ = try ActionUIModel.shared.loadDescription(from: Data(json.utf8), format: "json", windowUUID: windowUUID)
        let window = AdwaitaWindow(windowModel: try XCTUnwrap(ActionUIModel.shared.windowModels[windowUUID]))
        windows.append(window)
        return try XCTUnwrap(window.root)
    }

    /// The names of the variables a launch context of `widget` starts an app with.
    private func names(for widget: WidgetPointer) -> Set<String> {
        let context = LinkOpener.launchContext(for: widget)
        defer { g_object_unref(UnsafeMutableRawPointer(context)) }
        return Set(LinkOpener.environment(of: context).map { String($0.prefix(while: { $0 != "=" })) })
    }

    /// Counts in `leftToGTK` each "activate-link" the renderer's handler did not stop: a handler
    /// connected after it, which runs before GTK's own and only if GTK's would run too. (The
    /// signal's result cannot tell: GTK's own handler also says it handled the link.)
    private func watchLinks(ofLabel label: WidgetPointer) {
        connectLinkSignal(UnsafeMutableRawPointer(label)) { [weak self] _ in
            self?.leftToGTK += 1
            return true
        }
    }

    /// The same for a GtkLinkButton.
    private func watchLinks(ofButton button: WidgetPointer) {
        connectBooleanSignal(UnsafeMutableRawPointer(button), "activate-link") { [weak self] in
            self?.leftToGTK += 1
            return true
        }
    }

    /// Emits a GtkLabel's "activate-link" for `uri`, as a click on the link does; returns whether
    /// a handler said it handled it.
    private func activateLink(_ uri: String, on label: WidgetPointer) -> Bool {
        var values = [GValue(), GValue()]
        g_value_init(&values[0], gtk_label_get_type())
        g_value_set_object(&values[0], UnsafeMutableRawPointer(label))
        g_value_init(&values[1], GType(16 << 2))   // G_TYPE_STRING
        g_value_set_string(&values[1], uri)
        var handled = GValue()
        g_value_init(&handled, GType(5 << 2))      // G_TYPE_BOOLEAN
        g_signal_emitv(&values, g_signal_lookup("activate-link", gtk_label_get_type()), 0, &handled)
        let result = g_value_get_boolean(&handled) != 0
        g_value_unset(&values[0])
        g_value_unset(&values[1])
        g_value_unset(&handled)
        return result
    }

    func testTheOpenedAppGetsNoRemoteServerVariables() throws {
        let node = try render(#"{"type": "Link", "id": 1, "properties": {"title": "Docs", "url": "https://example.com"}}"#)
        XCTAssertEqual(LinkOpener.environmentNotPassedOn, ["ACTIONUI_REMOTE_ENDPOINT", "ACTIONUI_REMOTE_TOKEN"])
        setenv("ACTIONUI_REMOTE_ENDPOINT", "/tmp/actionui-test.sock", 1)
        setenv("ACTIONUI_REMOTE_TOKEN", "secret-token", 1)
        setenv("ACTIONUI_LINK_OPENER_TEST", "kept", 1)
        setenv("ACTIONUI_LINK_OPENER_SECRET", "host-secret", 1)
        defer {
            unsetenv("ACTIONUI_REMOTE_ENDPOINT")
            unsetenv("ACTIONUI_REMOTE_TOKEN")
            unsetenv("ACTIONUI_LINK_OPENER_TEST")
            unsetenv("ACTIONUI_LINK_OPENER_SECRET")
        }
        var passed = names(for: node.widget)
        XCTAssertFalse(passed.contains("ACTIONUI_REMOTE_ENDPOINT"))
        XCTAssertFalse(passed.contains("ACTIONUI_REMOTE_TOKEN"))
        XCTAssertTrue(passed.contains("ACTIONUI_LINK_OPENER_TEST"), "the rest of the environment is passed on")
        XCTAssertTrue(passed.contains("ACTIONUI_LINK_OPENER_SECRET"))
        XCTAssertTrue(passed.contains("PATH"))
        // The process's own environment is untouched: the programs the host starts itself get them.
        XCTAssertEqual(getenv("ACTIONUI_REMOTE_TOKEN").map { String(cString: $0) }, "secret-token")

        LinkOpener.environmentNotPassedOn.insert("ACTIONUI_LINK_OPENER_SECRET")
        passed = names(for: node.widget)
        XCTAssertFalse(passed.contains("ACTIONUI_LINK_OPENER_SECRET"), "a host's own name")
        XCTAssertFalse(passed.contains("ACTIONUI_REMOTE_TOKEN"))
    }

    func testALinkOpensThroughTheOpenerAndGTKDoesNot() throws {
        let node = try render(#"{"type": "Link", "id": 1, "properties": {"title": "Docs", "url": "https://example.com/docs"}}"#)
        watchLinks(ofButton: node.widget)
        AdwaitaTestHost.emit("clicked", on: UnsafeMutableRawPointer(node.widget))
        XCTAssertEqual(opened, ["https://example.com/docs"])
        XCTAssertEqual(leftToGTK, 0, "GTK's own handler does not run")
        XCTAssertNotEqual(gtk_link_button_get_visited(OpaquePointer(node.widget)), 0)
    }

    func testARefusedLinkOpensNothing() throws {
        struct RefuseLinks: ActionUITrustPolicy {
            func allows(_ capability: ActionUICapability, for origin: JSONContentOrigin) -> Bool {
                if case .openLink = capability { return false }
                return DefaultTrustPolicy.allowsByDefault(capability, for: origin)
            }
        }
        ActionUIModel.shared.trustPolicy = RefuseLinks()
        let root = try render(#"""
            {"type": "VStack", "id": 1, "children": [
              {"type": "Link", "id": 2, "properties": {"title": "Docs", "url": "https://example.com/docs"}},
              {"type": "Text", "id": 3, "properties": {"markdown": "a [link](https://example.com/text)"}}]}
            """#)
        let link = try XCTUnwrap(root.childNodes[2])
        let text = try XCTUnwrap(root.childNodes[3])
        watchLinks(ofButton: link.widget)
        watchLinks(ofLabel: text.widget)
        AdwaitaTestHost.emit("clicked", on: UnsafeMutableRawPointer(link.widget))
        XCTAssertTrue(activateLink("https://example.com/text", on: text.widget))
        XCTAssertEqual(opened, [])
        XCTAssertEqual(leftToGTK, 0, "GTK's own handlers open nothing either")
        XCTAssertEqual(gtk_link_button_get_visited(OpaquePointer(link.widget)), 0)
    }

    func testALinkInATextOpensThroughTheOpener() throws {
        let node = try render(#"{"type": "Text", "id": 1, "properties": {"markdown": "a [link](https://example.com/text)"}}"#)
        watchLinks(ofLabel: node.widget)
        XCTAssertTrue(activateLink("https://example.com/text", on: node.widget))
        XCTAssertEqual(opened, ["https://example.com/text"])
        XCTAssertEqual(leftToGTK, 0, "GTK's own handler does not run")
    }

    func testTheOtherElementsOpenThroughTheOpener() throws {
        let node = try render(#"{"type": "Text", "id": 1, "properties": {"text": "x"}}"#)
        WebView.openURI("https://example.com/web", node.widget)
        TextEditor.openURI("mailto:a@example.com", node.widget)
        XCTAssertEqual(opened, ["https://example.com/web", "mailto:a@example.com"])
    }
}
