// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUIRows.swift
/*
 The transcript's rows. A message is a tinted card with its role above it, its Markdown drawn by RichText in one text that
 can be selected. A thought is folded under a line of its own. A notice is a centered caption, an error a red one with an
 icon. Every other kind is a caption that says what it is.
*/

#if os(Windows)

import CWinUI
import WinUISupport
@_spi(ChatViewHost) import ChatView

/// What of the configuration the rows draw.
struct ChatWinUIRowLook: Equatable {
    var showsRoleLabels: Bool
    /// The label and the tint token of each role.
    var labels: [ChatRole: String] = [:]
    var tints: [ChatRole: String] = [:]
    var pictures = ChatPicturePolicy()
    var opensThoughts: Bool

    init(_ configuration: ChatConfiguration) {
        showsRoleLabels = configuration.showRoleLabels
        pictures.remoteImages = configuration.remoteImages
        opensThoughts = configuration.surfaces.thoughts != .collapsed
        for role in [ChatRole.local, .agent, .remote, .system] {
            labels[role] = configuration.style(for: role).label
            tints[role] = configuration.style(for: role).tint
        }
    }
}

@MainActor
final class ChatWinUIRow {
    let object: ShimObject
    private(set) var item: ChatItem
    /// Whether the transcript has put it into its column.
    var isPlaced = false

    private enum Content {
        case message(ChatWinUIMessageCard)
        case thought(ChatWinUIThoughtCard)
        case caption(ShimObject)   // its text
    }
    private let content: Content

    var card: ChatWinUIMessageCard? {
        if case .message(let card) = content { card } else { nil }
    }

    var thoughtCard: ChatWinUIThoughtCard? {
        if case .thought(let card) = content { card } else { nil }
    }

    /// Told when a folded part of it unfolds, before the layout that makes the row higher.
    var onOpen: @MainActor () -> Void = {} {
        didSet { thoughtCard?.disclosure.onOpen = onOpen }
    }

    init(_ item: ChatItem, look: ChatWinUIRowLook, context: ChatWinUIContext) throws(ChatWinUIFailure) {
        self.item = item
        switch item {
        case .message(let message):
            let card = try ChatWinUIMessageCard(message, look: look, context: context)
            (content, object) = (.message(card), card.object)
        case .thought(let thought):
            let card = try ChatWinUIThoughtCard(thought, look: look, context: context)
            (content, object) = (.thought(card), card.disclosure.object)
        case .error(_, let text):
            let label = try ChatWinUIStyle.caption(text, brush: ChatWinUIStyle.error)
            // The icon and the color tell an error from a notice. This says it to those who see neither.
            _ = actionUIWinUIElementSetAccessibleName(label.pointer, "Error: \(text)")
            let icon = ChatWinUIStyle.symbol("exclamationmark.triangle", size: 16, brush: ChatWinUIStyle.error)
            (content, object) = (.caption(label), try ChatWinUILine.make(icon.map { [$0] } ?? [], label))
        default:
            let label = try ChatWinUIStyle.caption(Self.caption(item) ?? "", isCentered: true)
            (content, object) = (.caption(label), label)
        }
    }

    /// Where the row stands in the transcript.
    var place: ChatWinUIColumn.Place {
        if case .error = item { .center } else { .fill }
    }

    /// Takes the item, and says no when it is of another kind and needs a row of its own.
    func update(_ new: ChatItem) -> Bool {
        switch content {
        case .message(let card):
            guard case .message(let message) = new, card.update(message) else {
                return false
            }
        case .thought(let card):
            guard case .thought(let thought) = new else {
                return false
            }
            card.update(thought)
        case .caption(let label):
            // An error has an icon beside its text, and another name.
            guard let text = Self.caption(new), !new.isError, !item.isError else {
                return false
            }
            _ = actionUIWinUITextBlockSetText(label.pointer, text)
        }
        item = new
        return true
    }

    /// The text of a row that is a caption. None for one that has a card.
    static func caption(_ item: ChatItem) -> String? {
        switch item {
        case .message, .thought:
            return nil
        case .system(_, let text), .error(_, let text):
            return text
        case .sessionEvent(let event):
            return SessionEventText.displayedLines(event).joined
        case .memberEvent(let event):
            return MemberEventText.caption(event)
        case .callEvent(let event):
            return CallEventText.caption(event)
        case .file(let file):
            return "File: \(file.name)"
        case .toolCall(let call):
            return "Tool: \(call.title)"
        case .image(let image):
            return image.image.alt.isEmpty ? "Picture" : "Picture: \(image.image.alt)"
        }
    }
}

private extension ChatItem {
    var isError: Bool {
        if case .error = self { true } else { false }
    }
}

/// A message: its role, when labels are shown, over the card with the text.
@MainActor
final class ChatWinUIMessageCard {
    let object: ShimObject
    /// The role's label, when it is shown.
    let title: ShimObject?
    let markdown: ChatWinUIMarkdown
    private let role: ChatRole
    private let column: ChatWinUIColumn
    private let box: ShimObject

    init(_ message: ChatMessage, look: ChatWinUIRowLook, context: ChatWinUIContext) throws(ChatWinUIFailure) {
        role = message.role
        let label = look.labels[role] ?? ""
        column = try ChatWinUIColumn(spacing: 6)
        object = column.object
        let inner = try ChatWinUIColumn(padding: ChatWinUIStyle.padding)
        box = try made(actionUIWinUIRoundedBoxCreate(inner.object.pointer), "a card")
        _ = actionUIWinUIRoundedBoxSetCornerRadius(box.pointer, ChatWinUIStyle.cornerRadius)
        ChatWinUIStyle.paint(box, tint: look.tints[role] ?? "")
        title = look.showsRoleLabels && !label.isEmpty ? try ChatWinUIStyle.caption(label) : nil
        markdown = ChatWinUIMarkdown(in: inner, pictures: look.pictures, context: context)
        if let title {
            column.append(title)
        }
        column.append(box)
        markdown.hint = title == nil && !label.isEmpty ? label : nil
        markdown.show(message)
    }

    /// Takes the message, and says no when it is another role's.
    func update(_ message: ChatMessage) -> Bool {
        guard message.role == role else {
            return false
        }
        markdown.show(message)
        return true
    }
}

/// What an agent has thought, folded unless the configuration says otherwise.
@MainActor
final class ChatWinUIThoughtCard {
    let disclosure: ChatWinUIDisclosure
    private var thought: ChatMessage
    /// While it is unfolded.
    private(set) var markdown: ChatWinUIMarkdown?

    init(_ thought: ChatMessage, look: ChatWinUIRowLook, context: ChatWinUIContext) throws(ChatWinUIFailure) {
        self.thought = thought
        disclosure = try ChatWinUIDisclosure()
        disclosure.makeBody = { [weak self] () throws(ChatWinUIFailure) in
            let column = try ChatWinUIColumn()
            _ = actionUIWinUIElementSetOpacity(column.object.pointer, 0.75)
            if let self {
                let markdown = ChatWinUIMarkdown(in: column, pictures: look.pictures, context: context)
                markdown.show(self.thought)
                self.markdown = markdown
            }
            return column.object
        }
        disclosure.onFold = { [weak self] in self?.markdown = nil }
        disclosure.onFailure = { context.log("Chat: \($0)", .error) }
        update(thought)
        disclosure.isOpen = look.opensThoughts
    }

    func update(_ new: ChatMessage) {
        thought = new
        disclosure.title = new.isStreaming ? "Thinking\u{2026}" : "Thoughts"
        markdown?.show(new)
    }
}

/// A part of a row under a line that folds it. What is folded is not built, so a long transcript stays cheap.
///
/// Not WinUI's Expander, which is a card with a border, 48 points high.
@MainActor
final class ChatWinUIDisclosure {
    var object: ShimObject { column.object }
    let button: ShimObject
    private let column: ChatWinUIColumn
    private let label: ShimObject
    private let arrow: ShimObject
    private let line: ShimObject
    private var body: ShimObject?

    /// Called each time it unfolds.
    var makeBody: @MainActor () throws(ChatWinUIFailure) -> ShimObject? = { () throws(ChatWinUIFailure) in nil }
    /// Told when it unfolds, before the layout that gives the body its room.
    var onOpen: @MainActor () -> Void = {}
    /// Told when it has folded and the body is gone.
    var onFold: @MainActor () -> Void = {}
    var onFailure: @MainActor (ChatWinUIFailure) -> Void = { _ in }

    var title = "" {
        didSet {
            guard title != oldValue else { return }
            _ = actionUIWinUITextBlockSetText(label.pointer, title)
            _ = actionUIWinUIElementSetAccessibleName(button.pointer, title)
        }
    }

    var isOpen = false {
        didSet {
            if isOpen != oldValue {
                toggled()
            }
        }
    }

    init() throws(ChatWinUIFailure) {
        column = try ChatWinUIColumn(spacing: 6)
        label = try ChatWinUIStyle.caption("")
        // One place for the two arrows, so the line does not move.
        let place = try ChatWinUIColumn()
        arrow = place.object
        arrows = place
        button = try made(actionUIWinUIButtonCreate(), "a button")
        _ = actionUIWinUIButtonSetStyle(button.pointer, ActionUIWinUIButtonStylePlain)
        line = try ChatWinUILine.make([arrow], label, spacing: 4)
        _ = actionUIWinUIButtonSetContent(button.pointer, line.pointer)
        column.append(button, .start)
        button.on(actionUIWinUIButtonOnClick) { [weak self] in self?.isOpen.toggle() }
        showArrow()
    }

    private let arrows: ChatWinUIColumn
    private var shownArrow: ShimObject?

    private func showArrow() {
        if let shownArrow {
            arrows.remove(shownArrow)
        }
        shownArrow = ChatWinUIStyle.symbol(isOpen ? "chevron.down" : "chevron.right", size: 12, brush: ChatWinUIStyle.secondary)
        if let shownArrow {
            arrows.append(shownArrow)
        }
        _ = actionUIWinUIElementSetAccessibilityHint(button.pointer, isOpen ? "Expanded" : "Collapsed")
    }

    private func toggled() {
        showArrow()
        guard isOpen else {
            if let body {
                column.remove(body)
            }
            body = nil
            onFold()
            return
        }
        do throws(ChatWinUIFailure) {
            body = try makeBody()
        } catch {
            onFailure(error)
        }
        if let body {
            column.append(body)
        }
        onOpen()
    }
}

#endif
