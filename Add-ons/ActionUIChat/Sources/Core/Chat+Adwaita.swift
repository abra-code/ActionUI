// Add-ons/ActionUIChat/Sources/Core/Chat+Adwaita.swift
/*
 The Chat element on Linux, the counterpart of Chat.swift: the same JSON and states (the sample and the properties are
 in Chat.swift) over the ChatView package's GTK view, ChatGtkView.

 The view has the transcript (messages, thoughts, tool calls, pictures, notices and errors, and one quiet line for
 an item of another kind) with a row for an answer that takes long, the plan of an agent, the card for a permission it
 asks for, its slash commands, the composer, the line with the options and the use of the session, and the find bar.
 With "alignment": "dual" it draws a chat between people as bubbles. A voice message is not played yet. The
 transports are those of the other platforms but "acp", which starts a program.

 The element's widget is a box holding the view, which is made in the first update, when the properties can be read.
*/

#if os(Linux)

import ActionUI
import CAdwaita
import ChatView
import FoundationEssentials

/// What an element instance keeps (RenderNode.state).
@MainActor
final class ChatElementState {
    /// As the last update read them; the host events use the action IDs in force when they come.
    var config: ChatConfig
    private(set) var view: ChatGtkView!

    init(config: ChatConfig, node: RenderNode, logger: any ChatLogger) {
        self.config = config
        let windowUUID = node.windowUUID
        let elementID = node.element.id
        view = ChatGtkView(configuration: config.configuration, logger: logger, contentSource: node.model) { [weak self] event in
            guard let self else { return }
            Chat.hostEventSink(config: self.config, windowUUID: windowUUID, elementID: elementID)(event)
        }
        // A clicked link opens only what the trust policy allows, as a link in a Text.
        view.allowsLink = { [weak node] url in
            node?.allowsLink(url.absoluteString) ?? false
        }
        // So does a picture from a local file.
        view.allowsLocalImage = { [weak node] url in
            node?.readsLocalFile(url.path) ?? false
        }
    }
}

// The states a host sets, as ChatActionUIBridge.swift describes them for Apple platforms.
extension ViewModel: @retroactive ChatContentSource {
    public func observeChatContent(_ handler: @escaping (Any?) -> Void) -> ChatObservation {
        observeState("content", handler)
    }
    public func observeChatConfig(_ handler: @escaping (Any?) -> Void) -> ChatObservation {
        observeState("config", handler)
    }
    public func observeChatAppend(_ handler: @escaping (Any?) -> Void) -> ChatObservation {
        observeState("append", handler)
    }
    public func observeChatLead(_ handler: @escaping (Any?) -> Void) -> ChatObservation {
        observeState("lead", handler)
    }
    public func observeChatSearch(_ handler: @escaping (Any?) -> Void) -> ChatObservation {
        observeState("search", handler)
    }

    /// Hands over one state now and at every change of the states, whichever of them changed.
    private func observeState(_ name: String, _ handler: @escaping (Any?) -> Void) -> ChatObservation {
        let observation = observeStates { handler($0[name]) }
        return ChatObservation { observation.cancel() }
    }
}

struct Chat: ActionUIAdwaitaElement {
    // No scalar value: the transcript is content, in states["content"].
    static var valueType: Any.Type { Void.self }

    // "config" names the program the transport launches and the server it connects to: only the
    // host sets it, in its own process. The remote bridge refuses to set it for a peer.
    static var hostOnlyStates: Set<String> { ["config"] }

    static var initialValue: (ViewModel) -> Any? { { model in model.value } }

    // "search" is seeded as an empty String: a state key's first write fixes its type, and these terms are typed by
    // people.
    static var initialStates: (ViewModel) -> [String: Any] {
        { model in
            var states = model.states
            if states["search"] == nil {
                states["search"] = ""
            }
            return states
        }
    }

    static var parseStringValue: ((String, String?, any ActionUILogger) -> Any?)? { nil }
    static var serializeValueToString: ((Any, String?, any ActionUILogger) -> String?)? { nil }
    static var insertableContainers: [String: ContainerShape]? { nil }

    static func makeWidget(_ node: RenderNode) -> OpaquePointer {
        let widget = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0)!
        // It takes the space it is offered, as the SwiftUI view does, and scrolls inside.
        gtk_widget_set_hexpand(widget, 1)
        gtk_widget_set_vexpand(widget, 1)
        return OpaquePointer(widget)
    }

    static func update(_ widget: OpaquePointer, _ node: RenderNode) {
        let logger = ChatLoggerAdapter(base: ActionUIModel.shared.logger)
        let config = ChatConfig(properties: node.properties, logger: logger)
        if let state = node.state as? ChatElementState {
            state.config = config
            state.view.configuration = config.configuration
            return
        }
        let state = ChatElementState(config: config, node: node, logger: logger)
        node.state = state
        gtk_box_append(UnsafeMutableRawPointer(widget).assumingMemoryBound(to: GtkBox.self),
                       UnsafeMutablePointer<GtkWidget>(state.view.widget))
    }
}

#endif
