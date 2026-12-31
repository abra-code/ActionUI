// Add-ons/ActionUIChat/Sources/Core/Chat+WinUI.swift
/*
 The Chat element on Windows, the counterpart of Chat.swift and Chat+Adwaita.swift: the same JSON and states (the sample and
 the properties are in Chat.swift) over ChatWinUIView (ChatViewWinUI/), which draws the conversation with WinUI and says in
 its first lines what it does not draw yet. The transports are those of the other platforms but "acp", which starts a
 program.

 The view is made in makeView, with the properties the element has then.
*/

#if os(Windows)

import ActionUI
import ChatView
import ChatViewWinUI
import CWinUI
import FoundationEssentials

/// What an element instance keeps (RenderNode.state).
@MainActor
final class ChatElementState {
    /// As the last update read them; the host events use the action IDs in force when they come.
    var config: ChatConfig
    private(set) var view: ChatWinUIView?

    init(config: ChatConfig, node: RenderNode, logger: any ChatLogger) {
        self.config = config
        let windowUUID = node.windowUUID
        let elementID = node.element.id
        view = ChatWinUIView(configuration: config.configuration, log: { message, level in
            ActionUIModel.shared.logger.log(message, level == .error ? .error : .warning)
        }, logger: logger, contentSource: node.model) { [weak self] event in
            guard let self else { return }
            Chat.hostEventSink(config: self.config, windowUUID: windowUUID, elementID: elementID)(event)
        }
        // The content may open a link, or not (RenderNode.openLink).
        view?.openLink = { [weak node] url in
            node?.openLink(url)
        }
        // The trust policy decides about a picture from a local file too.
        view?.allowsLocalImage = { [weak node] url in
            node?.readsFileURL(url) ?? false
        }
        // The host's pass for the pictures of the servers it named, as the last update read it.
        view?.remoteImageRule = { [weak self] url in
            self?.config.remoteImageRule?(url)
        }
    }
}

struct Chat: ActionUIWinUIElement {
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

    static func makeView(_ node: RenderNode) -> OpaquePointer? {
        let logger = ChatLoggerAdapter(base: ActionUIModel.shared.logger)
        let state = ChatElementState(config: ChatConfig(properties: node.properties, logger: logger), node: node, logger: logger)
        guard let view = state.view else { return nil }
        node.state = state
        // The node takes over a reference of its own; the view keeps its own.
        return actionUIWinUIRetain(view.object)
    }

    static func update(_ view: OpaquePointer, _ node: RenderNode) {
        guard let state = node.state as? ChatElementState else { return }
        state.config = ChatConfig(properties: node.properties, logger: ChatLoggerAdapter(base: ActionUIModel.shared.logger))
        state.view?.configuration = state.config.configuration
    }

    /// It takes the space it is offered, as the SwiftUI view does, and scrolls inside.
    static func expansion(_ node: RenderNode) -> ActionUIExpansion {
        [.horizontal, .vertical]
    }
}

#endif
