// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUIView.swift
/*
 ChatView's view for WinUI, the counterpart of its SwiftUI view and of ChatGtkView, over the same store. A program places
 `object` in a window and keeps the view as long as the object is in use. It takes the space it is given and scrolls inside
 it. It is built only from the shim's C functions (CWinUI), WinUISupport and RichText's view, and knows nothing of ActionUI:
 the Chat element (Sources/Core/Chat+WinUI.swift) and other programs use it alike.

 With an agent it shows a conversation in one column: messages, thoughts, notices and errors, and one quiet line for each item
 of another kind. A chat between people (alignment "dual") has bubbles at both sides.
 The composer is under it, unless the configuration says readOnly. Between the two an agent's request for a
 permission stands while it waits. The plan of the agent is over the transcript, the slash commands that a draft may become
 are over the composer, and the state of the session is in a line under it. The bar that searches the conversation is at the top.

 The session starts when the object first shows in a window and stops when it leaves the window.

 The store reports its changes through Swift Observation. A change marks the part that read the value, and the next turn of
 the main queue brings the marked parts up to date, so many changes in one turn cost one update.
*/

#if os(Windows)

import CWinUI
import Dispatch
import FoundationEssentials
import Observation
import WinSDK
import WinUISupport
@_spi(ChatViewHost) import ChatView

@MainActor
public final class ChatWinUIView {
    /// The view's WinUI object. The view keeps it, and must itself be kept while it shows.
    public var object: OpaquePointer { root.pointer }

    /// The configuration. Setting it later changes how the rows look, and the composer (placeholder, submitOn, inputEnabled,
    /// attachEnabled). What the store reads (readOnly, the initial content)
    /// is taken from the first one, as in the SwiftUI view.
    public var configuration: ChatConfiguration {
        didSet {
            transcript.look = ChatWinUIRowLook(configuration)
            if let composer {
                composer.configuration = configuration
            }
            if isObserving {
                for part in [Part.items, .typing, .composer, .plan, .commands, .status, .find] {
                    mark(part)
                }
            }
        }
    }

    /// Opens a clicked link in a message. The default gives it to the system.
    public var openLink: @MainActor (String) -> Void {
        get { link.open }
        set { link.open = newValue }
    }

    /// Whether a picture from a local file may be shown. Without it none is refused. Either way such a picture loads when the
    /// configuration's `remoteImages` says so. Set it before there is a conversation: it is not asked again for what is shown.
    public var allowsLocalImage: (@MainActor (URL) -> Bool)? {
        get { transcript.allowsLocalImage }
        set { transcript.allowsLocalImage = newValue }
    }

    /// The host's answer for single pictures from the web, in the place of the configuration's `remoteImages`; nil from it
    /// leaves a picture to that setting. Avatars do not ask it, nor is it asked about a file. Set it before there is a
    /// conversation: it is not asked again for what is shown.
    public var remoteImageRule: (@MainActor (URL) -> ChatConfiguration.RemoteImages?)? {
        get { transcript.remoteImageRule }
        set { transcript.remoteImageRule = newValue }
    }

    let store: ChatStore
    let transcript: ChatWinUITranscript
    let composer: ChatWinUIComposer?
    /// The oldest permission request that waits, between the transcript and the composer.
    private(set) var permission: ChatWinUIPermissionCard?
    /// The agent's plan, while there is one.
    private(set) var plan: ChatWinUIPlanPanel?
    let commands: ChatWinUICommandMenu
    let status: ChatWinUIStatusLine
    let findBar: ChatWinUIFindBar
    private var shownHit: ChatSearchHit?
    /// What is over the transcript.
    private let head: ChatWinUIColumn
    /// What is under the transcript.
    private let foot: ChatWinUIColumn
    private let context: ChatWinUIContext
    private let callCoverage = ToolCallCoverage()
    let root: ShimObject
    private let link: LinkOpener

    /// Shared with the rows, which ask it at each click.
    @MainActor
    private final class LinkOpener {
        var open: @MainActor (String) -> Void = { _ = actionUIWinUILaunchURL($0) }
    }

    private enum Part: Hashable {
        case items, typing, generation, permission, composer, waiting, plan, commands, status, find
    }
    private var marked: Set<Part> = []
    private let question = ChatWinUIQuestion()
    /// Asks before a message is deleted, and runs what it gets when the user agrees. The checks answer by themselves.
    var askToDelete: @MainActor (@escaping @MainActor () -> Void) -> Void = { _ in }
    private var updatePending = false
    private var isRunning = false
    private var isObserving = false

    /// A view that has not started; nil when WinUI cannot make it. `log` gets the view's problems, then and later, and
    /// `logger` those of the conversation.
    public convenience init?(configuration: ChatConfiguration, log: @escaping WinUIProblemLog,
                             logger: any ChatLogger = ConsoleChatLogger(), contentSource: (any ChatContentSource)? = nil,
                             hostEvents: ChatHostEventSink? = nil) {
        self.init(configuration: configuration, store: ChatStore(configuration: configuration, logger: logger, contentSource: contentSource,
                                                                 hostEvents: hostEvents), log: log)
    }

    init?(configuration: ChatConfiguration, store: ChatStore, log: @escaping WinUIProblemLog) {
        self.configuration = configuration
        self.store = store
        let link = LinkOpener()
        self.link = link
        do throws(ChatWinUIFailure) {
            context = ChatWinUIContext(log: log, openLink: { link.open($0) })
            transcript = try ChatWinUITranscript(look: ChatWinUIRowLook(configuration), context: context)
            head = try ChatWinUIColumn()
            foot = try ChatWinUIColumn()
            commands = try ChatWinUICommandMenu(context: context)
            status = try ChatWinUIStatusLine(context: context)
            findBar = try ChatWinUIFindBar(store: store)
            head.append(findBar.object)
            composer = configuration.readOnly ? nil : try ChatWinUIComposer(store: store, configuration: configuration)
            if let composer {
                foot.append(commands.object)
                foot.append(composer.object)
            }
            foot.append(status.object)
            root = try ChatWinUIStack.make(transcript.object, head: head.object, foot: foot.object)
        } catch {
            log("Chat: \(error)", .error)
            return nil
        }
        transcript.onFollowingChanged = { [store] in store.setPinnedToBottom($0) }
        transcript.onResend = { [store] in store.resendMessage(itemID: $0) }
        transcript.onCancel = { [store] in store.cancelFileTransfer(itemID: $0) }
        transcript.menuEntries = { [weak self] in self?.menuEntries($0) ?? .init() }
        transcript.onChoose = { [weak self] in self?.choose($1, $0) }
        askToDelete = { [weak self] delete in
            if let self, !question.ask("Delete this message?", action: "Delete", over: root, onYes: delete) {
                context.log("Chat: the question whether to delete a message was not shown: \(lastShimError())", .warning)
            }
        }
        transcript.onReact = { [store] in store.toggleReaction(itemID: $0, emoji: $1) }
        transcript.onOpenQuote = { [weak transcript, store] in transcript?.showItem(store.currentID($0)) }
        if let composer {
            composer.parkFocus = { [weak transcript] in transcript?.takeFocus() }
            composer.isFocusParked = { [weak transcript] in transcript?.hasFocus ?? false }
        }
        commands.onChoose = { [weak composer] in composer?.replaceText(SlashCommandMenu.draft($0)) }
        commands.parkFocus = { [weak self] in self?.parkFocus() }
        status.onChoose = { [store] in store.setConfigOption($0, value: $1) }
        status.parkFocus = { [weak self] in self?.parkFocus() }
        findBar.parkFocus = { [weak self] in self?.parkFocus() }
        root.on(actionUIWinUIElementOnSizeChanged) { [weak self] in self?.setLimits() }
        transcript.onViewChanged = { [weak self] in
            if let self, permission != nil {
                mark(.permission)
            }
        }
        root.onKeyPreview { [weak self] in self?.keyPressed($0) ?? false }
        root.on(actionUIWinUIElementOnLoaded) { [weak self] in
            // On the next turn: the start tells the host things and runs its handlers, and the object can have come into the
            // window inside a call of the host's.
            onNextTurn { self?.start() }
        }
        root.on(actionUIWinUIElementOnUnloaded) { [weak self, store] in
            // An object that moves to another place in the window leaves it and comes back in the same turn.
            onNextTurn {
                if let self {
                    self.stopUnlessInWindow()
                } else {
                    // The view was released first.
                    store.teardown()
                }
            }
        }
    }

    // MARK: - Keys

    /// A key that goes down anywhere in the chat, before what has the keyboard gets it. Says whether the chat took it.
    func keyPressed(_ key: ChatWinUIKey) -> Bool {
        switch key.virtualKey {
        case VK_RETURN:
            if let composer, actionUIWinUIElementHasFocus(composer.field.pointer) {
                return composer.returnPressed(key.modifiers)
            }
            return findBar.returnPressed(key.modifiers)
        case VK_ESCAPE:
            return escapePressed(isHeld: key.isHeld)
        default:
            return findKeyPressed(key)
        }
    }

    /// Escape ends the search when the keyboard is in its bar. Elsewhere it ends what the composer does first.
    private func escapePressed(isHeld: Bool) -> Bool {
        if isHeld {
            return closedFindWithEscape || composer?.escapePressed(isHeld: true) ?? false
        }
        closedFindWithEscape = false
        if !findBar.hasFocus, composer?.escapePressed(isHeld: false) ?? false {
            return true
        }
        guard store.find.isPresented, findBar.takesEscape else {
            return false
        }
        closedFindWithEscape = true
        store.dismissFind()
        return true
    }
    private var closedFindWithEscape = false

    /// Ctrl+F opens the bar. While it is open, F3 or Ctrl+G goes to the next match, with Shift to the one before. Else a key is
    /// left to the window.
    private func findKeyPressed(_ key: ChatWinUIKey) -> Bool {
        let (control, shift) = (UInt32(ActionUIWinUIModifierControl), UInt32(ActionUIWinUIModifierShift))
        let held = key.modifiers & ~UInt32(ActionUIWinUIModifierCapsLock)
        guard configuration.showFindBar else {
            return false
        }
        switch (key.virtualKey, held) {
        case (0x46, control):   // F
            store.presentFind()
        case (VK_F3, 0), (0x47, control):   // G
            guard store.find.isPresented else {
                return false
            }
            store.findNext()
        case (VK_F3, shift), (0x47, control | shift):
            guard store.find.isPresented else {
                return false
            }
            store.findPrevious()
        default:
            return false
        }
        return true
    }

    private func showFind(_ find: ChatFindState) {
        findBar.show(find, hasScopes: configuration.alignment != .dual)
        transcript.find = find
        if find.current != shownHit {
            shownHit = find.current
            transcript.showFound()
        }
    }

    // MARK: - What the user does with a message

    /// A reply and an edit need the field.
    private var canWrite: Bool { composer != nil && configuration.inputEnabled }
    private var canAnswer: Bool { canWrite && store.canReply }

    /// The server can have given a message another id since the menu opened.
    private func item(_ id: String) -> ChatItem? {
        let id = store.currentID(id)
        return store.items.last { $0.id == id }
    }

    private func menuEntries(_ id: String) -> ChatWinUIItemMenu.Entries {
        var entries = ChatWinUIItemMenu.Entries()
        guard configuration.alignment == .dual, let item = item(id) else {
            return entries
        }
        var message: ChatMessage?
        switch item {
        case .message(let it) where it.deleted != true: message = it
        case .image, .file: break
        default: return entries
        }
        entries.ownReactions = store.canReact ? Set(item.reactions.filter(\.mine).map(\.emoji)) : nil
        if canAnswer {
            entries.choices.append(.reply)
        }
        if let message {
            let isOwn = ChatSenders(store.participants, configuration).isSelf(role: message.role, senderID: message.senderID)
            if isOwn, canWrite, store.canEditMessages {
                entries.choices.append(.edit)
            }
            if !message.text.isEmpty {
                entries.choices.append(.copy)
            }
            if isOwn, store.canDeleteMessages {
                entries.choices.append(.delete)
            }
        }
        return entries
    }

    private func choose(_ choice: ChatWinUIItemMenu.Choice, _ id: String) {
        guard let item = item(id), menuEntries(id).choices.contains(choice) else {
            return
        }
        switch choice {
        case .reply:
            if let target = ChatReplyTarget(item, ChatSenders(store.participants, configuration)) {
                // After the menu has given the keyboard back to where it was.
                onNextTurn { [weak composer] in composer?.reply(to: target) }
            }
        case .edit:
            if case .message(let message) = item {
                onNextTurn { [weak composer] in composer?.edit(message) }
            }
        case .copy:
            if case .message(let message) = item {
                transcript.copy(message)
            }
        case .delete:
            // The question can stay open while the message is deleted, or the conversation changes.
            onNextTurn { [weak self] in
                self?.askToDelete {
                    if let self, self.menuEntries(id).choices.contains(.delete) {
                        self.store.deleteMessage(itemID: id)
                    }
                }
            }
        }
    }

    /// The message that is answered or edited can be deleted meanwhile, and another conversation does not have it.
    private func checkTask() {
        guard let composer else {
            return
        }
        switch composer.task {
        case .reply(let target):
            if canAnswer, let item = item(target.id), ChatReplyTarget(item, ChatSenders(store.participants, configuration)) != nil {
                return
            }
        case .edit(let id):
            if canWrite, store.canEditMessages, case .message(let message) = item(id), message.deleted != true {
                return
            }
        case nil:
            return
        }
        composer.endTask()
    }

    // MARK: - Session

    private func start() {
        // It may have left the window again.
        guard actionUIWinUIElementIsInWindow(object) else {
            return
        }
        if !isRunning {
            isRunning = true
            store.start()
        }
        if !isObserving {
            isObserving = true
            marked = [.items, .typing, .generation, .permission, .composer, .waiting, .plan, .commands, .status, .find]
            update()
        }
    }

    private func stopUnlessInWindow() {
        guard isRunning, !actionUIWinUIElementIsInWindow(object) else {
            return
        }
        isRunning = false
        question.close()
        store.teardown()
    }

    // MARK: - Following the store

    private func mark(_ part: Part) {
        marked.insert(part)
        guard !updatePending else {
            return
        }
        updatePending = true
        onNextTurn { [weak self] in
            self?.updatePending = false
            self?.update()
        }
    }

    private func update() {
        let parts = marked
        marked = []
        // The generation first: a new conversation is followed from its first layout on.
        if parts.contains(.generation) {
            _ = read(.generation) { store.transcriptGeneration }
            transcript.follow()
        }
        if parts.contains(.items) {
            transcript.show(entries: read(.items) {
                configuration.alignment == .dual ? ChatWinUIPlace.entries(store.items, store.participants, configuration,
                                                                               showsReactions: store.canReact)
                    : store.items.map { ChatWinUIRowEntry(item: $0) }
            })
        }
        // What a menu offers can depend on the message and on the connection.
        if parts.contains(.items) {
            checkTask()
            transcript.updateMenus()
        }
        // After the rows, which it marks.
        if parts.contains(.find) {
            showFind(read(.find) { store.find })
        }
        if parts.contains(.typing) {
            transcript.typing = read(.typing) { configuration.alignment == .dual ? store.typingParticipants.map(\.name) : [] }
        }
        if parts.contains(.plan) {
            showPlan(read(.plan) { store.plan })
        }
        if composer != nil, parts.contains(.commands) {
            commands.show(read(.commands) {
                let now = ChatWinUIComposer.State(store, configuration)
                // The new text of a message is no command.
                if case .edit = composer?.task {
                    return []
                }
                return now.isPaused ? [] : SlashCommandMenu.matches(draft: now.draft, commands: store.availableCommands)
            })
        }
        if parts.contains(.status) {
            status.show(read(.status) { ChatWinUIStatusLine.State(store, configuration) })
        }
        if parts.contains(.waiting) {
            showWaiting(read(.waiting) { store.awaitingReply && !store.isStreaming })
        }
        // Before the composer, which gives the keyboard back.
        if parts.contains(.permission) {
            showPermission()
        }
        if let composer, parts.contains(.composer) {
            composer.show(read(.composer) { ChatWinUIComposer.State(store, configuration) })
        }
    }

    // MARK: - The parts around the transcript

    /// A quarter of the view for the plan and two fifths for the commands: a permission card can take two fifths too.
    private func setLimits() {
        let height = actionUIWinUIElementLayoutFrame(object).height
        plan?.limit = max(60, (height / 4).rounded())
        commands.list.limit = max(60, (height * 2 / 5).rounded())
    }

    private func showPlan(_ entries: [PlanEntry]) {
        guard !entries.isEmpty, configuration.surfaces.plan != .hidden else {
            if let plan {
                if actionUIWinUIElementContainsFocus(plan.object.pointer) {
                    parkFocus()
                }
                head.remove(plan.object)
                self.plan = nil
            }
            return
        }
        if let plan {
            plan.show(entries)
            return
        }
        do throws(ChatWinUIFailure) {
            let panel = try ChatWinUIPlanPanel(isOpen: configuration.surfaces.plan != .collapsed, limit: 60, context: context)
            panel.show(entries)
            plan = panel
            setLimits()
            head.append(panel.object)
        } catch {
            context.log("Chat: \(error)", .error)
        }
    }

    // MARK: - Waiting

    /// How long an answer is awaited before a row says so, in milliseconds. A ring that flashes is a distraction.
    var waitingDelay = 2000
    /// Tells a wait from one that began later. None while nothing is awaited.
    private var wait: Int?
    private var waits = 0

    private func showWaiting(_ isWaiting: Bool) {
        guard isWaiting else {
            wait = nil
            transcript.isWaiting = false
            return
        }
        guard wait == nil else {
            return
        }
        waits += 1
        let now = waits
        wait = now
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(waitingDelay)) { [weak self] in
            MainActor.assumeIsolated {
                if let self, self.wait == now {
                    self.transcript.isWaiting = true
                }
            }
        }
    }

    // MARK: - The permission card

    private var askedNow: ChatWinUIPermissionCard.Asked? {
        store.pendingPermissions.first.map { .init($0, askedCall) }
    }

    private var askedCall: ToolCallModel? {
        guard let id = store.pendingPermissions.first?.toolCallID else {
            return nil
        }
        for case .toolCall(let call) in store.items.reversed() where call.id == id {
            return call
        }
        return nil
    }

    private func showPermission() {
        let (asked, call, requests) = read(.permission) {
            let waiting = Set(store.pendingPermissions.compactMap(\.toolCallID))
            let requests = store.askedToolCalls.union(waiting).map {
                ($0, ChatWinUIToolCard.Request(isAtLength: store.askedToolCalls.contains($0), isWaiting: waiting.contains($0)))
            }
            return (askedNow, askedCall, Dictionary(uniqueKeysWithValues: requests))
        }
        transcript.setRequests(requests)
        guard let asked else {
            removePermission()
            return
        }
        if let permission, permission.asked.request.id == asked.request.id {
            permission.update(asked)
        } else {
            // Another card for another request, so that the keyboard does not stay on an option.
            removePermission()
            addPermission(asked)
        }
        let showsDiff = configuration.surfaces.diffs != .hidden
        var shown: ChatPermissionText.Call?
        if let call, call.hasDetail(showsDiff: showsDiff) {
            let place = transcript.place(ofCall: call.id)
            shown = ChatPermissionText.Call(isOpen: place.isOpen, isWhole: callCoverage.isWhole(call, showsDiff: showsDiff),
                                            isInView: place.isInView)
        }
        permission?.show(shown, limit: max(60, (actionUIWinUIElementLayoutFrame(object).height / 5).rounded()))
    }

    private func addPermission(_ asked: ChatWinUIPermissionCard.Asked) {
        let card: ChatWinUIPermissionCard
        do throws(ChatWinUIFailure) {
            card = try ChatWinUIPermissionCard(asked, context: context)
        } catch {
            context.log("Chat: \(error)", .error)
            return
        }
        card.onChange = { [weak self] in self?.mark(.permission) }
        card.onShow = { [weak self] in
            guard let self, let id = permission?.asked.request.toolCallID else {
                return
            }
            // The button goes when all is in view, and the arrow keys scroll what it brought there.
            permission?.keepFocus()
            transcript.showCall(id)
            mark(.permission)
        }
        card.onAnswer = { [weak self] option, asked in
            // A change comes to the card on the next turn. The press was meant for what was on screen.
            guard let self, askedNow == asked else {
                return
            }
            store.respondToPermission(asked.request.id, optionID: option)
        }
        card.parkFocus = { [weak self] in self?.parkFocus() }
        foot.insert(card.object, at: 0)
        permission = card
    }

    private func removePermission() {
        guard let permission else {
            return
        }
        // Else WinUI gives the keyboard to the next control, which can be an option of the next request.
        permission.keepFocus()
        foot.remove(permission.object)
        self.permission = nil
    }

    /// Takes the keyboard from a part that goes. The composer gets it when it can take text.
    private func parkFocus() {
        composer?.willParkFocus()
        transcript.takeFocus()
        mark(.composer)
    }

    /// Reads values of the store for one part, which is marked at their next change.
    private func read<Value>(_ part: Part, _ values: () -> Value) -> Value {
        withObservationTracking(values) { [weak self] in
            // The store changes on the main actor only.
            MainActor.assumeIsolated { self?.mark(part) }
        }
    }
}

#endif
