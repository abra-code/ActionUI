// ActionUIWinUI/Library/Sources/ActionUIWinUIViewCheck/ChatChecks.swift

@testable import ChatViewWinUI
import CWinUI
import FoundationEssentials
import WinUISupport
@_spi(ChatViewHost) import ChatView

/// A host that has a conversation, and can put another in its place.
private final class Host: ChatContentSource {
    private var content: Any?
    private var handler: ((Any?) -> Void)?

    init(_ items: [ChatItem]) {
        content = Self.text(items)
    }

    func set(_ items: [ChatItem]) {
        content = Self.text(items)
        handler?(content)
    }

    private static func text(_ items: [ChatItem]) -> String {
        struct Content: Encodable {
            let version = 2
            let items: [ChatItem]
        }
        return (try? JSONEncoder().encode(Content(items: items))).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    func observeChatContent(_ handler: @escaping (Any?) -> Void) -> ChatObservation {
        self.handler = handler
        handler(content)
        return ChatObservation {}
    }

    func observeChatConfig(_ handler: @escaping (Any?) -> Void) -> ChatObservation {
        handler(nil)
        return ChatObservation {}
    }
}

private func message(_ id: String, _ text: String, _ role: ChatRole = .agent, isStreaming: Bool = false) -> ChatItem {
    .message(ChatMessage(id: id, role: role, text: text, isStreaming: isStreaming))
}

private func conversation(_ count: Int) -> [ChatItem] {
    (0..<count).map { message("m\($0)", "Message \($0), with a second line.\n\nThe second line.", $0 % 2 == 0 ? .local : .agent) }
}

@MainActor
private func makeView(_ checks: ViewChecks, _ host: Host, _ configuration: ChatConfiguration = ChatConfiguration()) -> ChatWinUIView? {
    let view = ChatWinUIView(configuration: configuration, log: { message, _ in checks.check(false, "no problem: \(message)") },
                             contentSource: host)
    checks.check(view != nil, "the chat is made")
    return view
}

private extension ChatWinUITranscript {
    var state: ActionUIWinUIScrollState { actionUIWinUIScrollViewerState(scroll.pointer) }
    var isAtEnd: Bool { state.extentHeight > state.viewportHeight && state.extentHeight - state.viewportHeight - state.offsetY < 1 }
    /// Where a row is in the window's visible part of the transcript.
    func top(_ row: ChatWinUIRow) -> Double {
        var bounds = ActionUIWinUIRect(x: 0, y: 0, width: 0, height: 0)
        return actionUIWinUIElementBoundsIn(row.object.pointer, scroll.pointer, &bounds) ? bounds.y : .nan
    }
    /// As the wheel or the scroll bar does.
    func readerScrolls(to place: Double) {
        _ = actionUIWinUIScrollViewerScrollTo(scroll.pointer, 0, place)
    }
}

/// Each kind of item has its row, and a row takes the changes of its item.
@MainActor
func checkChatRows(_ checks: ViewChecks) async {
    let items: [ChatItem] = [
        message("1", "What does **this** do?", .local),
        .thought(ChatMessage(id: "2", role: .agent, text: "The user asks\n\n- one\n- two", isStreaming: false)),
        .toolCall(ToolCallModel(id: "3", title: "Read main.swift", kind: .read, status: .completed, contentText: "")),
        message("4", "It draws [a chat](https://example.com/chat).\n\n1. With `code`\n2. And a list", .agent),
        .system(id: "5", text: "The session was restored."),
        .error(id: "6", text: "The connection was lost."),
        message("7", "", .agent, isStreaming: true),
    ]
    let host = Host(items)
    guard let view = makeView(checks, host, ChatConfiguration(showRoleLabels: true)) else { return }
    var opened: [String] = []
    view.openLink = { opened.append($0) }
    await checks.show(view.object, width: 520, height: 640)
    await checks.wait("every item has a row") { view.transcript.rows.count == items.count }
    let rows = view.transcript.rows
    guard rows.count == items.count else { return }
    checks.check(rows[0].card?.markdown.shownText == "What does **this** do?", "a message has its text")
    checks.check(rows[0].card?.title != nil, "and its role's label")
    checks.check(rows[1].thoughtCard?.disclosure.isOpen == false, "a thought is folded")
    checks.check(rows[1].thoughtCard?.markdown == nil, "and not built")
    checks.check(rows[4].card == nil && rows[5].card == nil, "a notice and an error are captions")
    if let text = rows[0].card?.markdown.body {
        // The font's size is 14.
        let height = actionUIWinUIElementLayoutFrame(text.object).height
        checks.check(height >= 17 && height < 24, "a line of text has its whole height, and no space below: \(height)")
    }
    // A restored message is complete, whatever the content says, so the one that is still written comes later.
    view.transcript.show(items)
    checks.check(rows[6].card?.markdown.ellipsis != nil, "a message with nothing yet has dots")
    if let text = rows[3].card?.markdown.body {
        checks.check(actionUIWinUIAutomationInvokePart(text.accessibleObject, 0), "the link is clicked")
        checks.check(opened == ["https://example.com/chat"], "the program opens it: \(opened)")
    }
    if let thought = rows[1].thoughtCard {
        checks.check(actionUIWinUIAutomationInvoke(thought.disclosure.button.pointer), "the thought is clicked")
        checks.check(thought.disclosure.isOpen && thought.markdown?.body != nil, "it unfolds")
        await checks.pause(200)
        checks.check((view.transcript.frame(of: rows[1])?.height ?? 0) > 60, "and has room")
    }
    await checks.render(view.object, "chat-rows")

    // The answer comes.
    var later = items
    later[6] = message("7", "Here it is", .agent, isStreaming: true)
    view.transcript.show(later)
    checks.check(view.transcript.rows[6] === rows[6], "an answer that grows keeps its row")
    checks.check(rows[6].card?.markdown.shownText == "Here it is", "and has the new text")
    checks.check(rows[6].card?.markdown.ellipsis == nil, "in place of the dots")
    later[6] = message("7", "Here it is, all of it.", .agent)
    view.transcript.show(later)
    checks.check(rows[6].card?.markdown.shownText == "Here it is, all of it.", "the last text does not wait")
    later.swapAt(3, 4)
    view.transcript.show(later)
    checks.check(view.transcript.rows.map(\.item) == later, "rows can change places")
    checks.check(view.transcript.rowsAreInOrder, "in the column too")
}

/// Following the end of the conversation.
@MainActor
func checkChatFollowing(_ checks: ViewChecks) async {
    var items = conversation(30)
    let host = Host(items)
    guard let view = makeView(checks, host) else { return }
    let transcript = view.transcript
    await checks.show(view.object, width: 420, height: 360)
    await checks.wait("the end shows first") { transcript.rows.count == 30 && transcript.isAtEnd }
    checks.check(transcript.isFollowing, "and is followed")

    // It grows, a line at a time.
    for step in 1...5 {
        let text = (1...step).map { "Line \($0)" }.joined(separator: "\n\n")
        transcript.show(items + [message("new", text, isStreaming: step < 5)])
        await checks.wait("the end stays in view at step \(step)") { transcript.isAtEnd }
    }
    items.append(message("new", (1...5).map { "Line \($0)" }.joined(separator: "\n\n")))
    checks.check(transcript.isFollowing, "it is followed while it grows")

    // The reader scrolls up.
    let place = transcript.state.offsetY - 200
    transcript.readerScrolls(to: place)
    await checks.wait("a scroll up ends the following") { !transcript.isFollowing }
    items.append(message("more", "One more"))
    transcript.show(items)
    await checks.pause(200)
    checks.check(abs(transcript.state.offsetY - place) < 1, "a new message does not move the reader: \(transcript.state.offsetY), \(place)")
    await checks.render(view.object, "chat-jump")

    // Something above goes.
    guard let row = transcript.rows.first(where: { transcript.top($0) >= 0 }) else { return }
    let top = transcript.top(row)
    items.removeFirst(3)
    transcript.show(items)
    await checks.pause(200)
    checks.check(abs(transcript.top(row) - top) < 1, "the rows in view stay when some above go: \(transcript.top(row)), \(top)")
    checks.check(!transcript.isFollowing, "and that is no scroll of the reader's")

    // Back to the end, with the button and by scrolling.
    checks.check(actionUIWinUIAutomationInvoke(transcript.jumpButton.pointer), "the button is pressed")
    await checks.wait("it goes to the end") { transcript.isAtEnd && transcript.isFollowing }
    transcript.readerScrolls(to: transcript.state.offsetY - 100)
    await checks.wait("up again") { !transcript.isFollowing }
    transcript.readerScrolls(to: transcript.state.extentHeight)
    await checks.wait("a scroll to the end follows it again") { transcript.isFollowing && transcript.isAtEnd }

    // The content becomes shorter.
    items.removeLast(4)
    transcript.show(items)
    await checks.wait("a shorter conversation is at its end") { transcript.isAtEnd }
    checks.check(transcript.isFollowing, "and still followed")

    // Another conversation.
    transcript.readerScrolls(to: 0)
    await checks.wait("at the beginning") { !transcript.isFollowing }
    host.set(conversation(12).map { item in
        guard case .message(var message) = item else { return item }
        message.text += "\n\nOf the other one."
        return .message(message)
    })
    await checks.wait("another conversation shows its end") { transcript.rows.count == 12 && transcript.isFollowing && transcript.isAtEnd }
}

/// A part that unfolds stays in view from its beginning.
@MainActor
func checkChatUnfolding(_ checks: ViewChecks) async {
    let long = (1...40).map { "Thought \($0)" }.joined(separator: "\n\n")
    let items = conversation(10) + [.thought(ChatMessage(id: "t", role: .agent, text: long, isStreaming: false)), message("last", "Done.")]
    let host = Host(items)
    guard let view = makeView(checks, host) else { return }
    let transcript = view.transcript
    await checks.show(view.object, width: 420, height: 360)
    await checks.wait("the end shows") { transcript.rows.count == items.count && transcript.isAtEnd }
    guard let row = transcript.rows.first(where: { $0.item.id == "t" }), let thought = row.thoughtCard else { return }
    checks.check(actionUIWinUIAutomationInvoke(thought.disclosure.button.pointer), "the thought is clicked")
    await checks.pause(400)
    checks.check(abs(transcript.top(row) - 12) < 1, "its beginning is at the top: \(transcript.top(row))")
    checks.check(!transcript.isFollowing, "and the end is not followed")
    await checks.render(view.object, "chat-unfolded")
    checks.check(actionUIWinUIAutomationInvoke(thought.disclosure.button.pointer), "it is clicked again")
    await checks.wait("folded, the end is in reach") { !thought.disclosure.isOpen && transcript.state.extentHeight < 2000 }
    checks.check(thought.markdown == nil, "and its text is gone")
}

/// Nothing is left of a view that is let go.
@MainActor
func checkChatRelease(_ checks: ViewChecks) async {
    let host = Host(conversation(4))
    var view = makeView(checks, host)
    guard let object = view?.object else { return }
    await checks.show(object)
    await checks.wait("it shows") { view?.transcript.rows.count == 4 }
    weak let weakView = view
    weak let weakTranscript = view?.transcript
    weak let weakRow = view?.transcript.rows.first
    checks.closeWindow()
    await checks.pause(100)
    view = nil
    await checks.pause(100)
    checks.check(weakView == nil, "the view is gone")
    checks.check(weakTranscript == nil, "and its transcript")
    checks.check(weakRow == nil, "and its rows")
}
