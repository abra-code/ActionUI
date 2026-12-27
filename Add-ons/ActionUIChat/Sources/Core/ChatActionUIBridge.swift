// Add-ons/ActionUIChat/Sources/Core/ChatActionUIBridge.swift
//
// The ActionUI side of the component's host contracts, kept in one add-on-only file:
// the logger adapter (ActionUILogger -> ChatLogger), the host events -> action IDs mapping,
// and the ViewModel conformance to ChatContentSource (states["content"] / states["config"]
// observation). The component itself never imports ActionUI.

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
#if canImport(Combine)
import Combine
#endif
import ActionUI
import ChatView

/// Wraps the host's ActionUILogger as the component's ChatLogger. Levels map by raw value
/// (the two enums are defined with identical raw values).
struct ChatLoggerAdapter: ChatLogger {
    let base: any ActionUILogger
    func log(_ message: String, _ level: ChatLogLevel) {
        base.log(message, LoggerLevel(rawValue: level.rawValue) ?? .info)
    }
}

extension Chat {
    /// Maps component host events to the configured ActionUI action IDs. A named internal
    /// static function (rather than an inline closure) so the add-on test suite can
    /// exercise the dispatch mapping directly.
    static func hostEventSink(config: ChatConfig, windowUUID: String, elementID: Int) -> ChatHostEventSink {
        return { event in
            let actionID: String?
            var context: Any? = nil
            switch event {
            case .send:
                actionID = config.sendActionID
            case .stop:
                actionID = config.stopActionID
            case .attach:
                actionID = config.attachActionID
            case .messageFinalized:
                actionID = config.messageActionID
            case .error:
                actionID = config.errorActionID
            case .toolApprovalRequested:
                actionID = config.approveToolActionID
            case .entry(let json):
                actionID = config.entryActionID
                context = json
            case .resumeCheckpoint(let json):
                // The cursor that pairs with .entry - `{"afterSeq":<int>,"sessionId":"<id>"}`, emitted only
                // at turn boundaries. A host must persist it ATOMICALLY with the entries it has stored:
                // a cursor newer than its transcript silently loses everything in between, an older one
                // duplicates it. Storing neither half is safe (the transport replays the whole session).
                actionID = config.resumeCheckpointActionID
                context = json
            }
            guard let actionID, !actionID.isEmpty else {
                return
            }
            ActionUIModel.shared.actionHandler(actionID, windowUUID: windowUUID, viewID: elementID, viewPartID: 0, context: context)
        }
    }
}

#if canImport(Combine)
extension ViewModel: @retroactive ChatContentSource {
    public func observeChatContent(_ handler: @escaping (Any?) -> Void) -> AnyCancellable {
        statesPublisher.sink { handler($0["content"]) }
    }
    public func observeChatConfig(_ handler: @escaping (Any?) -> Void) -> AnyCancellable {
        statesPublisher.sink { handler($0["config"]) }
    }
    /// states["append"]: ONE ChatItem, added to the end of the live transcript.
    ///
    /// The sibling of states["content"], for the case that channel cannot serve: content REPLACES
    /// the transcript and re-primes the agent, so a host wanting to add a single line to a
    /// conversation already on screen had to re-prime the whole thing to show it. Setting this
    /// state appends and nothing else - no transport traffic, no re-prime.
    ///
    /// Like states["content"], it does NOT come back as a finalized entry: the host is telling the
    /// element about an item it already has, so a host that also persists would write it twice.
    public func observeChatAppend(_ handler: @escaping (Any?) -> Void) -> AnyCancellable {
        statesPublisher.sink { handler($0["append"]) }
    }
    /// states["lead"]: ChatItems - one JSON per line - held until the user sends, then placed in
    /// front of that message.
    ///
    /// The sibling of states["append"], for the line that INTRODUCES a message rather than
    /// following one. A host learns a message exists when its entry finalizes, long after it went
    /// on screen, so appending a session marker then puts it underneath the message it names the
    /// model for. And a marker appended EARLY, when the conversation was displayed, claims a
    /// handover that never happened in every conversation the user only reads.
    ///
    /// The value is the whole waiting list; an empty value withdraws it. Like states["content"]
    /// and states["append"], it does NOT come back as a finalized entry.
    public func observeChatLead(_ handler: @escaping (Any?) -> Void) -> AnyCancellable {
        statesPublisher.sink { handler($0["lead"]) }
    }
    /// states["search"]: a query String for the transcript find. A non-empty value runs the search,
    /// highlights the hits and presents the bar with the term (when the "showFindBar" property is on); ""
    /// dismisses. The component ignores a value equal to the last one it applied, because this sink
    /// fires on EVERY states change and a reader who closed the bar must not see it spring back.
    public func observeChatSearch(_ handler: @escaping (Any?) -> Void) -> AnyCancellable {
        statesPublisher.sink { handler($0["search"]) }
    }
}
#else
// On Linux and Windows, which have no Combine, the same states.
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
#endif
