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

@MainActor
final class ChatElementGtkTests: XCTestCase {
    private typealias Widget = UnsafeMutablePointer<GtkWidget>
    private let windowUUID = "chat-element"
    private var stepsRun = false

    private let document = """
        {"type": "VStack", "properties": {"spacing": 0}, "children": [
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

    private var chat: Widget? {
        (KeptChat.nodes[1]?.state as? ChatElementState).map { Widget($0.view.widget) }
    }

    /// Every label's text below a widget.
    private func labels(_ widget: Widget?) -> [String] {
        guard let widget else { return [] }
        if g_type_check_instance_is_a(UnsafeMutableRawPointer(widget).assumingMemoryBound(to: GTypeInstance.self), gtk_label_get_type()) != 0 {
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

    private func setState(_ key: String, _ value: String) {
        XCTAssertTrue(ActionUIModel.shared.setElementState(windowUUID: windowUUID, viewID: 1, key: key, value: value))
    }

    private func picture(_ name: String) {
        guard let folder = getenv("CHATVIEW_PICTURES").map({ String(cString: $0) }) else { return }
        XCTAssertTrue(AdwaitaApplication.shared.savePNG(windowUUID: windowUUID, path: "\(folder)/\(name).png"))
    }

    func testTheElementInAWindow() throws {
        try XCTSkipUnless(gtk_init_check() != 0, "needs a display")
        ActionUIChatCore_register()
        XCTAssertEqual(Chat.hostOnlyStates, ["config"])
        ActionUIRegistry.shared.register(KeptChat.self, as: "Chat")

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
                stepsRun = true
            },
        ]

        let app = AdwaitaApplication.shared
        app.applicationID = "com.abracode.actionui.chat.tests"
        app.handlers.windowWillPresent = { _ in
            Self.run(steps[...]) {
                app.terminate()
            }
        }
        app.presentWindow(json: Data(document.utf8), windowUUID: windowUUID, title: "Chat", options: .init(contentSize: (width: 560, height: 640)))
        XCTAssertEqual(app.run(), 0)
        XCTAssertTrue(stepsRun, "every step ran")
    }

    private static func run(_ steps: ArraySlice<() -> Void>, then finish: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(400)) {
            MainActor.assumeIsolated {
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
