// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUIView.swift
/*
 ChatView's view for WinUI, the counterpart of its SwiftUI view and of ChatGtkView, over the same store. A program places
 `object` in a window and keeps the view as long as the object is in use. It takes the space it is given and scrolls inside
 it. It is built only from the shim's C functions (CWinUI), WinUISupport and RichText's view, and knows nothing of ActionUI:
 the Chat element (Sources/Core/Chat+WinUI.swift) and other programs use it alike.

 So far it shows a conversation in one column: messages, thoughts, notices and errors, and one quiet line for each item of
 another kind. The composer is under it, unless the configuration says readOnly. Not yet: tool calls and permissions,
 pictures, a plan, find, and a chat between people.

 The session starts when the object first shows in a window and stops when it leaves the window.

 The store reports its changes through Swift Observation. A change marks the part that read the value, and the next turn of
 the main queue brings the marked parts up to date, so many changes in one turn cost one update.
*/

#if os(Windows)

import CWinUI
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
                if isObserving {
                    mark(.composer)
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

    let store: ChatStore
    let transcript: ChatWinUITranscript
    let composer: ChatWinUIComposer?
    private let root: ShimObject
    private let link: LinkOpener

    /// Shared with the rows, which ask it at each click.
    @MainActor
    private final class LinkOpener {
        var open: @MainActor (String) -> Void = { _ = actionUIWinUILaunchURL($0) }
    }

    private enum Part: Hashable {
        case items, generation, composer
    }
    private var marked: Set<Part> = []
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
            transcript = try ChatWinUITranscript(look: ChatWinUIRowLook(configuration),
                                                 context: ChatWinUIContext(log: log, openLink: { link.open($0) }))
            composer = configuration.readOnly ? nil : try ChatWinUIComposer(store: store, configuration: configuration)
            if let composer {
                root = try ChatWinUIStack.make(transcript.object, foot: composer.object)
            } else {
                root = transcript.object
            }
        } catch {
            log("Chat: \(error)", .error)
            return nil
        }
        transcript.onFollowingChanged = { [store] in store.setPinnedToBottom($0) }
        if let composer {
            composer.parkFocus = { [weak transcript] in transcript?.takeFocus() }
            composer.isFocusParked = { [weak transcript] in transcript?.hasFocus ?? false }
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
        guard let composer else {
            return false
        }
        switch key.virtualKey {
        case VK_RETURN:
            return actionUIWinUIElementHasFocus(composer.field.pointer) && composer.returnPressed(key.modifiers)
        case VK_ESCAPE:
            return composer.escapePressed(isHeld: key.isHeld)
        default:
            return false
        }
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
            marked = [.items, .generation, .composer]
            update()
        }
    }

    private func stopUnlessInWindow() {
        guard isRunning, !actionUIWinUIElementIsInWindow(object) else {
            return
        }
        isRunning = false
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
            transcript.show(read(.items) { store.items })
        }
        if let composer, parts.contains(.composer) {
            composer.show(read(.composer) { ChatWinUIComposer.State(store, configuration) })
        }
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
