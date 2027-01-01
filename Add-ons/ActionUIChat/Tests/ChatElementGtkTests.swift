// Add-ons/ActionUIChat/Tests/ChatElementGtkTests.swift
//
// The element on Linux, in a real application window: how the properties and the states reach the view, and the host's
// events. An application runs once in a process, so this is one scripted test, whose steps run on the application's
// main loop, with Chat under a wrapper that keeps each node. The view's own tests live in the ChatView repo.
// CHATVIEW_PICTURES names a folder for pictures of the window.

#if os(Linux)

import XCTest
import ActionUI
import ActionUIAdwaitaApplication
import CAdwaita
import ChatView
import Dispatch
import FoundationEssentials
import Glibc
import ActionUIChat
@testable import ActionUIChatCore

/// Chat with its nodes kept by element id.
private struct KeptChat: ActionUIAdwaitaElement {
    static var nodes: [Int: RenderNode] = [:]

    static var valueType: Any.Type { Chat.valueType }
    static var initialValue: (ViewModel) -> Any? { Chat.initialValue }
    static var initialStates: (ViewModel) -> [String: Any] { Chat.initialStates }
    static var hostOnlyStates: Set<String> { Chat.hostOnlyStates }
    static var parseStringValue: ((String, String?, any ActionUILogger) -> Any?)? { nil }
    static var serializeValueToString: ((Any, String?, any ActionUILogger) -> String?)? { nil }
    static var insertableContainers: [String: ContainerShape]? { nil }

    static func makeWidget(_ node: RenderNode) -> OpaquePointer {
        nodes[node.element.id] = node
        return Chat.makeWidget(node)
    }

    static func update(_ widget: OpaquePointer, _ node: RenderNode) {
        Chat.update(widget, node)
    }
}

/// Takes a message and never answers.
private final class SilentTransport: ChatTransport, @unchecked Sendable {
    let events = AsyncStream<ChatEvent> { _ in }
    func start() async {}
    func send(_ command: ChatCommand) async {}
    func stop() async {}
}

/// Asks for a permission before it answers a message.
private final class AskingTransport: ChatTransport, @unchecked Sendable {
    let events: AsyncStream<ChatEvent>
    private let continuation: AsyncStream<ChatEvent>.Continuation

    init() {
        (events, continuation) = AsyncStream.makeStream(of: ChatEvent.self)
    }

    func start() async {}

    func send(_ command: ChatCommand) async {
        switch command {
        case .prompt:
            continuation.yield(.toolCall(ToolCallModel(id: "call", title: "Run a command", kind: .execute, status: .pending, contentText: "",
                                                       rawInput: "{\n  \"command\": \"rm notes.txt\"\n}")))
            continuation.yield(.permissionRequest(PermissionRequest(id: "ask", toolCallID: "call", title: "May I remove notes.txt?", options: [
                .init(id: "once", name: "Allow", kind: .allowOnce), .init(id: "always", name: "Always allow", kind: .allowAlways),
                .init(id: "no", name: "Reject", kind: .rejectOnce),
            ])))
        case .permissionResponse(_, let option):
            continuation.yield(.toolCallUpdate(ToolCallUpdate(id: "call", status: option == "no" ? .failed : .completed)))
            continuation.yield(.messageStart(itemID: "answer", role: .agent))
            continuation.yield(.messageDelta(itemID: "answer", text: "The answer was \(option ?? "none")."))
            continuation.yield(.messageEnd(itemID: "answer", stopReason: "end_turn"))
        default:
            break
        }
    }

    func stop() async {
        continuation.finish()
    }
}

@MainActor
final class ChatElementGtkTests: XCTestCase {
    private typealias Widget = UnsafeMutablePointer<GtkWidget>
    private let windowUUID = "chat-element"
    private var stepsRun = false
    private var sent = 0
    private var sessions = 0
    private var attached = 0
    private var asked = 0
    /// What the next step waits for, at most ten seconds.
    private var awaited: () -> Bool = { true }

    private let document = """
        {"type": "VStack", "id": 9, "properties": {"spacing": 0}, "children": [
            {"type": "Text", "properties": {"text": "A saved conversation", "padding": 12}},
            {"type": "Chat", "id": 1, "properties": {
                "readOnly": true, "roles": {"local": {"label": "Me", "tint": "accent"}, "agent": {"label": "Agent", "tint": "secondary"}}
            }}
        ]}
        """

    private func content(_ items: [String]) -> String {
        "{\"version\": 2, \"items\": [\(items.joined(separator: ","))]}"
    }

    private func message(_ id: String, _ role: String, _ text: String) -> String {
        let quoted = String(decoding: try! JSONEncoder().encode(text), as: UTF8.self)
        return "{\"type\": \"message\", \"message\": {\"id\": \"\(id)\", \"role\": \"\(role)\", \"text\": \(quoted), \"isStreaming\": false}}"
    }

    private var chat: Widget? { view(1) }

    private func view(_ id: Int) -> Widget? {
        (KeptChat.nodes[id]?.state as? ChatElementState).map { Widget($0.view.widget) }
    }

    /// The widgets of a class below a widget.
    private func all(_ type: GType, below widget: Widget?) -> [Widget] {
        guard let widget else { return [] }
        if g_type_check_instance_is_a(UnsafeMutableRawPointer(widget).assumingMemoryBound(to: GTypeInstance.self), type) != 0 {
            return [widget]
        }
        var result: [Widget] = []
        var child = gtk_widget_get_first_child(widget)
        while let current = child {
            result += all(type, below: current)
            child = gtk_widget_get_next_sibling(current)
        }
        return result
    }

    /// The composer's field, the one text that can be edited.
    private func field(_ id: Int = 2) -> Widget? {
        all(gtk_text_view_get_type(), below: view(id)).first {
            gtk_text_view_get_editable(UnsafeMutableRawPointer($0).assumingMemoryBound(to: GtkTextView.self)) != 0
        }
    }

    private func button(_ title: String, _ id: Int = 2) -> Widget? {
        all(gtk_button_get_type(), below: view(id)).first {
            gtk_widget_get_tooltip_text($0).map { String(cString: $0) } == title && gtk_widget_get_visible($0) != 0
        }
    }

    private func expanders(_ id: Int) -> [Widget] {
        all(gtk_expander_get_type(), below: view(id))
    }

    private func type(_ text: String, _ id: Int = 2) {
        gtk_widget_grab_focus(field(id))
        let buffer = field(id).flatMap { gtk_text_view_get_buffer(UnsafeMutableRawPointer($0).assumingMemoryBound(to: GtkTextView.self)) }
        gtk_text_buffer_insert_interactive_at_cursor(buffer, text, -1, 1)
    }

    /// The text of each message, and of the composer at the end.
    private func texts(_ id: Int) -> [String] {
        all(gtk_text_view_get_type(), below: view(id)).map {
            let buffer = gtk_text_view_get_buffer(UnsafeMutableRawPointer($0).assumingMemoryBound(to: GtkTextView.self))
            var (start, end) = (GtkTextIter(), GtkTextIter())
            gtk_text_buffer_get_bounds(buffer, &start, &end)
            let text = gtk_text_buffer_get_text(buffer, &start, &end, 0)!
            defer { g_free(text) }
            return String(cString: text)
        }
    }

    /// An option of the permission card, by its text.
    private func option(_ title: String, _ id: Int) -> Widget? {
        all(gtk_button_get_type(), below: view(id)).first { labels($0) == [title] && gtk_widget_get_mapped($0) != 0 }
    }

    /// A chat that knows its server from JSON alone, in the place of the one before it.
    private func insertChat(_ id: Int, replacing old: Int, config: String, properties: String = "{}") {
        try! ActionUIModel.shared.removeElement(windowUUID: windowUUID, viewID: old)
        try! ActionUIModel.shared.insertElement(windowUUID: windowUUID, parentID: 9, json: "{\"type\": \"Chat\", \"id\": \(id), \"properties\": \(properties)}")
        ActionUIModel.shared.setElementStateFromString(windowUUID: windowUUID, viewID: id, key: "config", value: config)
        awaited = { [self] in button("Send", id) != nil && field(id).map { gtk_widget_is_sensitive($0) != 0 } == true }
    }

    /// The text of every label below a widget, without what is hidden.
    private func labels(_ widget: Widget?) -> [String] {
        guard let widget, gtk_widget_get_visible(widget) != 0 else { return [] }
        let instance = UnsafeMutableRawPointer(widget).assumingMemoryBound(to: GTypeInstance.self)
        // A closed search bar has labels that count as visible.
        if g_type_check_instance_is_a(instance, gtk_search_bar_get_type()) != 0, gtk_search_bar_get_search_mode(OpaquePointer(widget)) == 0 {
            return []
        }
        if g_type_check_instance_is_a(instance, gtk_label_get_type()) != 0 {
            return [String(cString: gtk_label_get_text(OpaquePointer(widget)))]
        }
        var result: [String] = []
        var child = gtk_widget_get_first_child(widget)
        while let current = child {
            result += labels(current)
            child = gtk_widget_get_next_sibling(current)
        }
        return result
    }

    /// The first scrolled window below a widget.
    private func scrolled(_ widget: Widget?) -> OpaquePointer? {
        guard let widget else { return nil }
        if g_type_check_instance_is_a(UnsafeMutableRawPointer(widget).assumingMemoryBound(to: GTypeInstance.self), gtk_scrolled_window_get_type()) != 0 {
            return OpaquePointer(widget)
        }
        var child = gtk_widget_get_first_child(widget)
        while let current = child {
            if let found = scrolled(current) {
                return found
            }
            child = gtk_widget_get_next_sibling(current)
        }
        return nil
    }

    private var below: Double {
        guard let adjustment = scrolled(chat).flatMap({ gtk_scrolled_window_get_vadjustment($0) }) else { return .infinity }
        return gtk_adjustment_get_upper(adjustment) - gtk_adjustment_get_page_size(adjustment) - gtk_adjustment_get_value(adjustment)
    }

    private func setState(_ key: String, _ value: String, _ id: Int = 1) {
        XCTAssertTrue(ActionUIModel.shared.setElementState(windowUUID: windowUUID, viewID: id, key: key, value: value))
    }

    private func picture(_ name: String) {
        guard let folder = getenv("CHATVIEW_PICTURES").map({ String(cString: $0) }) else { return }
        XCTAssertTrue(AdwaitaApplication.shared.savePNG(windowUUID: windowUUID, path: "\(folder)/\(name).png"))
    }

    func testTheElementInAWindow() throws {
        try XCTSkipUnless(gtk_init_check() != 0, "needs a display")
        ActionUIChat_register()
        let server = try XCTUnwrap(ScriptedChatServer())
        defer { server.stop() }
        XCTAssertEqual(Chat.hostOnlyStates, ["config"])
        ActionUIRegistry.shared.register(KeptChat.self, as: "Chat")

        ActionUIModel.shared.registerActionHandler(for: "sent") { [self] _, _, _, _, _ in
            sent += 1
        }
        ActionUIModel.shared.registerActionHandler(for: "attached") { [self] _, _, _, _, _ in
            attached += 1
        }
        ActionUIChatCore.registerTransport("element-test") { [self] _, _ in
            MainActor.assumeIsolated {
                sessions += 1
            }
            return SilentTransport()
        }
        ActionUIChatCore.registerTransport("element-asks") { _, _ in AskingTransport() }
        ActionUIModel.shared.registerActionHandler(for: "asked") { [self] _, _, _, _, _ in
            asked += 1
        }

        let answer = """
            The view follows the end by the adjustment's two signals:

            - **changed**: the content or the window has another size
            - **value-changed**: somebody scrolled

            ```swift
            if isFollowing {
                goToEnd()
            }
            ```

            See [GtkAdjustment](https://docs.gtk.org/gtk4/class.Adjustment.html).
            """
        let steps: [() -> Void] = [
            { [self] in
                XCTAssertNotNil(chat)
                XCTAssertEqual(labels(chat), [], "nothing to show yet")
                XCTAssertGreaterThan(gtk_widget_get_height(chat), 300, "it takes the space there is")
                setState("content", content([
                    message("1", "local", "How does the transcript know that I scrolled?"),
                    message("2", "agent", answer),
                    "{\"type\": \"system\", \"id\": \"3\", \"text\": \"The agent was started again\"}",
                    message("4", "local", "And when the window gets smaller?"),
                    message("5", "agent", "Then the end is followed too, in the same frame."),
                    "{\"type\": \"error\", \"id\": \"6\", \"text\": \"The connection was lost\"}",
                ]))
            },
            { [self] in
                XCTAssertEqual(labels(chat), ["Me", "Agent", "The agent was started again", "Me", "Agent", "The connection was lost"])
                // An allowed link opens ActionUI's way, not the view's own.
                let saved = Chat.openLink
                var opened: [String] = []
                Chat.openLink = { uri, _ in opened.append(uri) }
                (KeptChat.nodes[1]?.state as? ChatElementState)?.view.openLink?(URL(string: "https://docs.gtk.org/gtk4/")!)
                XCTAssertEqual(opened, ["https://docs.gtk.org/gtk4/"])
                Chat.openLink = saved
                XCTAssertEqual(below, 0, accuracy: 1)
                picture("chat-light")
                for index in 0..<20 {
                    setState("append", message("more\(index)", index % 2 == 0 ? "local" : "agent", "One more message, number \(index)."))
                }
            },
            { [self] in
                XCTAssertEqual(labels(chat).count, 26, "each item set in one turn is there")
                XCTAssertEqual(below, 0, accuracy: 1)
                adw_style_manager_set_color_scheme(adw_style_manager_get_default(), ADW_COLOR_SCHEME_FORCE_DARK)
                let adjustment = scrolled(chat).flatMap { gtk_scrolled_window_get_vadjustment($0) }
                gtk_adjustment_set_value(adjustment, 60)
            },
            { [self] in
                picture("chat-dark-scrolled")
                ActionUIModel.shared.setElementProperty(windowUUID: windowUUID, viewID: 1, propertyName: "roles",
                                                        value: ["local": ["label": "You", "tint": "green"]])
            },
            { [self] in
                XCTAssertEqual(labels(chat).first, "You", "a property set later shows")
                XCTAssertGreaterThan(below, 1, "and the reader stays where they are")
                picture("chat-dark-green")
                XCTAssertTrue(all(gtk_button_get_type(), below: chat).allSatisfy { gtk_widget_get_tooltip_text($0).map { String(cString: $0) } != "Send" },
                              "a viewer has no composer")
                setState("content", content([
                    message("1", "local", "Which files are there?"),
                    #"{"type": "thought", "message": {"id": "2", "role": "agent", "text": "I have to *look*.", "isStreaming": false}}"#,
                    #"{"type": "toolCall", "toolCall": {"id": "3", "title": "ls -l", "kind": "execute", "status": "completed", "contentText": "", "rawInput": "{\n  \"command\": \"ls -l\"\n}", "rawOutput": "total 8\n-rw-r--r-- 1 me me 12 notes.txt\n-rw-r--r-- 1 me me 90 plan.md"}}"#,
                    #"{"type": "toolCall", "toolCall": {"id": "4", "title": "Edit notes.txt", "kind": "edit", "status": "failed", "contentText": "The file is **locked**.", "diff": {"path": "/home/me/notes.txt", "oldText": "a", "newText": "b"}}}"#,
                    #"{"type": "toolCall", "toolCall": {"id": "5", "title": "Read plan.md", "kind": "read", "status": "in_progress", "contentText": "", "rawInput": "plan.md"}}"#,
                    #"{"type": "toolCall", "toolCall": {"id": "6", "title": "Search the web", "kind": "fetch", "status": "pending", "contentText": ""}}"#,
                    message("7", "agent", "There are two: `notes.txt` and `plan.md`."),
                ]))
                awaited = { [self] in expanders(1).count == 4 }
            },
            { [self] in
                XCTAssertEqual(expanders(1).count, 4, "a thought, and the calls that have something in them")
                expanders(1).prefix(3).forEach { gtk_widget_activate($0) }
            },
            { [self] in
                let shown = labels(chat)
                XCTAssertTrue(shown.contains("Output"), "\(shown)")
                XCTAssertTrue(shown.contains("-") && shown.contains("+"), "the lines that an edit changes: \(shown)")
                picture("tools-dark")
                adw_style_manager_set_color_scheme(adw_style_manager_get_default(), ADW_COLOR_SCHEME_FORCE_LIGHT)
            },
            { [self] in
                picture("tools-light")

                // A second one, into the window that shows already.
                ActionUIModel.shared.setElementProperty(windowUUID: windowUUID, viewID: 1, propertyName: "hidden", value: true)
                try! ActionUIModel.shared.insertElement(windowUUID: windowUUID, parentID: 9, json: """
                    {"type": "Chat", "id": 2, "properties": {"sendActionID": "sent", "attachActionID": "attached", "input": {"placeholder": "Ask anything"}}}
                    """)
                XCTAssertTrue(ActionUIModel.shared.setElementState(windowUUID: windowUUID, viewID: 2, key: "config",
                                                                   value: ["protocol": "element-test", "transport": [:] as [String: Any]] as [String: Any]))
            },
            { [self] in
                XCTAssertEqual(sessions, 1)
                XCTAssertNotNil(field())
                XCTAssertNotEqual(gtk_widget_is_sensitive(field()), 0)
                type("How is the weather?\nAnd tomorrow?")
                gtk_widget_activate(button("Attach"))
                gtk_widget_activate(button("Send"))
            },
            { [self] in
                XCTAssertEqual(sent, 1, "the action of a sent message")
                XCTAssertEqual(attached, 1)
                XCTAssertNotNil(button("Stop"), "until there is an answer")
                XCTAssertNil(button("Send"))
                XCTAssertEqual(labels(view(2)).filter { $0 == "You" }.count, 1)
                awaited = { [self] in !all(gtk_spinner_get_type(), below: view(2)).isEmpty }
            },
            { [self] in
                XCTAssertFalse(all(gtk_spinner_get_type(), below: view(2)).isEmpty, "a row for an answer that takes long")
                picture("composer-light")
                insertChat(3, replacing: 2, config: """
                    {"protocol": "openai-sse", "transport": {"baseURL": "http://127.0.0.1:\(server.port)/v1"}}
                    """)
            },
            { [self] in
                type("Hello server", 3)
                gtk_widget_activate(button("Send", 3))
                awaited = { [self] in button("Send", 3) != nil }
            },
            { [self] in
                XCTAssertEqual(texts(3), ["Hello server", "Hello from the server", ""])
                XCTAssertNil(button("Attach", 3), "without an action")
                insertChat(4, replacing: 3, config: """
                    {"protocol": "acp-remote", "transport": {"url": "ws://127.0.0.1:\(server.port)/acp", "token": "a token"}}
                    """)
            },
            { [self] in
                type("Hello agent", 4)
                gtk_widget_activate(button("Send", 4))
                awaited = { [self] in button("Send", 4) != nil }
            },
            { [self] in
                XCTAssertEqual(texts(4), ["Hello agent", "Hello from the agent", ""])
                try! ActionUIModel.shared.removeElement(windowUUID: windowUUID, viewID: 1)   // hidden, but it takes its space
                insertChat(5, replacing: 4, config: #"{"protocol": "element-asks", "transport": {}}"#, properties: #"{"approveToolActionID": "asked"}"#)
            },
            { [self] in
                type("Clean up", 5)
                gtk_widget_activate(button("Send", 5))
                awaited = { [self] in option("Allow", 5) != nil }
            },
            { [self] in
                XCTAssertEqual(asked, 1, "the action of a request")
                XCTAssertTrue(labels(view(5)).contains("May I remove notes.txt?"))
                XCTAssertTrue(texts(5).contains { $0.contains("rm notes.txt") }, "the call is unfolded: \(texts(5))")
                picture("permission-light")
                gtk_widget_activate(option("Allow", 5))
                adw_style_manager_set_color_scheme(adw_style_manager_get_default(), ADW_COLOR_SCHEME_FORCE_DARK)
            },
            { [self] in
                picture("permission-dark")
                XCTAssertNotNil(option("Allow", 5), "it does nothing at first")
                // Nor without the focus, which is the desktop's to give.
                gtk_widget_unset_state_flags(gtk_widget_get_root(view(5)).map { Widget($0) }, GTK_STATE_FLAG_BACKDROP)
                let start = g_get_monotonic_time()
                awaited = { g_get_monotonic_time() - start > 1_500_000 }
            },
            { [self] in
                gtk_widget_activate(option("Allow", 5))
                awaited = { [self] in button("Send", 5) != nil }
            },
            { [self] in
                XCTAssertNil(option("Reject", 5), "the card goes with the answer")
                XCTAssertTrue(texts(5).contains("The answer was once."), "\(texts(5))")
                insertChat(6, replacing: 5, config: #"{"protocol": "element-test", "transport": {}}"#, properties: #"{"appearance": {"alignment": "dual"}}"#)
            },
            { [self] in
                setState("content", content([message("1", "remote", "Shall I bring the tent?"), message("2", "local", "The tent, please.")]), 6)
                setState("search", "tent", 6)
                awaited = { [self] in labels(view(6)).contains("1 of 2") }
            },
            { [self] in
                XCTAssertTrue(labels(view(6)).contains("1 of 2"), "the find bar, for what the host searches: \(labels(view(6)))")
                XCTAssertFalse(labels(view(6)).contains("You"), "a chat between people has bubbles, and no name over the user's own")
                picture("people-dark")
                stepsRun = true
            },
        ]

        let app = AdwaitaApplication.shared
        app.applicationID = "com.abracode.actionui.chat.tests"
        app.handlers.windowWillPresent = { [self] _ in
            run(steps[...]) {
                app.terminate()
            }
        }
        app.presentWindow(json: Data(document.utf8), windowUUID: windowUUID, title: "Chat", options: .init(contentSize: (width: 560, height: 640)))
        XCTAssertEqual(app.run(), 0)
        XCTAssertTrue(stepsRun, "every step ran")
    }

    private func run(_ steps: ArraySlice<() -> Void>, tries: Int = 100, then finish: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(tries == 100 ? 400 : 100)) { [self] in
            MainActor.assumeIsolated {
                if tries > 0, !awaited() {
                    run(steps, tries: tries - 1, then: finish)
                    return
                }
                awaited = { true }
                guard let step = steps.first else {
                    finish()
                    return
                }
                step()
                run(steps.dropFirst(), then: finish)
            }
        }
    }
}

#endif
