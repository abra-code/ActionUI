// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUIComposer.swift
/*
 The composer: the field for the user's message with Send, or Stop while an answer is on its way, a button for the host's
 file picker if it has one, and above them a line that says when there is no connection.

 The field grows with its text from one line (three with submitOn "modifier-return") to eight and then scrolls. Its text is
 the store's draft, so it outlives the view.

 Return: a key that an input method takes for its composition does not come here as Return, and while one composes Return is
 left to the field, so a Return that ends a composition never sends. Shift+Return makes a new line. Control+Return sends,
 and with "modifier-return" only that does; it is the button's key there, so during an answer, when there is no Send, it
 does nothing.

 In a chat between people the text can be for something else than a new message: an answer to one, or another text for one. A
 bar over the field says so. While a message is edited the draft from before is kept, and it comes back at the end.

 Escape stops the answer. Without an answer it ends a reply or an edit, and else it is left to the window, which may close a
 dialog with it.
*/

#if os(Windows)

import CWinUI
import FoundationEssentials
import WinUISupport
@_spi(ChatViewHost) import ChatView

@MainActor
final class ChatWinUIComposer {
    /// What it shows of the store.
    struct State: Equatable {
        var draft = ""
        var connection: String?
        /// An answer is on its way.
        var isAnswering = false
        /// There is nobody to send to.
        var isOff = true
        /// The answer waits for a permission: no message goes out, but Stop works.
        var isAsking = false

        /// The field takes no text.
        var isPaused: Bool { isOff || isAsking }

        init() {}

        @MainActor
        init(_ store: ChatStore, _ configuration: ChatConfiguration) {
            draft = store.draft
            connection = store.connectionBannerText
            isAnswering = store.isStreaming || store.awaitingReply
            isOff = !configuration.inputEnabled || !store.isConfigured || !store.isConnectionReady
            isAsking = !store.pendingPermissions.isEmpty
        }
    }

    /// What the text is for, when it is not a new message.
    enum Task: Equatable {
        case reply(ChatReplyTarget)
        /// The id of the message that gets the text.
        case edit(String)
    }

    enum ReturnKey {
        case send, newLine, nothing
    }

    let object: ShimObject
    let field: ShimObject
    let sendButton: ShimObject
    let stopButton: ShimObject
    let attachButton: ShimObject
    let connectionLine: ShimObject
    let bar: ChatWinUIComposerBar
    private(set) var task: Task?
    /// What the user was writing when the edit began.
    private var draftBefore: String?
    private let entry: ShimObject
    private let store: ChatStore

    var configuration: ChatConfiguration {
        didSet { applyConfiguration() }
    }

    /// Takes the keyboard while the field is disabled, so that Escape still comes to the chat.
    var parkFocus: @MainActor () -> Void = {}
    /// Whether the keyboard is still where `parkFocus` put it.
    var isFocusParked: @MainActor () -> Bool = { false }

    /// What was last shown. It is brought up to date on the next turn, and a key can come before that.
    private var state = State()
    /// The store as it is now, for what a key or a click does.
    private var live: State { State(store, configuration) }
    /// An input method is composing text in the field.
    private(set) var isComposing = false
    /// Send was clicked meanwhile. The message goes once the text is whole.
    private var sendsWhenComposed = false
    /// The keyboard was in the composer when it was disabled, and comes back.
    private var expectsFocus = false

    private static let mostLines: UInt32 = 8
    private static let fontSize = 14.0

    init(store: ChatStore, configuration: ChatConfiguration) throws(ChatWinUIFailure) {
        self.store = store
        self.configuration = configuration
        field = try made(actionUIWinUITextBoxCreate(), "the message field")
        sendButton = try Self.button("arrow.up", "Send", style: ActionUIWinUIButtonStyleAccent)
        stopButton = try Self.button("stop.fill", "Stop")
        _ = actionUIWinUIElementSetCollapsed(stopButton.pointer, true)
        attachButton = try Self.button("paperclip", "Attach")
        connectionLine = try ChatWinUIStyle.caption("")
        _ = actionUIWinUIElementSetCollapsed(connectionLine.pointer, true)
        bar = try ChatWinUIComposerBar()
        entry = try ChatWinUIEntry.make(lead: attachButton, field: field, trail: [stopButton, sendButton])
        let column = try ChatWinUIColumn(spacing: 6, padding: ChatWinUIStyle.padding)
        column.append(connectionLine)
        column.append(bar.object)
        column.append(entry)
        object = column.object

        field.on(actionUIWinUITextBoxOnTextChanged) { [weak self] in self?.textChanged() }
        field.on(actionUIWinUITextBoxOnCompositionStarted) { [weak self] in self?.compositionStarted() }
        field.on(actionUIWinUITextBoxOnCompositionEnded) { [weak self] in self?.compositionEnded() }
        field.on(actionUIWinUIElementOnFocusChanged) { [weak self] in
            guard let self, !actionUIWinUIElementHasFocus(field.pointer) else {
                return
            }
            self.store.stopTypingSignal()
            // Nothing is composed in a field without the keyboard, whether it was told or not.
            compositionEnded()
        }
        bar.onCancel = { [weak self] in self?.endTask() }
        sendButton.on(actionUIWinUIButtonOnClick) { [weak self] in self?.sendClicked() }
        stopButton.on(actionUIWinUIButtonOnClick) { [weak self] in
            guard let self, live.isAnswering, !live.isOff else {
                return
            }
            self.store.stop()
        }
        attachButton.on(actionUIWinUIButtonOnClick) { [weak self] in
            guard let self, !live.isPaused else {
                return
            }
            self.store.triggerAttach()
        }
        applyConfiguration()
        _ = actionUIWinUIElementSetEnabled(field.pointer, false)
        _ = actionUIWinUIElementSetEnabled(attachButton.pointer, false)
        updateSend()
    }

    private static func button(_ icon: String, _ title: String,
                               style: ActionUIWinUIButtonStyle = ActionUIWinUIButtonStyleStandard) throws(ChatWinUIFailure) -> ShimObject {
        let button = try made(actionUIWinUIButtonCreate(), "a button")
        // First, as it brings a size of its own.
        _ = actionUIWinUIButtonSetStyle(button.pointer, style)
        if let symbol = ChatWinUIStyle.symbol(icon, size: 16) {
            _ = actionUIWinUIButtonSetContent(button.pointer, symbol.pointer)
            _ = actionUIWinUIElementSetToolTip(button.pointer, title)
        } else {
            _ = actionUIWinUIButtonSetTitle(button.pointer, title)
        }
        _ = actionUIWinUIElementSetAccessibleName(button.pointer, title)
        // As high as a field of one line. The padding is WinUI's own.
        _ = actionUIWinUIControlSetBox(button.pointer, 32, 11, 5, 11, 6)
        // A click leaves the keyboard in the field.
        _ = actionUIWinUIElementSetFocusOnClick(button.pointer, false)
        return button
    }

    // MARK: - Keys

    /// What Return does with the modifiers held (ActionUIWinUIModifierShift and the others).
    static func returnKey(_ modifiers: UInt32, _ policy: ChatConfiguration.SubmitPolicy, isAnswering: Bool) -> ReturnKey {
        func has(_ one: Int) -> Bool { modifiers & UInt32(one) != 0 }
        if has(Int(ActionUIWinUIModifierShift)) || has(Int(ActionUIWinUIModifierAlt)) {
            return .newLine
        }
        guard policy == .modifierReturn else {
            return .send
        }
        guard has(Int(ActionUIWinUIModifierControl)) else {
            return .newLine
        }
        return isAnswering ? .nothing : .send
    }

    /// Return in the field, before the field has it. Says whether it was taken: a new line is the field's own.
    func returnPressed(_ modifiers: UInt32) -> Bool {
        guard !isComposing else {
            return false
        }
        switch Self.returnKey(modifiers, configuration.submitOn, isAnswering: live.isAnswering) {
        case .send:
            submit()
            return true
        case .newLine:
            return false
        case .nothing:
            return true
        }
    }

    /// Escape, wherever in the chat the keyboard is. Says whether it was for the chat. `isHeld`: the key repeats. It comes
    /// again and again then, also after it has done its work here, and must not close the window.
    func escapePressed(isHeld: Bool) -> Bool {
        guard !isComposing else {
            return false
        }
        if isHeld {
            return tookEscape
        }
        let now = live
        tookEscape = true
        if now.isAnswering && !now.isOff {
            store.stop()
        } else if task != nil {
            endTask()
        } else {
            tookEscape = false
        }
        return tookEscape
    }
    private var tookEscape = false

    // MARK: - Text

    /// With "\n" for a new line, whatever the field has.
    var text: String {
        guard let characters = actionUIWinUITextBoxCopyText(field.pointer) else {
            return ""
        }
        defer { actionUIWinUIFreeString(characters) }
        return Self.lines(String(cString: characters))
    }

    /// With "\n" for each "\r\n" and "\r", as the field reads.
    private static func lines(_ text: String) -> String {
        text.replacing("\r\n", with: "\n").replacing("\r", with: "\n")
    }

    /// Also some time after `setText`, and then the text is the draft already.
    private func textChanged() {
        let text = text
        guard text != state.draft else {
            return
        }
        state.draft = text
        store.draft = text
        if text.isEmpty {
            store.stopTypingSignal()
        } else {
            store.notifyComposerActivity()
        }
        updateSend()
    }

    func compositionStarted() {
        isComposing = true
    }

    private func compositionEnded() {
        isComposing = false
        guard sendsWhenComposed else {
            return
        }
        sendsWhenComposed = false
        onNextTurn { [weak self] in
            guard let self else {
                return
            }
            submit()
            if !live.isPaused {
                _ = actionUIWinUIElementFocus(field.pointer)
            }
        }
    }

    /// A click leaves the keyboard in the field, and an unfinished text with it. The field loses it for a moment then, which
    /// makes the input method finish.
    private func sendClicked() {
        guard isComposing else {
            submit()
            return
        }
        sendsWhenComposed = true
        // Not to the button: it takes no keyboard this way, as a click gives it none.
        parkFocus()
        if actionUIWinUIElementHasFocus(field.pointer) {
            compositionEnded()
        }
    }

    func submit() {
        // WinUI tells of a change a moment after it.
        textChanged()
        let now = live
        guard !now.isPaused, !Self.isBlank(now.draft) else {
            return
        }
        switch task {
        case .edit(let id):
            let new = now.draft
            endTask()
            store.stopTypingSignal()
            // The same text again would only be marked as edited.
            if Self.trimmed(new) != textNow(of: id).map(Self.trimmed) {
                store.editMessage(itemID: id, newText: new)
            }
        case .reply(let target):
            setTask(nil)
            store.submitDraft(replyTo: target.id)
        case nil:
            store.submitDraft()
        }
        // At once, before the next key.
        setText(store.draft)
        updateSend()
    }

    // MARK: - Replying and editing

    /// The next message answers this one.
    func reply(to target: ChatReplyTarget) {
        endTask()
        setTask(.reply(target))
        takeFocus()
    }

    /// The field gets the text of a message, and Send changes the message.
    func edit(_ message: ChatMessage) {
        endTask()
        // What was typed a moment ago is in the field only.
        textChanged()
        draftBefore = store.draft
        setTask(.edit(message.id))
        store.draft = message.text
        setText(message.text)
        updateSend()
        takeFocus()
    }

    private func textNow(of id: String) -> String? {
        let id = store.currentID(id)
        guard case .message(let message) = store.items.last(where: { $0.id == id }) else {
            return nil
        }
        return message.text
    }

    /// The user goes on with the text from before an edit. That of a reply stays, now as one of a new message.
    func endTask() {
        setTask(nil)
        if let draftBefore {
            self.draftBefore = nil
            store.draft = draftBefore
            setText(draftBefore)
            updateSend()
        }
    }

    private func setTask(_ new: Task?) {
        if new == nil, actionUIWinUIElementHasFocus(bar.cancel.pointer) {
            _ = actionUIWinUIElementFocus(field.pointer)
        }
        guard new != task else {
            return
        }
        task = new
        bar.show(new)
        if new != nil {
            _ = actionUIWinUIElementAnnounce(field.pointer, bar.text)
        }
    }

    private func takeFocus() {
        if !live.isPaused {
            _ = actionUIWinUIElementFocus(field.pointer)
        }
    }

    private static func trimmed(_ text: String) -> Substring {
        let start = text.drop(while: \.isWhitespace)
        return start.lastIndex { !$0.isWhitespace }.map { start[...$0] } ?? ""
    }

    /// Puts a text in place of the draft, and the keyboard after it.
    func replaceText(_ text: String) {
        guard !live.isPaused else {
            return
        }
        store.draft = text
        setText(text)
        updateSend()
        _ = actionUIWinUIElementFocus(field.pointer)
    }

    private func setText(_ text: String) {
        // As the field reads it. A draft with "\r\n" is not taken for a change of the user's later, and stays the host's.
        let text = Self.lines(text)
        state.draft = text
        if self.text != text {
            _ = actionUIWinUITextBoxSetText(field.pointer, text)
            _ = actionUIWinUITextBoxMoveCaretToEnd(field.pointer)
        }
    }

    private static func isBlank(_ text: String) -> Bool {
        text.allSatisfy(\.isWhitespace)
    }

    /// The keyboard goes from the permission card to where `parkFocus` puts it, and comes back to the field after.
    func willParkFocus() {
        expectsFocus = true
    }

    // MARK: - Showing

    func show(_ new: State) {
        // What was typed since the last change came is newer than the draft.
        textChanged()
        var new = new
        new.draft = Self.lines(store.draft)
        let old = state
        setText(new.draft)
        state = new
        if new.connection != old.connection {
            _ = actionUIWinUITextBlockSetText(connectionLine.pointer, new.connection ?? "")
            _ = actionUIWinUIElementSetCollapsed(connectionLine.pointer, new.connection == nil)
            if let line = new.connection {
                _ = actionUIWinUIElementAnnounce(connectionLine.pointer, line)
            }
        }

        let hadFocus = [field, sendButton, stopButton, attachButton, bar.cancel].contains { actionUIWinUIElementHasFocus($0.pointer) }
        let stopWorks = new.isAnswering && !new.isOff
        if new.isPaused, hadFocus, !(actionUIWinUIElementHasFocus(stopButton.pointer) && stopWorks) {
            // Before WinUI takes it from a control that gets disabled and gives it to the next one.
            expectsFocus = true
            parkFocus()
        }
        _ = actionUIWinUIElementSetEnabled(field.pointer, !new.isPaused)
        _ = actionUIWinUIElementSetEnabled(attachButton.pointer, !new.isPaused)
        if !new.isPaused {
            let isGone = actionUIWinUIElementHasFocus((new.isAnswering ? sendButton : stopButton).pointer)
            if isGone || (expectsFocus && isFocusParked()) {
                _ = actionUIWinUIElementFocus(field.pointer)
            }
            expectsFocus = false
        }
        _ = actionUIWinUIElementSetCollapsed(stopButton.pointer, !new.isAnswering)
        _ = actionUIWinUIElementSetEnabled(stopButton.pointer, !new.isOff)
        _ = actionUIWinUIElementSetCollapsed(sendButton.pointer, new.isAnswering)
        updateSend()
    }

    private func updateSend() {
        let isEmpty = Self.isBlank(state.draft)
        if isEmpty, actionUIWinUIElementHasFocus(sendButton.pointer) {
            // Before the button is disabled, or the keyboard goes on to the next control of the window.
            _ = actionUIWinUIElementFocus(field.pointer)
        }
        _ = actionUIWinUIElementSetEnabled(sendButton.pointer, !state.isPaused && !isEmpty)
    }

    private func applyConfiguration() {
        _ = actionUIWinUITextBoxSetPlaceholder(field.pointer, configuration.placeholder)
        let name = Self.isBlank(configuration.placeholder) ? "Message" : configuration.placeholder
        _ = actionUIWinUIElementSetAccessibleName(field.pointer, name)
        _ = actionUIWinUIElementSetCollapsed(attachButton.pointer, !configuration.attachEnabled)
        var (width, height) = (0.0, 0.0)
        guard actionUIWinUIMeasureText("Ag", Self.fontSize, 400, &width, &height), height.isFinite, height > 0 else {
            return
        }
        _ = actionUIWinUITextBoxSetFieldLines(field.pointer, configuration.submitOn == .modifierReturn ? 3 : 1, Self.mostLines, height)
    }
}

#endif
