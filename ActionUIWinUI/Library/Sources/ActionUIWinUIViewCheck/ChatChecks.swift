// ActionUIWinUI/Library/Sources/ActionUIWinUIViewCheck/ChatChecks.swift

@testable import ChatViewWinUI
import CWinUI
import FoundationEssentials
@testable import RichTextWinUI
import WinSDK
import WinUISupport
@_spi(ChatViewHost) import ChatView

/// A host that has a conversation, and can put another in its place.
private final class Host: ChatContentSource {
    private var content: Any?
    private let config: [String: Any]?
    private var handler: ((Any?) -> Void)?

    init(_ items: [ChatItem], config: [String: Any]? = nil) {
        content = Self.text(items)
        self.config = config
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
        handler(config)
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
        // The rows are there before WinUI has laid them out.
        await checks.wait("the text is laid out") { actionUIWinUIElementLayoutFrame(text.object).height > 0 }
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
        // The column has no frames before its next layout.
        await checks.wait("and has room") { (view.transcript.frame(of: rows[1])?.height ?? 0) > 60 }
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
    checks.check(actionUIWinUIElementFocus(transcript.jumpButton.pointer), "the button has the keyboard")
    checks.check(actionUIWinUIAutomationInvoke(transcript.jumpButton.pointer), "it is pressed")
    await checks.wait("it goes to the end") { transcript.isAtEnd && transcript.isFollowing }
    checks.check(transcript.hasFocus, "and the keyboard to the transcript")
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
    await checks.wait("its beginning goes to the top") { abs(transcript.top(row) - 12) < 1 }
    await checks.pause(400)
    checks.check(abs(transcript.top(row) - 12) < 1, "and stays there: \(transcript.top(row))")
    checks.check(!transcript.isFollowing, "and the end is not followed")
    await checks.render(view.object, "chat-unfolded")

    // Once it has settled something above it goes, and later again.
    for (gone, time) in [(1, 0), (2, 1000)] {
        await checks.pause(time)
        transcript.show(Array(items.dropFirst(gone)))
        await checks.pause(200)
        checks.check(abs(transcript.top(row) - 12) < 1, "it stays there when a row above goes: \(transcript.top(row))")
    }
    checks.check(actionUIWinUIAutomationInvoke(thought.disclosure.button.pointer), "it is clicked again")
    await checks.wait("folded, the end is in reach") { !thought.disclosure.isOpen && transcript.state.extentHeight < 2000 }
    checks.check(thought.markdown == nil, "and its text is gone")
}

/// A conversation partner that the check speaks for. It says that it is connected, or not.
private final class Partner: ChatTransport, @unchecked Sendable {
    let events: AsyncStream<ChatEvent>
    let capabilities = ChatTransportCapabilities(reactions: true, editing: true, deletion: true, replies: true,
                                                 reportsConnectionState: true)
    let say: AsyncStream<ChatEvent>.Continuation
    /// The last one the store has made.
    @MainActor static var current: Partner?

    init() {
        (events, say) = AsyncStream.makeStream(of: ChatEvent.self)
    }

    func start() async {
        await MainActor.run { Self.current = self }
        say.yield(.connectionStateChanged(.connected))
    }

    /// The answers to its requests for a permission.
    @MainActor private(set) var answers: [String] = []

    /// It answers nothing by itself, and stops when it is told.
    func send(_ command: ChatCommand) async {
        if case .cancel = command {
            say.yield(.messageEnd(itemID: "answer", stopReason: "cancelled"))
        } else if case .permissionResponse(let id, let option) = command {
            await MainActor.run { answers.append("\(id): \(option ?? "none")") }
        } else if case .setConfigOption(let id, let value) = command {
            await MainActor.run { answers.append("\(id) = \(value)") }
        } else if case .toggleReaction(let id, let emoji, let add) = command {
            await MainActor.run { answers.append("\(id) \(add ? "+" : "-") \(emoji)") }
        } else if case .sendMessage(let text, let id?, _) = command {
            await MainActor.run { answers.append("\(id) < \(text)") }
        } else if case .editMessage(let id, let text) = command {
            await MainActor.run { answers.append("\(id) = \(text)") }
        } else if case .deleteMessage(let id) = command {
            await MainActor.run { answers.append("\(id) deleted") }
        }
    }

    func stop() async {
        say.finish()
    }
}

/// Writing a message, sending it and stopping the answer.
@MainActor
func checkChatComposer(_ checks: ViewChecks) async {
    typealias Composer = ChatWinUIComposer
    let (shift, control, alt) = (UInt32(ActionUIWinUIModifierShift), UInt32(ActionUIWinUIModifierControl),
                                 UInt32(ActionUIWinUIModifierAlt))
    checks.check([0, control].allSatisfy { Composer.returnKey($0, .return, isAnswering: false) == .send }, "Return sends")
    checks.check([shift, alt].allSatisfy { Composer.returnKey($0, .return, isAnswering: false) == .newLine }, "Shift+Return does not")
    checks.check(Composer.returnKey(0, .modifierReturn, isAnswering: false) == .newLine, "nor Return, with modifier-return")
    checks.check(Composer.returnKey(control, .modifierReturn, isAnswering: false) == .send, "but Control+Return")
    checks.check(Composer.returnKey(control, .modifierReturn, isAnswering: true) == .nothing, "and not during an answer")

    ChatTransportRegistry.shared.register("view-check") { _, _ in Partner() }
    let host = Host(conversation(2), config: ["protocol": "view-check"])
    guard let view = makeView(checks, host, ChatConfiguration(placeholder: "Write something", attachEnabled: true)),
          let composer = view.composer else {
        checks.check(false, "there is a composer")
        return
    }
    func isEnabled(_ part: ShimObject) -> Bool { actionUIWinUIElementIsEnabled(part.pointer) }
    func isShown(_ part: ShimObject) -> Bool { !actionUIWinUIElementIsCollapsed(part.pointer) }
    func press(_ key: Int32, _ modifiers: UInt32 = 0, isHeld: Bool = false) -> Bool {
        view.keyPressed(ChatWinUIKey(virtualKey: key, modifiers: modifiers, isHeld: isHeld))
    }
    func write(_ text: String) {
        checks.check(actionUIWinUIAutomationSetValue(composer.field.pointer, text), "a text is written")
    }
    checks.check(!isEnabled(composer.field) && !isEnabled(composer.sendButton), "without a connection nothing can be written")
    await checks.show(view.object, width: 420, height: 360)
    await checks.wait("connected, it can") { isEnabled(composer.field) }
    checks.check(!isEnabled(composer.sendButton), "an empty message cannot be sent")
    checks.check(isShown(composer.attachButton) && isEnabled(composer.attachButton), "a file can be attached")
    checks.check(actionUIWinUIElementFocus(composer.field.pointer), "the field takes the keyboard")
    let line = actionUIWinUIElementLayoutFrame(composer.field.pointer).height

    // It grows, and the transcript stays at its end.
    write("One\nTwo\nThree")
    await checks.wait("the draft is the store's") { view.store.draft == "One\nTwo\nThree" }
    await checks.wait("the field grows") { actionUIWinUIElementLayoutFrame(composer.field.pointer).height > line * 1.8 }
    checks.check(isEnabled(composer.sendButton), "it can be sent")
    checks.check(!press(VK_RETURN, shift), "Shift+Return is left to the field")
    await checks.render(view.object, "chat-composer")
    write((1...20).map { "Line \($0)" }.joined(separator: "\n"))
    // It takes some frames.
    var most = 0.0
    await checks.wait("the field grows further, and stops") {
        let before = most
        most = actionUIWinUIElementLayoutFrame(composer.field.pointer).height
        return most > line * 3 && most == before
    }
    checks.check(most < line * 8, "but not without end: \(most), \(line)")

    // It is sent, and the answer comes.
    let heights = [composer.sendButton, composer.attachButton].map { actionUIWinUIElementLayoutFrame($0.pointer).height }
    checks.check(heights.allSatisfy { abs($0 - line) < 1 }, "the buttons are as high as a line: \(heights), \(line)")
    write((1...20).map { "Line \($0)" }.joined(separator: "\n") + "\nHello there")
    checks.check(press(VK_RETURN), "Return is taken")
    checks.check(composer.text.isEmpty && view.store.draft.isEmpty, "the field is empty at once")
    let sent = GetTickCount64()
    await checks.wait("and has one line again") { abs(actionUIWinUIElementLayoutFrame(composer.field.pointer).height - line) < 1 }
    checks.check(GetTickCount64() - sent < 500, "soon: after \(GetTickCount64() - sent) ms")
    await checks.wait("the message has a row") { view.transcript.rows.last?.card?.markdown.shownText?.hasSuffix("Hello there") == true }
    await checks.wait("Stop is in place of Send") { isShown(composer.stopButton) && !isShown(composer.sendButton) }
    checks.check(actionUIWinUIElementHasFocus(composer.field.pointer), "the keyboard is still in the field")
    await checks.render(view.object, "chat-answering")
    write("The next one")
    await checks.wait("the next message can be written") { view.store.draft == "The next one" }
    guard let partner = Partner.current else {
        checks.check(false, "there is a partner")
        return
    }
    partner.say.yield(.messageStart(itemID: "answer", role: .agent))
    partner.say.yield(.messageDelta(itemID: "answer", text: "Well, "))
    await checks.wait("the answer comes") { view.transcript.rows.last?.card?.markdown.shownText == "Well, " }
    checks.check(press(VK_ESCAPE), "Escape stops the answer")
    checks.check(press(VK_ESCAPE, isHeld: true), "and is not the window's while it is held")
    await checks.wait("Send is back") { isShown(composer.sendButton) && !isShown(composer.stopButton) }
    checks.check(!press(VK_ESCAPE), "without an answer Escape is the window's")
    checks.check(composer.text == "The next one", "what was written stays")

    // The connection is lost, and comes back.
    partner.say.yield(.connectionStateChanged(.offline))
    await checks.wait("without a connection it is off") { !isEnabled(composer.field) }
    checks.check(isShown(composer.connectionLine), "and says so")
    checks.check(view.transcript.hasFocus, "the keyboard stays in the chat")
    await checks.render(view.object, "chat-offline")
    checks.check(!press(VK_RETURN) && view.store.draft == "The next one", "nothing is sent")
    partner.say.yield(.connectionStateChanged(.connected))
    await checks.wait("it is on again") { isEnabled(composer.field) && !isShown(composer.connectionLine) }
    checks.check(actionUIWinUIElementHasFocus(composer.field.pointer), "and has the keyboard")

    // With a click.
    checks.check(actionUIWinUIAutomationInvoke(composer.sendButton.pointer), "Send is clicked")
    await checks.wait("it is sent too") { view.transcript.rows.last?.card?.markdown.shownText == "The next one" }
    await checks.wait("Stop shows") { isShown(composer.stopButton) }
    checks.check(actionUIWinUIAutomationInvoke(composer.stopButton.pointer), "Stop is clicked")
    await checks.wait("the answer stops") { isShown(composer.sendButton) }

    // Send is clicked while an input method composes.
    checks.check(actionUIWinUIElementFocus(composer.field.pointer), "the field has the keyboard")
    write("Composed")
    await checks.wait("it can be sent") { isEnabled(composer.sendButton) }
    composer.compositionStarted()
    checks.check(!press(VK_RETURN) && composer.text == "Composed", "Return is the input method's")
    checks.check(actionUIWinUIAutomationInvoke(composer.sendButton.pointer), "Send is clicked")
    var hasLeft = false
    await checks.wait("the field gives the keyboard away") {
        hasLeft = hasLeft || view.transcript.hasFocus
        return hasLeft
    }
    await checks.wait("the text is finished, then sent") { !composer.isComposing && composer.text.isEmpty }
    await checks.wait("once") { view.transcript.rows.filter { $0.card?.markdown.shownText == "Composed" }.count == 1 }
    await checks.wait("and the field has the keyboard again") { actionUIWinUIElementHasFocus(composer.field.pointer) }

    // A host's draft, and another configuration.
    view.store.draft = "From the host"
    await checks.wait("the host's draft shows") { composer.text == "From the host" }
    view.store.draft = "Two\r\nlines"
    await checks.wait("also one with Windows line ends") { composer.text == "Two\nlines" }
    await checks.pause(200)
    checks.check(view.store.draft == "Two\r\nlines", "and it stays the host's: \(view.store.draft.debugDescription)")
    view.configuration = ChatConfiguration(inputEnabled: false)
    await checks.wait("it can be turned off") { !isEnabled(composer.field) && !isShown(composer.attachButton) }

    let reader = makeView(checks, host, ChatConfiguration(readOnly: true))
    checks.check(reader?.composer == nil, "a conversation to read has no composer")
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

private func call(_ status: ToolCallModel.Status, text: String = "", diff: ToolCallDiff? = nil, input: String? = nil,
                  output: String? = nil, title: String = "Edit the notes", kind: ToolCallModel.Kind = .edit) -> ToolCallModel {
    ToolCallModel(id: "call", title: title, kind: kind, status: status, contentText: text, diff: diff, rawInput: input,
                  rawOutput: output)
}

@MainActor
func checkChatToolCalls(_ checks: ViewChecks) async {
    let before = conversation(10)
    let host = Host(before + [.toolCall(call(.inProgress)), message("last", "Done.")])
    guard let view = makeView(checks, host) else { return }
    let transcript = view.transcript
    func show(_ call: ToolCallModel) {
        transcript.show(before + [.toolCall(call), message("last", "Done.")])
    }
    await checks.show(view.object, width: 420, height: 360)
    await checks.wait("the end shows") { transcript.rows.count == 12 && transcript.isAtEnd }
    guard let row = transcript.rows.first(where: { $0.item.id == "call" }), let card = row.toolCard else {
        checks.check(false, "a tool call has a card")
        return
    }
    checks.check(card.disclosure == nil, "without details there is nothing to unfold")
    await checks.render(view.object, "chat-tool-running")

    let diff = ToolCallDiff(path: "notes.txt", oldText: "One\nTwo\n", newText: "One\nThree\n")
    show(call(.inProgress, text: "It changes **one** line.", diff: diff, input: "{ \"line\": 2 }"))
    checks.check(row.toolCard === card && transcript.rows.contains { $0 === row }, "a change keeps the card")
    guard let disclosure = card.disclosure else {
        checks.check(false, "with details it can be unfolded")
        return
    }
    checks.check(!card.isOpen && card.detailObjects.isEmpty, "it is folded")
    checks.check(disclosure.title == "Edit the notes, Running", "its name has the state: \(disclosure.title)")
    await checks.wait("the line is as wide as the card") {
        let width = actionUIWinUIElementLayoutFrame(disclosure.button.pointer).width
        return width > 0 && width > actionUIWinUIElementLayoutFrame(card.object.pointer).width - 24
    }

    checks.check(actionUIWinUIAutomationInvoke(disclosure.button.pointer), "it is clicked")
    await checks.wait("three parts show") { card.detailObjects.count == 3 }
    await checks.pause(400)
    let bottom = transcript.top(row) + actionUIWinUIElementLayoutFrame(row.object.pointer).height
    checks.check(transcript.top(row) >= 0 && bottom <= transcript.state.viewportHeight, "all of it is in view: \(transcript.top(row)), \(bottom)")
    await checks.render(view.object, "chat-tool-open")
    let parts = card.detailObjects
    show(call(.completed, text: "It changes **one** line.", diff: diff, input: "{ \"line\": 2 }", output: "ok"))
    checks.check(card.detailObjects.count == 4, "an output comes under them")
    checks.check(zip(parts, card.detailObjects).allSatisfy { $0 === $1 }, "and the others are left alone")
    checks.check(disclosure.title == "Edit the notes, Completed", "it is completed: \(disclosure.title)")
    show(call(.failed, output: "no"))
    checks.check(card.detailObjects.count == 1 && card.isOpen, "parts that are gone go")
    await checks.pause(200)
    await checks.render(view.object, "chat-tool-failed")

    // All details go, and come again.
    checks.check(actionUIWinUIElementFocus(card.disclosure?.button.pointer), "the line has the keyboard")
    show(call(.failed))
    checks.check(card.disclosure == nil, "without details the line stands alone")
    show(call(.failed, output: "no"))
    checks.check(card.isOpen && card.detailObjects.count == 1, "it is unfolded again with new ones")
    let long = Array(repeating: "A long title", count: 40).joined(separator: "\n")
    show(call(.completed, title: long))
    await checks.pause(200)
    let height = actionUIWinUIElementLayoutFrame(card.object.pointer).height
    checks.check(height < 80, "a long title has two lines: \(height)")
    show(call(.completed, output: long, title: long))
    card.disclosure?.isOpen = false
    checks.check(actionUIWinUIAutomationInvoke(card.disclosure?.button.pointer), "a long output is unfolded")
    await checks.wait("its beginning goes to the top") { abs(transcript.top(row) - 12) < 1 }
    await checks.pause(400)
    checks.check(abs(transcript.top(row) - 12) < 1, "and stays there: \(transcript.top(row))")
    await checks.render(view.object, "chat-tool-long")
    show(call(.completed, title: long))
    card.setRequest(.init(isAtLength: true, isWaiting: false))
    await checks.wait("all of them when it is asked about") { actionUIWinUIElementLayoutFrame(card.object.pointer).height > 400 }

    // Another kind makes the line anew. It stays unfolded, and the old line is let go.
    card.setRequest(.init())
    show(call(.completed, output: "ok"))
    card.open()
    weak let old = card.disclosure
    show(call(.completed, output: "ok", kind: .execute))
    checks.check(old == nil && card.disclosure != nil, "another kind has a new line, and the old one goes")
    checks.check(card.isOpen && card.detailObjects.count == 1, "which is unfolded: \(card.detailObjects.count)")

    // The keyboard is on a link in the details, and they go.
    show(call(.completed, text: "See [this](https://example.com).", output: "ok"))
    await checks.pause(200)
    func focusLink() {
        checks.check(actionUIWinUIElementFocus(card.disclosure?.button.pointer), "the line has the keyboard")
        checks.check(actionUIWinUIElementGiveUpFocus(card.disclosure?.button.pointer), "it goes on")
        checks.check(card.detailObjects.first.map { actionUIWinUIElementContainsFocus($0.pointer) } == true, "to the link")
    }
    focusLink()
    show(call(.completed, output: "ok"))
    checks.check(actionUIWinUIElementHasFocus(card.disclosure?.button.pointer), "it is on the line when the link goes")
    show(call(.completed, text: "See [this](https://example.com)."))
    await checks.pause(200)
    focusLink()
    transcript.show(before)
    checks.check(transcript.hasFocus, "and in the transcript when the card goes")
}

/// The window of the checks is behind the others, so they say themselves whether it is the active one.
@MainActor
private enum CheckedWindow {
    static var isActive = true
    static var isPressed = false
}

@MainActor
func checkChatPermission(_ checks: ViewChecks) async {
    typealias Card = ChatWinUIPermissionCard
    CheckedWindow.isActive = true
    let ofWindow = Card.isWindowActive
    Card.isWindowActive = { _ in CheckedWindow.isActive }
    CheckedWindow.isPressed = false
    let ofPointer = Card.isPressed
    Card.isPressed = { _ in CheckedWindow.isPressed }
    defer { (Card.isWindowActive, Card.isPressed) = (ofWindow, ofPointer) }

    ChatTransportRegistry.shared.register("view-check") { _, _ in Partner() }
    let host = Host(conversation(4), config: ["protocol": "view-check"])
    Partner.current = nil
    guard let view = makeView(checks, host), let composer = view.composer else { return }
    await checks.show(view.object, width: 420, height: 480)
    await checks.wait("it is connected") { Partner.current != nil && actionUIWinUIElementIsEnabled(composer.field.pointer) }
    guard let partner = Partner.current else { return }
    checks.check(actionUIWinUIElementFocus(composer.field.pointer), "the field has the keyboard")

    let options: [PermissionRequest.Option] = [.init(id: "yes", name: "Allow", kind: .allowOnce), .init(id: "no", name: "Reject", kind: .rejectOnce)]
    let long = (1...60).map { "Line \($0) of it" }.joined(separator: "\n\n")
    partner.say.yield(.toolCall(call(.pending, text: long)))
    partner.say.yield(.permissionRequest(PermissionRequest(id: "first", toolCallID: "call", title: "May I edit the notes?", options: options)))
    await checks.wait("the card comes") { view.permission?.options.count == 2 }
    guard let card = view.permission else { return }
    checks.check(!card.isSettled, "it cannot be answered at once")
    checks.check(actionUIWinUIAutomationInvoke(card.options[0].pointer), "a click on Allow")
    await checks.pause(200)
    checks.check(partner.answers.isEmpty && view.permission === card, "does nothing yet")
    checks.check(view.transcript.rows.last { $0.toolCard != nil }?.toolCard?.isOpen == true, "what it would allow is unfolded")
    await checks.wait("a part of it is out of view, and the card says so") {
        !actionUIWinUIElementIsCollapsed(card.noticeLabel.pointer) && !actionUIWinUIElementIsCollapsed(card.showButton.pointer)
    }
    await checks.render(view.object, "chat-permission")
    checks.check(!card.options.contains { actionUIWinUIElementHasFocus($0.pointer) }, "the keyboard is on no option")
    await checks.wait("then it can be answered") { card.isSettled }

    // A host that adds its views again: the card leaves the window and comes back in the same turn.
    checks.putBack(view.object)
    await checks.wait("a card put back waits again") { !card.isSettled }
    await checks.wait("and settles") { card.isSettled }

    // The host hides the chat, and shows it again.
    _ = actionUIWinUIElementSetCollapsed(view.object, true)
    await checks.wait("a hidden card cannot be answered") { !card.isSettled }
    await checks.pause(Card.settling + 200)
    checks.check(!card.isSettled, "however long it is hidden")
    _ = actionUIWinUIElementSetCollapsed(view.object, false)
    await checks.pause(200)
    checks.check(!card.isSettled, "and it waits again when it is back")
    await checks.wait("then it settles") { card.isSettled }

    // An option is held down from the wait on.
    CheckedWindow.isPressed = true
    partner.say.yield(.toolCallUpdate(ToolCallUpdate(id: "call", contentText: "A third text")))
    await checks.wait("a change begins the wait") { !card.isSettled }
    await checks.pause(Card.settling * 2)
    checks.check(!card.isSettled, "it does not end while an option is held down")
    CheckedWindow.isPressed = false
    await checks.wait("but after that") { card.isSettled }

    // A change of the call, or another window: the wait begins again.
    partner.say.yield(.toolCallUpdate(ToolCallUpdate(id: "call", contentText: "Another text")))
    await checks.wait("a change of the call begins the wait anew") { !card.isSettled }
    await checks.wait("all of it is in view now") { actionUIWinUIElementIsCollapsed(card.showButton.pointer) }
    await checks.wait("and it settles again") { card.isSettled }
    CheckedWindow.isActive = false
    _ = actionUIWinUIAutomationInvoke(card.options[0].pointer)
    await checks.pause(100)
    checks.check(partner.answers.isEmpty, "nothing is answered from behind another window")
    CheckedWindow.isActive = true

    // The next request has a card of its own, that has to settle too.
    partner.say.yield(.permissionRequest(PermissionRequest(id: "second", toolCallID: nil, title: "And this?", options: [])))
    await checks.pause(100)
    checks.check(view.permission === card, "the oldest one is asked first")
    // As with the Tab key: a click gives an option no keyboard.
    _ = actionUIWinUIElementSetFocusOnClick(card.options[1].pointer, true)
    checks.check(actionUIWinUIElementFocus(card.options[1].pointer), "the keyboard is on Reject")
    checks.check(actionUIWinUIAutomationInvoke(card.options[1].pointer), "which is clicked")
    await checks.wait("it is answered") { partner.answers == ["first: no"] }
    await checks.wait("the next one comes") { view.permission.map { $0 !== card } ?? false }
    guard let next = view.permission else { return }
    checks.check(!next.isSettled && next.options.count == 1, "with a wait of its own and a way out")
    checks.check(!actionUIWinUIElementHasFocus(next.options[0].pointer), "and without the keyboard")
    await checks.render(view.object, "chat-permission-dismiss")
    await checks.wait("it settles") { next.isSettled }
    checks.check(actionUIWinUIAutomationInvoke(next.options[0].pointer), "Dismiss is clicked")
    await checks.wait("no card is left") { view.permission == nil && partner.answers.count == 2 }
    await checks.wait("the field has the keyboard again") { actionUIWinUIElementHasFocus(composer.field.pointer) }

    // Many options.
    let many = (1...30).map { PermissionRequest.Option(id: "\($0)", name: "The option number \($0)", kind: .rejectOnce) }
    partner.say.yield(.permissionRequest(PermissionRequest(id: "third", toolCallID: nil, title: long, options: many)))
    await checks.wait("a long question and many options are cut") { view.permission?.question.isCut == true && view.permission?.choices.isCut == true }
    await checks.pause(100)
    await checks.render(view.object, "chat-permission-long")
    let frame = view.permission.map { actionUIWinUIElementLayoutFrame($0.object.pointer) }
    checks.check((frame?.height ?? 1000) < 300, "the card leaves room for the conversation: \(frame?.height ?? 0)")
}

@MainActor
func checkChatPictures(_ checks: ViewChecks) async {
    let files = imageFiles(checks)
    guard files.count == 2 else { return }
    defer {
        for file in files {
            try? FileManager.default.removeItem(at: file)
        }
    }
    func item(_ id: String, _ url: URL, _ alt: String, size: ChatSize? = nil) -> ChatItem {
        .image(ChatImageItem(id: id, role: .agent, image: ChatImage(url: url, alt: alt, pixelSize: size)))
    }
    let gone = files[0].deletingLastPathComponent().appendingPathComponent("view-check-no-such-file.gif")
    let items = [item("loads", files[0], "Red", size: ChatSize(width: 600, height: 400)), item("gone", gone, "No file"),
                 item("odd", URL(string: "javascript:alert(1)")!, "Odd")]

    // By themselves.
    let host = Host(items)
    guard let view = makeView(checks, host) else { return }
    await checks.show(view.object, width: 420, height: 500)
    await checks.wait("three rows") { view.transcript.rows.count == 3 }
    let pictures = view.transcript.rows.compactMap(\.picture)
    guard pictures.count == 3 else {
        checks.check(false, "each has a picture: \(pictures.count)")
        return
    }
    await checks.wait("the first has its place") { actionUIWinUIElementLayoutFrame(pictures[0].object.pointer).height > 0 }
    let before = actionUIWinUIElementLayoutFrame(pictures[0].object.pointer)
    await checks.wait("the first is shown") { pictures[0].state == .shown }
    await checks.pause(200)
    let after = actionUIWinUIElementLayoutFrame(pictures[0].object.pointer)
    checks.check(abs(after.width - 280) < 1 && abs(after.height - 187) < 1, "in the sender's shape: \(after)")
    checks.check(abs(before.height - after.height) < 1, "which had its place before: \(before)")
    await checks.wait("a file that is not there fails") { pictures[1].state == .failed }
    checks.check(pictures[2].state == .failed, "an address of another kind is never read")
    checks.check(pictures[1].noteLines == ["No file (unavailable)"], "it says so, with its name: \(pictures[1].noteLines)")
    await checks.render(view.object, "chat-pictures")

    // With a click, and never.
    let long = (1...30).map { "Name \($0)" }.joined(separator: "\n")
    let other = Host([item("held", files[1], long), message("m", "After it.")])
    guard let held = makeView(checks, other, ChatConfiguration(remoteImages: .onClick)) else { return }
    await checks.show(held.object, width: 420, height: 400)
    await checks.wait("two rows") { held.transcript.rows.count == 2 }
    guard let picture = held.transcript.rows.first?.picture, let button = picture.button else {
        checks.check(false, "a held picture has a button")
        return
    }
    await checks.pause(200)
    checks.check(picture.state == .held(.awaitingClick), "it waits for a click: \(picture.state)")
    let place = actionUIWinUIElementLayoutFrame(picture.object.pointer)
    checks.check(place.width <= 281 && place.height >= 100 && place.height < 200, "a long name is cut: \(place)")
    await checks.render(held.object, "chat-picture-held")
    checks.check(actionUIWinUIElementFocus(button.pointer), "the button has the keyboard")
    checks.check(actionUIWinUIAutomationInvoke(button.pointer), "it is clicked")
    await checks.wait("the picture is shown") { picture.state == .shown }
    checks.check(held.transcript.hasFocus && picture.button == nil, "the button is gone, and the conversation has the keyboard")
    held.configuration = ChatConfiguration(remoteImages: .never)
    await checks.wait("a rule for all of them counts at once") { held.transcript.rows.first?.picture?.state == .held(.off) }
    checks.check(held.transcript.rows.first?.picture?.button == nil, "and then there is nothing to click")
}

@MainActor
func checkChatWaiting(_ checks: ViewChecks) async {
    ChatTransportRegistry.shared.register("view-check") { _, _ in Partner() }
    let host = Host(conversation(6), config: ["protocol": "view-check"])
    Partner.current = nil
    guard let view = makeView(checks, host), let composer = view.composer else { return }
    view.waitingDelay = 400
    await checks.show(view.object, width: 420, height: 360)
    await checks.wait("it is connected") { Partner.current != nil && actionUIWinUIElementIsEnabled(composer.field.pointer) }
    checks.check(actionUIWinUIAutomationSetValue(composer.field.pointer, "Hello"), "a text is written")
    await checks.wait("the draft has it") { view.store.draft == "Hello" }
    composer.submit()
    await checks.pause(100)
    checks.check(!view.transcript.isWaiting, "nothing says so at first")
    await checks.wait("then a row says that an answer is awaited") { view.transcript.isWaiting }
    await checks.pause(100)
    checks.check(view.transcript.isAtEnd && view.transcript.rowsAreInOrder, "at the end, and in view")
    await checks.render(view.object, "chat-waiting")
    view.transcript.show(view.store.items + [.system(id: "notice", text: "A notice.")])
    checks.check(view.transcript.isWaiting && view.transcript.rowsAreInOrder, "a row that comes goes before it")
    let waitingRow = view.transcript.waitingRow
    view.configuration = ChatConfiguration(showRoleLabels: false)
    checks.check(view.transcript.waitingRow != nil && view.transcript.waitingRow !== waitingRow && view.transcript.rowsAreInOrder,
                 "a new look makes it anew, at the end")
    Partner.current?.say.yield(.messageStart(itemID: "answer", role: .agent))
    Partner.current?.say.yield(.messageDelta(itemID: "answer", text: "Hi."))
    await checks.wait("it goes when the answer comes") { !view.transcript.isWaiting }
    checks.check(view.transcript.rowsAreInOrder, "and the rows are in order")
}

@MainActor
func checkChatSession(_ checks: ViewChecks) async {
    ChatTransportRegistry.shared.register("view-check") { _, _ in Partner() }
    let host = Host(conversation(6), config: ["protocol": "view-check"])
    Partner.current = nil
    guard let view = makeView(checks, host), let composer = view.composer else { return }
    await checks.show(view.object, width: 520, height: 480)
    await checks.wait("it is connected") { Partner.current != nil && actionUIWinUIElementIsEnabled(composer.field.pointer) }
    guard let partner = Partner.current else { return }
    func height(_ part: ShimObject) -> Double { actionUIWinUIElementLayoutFrame(part.pointer).height }
    checks.check(view.plan == nil && actionUIWinUIElementIsCollapsed(view.status.object.pointer), "without a session there is no plan and no line")

    // The plan.
    func plan(_ done: Int, of count: Int) -> [PlanEntry] {
        (0..<count).map { PlanEntry(id: $0, content: "Step \($0 + 1)", priority: nil, status: $0 < done ? .completed : $0 == done ? .inProgress : .pending) }
    }
    partner.say.yield(.plan(plan(1, of: 4)))
    await checks.wait("the plan shows") { view.plan?.rows.count == 4 }
    guard let panel = view.plan else { return }
    checks.check(panel.disclosure.title == "Plan (1/4)", "with how much is done: \(panel.disclosure.title)")
    await checks.pause(200)
    checks.check(view.transcript.isAtEnd, "the conversation is still at its end")
    let rows = panel.rows.map(\.object)
    partner.say.yield(.plan(plan(2, of: 4)))
    await checks.wait("a step is done") { panel.disclosure.title == "Plan (2/4)" }
    checks.check(panel.rows[0].object === rows[0] && panel.rows[3].object === rows[3], "the other steps keep their rows")
    checks.check(panel.rows[1].object !== rows[1] && panel.rows.count == 4, "and what has changed has a new one")

    // The options of the session, and what it has used.
    func mode(_ value: String) -> SessionConfigOption {
        .init(id: "mode", name: "Mode", category: "mode", currentValue: value, options: [.init(value: "ask", name: "Ask", description: nil),
                                                                                        .init(value: "build", name: "Build", description: nil)])
    }
    let model = SessionConfigOption(id: "model", name: "Model", category: "model", currentValue: "one",
                                    options: [.init(value: "one", name: "One", description: nil)])
    partner.say.yield(.configOptionsChanged([mode("ask"), model]))
    partner.say.yield(.usage(UsageInfo(used: 2400, size: 200_000, costAmount: 0.0123, costCurrency: "USD")))
    await checks.wait("two options show") { view.status.options.count == 2 && !actionUIWinUIElementIsCollapsed(view.status.object.pointer) }
    let menu = view.status.options[0]
    checks.check(menu.isMenu && menu.items.count == 2 && !view.status.options[1].isMenu, "one has a choice, and one has none")
    await checks.pause(200)
    await checks.render(view.object, "chat-session")
    checks.check(actionUIWinUIAutomationToggle(menu.items[1].object.pointer), "another mode is chosen")
    await checks.wait("the agent is asked for it") { partner.answers == ["mode = build"] }
    partner.say.yield(.configOptionsChanged([mode("build"), model]))
    await checks.pause(200)
    checks.check(view.status.options.first === menu, "the answer keeps the menu")

    // A change of the line keeps the keyboard on an option, and its menu open.
    // As Tab gives it: a click does not.
    _ = actionUIWinUIElementSetFocusOnClick(menu.object.pointer, true)
    checks.check(actionUIWinUIElementFocus(menu.object.pointer), "the menu takes the keyboard")
    _ = actionUIWinUIElementSetFocusOnClick(menu.object.pointer, false)
    partner.say.yield(.configOptionsChanged([mode("ask"), model]))
    await checks.wait("the agent changes the mode") { view.store.configOptions.first?.currentValue == "ask" }
    await checks.pause(200)
    checks.check(actionUIWinUIElementHasFocus(menu.object.pointer), "the menu keeps the keyboard")
    checks.check(actionUIWinUIAutomationToggle(menu.object.pointer), "the menu is opened")
    await checks.wait("its items show") { actionUIWinUIElementIsInWindow(menu.items[0].object.pointer) }
    let other = SessionConfigOption(id: "model", name: "Model", category: "model", currentValue: "two",
                                    options: [.init(value: "two", name: "Two", description: nil)])
    partner.say.yield(.configOptionsChanged([mode("ask"), other]))
    await checks.wait("the other option changes") { view.store.configOptions.last?.currentValue == "two" }
    await checks.pause(200)
    checks.check(actionUIWinUIElementIsInWindow(menu.items[0].object.pointer), "the menu is still open")
    var more = mode("ask")
    more = .init(id: more.id, name: more.name, category: more.category, currentValue: more.currentValue,
                 options: [.init(value: "plan", name: "Plan", description: nil)] + more.options)
    partner.say.yield(.configOptionsChanged([more, other]))
    await checks.wait("it has a new choice") { menu.items.count == 3 }
    await checks.pause(500)
    checks.check(!actionUIWinUIElementIsInWindow(menu.items[0].object.pointer), "an open menu closes before its choices change")
    partner.say.yield(.configOptionsChanged([mode("build"), other]))
    await checks.wait("and has the old ones again") { menu.items.count == 2 }

    // The commands.
    partner.say.yield(.commandsAvailable((1...7).map { SlashCommand(name: "command\($0)", description: "Does thing number \($0)") }
                                         + [SlashCommand(name: "help", description: "Says\nwhat there is")]))
    checks.check(actionUIWinUIAutomationSetValue(composer.field.pointer, "/"), "a slash is written")
    await checks.wait("the first commands show") { view.commands.rows.count == 5 }
    await checks.pause(200)
    checks.check(height(view.commands.moreLabel) > 0 && height(view.commands.object) > 5 * 24, "with a word that there are more")
    await checks.render(view.object, "chat-commands")
    checks.check(actionUIWinUIAutomationSetValue(composer.field.pointer, "/he"), "two letters more")
    await checks.wait("one is left") { view.commands.rows.count == 1 }
    await checks.pause(100)
    checks.check(actionUIWinUIElementLayoutFrame(view.commands.rows[0].pointer).width <= 520, "as wide as the chat")
    checks.check(height(view.commands.rows[0]) < 40, "in one line: \(height(view.commands.rows[0]))")
    checks.check(height(view.commands.object) < 50, "and the word is gone: \(height(view.commands.object))")
    checks.check(actionUIWinUIAutomationInvoke(view.commands.rows[0].pointer), "it is chosen")
    checks.check(composer.text == "/help " && actionUIWinUIElementHasFocus(composer.field.pointer), "it is in the field: \(composer.text)")
    await checks.wait("and the list goes") { actionUIWinUIElementIsCollapsed(view.commands.object.pointer) }

    // A long plan scrolls. An empty one goes.
    partner.say.yield(.plan(plan(3, of: 40)))
    await checks.wait("a long plan is cut") { view.plan?.list?.isCut == true }
    await checks.pause(100)
    checks.check(height(panel.object) < 200, "it leaves room for the conversation: \(height(panel.object))")
    await checks.render(view.object, "chat-plan-long")
    checks.check(actionUIWinUIAutomationInvoke(panel.disclosure.button.pointer), "it is folded")
    await checks.wait("only its line is left") { panel.list == nil && height(panel.object) < 60 }
    partner.say.yield(.plan([]))
    await checks.wait("an empty plan goes") { view.plan == nil }
}

/// ChatWinUIView.remoteImageRule: the host's answer for single pictures from the web, in Markdown and as messages.
@MainActor
func checkChatPictureRule(_ checks: ViewChecks) async {
    func picture(_ name: String) -> ChatItem {
        .image(ChatImageItem(id: name, role: .agent, image: ChatImage(url: URL(string: imageAddress(name))!, alt: "A picture")))
    }
    let markdown = ["named", "other"].map { "![A picture](\(imageAddress($0)))" }.joined(separator: "\n\n")
    let items = [picture("named"), picture("other"), message("text", markdown), .toolCall(call(.completed, text: markdown))]
    let host = Host(items)
    for alignment in ["single", "dual"] {
        let configuration = ChatConfiguration(dictionary: ["readOnly": true, "remoteImages": "on-click", "appearance": ["alignment": alignment]],
                                              logger: ConsoleChatLogger())
        guard let view = makeView(checks, host, configuration) else { return }
        view.remoteImageRule = { $0.lastPathComponent == "named.png" ? .automatic : nil }
        // What agents do has no place in a chat between people.
        let count = alignment == "dual" ? items.count - 1 : items.count
        await checks.show(view.object, width: 420, height: 700)
        await checks.wait("\(alignment): every item has a row") { view.transcript.rows.count == count }
        let rows = view.transcript.rows
        guard rows.count == count, let named = rows[0].picture, let other = rows[1].picture,
              let text = (rows[2].card?.markdown ?? rows[2].bubble?.markdown)?.body else {
            checks.check(false, "\(alignment): the rows are two pictures and a text, and a tool call")
            return
        }
        await checks.wait("\(alignment): a picture from the named server is fetched without a click") { named.state == .failed }
        checks.check(other.state == .held(.awaitingClick), "\(alignment): another one waits: \(other.state)")
        await checks.wait("\(alignment): so is one in a text") { text.images.count == 2 && text.images[0].failed }
        checks.check(text.images.last?.hold == .awaitingClick, "\(alignment): and another one there waits")
        if count == items.count {
            let card = rows[3].toolCard
            checks.check(card?.disclosure.map { actionUIWinUIAutomationInvoke($0.button.pointer) } == true, "a tool call is unfolded")
            await checks.wait("so is one in a tool call") { card?.detailTexts.first?.images.first?.failed == true }
            checks.check(card?.detailTexts.first?.images.last?.hold == .awaitingClick, "and another one there waits")
        }
        await checks.render(view.object, "chat-picture-rule-\(alignment)")
    }
}

/// Avatars follow a setting of their own, and a file on another computer is never one. The files are of this computer, one
/// by a path of the kind that can name another one, so the checks connect to none.
@MainActor
func checkChatAvatars(_ checks: ViewChecks) async {
    let files = imageFiles(checks)
    guard files.count == 2 else { return }
    defer {
        for file in files {
            try? FileManager.default.removeItem(at: file)
        }
    }
    let onServer = files[1].absoluteString.replacing("file:///", with: "file:////./")
    let people = [Participant(id: "ann", name: "Ann Lee", avatarURL: files[0].absoluteString),
                  Participant(id: "bo", name: "Bo", avatarURL: onServer)]
    let items = people.map { person in
        ChatItem.message(ChatMessage(id: person.id, role: .remote, text: "Hello!", isStreaming: false, senderID: person.id,
                                     timestamp: "2026-12-20T10:00:00Z"))
    }
    func avatars(_ setting: String) async -> [ChatWinUIAvatar] {
        let configuration = ChatConfiguration(dictionary: ["readOnly": true, "remoteImages": "never", "remoteAvatars": setting,
                                                           "appearance": ["alignment": "dual", "showAvatars": true]],
                                              logger: ConsoleChatLogger())
        guard let view = makeView(checks, Host([]), configuration) else { return [] }
        await checks.show(view.object, width: 420, height: 300)
        await checks.pause(200)
        view.transcript.show(entries: ChatWinUIPlace.entries(items, people, configuration))
        await checks.wait("\(setting): two avatars") { view.transcript.rows.compactMap(\.bubble?.avatar).count == 2 }
        let avatars = view.transcript.rows.compactMap(\.bubble?.avatar)
        if setting == "automatic" {
            await checks.wait("an avatar shows though the pictures of messages do not") { avatars.first?.showsPicture == true }
        }
        // Time for one that must not come.
        await checks.pause(500)
        await checks.render(view.object, "chat-avatars-\(setting)")
        return avatars
    }
    // The one that counts as another computer's can be read: by itself it would show.
    checks.check(FileManager.default.fileExists(atPath: files[1].path(percentEncoded: false)), "the other file is there")
    let shown = await avatars("automatic")
    checks.check(shown.last?.showsPicture == false, "a file on another computer is no avatar")
    let refused = await avatars("never")
    checks.check(refused.allSatisfy { !$0.showsPicture }, "with avatars off the initials show")
}

/// A chat between people: bubbles at both sides, with what stands around them.
@MainActor
func checkChatPeople(_ checks: ViewChecks) async {
    let files = imageFiles(checks)
    guard files.count == 2 else { return }
    defer {
        for file in files {
            try? FileManager.default.removeItem(at: file)
        }
    }
    let configuration = ChatConfiguration(dictionary: ["readOnly": true, "appearance": ["alignment": "dual", "showAvatars": true]],
                                          logger: ConsoleChatLogger())
    let people = [Participant(id: "me", name: "Me", isSelf: true), Participant(id: "ann", name: "Ann Lee", avatarURL: files[1].absoluteString),
                  Participant(id: "bo", name: "Bo")]
    func said(_ id: String, _ who: String, _ text: String, _ time: String, status: MessageStatus? = nil, deleted: Bool? = nil) -> ChatItem {
        .message(ChatMessage(id: id, role: who == "me" ? .local : .remote, text: text, isStreaming: false, senderID: who, timestamp: time,
                             status: status, deleted: deleted))
    }
    func sent(_ status: FileTransferStatus, _ progress: Double? = nil) -> ChatItem {
        var file = ChatFile(id: "file", role: .local, senderID: "me", timestamp: "2026-12-20T10:07:00Z", name: "holiday-plan.pdf", sizeBytes: 123_456)
        file.transferStatus = status
        file.progress = progress
        return .file(file)
    }
    let long = "This is a longer answer that does not fit into one line of the bubble, so it has some more."
    var items: [ChatItem] = [
        said("1", "ann", "Hello!", "2026-12-20T10:00:00Z"),
        said("2", "ann", long, "2026-12-20T10:01:00Z"),
        said("3", "bo", "Hi", "2026-12-20T10:02:00Z"),
        said("4", "me", "Ok", "2026-12-20T10:03:00Z", status: .failed),
        said("5", "me", "**All** good", "2026-12-20T10:03:30Z", status: .read),
        said("6", "bo", "", "2026-12-20T10:04:00Z", deleted: true),
        .image(ChatImageItem(id: "7", role: .remote, senderID: "ann", timestamp: "2026-12-20T10:05:00Z",
                             image: ChatImage(url: files[0], alt: "Red", pixelSize: ChatSize(width: 600, height: 400)),
                             caption: "From the holiday")),
        sent(.transferring, 0.4),
        .error(id: "8", text: "The connection was lost."),
    ]
    guard let view = makeView(checks, Host([]), configuration) else { return }
    let transcript = view.transcript
    var (resent, canceled): ([String], [String]) = ([], [])
    transcript.onResend = { resent.append($0) }
    transcript.onCancel = { canceled.append($0) }
    await checks.show(view.object, width: 520, height: 760)
    await checks.pause(200)
    func show() {
        transcript.show(entries: ChatWinUIPlace.entries(items, people, configuration))
    }
    show()
    await checks.wait("every item has a row") { transcript.rows.count == items.count }
    guard transcript.rows.count == items.count else { return }
    let bubbles = transcript.rows.map(\.bubble)
    guard let first = bubbles[0], let second = bubbles[1], let own = bubbles[3], let last = bubbles[4], let deleted = bubbles[5],
          let picture = bubbles[6], let file = bubbles[7] else {
        checks.check(false, "what people have sent is in bubbles")
        return
    }
    checks.check(bubbles[8] == nil, "an error is not")
    await checks.wait("the picture and the sender's picture are shown") {
        picture.picture?.state == .shown && second.avatar?.showsPicture == true
    }
    await checks.pause(200)
    /// In the window, as they are drawn.
    func frame(_ object: ShimObject?) -> ActionUIWinUIRect {
        var bounds = ActionUIWinUIRect(x: 0, y: 0, width: 0, height: 0)
        if let object {
            _ = actionUIWinUIElementBoundsIn(object.pointer, transcript.scroll.pointer, &bounds)
        }
        return bounds
    }
    let width = actionUIWinUIElementLayoutFrame(transcript.scroll.pointer).width
    // The sides, and the room.
    checks.check(abs(frame(first.box).x - (12 + ChatWinUIBubble.gutter)) < 1, "others are at the start, beside the avatar: \(frame(first.box))")
    checks.check(abs(frame(own.box).x + frame(own.box).width - (width - 12)) < 1, "the user is at the end: \(frame(own.box)), \(width)")
    checks.check(frame(own.box).width < 80, "a short message has a small bubble: \(frame(own.box).width)")
    checks.check(frame(second.box).width <= (width - 24) * 0.75 + 1 && frame(second.box).height > 45,
                 "a long one leaves the other side free: \(frame(second.box))")
    // What stands around them.
    checks.check(transcript.rows.allSatisfy { $0.placed != nil && $0.placed?.day == nil }, "one day needs no line")
    checks.check(first.name != nil && second.name == nil && bubbles[2]?.name != nil && own.name == nil, "a name is over the first of a run")
    checks.check(first.avatar == nil && second.avatar != nil && bubbles[2]?.avatar?.showsPicture == false, "an avatar is beside the last")
    let (avatar, bubble) = (frame(second.avatar?.object), frame(second.box))
    checks.check(abs(avatar.width - 28) < 1 && abs(avatar.y + avatar.height - bubble.y - bubble.height) < 1,
                 "at its lower edge: \(avatar), \(bubble)")
    checks.check(first.time == nil && second.time != nil && last.time != nil, "the time is under the last")
    checks.check(own.delivery != nil && last.delivery != nil && second.delivery == nil, "the state is under the user's own")
    checks.check(deleted.deleted != nil && deleted.markdown == nil, "a deleted message says so")
    checks.check(picture.markdown?.shownText == "From the holiday" && frame(picture.box).width <= 281,
                 "a picture has its caption: \(frame(picture.box))")
    checks.check(file.file?.shownName == "holiday-plan.pdf" && file.file?.shownDetail.contains("40%") == true,
                 "a file says what it is: \(file.file?.shownDetail ?? "")")
    await checks.render(view.object, "chat-people")

    // The buttons.
    checks.check(own.delivery.map { actionUIWinUIAutomationInvoke($0.pointer) } == true && resent == ["4"],
                 "a failed message is sent again: \(resent)")
    checks.check(file.file?.cancel.map { actionUIWinUIAutomationInvoke($0.pointer) } == true && canceled == ["file"],
                 "a transfer is ended: \(canceled)")

    // The changes. A row that stays keeps its bubble.
    let button = own.delivery
    items[7] = sent(.transferring, 0.8)
    let cancel = file.file?.cancel
    show()
    checks.check(transcript.rows[7].bubble === file && file.file?.cancel === cancel, "the button stays while the number changes")
    checks.check(file.file?.shownDetail.contains("80%") == true, "the number is new")
    if let cancel {
        checks.check(actionUIWinUIElementFocusAsTab(cancel), "the button takes the keyboard")
    }
    items[7] = sent(.failed)
    show()
    checks.check(file.file?.cancel == nil && file.file?.retry != nil, "a failed one can be tried again")
    checks.check(transcript.hasFocus, "the conversation has the keyboard when the button goes")
    checks.check(file.file?.retry.map { actionUIWinUIAutomationInvoke($0.pointer) } == true && resent == ["4", "file"], "it is: \(resent)")
    items[3] = said("4", "me", "Ok", "2026-12-20T10:03:00Z", status: .sent)
    show()
    checks.check(transcript.rows[3].bubble === own && own.delivery == nil && button != nil, "the state goes from one that is not the last")
    // Within the minute of a run.
    items.insert(said("0", "ann", "Good morning", "2026-12-20T09:59:30Z"), at: 0)
    show()
    checks.check(transcript.rows[1].bubble === first && first.name == nil && transcript.rows[0].bubble?.name != nil,
                 "the name goes to the new first one")
    items.insert(said("before", "bo", "See you tomorrow", "2026-12-18T12:00:00Z"), at: 0)
    show()
    checks.check(transcript.rows[0].placed?.day == nil && transcript.rows[1].placed?.day != nil, "a day is over its first message")
    checks.check(transcript.rowsAreInOrder, "the rows are in order")

    // Somebody is typing.
    transcript.typing = ["Ann Lee"]
    checks.check(transcript.typingRow != nil && transcript.rowsAreInOrder, "a row says who is typing")
    items.append(said("9", "ann", "Bye", "2026-12-21T10:00:00Z"))
    show()
    checks.check(transcript.rowsAreInOrder && transcript.rows.last?.placed?.day != nil, "it stays the last one")
    await checks.pause(300)
    checks.check(transcript.isAtEnd, "and the end is followed")
    await checks.render(view.object, "chat-people-typing")
    transcript.typing = []
    checks.check(transcript.typingRow == nil && transcript.rowsAreInOrder, "it goes")

    // A deleted message that comes back keeps its bubble.
    guard let gone = transcript.rows.first(where: { $0.item.id == "6" })?.bubble else {
        checks.check(false, "the deleted message has a bubble")
        return
    }
    items[items.firstIndex { $0.id == "6" } ?? 0] = said("6", "bo", "Back", "2026-12-20T10:04:00Z")
    show()
    checks.check(transcript.rows.first { $0.item.id == "6" }?.bubble === gone && gone.deleted == nil && gone.markdown?.shownText == "Back",
                 "a message that comes back has its text again")

    // The waiting row has room over it, as the rows have no spacing.
    transcript.isWaiting = true
    await checks.pause(300)
    await checks.render(view.object, "chat-people-waiting")
    transcript.isWaiting = false

    // Rows of the other alignment would only be replaced by the next entries.
    transcript.look = ChatWinUIRowLook(ChatConfiguration(dictionary: ["readOnly": true], logger: ConsoleChatLogger()))
    checks.check(transcript.rows.isEmpty && transcript.rowsAreInOrder, "another alignment has no rows until its entries come")
}

/// Reactions and quotes, in a chat between people.
@MainActor
func checkChatAnswers(_ checks: ViewChecks) async {
    let configuration = ChatConfiguration(dictionary: ["readOnly": true, "appearance": ["alignment": "dual"]], logger: ConsoleChatLogger())
    let people = [Participant(id: "me", name: "Me", isSelf: true), Participant(id: "ann", name: "Ann Lee")]
    func said(_ number: Int, _ text: String, _ reactions: [Reaction]? = nil, replyTo: ReplyRef? = nil) -> ChatItem {
        let isOwn = number % 2 == 1
        return .message(ChatMessage(id: "\(number)", role: isOwn ? .local : .remote, text: text, isStreaming: false,
                                    senderID: isOwn ? "me" : "ann", reactions: reactions, replyTo: replyTo))
    }
    let reply = ReplyRef(itemID: "0", excerpt: "Message 0\nwith more lines\nthan two\nof them", senderName: "Ann Lee")
    var items = (0..<20).map { said($0, "Message \($0)") }
    items[16] = said(16, "A longer message with reactions", [Reaction(emoji: "\u{1F44D}", count: 3, mine: true),
                                                             Reaction(emoji: "\u{2764}\u{FE0F}", count: 1, mine: false)])
    items[17] = said(17, "Ok", (0..<12).map { Reaction(emoji: String(UnicodeScalar(0x1F600 + $0)!), count: 2, mine: false) })
    items[19] = said(19, "Yes", replyTo: reply)
    guard let view = makeView(checks, Host([]), configuration) else { return }
    let transcript = view.transcript
    var reacted: [String] = []
    transcript.onReact = { reacted.append($0 + " " + $1) }
    await checks.show(view.object, width: 420, height: 480)
    await checks.pause(200)
    func show(reactions: Bool = true) {
        transcript.show(entries: ChatWinUIPlace.entries(items, people, configuration, showsReactions: reactions))
    }
    show()
    await checks.wait("every message has a row") { transcript.rows.count == items.count }
    await checks.pause(300)
    guard transcript.rows.count == items.count, let bubble = transcript.rows[16].bubble, let own = transcript.rows[17].bubble,
          let answer = transcript.rows[19].bubble, let reactions = bubble.reactions, let many = own.reactions, let quote = answer.quote else {
        checks.check(false, "they have their reactions and the quote")
        return
    }
    await checks.render(view.object, "chat-answers")
    // The mark is under the reactions, whose box hides it.
    own.highlight()
    checks.check(own.mark != nil, "a bubble with reactions is marked")
    await checks.pause(100)
    await checks.render(view.object, "chat-answer-mark")
    func frame(_ object: OpaquePointer) -> ActionUIWinUIRect {
        var bounds = ActionUIWinUIRect(x: 0, y: 0, width: 0, height: 0)
        _ = actionUIWinUIElementBoundsIn(object, transcript.scroll.pointer, &bounds)
        return bounds
    }
    func frame(_ object: ShimObject) -> ActionUIWinUIRect { frame(object.pointer) }
    let (badge, box) = (frame(reactions.object), frame(bubble.box))
    checks.check(reactions.chips.count == 2 && badge.height > 14 && badge.height < 32, "a chip for each emoji: \(badge)")
    checks.check(abs(badge.x + badge.width - box.x - box.width - 10) < 1 && abs(badge.y + badge.height - box.y - 6) < 1,
                 "at the inner corner, a little over it: \(badge), \(box)")
    let (ownBadge, ownBox) = (frame(many.object), frame(own.box))
    checks.check(ownBadge.x >= 12 && abs(ownBadge.x + ownBadge.width - ownBox.x - ownBox.width) < 1 && ownBadge.height > 40,
                 "many have more lines, and stay in the row: \(ownBadge), \(ownBox)")
    checks.check(actionUIWinUIAutomationInvoke(reactions.chips[0].button.pointer) && reacted == ["16 \u{1F44D}"], "a click is told: \(reacted)")

    // A chip that stays keeps the keyboard. One that goes gives it to the conversation.
    let (thumb, heart) = (reactions.chips[0], reactions.chips[1])
    checks.check(actionUIWinUIElementFocusAsTab(heart.button), "a chip takes the keyboard")
    items[16] = said(16, "A longer message with reactions", [Reaction(emoji: "\u{2764}\u{FE0F}", count: 2, mine: true)])
    show()
    checks.check(bubble.reactions?.chips.count == 1 && bubble.reactions?.chips.first?.button === heart.button, "one stays")
    checks.check(actionUIWinUIElementContainsFocus(heart.button.pointer) && !actionUIWinUIElementContainsFocus(thumb.button.pointer), "with the keyboard")
    show(reactions: false)
    checks.check(bubble.reactions == nil && transcript.hasFocus, "without them the conversation has it")

    // The quote.
    let height = frame(quote.object).height
    checks.check(height > 40 && height < 60, "a quote has the name and two lines: \(height)")
    checks.check(frame(quote.object).y < (answer.markdown?.body).map { frame($0.object).y } ?? 0, "over the text")
    checks.check(actionUIWinUIAutomationInvoke(quote.object.pointer), "it is clicked")
    checks.check(!transcript.isFollowing, "the end is not followed then")
    checks.check(transcript.rows[0].bubble?.mark != nil, "its message is marked")
    await checks.wait("and in view") { frame(transcript.rows[0].object).y >= 0 }
    await checks.pause(100)
    await checks.render(view.object, "chat-answer-goes-to")
    await checks.wait("the mark goes") { transcript.rows[0].bubble?.mark == nil }
    checks.check(!transcript.showItem("gone"), "a message that is not there is not shown")
    guard case .message(var message) = items[19] else { return }
    message.deleted = true
    items[19] = .message(message)
    show()
    checks.check(answer.quote == nil && answer.deleted != nil, "a deleted one has no quote")
}

/// The menu of a message: reactions, a reply, an edit and deleting.
@MainActor
func checkChatMenu(_ checks: ViewChecks) async {
    ChatTransportRegistry.shared.register("view-check") { _, _ in Partner() }
    let settings: [String: Any] = ["protocol": "view-check", "appearance": ["alignment": "dual"],
                                   "features": ["reactions": true, "editing": true, "deletion": true, "replies": true]]
    let configuration = ChatConfiguration(dictionary: settings, logger: ConsoleChatLogger())
    let own = ChatItem.message(ChatMessage(id: "own", role: .local, text: "My message", isStreaming: false,
                                           reactions: [Reaction(emoji: "\u{1F44D}", count: 1, mine: true)]))
    let host = Host(conversation(6) + [message("theirs", "Their message", .remote), own], config: settings)
    Partner.current = nil
    guard let view = makeView(checks, host, configuration), let composer = view.composer else { return }
    let transcript = view.transcript
    await checks.show(view.object, width: 420, height: 520)
    await checks.wait("it is connected") { Partner.current != nil && actionUIWinUIElementIsEnabled(composer.field.pointer) }
    guard let partner = Partner.current, let mine = transcript.rows.first(where: { $0.item.id == "own" })?.bubble,
          let theirs = transcript.rows.first(where: { $0.item.id == "theirs" })?.bubble else {
        checks.check(false, "both messages have a bubble")
        return
    }
    await checks.pause(200)
    func open(_ bubble: ChatWinUIBubble) async {
        checks.check(actionUIWinUIFlyoutShow(bubble.menu.object.pointer, bubble.box.pointer, ActionUIWinUIFlyoutPlacementBottom), "a menu opens")
        await checks.wait("it is open") { actionUIWinUIFlyoutIsOpen(bubble.menu.object.pointer) && bubble.menu.shown != nil }
        await checks.pause(200)
    }
    /// As a click on it does, which closes the menu too.
    func choose(_ choice: ChatWinUIItemMenu.Choice, _ bubble: ChatWinUIBubble) async {
        let item = bubble.menu.choices[choice]
        checks.check(item.map { actionUIWinUIAutomationInvoke($0.pointer) } == true, "\(choice.rawValue) is chosen")
        _ = actionUIWinUIFlyoutHide(bubble.menu.object.pointer)
        await checks.wait("the menu is closed and empty") { bubble.menu.shown == nil }
    }

    // What there is to do.
    checks.check(mine.menu.shown == nil && mine.menu.choices.isEmpty, "a closed menu has no entries")
    await open(theirs)
    checks.check(theirs.menu.shown?.choices == [.reply, .copy], "a message of others: \(theirs.menu.shown?.choices ?? [])")
    checks.check(theirs.menu.reactions.count == ChatDualText.quickReactions.count, "with the reactions")
    checks.check(theirs.menu.reactions.first.map { actionUIWinUIAutomationToggle($0.pointer) } == true, "one is chosen")
    await checks.wait("it is sent") { partner.answers == ["theirs + \u{1F44D}"] }
    await choose(.reply, theirs)

    // A reply.
    await checks.wait("the composer is for a reply") { composer.task != nil }
    checks.check(actionUIWinUIElementLayoutFrame(composer.bar.object.pointer).height > 20 && !composer.bar.text.isEmpty, "the bar says so: \(composer.bar.text)")
    await checks.wait("the field has the keyboard") { actionUIWinUIElementHasFocus(composer.field.pointer) }
    await checks.render(view.object, "chat-reply")
    composer.replaceText("My answer")
    composer.submit()
    await checks.wait("the answer names the message") { partner.answers.last == "theirs < My answer" }
    checks.check(composer.task == nil && composer.text.isEmpty, "the composer is for new messages again")

    // An edit, and the draft from before.
    composer.replaceText("A draft")
    await open(mine)
    checks.check(mine.menu.shown?.choices == [.reply, .edit, .copy, .delete], "an own message: \(mine.menu.shown?.choices ?? [])")
    checks.check(mine.menu.shown?.ownReactions == ["\u{1F44D}"], "with the user's reaction")
    await checks.render(view.object, "chat-menu")
    await choose(.edit, mine)
    await checks.wait("the field has the message") { composer.text == "My message" }
    checks.check(view.keyPressed(ChatWinUIKey(virtualKey: VK_ESCAPE)), "Escape is for the composer")
    checks.check(composer.task == nil && composer.text == "A draft", "it ends the edit, and the draft is back: \(composer.text)")
    checks.check(!view.keyPressed(ChatWinUIKey(virtualKey: VK_ESCAPE)), "the next one is for the window")
    await open(mine)
    await choose(.edit, mine)
    await checks.wait("the field has it again") { composer.text == "My message" }
    composer.submit()
    checks.check(composer.task == nil && composer.text == "A draft", "the same text is not sent, and the draft is back")
    await open(mine)
    await choose(.edit, mine)
    await checks.wait("and again") { composer.task != nil }
    composer.replaceText("My new message")
    composer.submit()
    await checks.wait("another text is") { partner.answers.last == "own = My new message" }
    checks.check(partner.answers.count == 3, "each once: \(partner.answers)")

    // Deleting asks first.
    let ask = view.askToDelete
    var asked: [@MainActor () -> Void] = []
    view.askToDelete = { asked.append($0) }
    await open(mine)
    await choose(.delete, mine)
    await checks.wait("the user is asked") { asked.count == 1 }
    checks.check(partner.answers.count == 3, "nothing is deleted before the answer")
    asked.first?()
    await checks.wait("then it is") { partner.answers.last == "own deleted" }
    view.askToDelete = ask

    // What goes while it is worked on.
    await open(mine)
    await choose(.edit, mine)
    await checks.wait("the message is edited") { composer.task != nil }
    await open(mine)
    partner.say.yield(.messageDeleted(itemID: "own"))
    await checks.wait("a deleted message ends the edit") { composer.task == nil }
    await checks.wait("and closes its menu") { mine.menu.shown == nil }
    checks.check(composer.text == "A draft", "the draft is back: \(composer.text)")

    // The server gives a message that was just sent its own id, and the row is made anew.
    func sentRow() -> ChatWinUIRow? {
        transcript.rows.last { row in
            guard case .message(let message) = row.item else {
                return false
            }
            return message.text == "Sent now"
        }
    }
    composer.replaceText("Sent now")
    composer.submit()
    await checks.wait("the message has a bubble") { sentRow()?.bubble != nil }
    if let row = sentRow(), let sent = row.bubble {
        let localID = row.item.id
        let sentMenu = sent.menu.object
        await open(sent)
        partner.say.yield(.messageIDConfirmed(localID: localID, serverID: "server-sent"))
        await checks.wait("it has the new id") { sentRow()?.item.id == "server-sent" }
        checks.check(localID.hasPrefix("user-") && sentRow()?.bubble !== sent, "the row is made anew: \(localID)")
        await checks.wait("the menu of the row that went is closed") { !actionUIWinUIFlyoutIsOpen(sentMenu.pointer) }
    } else {
        checks.check(false, "the message that was sent has a bubble")
    }

    let question = ChatWinUIQuestion()
    var agreed = 0
    checks.check(question.ask("Delete this message?", action: "Delete", over: view.root) { agreed += 1 }, "the question is shown")
    await checks.pause(300)
    question.close()
    await checks.wait("and closed without an answer") { question.dialog == nil }
    checks.check(agreed == 0, "which is no yes")
}

/// What a search finds is marked in each kind of row, and comes into view.
@MainActor
func checkChatFind(_ checks: ViewChecks) async {
    let long = (0..<120).map { $0 == 90 ? "Paragraph with the needle." : "Paragraph \($0)." }.joined(separator: "\n\n")
    let table = "| A | B |\n|---|---|\n| one | a needle |"
    let first = [message("1", "A **nee**dle\n\nand a needle")]
    let items: [ChatItem] = first + (0..<12).map { message("m\($0)", "Text \($0)\n\nMore") } + [
        .system(id: "s", text: "The needle of the system"), .error(id: "e", text: "No needle"),
        .thought(ChatMessage(id: "h", role: .agent, text: "A thought\n\nwith a needle", isStreaming: false)),
        .toolCall(ToolCallModel(id: "t", title: "Look for the needle", kind: .search, status: .completed, contentText: "",
                                rawInput: "x\na needle", rawOutput: "needle, needle")),
        .file(ChatFile(id: "f", role: .remote, name: "needle.txt")), message("long", long), message("table", table), message("end", "The end"),
    ]
    ChatTransportRegistry.shared.register("view-check") { _, _ in Partner() }
    Partner.current = nil
    // The chat does not keep it.
    let host = Host(items, config: ["protocol": "view-check"])
    defer { withExtendedLifetime(host) {} }
    guard let view = makeView(checks, host) else { return }
    let (store, transcript) = (view.store, view.transcript)
    await checks.show(view.object, width: 480, height: 420)
    await checks.wait("every item has a row") { transcript.rows.count == items.count && transcript.isAtEnd && Partner.current != nil }
    guard let partner = Partner.current else { return }
    store.setFindScope(.all)
    store.setFindQuery("needle")
    checks.check(store.find.hits.count == 12, "all are found: \(store.find.hits.count)")

    /// Whether the match that the reader is on is in view, and where it is.
    func place() -> (isInView: Bool, top: Double) {
        var bounds = ActionUIWinUIRect(x: 0, y: 0, width: 0, height: 0)
        guard let hit = store.find.current, let row = transcript.rows.first(where: { $0.item.id == hit.itemID }),
              let place = row.place(of: hit.field), place.height > 0,
              actionUIWinUIElementBoundsIn(place.object, transcript.scroll.pointer, &bounds) else {
            return (false, .nan)
        }
        let top = bounds.y + place.top
        return (top >= 0 && top + place.height <= transcript.state.viewportHeight, top)
    }
    for index in store.find.hits.indices {
        let hit = store.find.hits[index]
        await checks.wait("match \(index) (\(hit.itemID), \(hit.field)) comes into view") { place().isInView }
        if index == 0 {
            checks.check(!transcript.isFollowing, "the end is not followed any more")
            await checks.render(view.object, "chat-find")
        }
        if hit.itemID == "t", hit.field == .title {
            checks.check(transcript.rows.first { $0.toolCard != nil }?.toolCard?.isOpen == false, "the title is seen with the card folded")
        }
        if hit.itemID == "long" {
            await checks.render(view.object, "chat-find-long")
        }
        if index + 1 < store.find.hits.count {
            store.findNext()
            await checks.pause(60)
        }
    }
    checks.check(transcript.rows.compactMap(\.thoughtCard).allSatisfy(\.disclosure.isOpen), "the thought is unfolded")
    checks.check(transcript.rows.compactMap(\.toolCard).allSatisfy(\.isOpen), "and the call")

    // What is in view stays where it is.
    while store.find.current?.itemID != "long" {
        store.findPrevious()
    }
    await checks.pause(1200)
    let before = place()
    store.setFindQuery("the needle.")
    await checks.pause(200)
    checks.check(store.find.current?.itemID == "long" && before.isInView && abs(place().top - before.top) < 1,
                 "a longer term moves nothing: \(before), \(place())")
    // A match that is not drawn, the break between two paragraphs: its text comes into view.
    var pattern = store.find.options
    pattern.regularExpression = true
    store.setFindOptions(pattern)
    store.setFindQuery("\\nand a needle")
    await checks.wait("the break is found: \(store.find.hits.count)") { store.find.hits.count == 1 && store.find.current?.itemID == "1" }
    await checks.wait("its message comes into view: \(transcript.state.offsetY)") { transcript.state.offsetY < 40 }
    pattern.regularExpression = false
    store.setFindOptions(pattern)
    store.setFindQuery("the needle.")
    await checks.pause(200)
    // The reader goes on, and a message comes.
    transcript.readerScrolls(to: 0)
    await checks.pause(200)
    partner.say.yield(.messageReceived(ChatMessage(id: "new", role: .agent, text: "The needle. New", isStreaming: false)))
    await checks.pause(300)
    checks.check(transcript.state.offsetY < 1, "the reader stays at the top: \(transcript.state.offsetY)")
    checks.check(transcript.rows.last?.found[.body]?.ranges.count == 1, "the new message is marked")
    store.dismissFind()
    await checks.pause(100)
    checks.check(transcript.rows.allSatisfy(\.found.isEmpty), "without a search nothing is marked")
}

/// The bar that searches the conversation, and its keys.
@MainActor
func checkChatFindBar(_ checks: ViewChecks) async {
    let items = [message("1", "One word"), message("2", "Two words"), message("3", "Three")]
    let host = Host(items, config: ["protocol": "local", "transport": [String: Any]()])
    defer { withExtendedLifetime(host) {} }
    guard let view = makeView(checks, host), let composer = view.composer else { return }
    let (store, bar) = (view.store, view.findBar)
    await checks.show(view.object, width: 480, height: 420)
    await checks.wait("every item has a row") { view.transcript.rows.count == items.count }
    let (control, shift) = (UInt32(ActionUIWinUIModifierControl), UInt32(ActionUIWinUIModifierShift))
    func press(_ key: Int32, _ modifiers: UInt32 = 0, isHeld: Bool = false) -> Bool {
        view.keyPressed(ChatWinUIKey(virtualKey: key, modifiers: modifiers, isHeld: isHeld))
    }
    func text(_ label: ShimObject) -> String {
        guard let copied = actionUIWinUIElementCopyAutomationText(label.pointer, ActionUIWinUIAutomationName) else { return "" }
        defer { actionUIWinUIFreeString(copied) }
        return String(cString: copied)
    }
    checks.check(actionUIWinUIElementIsCollapsed(bar.object.pointer), "the bar is closed")
    checks.check(!press(VK_F3) && !press(0x47, control) && !press(VK_ESCAPE), "its keys are the window's then")
    checks.check(press(0x46, control), "Ctrl+F is taken")
    await checks.wait("the bar opens with the keyboard in its field") { actionUIWinUIElementHasFocus(bar.field.pointer) }
    _ = actionUIWinUITextBoxSetText(bar.field.pointer, "word")
    await checks.wait("what is typed is found: \(text(bar.count))") { text(bar.count) == "1 of 2" }
    await checks.render(view.object, "chat-find-bar")
    checks.check(press(VK_RETURN), "Return is the bar's")
    await checks.wait("and goes on") { text(bar.count) == "2 of 2" }
    checks.check(press(VK_RETURN, shift) && press(VK_F3) && press(0x47, control) && press(VK_F3, shift), "the others are too")
    await checks.wait("one back, two on, one back") { text(bar.count) == "2 of 2" }
    checks.check(actionUIWinUIAutomationInvoke(bar.next.pointer), "a click goes on")
    await checks.wait("to the first") { text(bar.count) == "1 of 2" }
    if let words = bar.checks.first(where: { if case .option(\.wholeWord) = $0.choice { true } else { false } }) {
        checks.check(actionUIWinUIAutomationToggle(words.item.pointer), "an option is chosen")
        await checks.wait("and holds") { text(bar.count) == "1 of 1" }
    }
    _ = actionUIWinUITextBoxSetText(bar.field.pointer, "nothing")
    await checks.wait("nothing is found") { text(bar.count) == "No matches" }
    checks.check(!actionUIWinUIAutomationInvoke(bar.next.pointer), "there is no next one")
    checks.check(press(VK_ESCAPE), "Escape closes the bar")
    checks.check(press(VK_ESCAPE, isHeld: true), "and is not the window's while it is held")
    await checks.wait("it is gone") { actionUIWinUIElementIsCollapsed(bar.object.pointer) }
    checks.check(!store.find.isPresented && store.find.query.isEmpty && bar.text.isEmpty, "with its term")
    checks.check(actionUIWinUIElementHasFocus(composer.field.pointer), "the composer has the keyboard")
    checks.check(!press(VK_ESCAPE), "and Escape is the window's")

    // A host's search takes no keyboard.
    store.setFindQuery("Three")
    store.presentFind(focus: false)
    await checks.wait("the bar shows the host's term") { bar.text == "Three" && text(bar.count) == "1 of 1" }
    checks.check(actionUIWinUIElementHasFocus(composer.field.pointer), "the user types on")
    view.configuration = ChatConfiguration(dictionary: ["showFindBar": false], logger: ConsoleChatLogger())
    store.dismissFind()
    await checks.pause(100)
    checks.check(!press(0x46, control) && !store.find.isPresented, "a chat without the bar leaves Ctrl+F to the window")
}

/// Gives an element the keyboard as the Tab key does. A click on it does not.
@MainActor
private func actionUIWinUIElementFocusAsTab(_ object: ShimObject) -> Bool {
    _ = actionUIWinUIElementSetFocusOnClick(object.pointer, true)
    defer { _ = actionUIWinUIElementSetFocusOnClick(object.pointer, false) }
    return actionUIWinUIElementFocus(object.pointer)
}
