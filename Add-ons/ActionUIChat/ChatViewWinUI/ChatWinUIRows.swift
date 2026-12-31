// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUIRows.swift
/*
 The transcript's rows. A message is a tinted card with its role above it, its Markdown drawn by RichText in one text that
 can be selected. A thought is folded under a line of its own. A notice is a centered caption, an error a red one with an
 icon. A tool call has a card of its own (ChatWinUIToolCard), and so has a picture (ChatWinUIPicture). Every other kind is a
 caption that says what it is.

 In a chat between people what somebody has sent is in a bubble (ChatWinUIBubble), and every other kind is a caption in the
 middle.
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
    /// Bubbles at both sides, for a chat between people.
    var isDual: Bool
    var showsAvatars: Bool
    var showsDelivery: Bool
    var opensThoughts: Bool
    var compactToolCalls: Bool
    var showsDiffs: Bool

    init(_ configuration: ChatConfiguration) {
        showsRoleLabels = configuration.showRoleLabels
        isDual = configuration.alignment == .dual
        showsAvatars = configuration.showAvatars
        showsDelivery = configuration.showDeliveryStatus
        pictures.remoteImages = configuration.remoteImages
        pictures.remoteAvatars = configuration.remoteAvatars
        opensThoughts = configuration.surfaces.thoughts != .collapsed
        compactToolCalls = configuration.surfaces.toolCalls == .collapsed
        showsDiffs = configuration.surfaces.diffs != .hidden
        for role in [ChatRole.local, .agent, .remote, .system] {
            labels[role] = configuration.style(for: role).label
            tints[role] = configuration.style(for: role).tint
        }
    }
}

@MainActor
final class ChatWinUIRow {
    let object: ShimObject
    private(set) var entry: ChatWinUIRowEntry
    var item: ChatItem { entry.item }
    /// Whether the transcript has put it into its column.
    var isPlaced = false

    private enum Content {
        case message(ChatWinUIMessageCard)
        case thought(ChatWinUIThoughtCard)
        case tool(ChatWinUIToolCard)
        case picture(ChatWinUIPictureRow)
        case caption(ShimObject)   // its text
        case bubble(ChatWinUIBubble)
    }
    private let content: Content
    /// Around the content in a chat between people.
    let placed: ChatWinUIPlacedRow?

    var bubble: ChatWinUIBubble? {
        if case .bubble(let bubble) = content { bubble } else { nil }
    }

    var card: ChatWinUIMessageCard? {
        if case .message(let card) = content { card } else { nil }
    }

    var thoughtCard: ChatWinUIThoughtCard? {
        if case .thought(let card) = content { card } else { nil }
    }

    var toolCard: ChatWinUIToolCard? {
        if case .tool(let card) = content { card } else { nil }
    }

    var picture: ChatWinUIPicture? {
        if case .picture(let row) = content { row.picture } else { bubble?.picture }
    }

    /// Told when a folded part of it unfolds, before the layout that makes the row higher.
    var onOpen: @MainActor () -> Void = {} {
        didSet {
            thoughtCard?.onOpen = onOpen
            toolCard?.onOpen = onOpen
        }
    }

    init(_ entry: ChatWinUIRowEntry, look: ChatWinUIRowLook, context: ChatWinUIContext) throws(ChatWinUIFailure) {
        self.entry = entry
        guard let place = entry.place else {
            (content, object) = try Self.make(entry.item, look, context)
            placed = nil
            return
        }
        let body: ShimObject
        switch entry.item {
        case .message, .image, .file:
            let bubble = try ChatWinUIBubble(entry.item, place: place, look: look, context: context)
            (content, body) = (.bubble(bubble), bubble.object)
        default:
            (content, body) = try Self.make(entry.item, look, context)
        }
        let placed = try ChatWinUIPlacedRow(body, entry.item.isError ? .center : .fill, onFailure: { context.log("Chat: \($0)", .error) })
        placed.show(place)
        self.placed = placed
        object = placed.object
    }

    private static func make(_ item: ChatItem, _ look: ChatWinUIRowLook,
                             _ context: ChatWinUIContext) throws(ChatWinUIFailure) -> (Content, ShimObject) {
        switch item {
        case .message(let message):
            let card = try ChatWinUIMessageCard(message, look: look, context: context)
            return (.message(card), card.object)
        case .thought(let thought):
            let card = try ChatWinUIThoughtCard(thought, look: look, context: context)
            return (.thought(card), card.disclosure.object)
        case .toolCall(let call):
            let card = try ChatWinUIToolCard(call, look: look, context: context)
            return (.tool(card), card.object)
        case .image(let image):
            let row = try ChatWinUIPictureRow(image, look: look, context: context)
            return (.picture(row), row.object)
        case .error(_, let text):
            let label = try ChatWinUIStyle.caption(text, brush: ChatWinUIStyle.error)
            // The icon and the color tell an error from a notice. This says it to those who see neither.
            _ = actionUIWinUIElementSetAccessibleName(label.pointer, "Error: \(text)")
            let icon = ChatWinUIStyle.symbol("exclamationmark.triangle", size: 16, brush: ChatWinUIStyle.error)
            return (.caption(label), try ChatWinUILine.make(icon.map { [$0] } ?? [], label))
        default:
            let label = try ChatWinUIStyle.caption(Self.caption(item) ?? "", isCentered: true)
            return (.caption(label), label)
        }
    }

    /// Where the row stands in the transcript.
    var place: ChatWinUIColumn.Place {
        // In a chat between people the error is in the middle of its own row.
        if placed == nil, item.isError { .center } else { .fill }
    }

    /// Takes the entry, and says no when its item is of another kind and needs a row of its own.
    func update(_ entry: ChatWinUIRowEntry) -> Bool {
        guard (entry.place == nil) == (placed == nil), update(entry.item, entry.place) else {
            return false
        }
        if let place = entry.place {
            placed?.show(place)
        }
        self.entry = entry
        return true
    }

    // MARK: - Find

    /// What a search has found in its texts.
    var found: [ChatSearchField: ChatWinUIFound] = [:] {
        didSet {
            // Also the same again: a text can be another one.
            if !found.isEmpty || !oldValue.isEmpty {
                mark()
            }
        }
    }

    private func mark() {
        switch content {
        case .message(let card): card.markdown.found = found[.body]
        case .thought(let card): card.found = found[.body]
        case .tool(let card): card.found = found
        case .picture: break
        case .bubble(let bubble):
            bubble.markdown?.found = found[.body]
            bubble.file?.found = found[.fileName]
        case .caption(let label):
            let place = foundLabel(label)
            place.label.mark(found[place.field])
        }
    }

    private static let fileTitle = "File: "

    private func foundLabel(_ label: ShimObject) -> (label: ChatWinUIFoundLabel, field: ChatSearchField) {
        if case .file = item {
            return (ChatWinUIFoundLabel(label: label, offset: Self.fileTitle.utf16.count), .fileName)
        }
        return (ChatWinUIFoundLabel(label: label), .caption)
    }

    /// Unfolds the part that has the match the reader is on.
    func openFound(in field: ChatSearchField) {
        switch content {
        case .thought(let card): card.open()
        case .tool(let card) where field != .title: card.open()
        default: break
        }
    }

    /// Where the match is that the reader is on: the top of its text when the match is not drawn, or of the row when the text is
    /// not. None while there is no text yet.
    func place(of field: ChatSearchField) -> ChatWinUIFoundPlace? {
        guard let range = found[field]?.currentRange else {
            return top
        }
        switch content {
        case .message(let card): return card.markdown.body?.foundPlace
        case .thought(let card): return card.markdown?.body?.foundPlace
        case .tool(let card): return card.hasText(of: field) ? card.place(of: field, range) : top
        case .picture: return top
        case .bubble(let bubble):
            return field == .fileName ? bubble.file?.place(of: range) : bubble.markdown?.body?.foundPlace
        case .caption(let label):
            // The caption of a file is not drawn here, only its name.
            let place = foundLabel(label)
            return place.field == field ? place.label.place(of: range) : top
        }
    }

    private var top: ChatWinUIFoundPlace { ChatWinUIFoundPlace(object: object.pointer, top: 0, height: 0) }

    private func update(_ new: ChatItem, _ place: ChatWinUIPlace?) -> Bool {
        switch content {
        case .bubble(let bubble):
            guard let place, bubble.update(new, place: place) else {
                return false
            }
        case .message(let card):
            guard case .message(let message) = new, card.update(message) else {
                return false
            }
        case .thought(let card):
            guard case .thought(let thought) = new else {
                return false
            }
            card.update(thought)
        case .tool(let card):
            guard case .toolCall(let call) = new else {
                return false
            }
            card.update(call)
        case .picture(let row):
            guard case .image(let image) = new, row.update(image) else {
                return false
            }
        case .caption(let label):
            // An error has an icon beside its text, and another name.
            guard let text = Self.caption(new), !new.isError, !item.isError else {
                return false
            }
            _ = actionUIWinUITextBlockSetText(label.pointer, text)
        }
        return true
    }

    /// The text of a row that is a caption. None for one that has a card.
    static func caption(_ item: ChatItem) -> String? {
        switch item {
        case .message, .thought, .toolCall, .image:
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
            return fileTitle + file.name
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
    private let title: ShimObject
    private var thought: ChatMessage
    /// While it is unfolded.
    private(set) var markdown: ChatWinUIMarkdown?
    /// What a search has found in it, folded or not.
    var found: ChatWinUIFound? {
        didSet { markdown?.found = found }
    }
    /// Told when the user unfolds it, before the layout that makes the row higher.
    var onOpen: @MainActor () -> Void = {}
    private var isOpening = false

    init(_ thought: ChatMessage, look: ChatWinUIRowLook, context: ChatWinUIContext) throws(ChatWinUIFailure) {
        self.thought = thought
        title = try ChatWinUIStyle.caption("")
        disclosure = try ChatWinUIDisclosure(title)
        disclosure.makeBody = { [weak self] () throws(ChatWinUIFailure) in
            let column = try ChatWinUIColumn()
            _ = actionUIWinUIElementSetOpacity(column.object.pointer, 0.75)
            if let self {
                let markdown = ChatWinUIMarkdown(in: column, pictures: look.pictures, context: context)
                markdown.found = found
                markdown.show(self.thought)
                self.markdown = markdown
            }
            return column.object
        }
        disclosure.onOpen = { [weak self] in
            if let self, !isOpening {
                onOpen()
            }
        }
        disclosure.onFold = { [weak self] in self?.markdown = nil }
        disclosure.onFailure = { context.log("Chat: \($0)", .error) }
        update(thought)
        disclosure.isOpen = look.opensThoughts
    }

    /// Unfolds it, but not for the user: the place in the transcript is not kept for it.
    func open() {
        isOpening = true
        disclosure.isOpen = true
        isOpening = false
    }

    func update(_ new: ChatMessage) {
        thought = new
        let line = new.isStreaming ? "Thinking\u{2026}" : "Thoughts"
        if line != disclosure.title {
            _ = actionUIWinUITextBlockSetText(title.pointer, line)
            disclosure.title = line
        }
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

    /// What a screen reader calls it.
    var title = "" {
        didSet {
            guard title != oldValue else { return }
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

    /// `header` is what the line shows. One that `fills` is as wide as the row.
    init(_ header: ShimObject, fills: Bool = false) throws(ChatWinUIFailure) {
        column = try ChatWinUIColumn(spacing: 6)
        // One place for the two arrows, so the line does not move.
        let place = try ChatWinUIColumn()
        arrow = place.object
        arrows = place
        button = try made(actionUIWinUIButtonCreate(), "a button")
        _ = actionUIWinUIButtonSetStyle(button.pointer, ActionUIWinUIButtonStylePlain)
        line = try ChatWinUILine.make([arrow], header, spacing: 4)
        _ = actionUIWinUIButtonSetContent(button.pointer, line.pointer)
        if fills {
            _ = actionUIWinUIButtonSetContentFills(button.pointer, true)
            // A button is as wide as its content otherwise.
            _ = actionUIWinUIElementSetAlignment(button.pointer, ActionUIWinUIAlignStretch, ActionUIWinUIAlignStretch)
        }
        column.append(button, fills ? .fill : .start)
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

    /// Takes the keyboard from what is unfolded, before a part of it goes.
    func keepFocus() {
        if let body, actionUIWinUIElementContainsFocus(body.pointer) {
            _ = actionUIWinUIElementFocus(button.pointer)
        }
    }

    private func toggled() {
        showArrow()
        guard isOpen else {
            keepFocus()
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
