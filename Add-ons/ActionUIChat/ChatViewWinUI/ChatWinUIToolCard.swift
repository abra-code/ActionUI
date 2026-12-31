// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUIToolCard.swift
/*
 A tool call: its kind, title and state in one line, over what went in and what came out, folded.
*/

#if os(Windows)

import CWinUI
import DiffView
import DiffViewWinUI
import RichText
import RichTextWinUI
import WinUISupport
@_spi(ChatViewHost) import ChatView

@MainActor
final class ChatWinUIToolCard {
    /// What permission requests have to do with a call.
    struct Request: Equatable {
        /// One is or was about it. It shows its title in full and its details at length.
        var isAtLength = false
        /// One waits for an answer.
        var isWaiting = false
    }

    let object: ShimObject
    /// Folds the details, once there are some.
    private(set) var disclosure: ChatWinUIDisclosure?
    /// Told when the user unfolds it, before the layout that gives the details their room.
    var onOpen: @MainActor () -> Void = {}
    /// Told when it has unfolded or folded, whoever did it.
    var onToggle: @MainActor () -> Void = {}
    /// Takes the keyboard from a line that goes.
    var parkFocus: @MainActor () -> Void = {}

    /// What a search has found in its texts, folded or not.
    var found: [ChatSearchField: ChatWinUIFound] = [:] {
        didSet { mark() }
    }

    private(set) var request = Request()
    private let look: ChatWinUIRowLook
    private let context: ChatWinUIContext
    private var limits: ToolDetailLimits { request.isAtLength ? .asked : .preview }
    private var call: ToolCallModel
    /// What the card has in it: the line, or the disclosure that has the line.
    private let inner: ChatWinUIColumn
    private var header: Header
    private var hasOpenedForRequest = false
    /// It was unfolded when its details went, and is again when there are some.
    private var wasOpen = false
    private var isOpening = false
    private let pace = ChatWinUIPace()

    /// The box of the unfolded details, and what is in it.
    private var details: ChatWinUIColumn?
    private var shown: [ShownPart] = []

    init(_ call: ToolCallModel, look: ChatWinUIRowLook, context: ChatWinUIContext) throws(ChatWinUIFailure) {
        self.call = call
        self.look = look
        self.context = context
        inner = try ChatWinUIColumn(padding: look.compactToolCalls ? 0 : 10)
        header = try Header(call.kind, isCompact: look.compactToolCalls)
        inner.append(header.line)
        if look.compactToolCalls {
            object = inner.object
        } else {
            object = try made(actionUIWinUIRoundedBoxCreate(inner.object.pointer), "a card")
            _ = actionUIWinUIRoundedBoxSetCornerRadius(object.pointer, ChatWinUIStyle.cornerRadius)
            ChatWinUIStyle.paint(object, tint: "secondary", opacity: 0.08)
        }
        update(call)
    }

    var isOpen: Bool { disclosure?.isOpen ?? false }
    /// The unfolded details, one for each part.
    var detailObjects: [ShimObject] { shown.map(\.object) }
    /// Those of them that are a text.
    var detailTexts: [RichTextWinUIView] { shown.compactMap(\.text) }

    func update(_ new: ToolCallModel) {
        let old = call
        call = new
        let hasDetail = new.hasDetail(showsDiff: look.showsDiffs)
        if new.kind != old.kind || hasDetail != (disclosure != nil) {
            rebuildLine(hasDetail: hasDetail)
        }
        let name = ChatVisibleText.visible(new.title)
        let line = ChatWinUIStyle.line(new.title)
        let most: UInt32 = request.isAtLength ? 0 : look.compactToolCalls ? 1 : 2
        header.show(request.isAtLength ? name : line, lines: most, status: new.status)
        header.foundTitle.mark(found[.title])
        guard let disclosure else {
            return
        }
        // What waits for an answer is on screen beside the question, and not folded under a title that names only the tool.
        // Once: the user may fold it.
        if request.isWaiting, !hasOpenedForRequest {
            hasOpenedForRequest = true
            open()
        }
        // A screen reader reads all of it before it says anything else.
        let spoken = line.count > Self.longestName ? line.prefix(Self.longestName) + "\u{2026}" : line
        disclosure.title = "\(spoken), \(Self.text(new.status))"
        guard disclosure.isOpen else {
            return
        }
        // An output can grow in many small steps. What waits for an answer is never older on screen than the wait of the
        // permission card, which begins anew with each change.
        if !request.isWaiting, new.status == .pending || new.status == .inProgress {
            pace.run { [weak self] in self?.showDetails() }
        } else {
            pace.cancel()
            showDetails()
        }
    }

    func setRequest(_ new: Request) {
        guard new != request else {
            return
        }
        request = new
        if !new.isWaiting {
            hasOpenedForRequest = false
        }
        pace.reset()
        update(call)
    }

    /// Unfolds it, but not for the user: the place in the transcript is not kept for it.
    func open() {
        isOpening = true
        disclosure?.isOpen = true
        isOpening = false
    }

    // MARK: - The line

    private static let longestName = 120

    /// An icon for the kind, the title and the state.
    @MainActor
    private final class Header {
        let line: ShimObject
        private let title: ShimObject
        var foundTitle: ChatWinUIFoundLabel { ChatWinUIFoundLabel(label: title) }
        private let place: ChatWinUIColumn
        private var sign: ShimObject?
        private var shownStatus: ToolCallModel.Status?
        private var shownTitle: String?
        private var shownLines: UInt32?

        init(_ kind: ToolCallModel.Kind, isCompact: Bool) throws(ChatWinUIFailure) {
            title = try ChatWinUIStyle.caption("", brush: isCompact ? ChatWinUIStyle.secondary : ChatWinUIStyle.primary)
            _ = actionUIWinUITextBlockSetTrimmed(title.pointer, true)
            if !isCompact {
                _ = actionUIWinUIElementSetFont(title.pointer, nil, 14, 500)
            }
            place = try ChatWinUIColumn()
            let icon = ChatWinUIStyle.symbol(ChatWinUIToolCard.symbolName(kind), size: 14, brush: ChatWinUIStyle.secondary)
            line = try ChatWinUILine.make(icon.map { [$0] } ?? [], title, trail: place.object)
        }

        /// `lines`: the most the title may have, 0 for no most.
        func show(_ text: String, lines: UInt32, status: ToolCallModel.Status) {
            if text != shownTitle {
                shownTitle = text
                _ = actionUIWinUITextBlockSetText(title.pointer, text)
            }
            if lines != shownLines {
                shownLines = lines
                _ = actionUIWinUITextBlockSetMaxLines(title.pointer, lines)
            }
            guard status != shownStatus else {
                return
            }
            shownStatus = status
            if let sign {
                place.remove(sign)
            }
            sign = ChatWinUIToolCard.sign(status)
            if let sign {
                _ = actionUIWinUIElementSetAccessibleName(sign.pointer, ChatWinUIToolCard.text(status))
                _ = actionUIWinUIElementSetToolTip(sign.pointer, ChatWinUIToolCard.text(status))
                place.append(sign)
            }
        }
    }

    /// The line stands alone, or is what unfolds the details. WinUI has an element in one place only, so it is made anew.
    private func rebuildLine(hasDetail: Bool) {
        do throws(ChatWinUIFailure) {
            let new = try Header(call.kind, isCompact: look.compactToolCalls)
            let made = hasDetail ? try makeDisclosure(new.line) : nil
            if let old = disclosure {
                if actionUIWinUIElementContainsFocus(old.object.pointer) {
                    parkFocus()
                }
                wasOpen = old.isOpen
                old.onFold = {}
                pace.cancel()
                (details, shown) = (nil, [])
                inner.remove(old.object)
            } else {
                inner.remove(header.line)
            }
            header = new
            disclosure = made
            inner.append(made?.object ?? new.line)
            if hasDetail, wasOpen {
                open()
            }
        } catch {
            context.log("Chat: \(error)", .error)
        }
    }

    private func makeDisclosure(_ line: ShimObject) throws(ChatWinUIFailure) -> ChatWinUIDisclosure {
        let made = try ChatWinUIDisclosure(line, fills: true)
        made.makeBody = { [weak self] () throws(ChatWinUIFailure) in
            let column = try ChatWinUIColumn(spacing: 6)
            if let self {
                (details, shown) = (column, [])
                pace.reset()
                showDetails()
            }
            return column.object
        }
        made.onOpen = { [weak self] in
            guard let self else {
                return
            }
            if !isOpening {
                onOpen()
            }
            onToggle()
        }
        made.onFold = { [weak self] in
            guard let self else {
                return
            }
            (details, shown) = (nil, [])
            onToggle()
        }
        made.onFailure = { [context] in context.log("Chat: \($0)", .error) }
        return made
    }

    /// The picture of a state.
    static func sign(_ status: ToolCallModel.Status) -> ShimObject? {
        switch status {
        case .pending:
            return ChatWinUIStyle.symbol("clock", size: 14, brush: ChatWinUIStyle.secondary)
        case .inProgress:
            guard let ring = ShimObject(adopting: actionUIWinUIProgressCreate(ActionUIWinUIProgressRing)) else {
                return nil
            }
            _ = actionUIWinUIProgressSetRingSize(ring.pointer, 16)
            return ring
        case .completed:
            return ChatWinUIStyle.symbol("checkmark", size: 14, brush: "SystemFillColorSuccessBrush")
        case .failed:
            return ChatWinUIStyle.symbol("xmark.octagon", size: 14, brush: ChatWinUIStyle.error)
        }
    }

    static func text(_ status: ToolCallModel.Status) -> String {
        switch status {
        case .pending: "Waiting"
        case .inProgress: "Running"
        case .completed: "Completed"
        case .failed: "Failed"
        }
    }

    /// The symbols of the SwiftUI view.
    static func symbolName(_ kind: ToolCallModel.Kind) -> String {
        switch kind {
        case .read: "doc.text"
        case .edit: "pencil"
        case .delete: "trash"
        case .move: "folder"
        case .search: "magnifyingglass"
        case .execute: "terminal"
        case .think: "brain"
        case .fetch: "network"
        case .other: "wrench.and.screwdriver"
        }
    }

    // MARK: - The details

    /// One part of the details.
    private enum Part: Equatable {
        case markdown(String)
        case changes(path: String, old: String, new: String, lines: Int)
        case code(title: String, text: String)

        /// The part of the call that a search looks through.
        var field: ChatSearchField? {
            switch self {
            case .markdown: .body
            case .changes: nil
            case .code(let title, _): title == "Input" ? .input : .output
            }
        }

        /// Whether the view of this part can take the other's text.
        func isLike(_ other: Part) -> Bool {
            switch (self, other) {
            case (.markdown, .markdown): true
            case (.changes(let path, _, _, _), .changes(let otherPath, _, _, _)): path == otherPath
            case (.code(let title, _), .code(let otherTitle, _)): title == otherTitle
            default: false
            }
        }
    }

    @MainActor
    private struct ShownPart {
        private(set) var part: Part
        let object: ShimObject
        /// Its text, when it is searched.
        let text: RichTextWinUIView?
        /// It keeps the view of the part, and puts a part that `isLike` this one into it.
        private let draw: @MainActor (Part) -> Void

        init(_ part: Part, _ object: ShimObject, text: RichTextWinUIView? = nil, draw: @escaping @MainActor (Part) -> Void) {
            (self.part, self.object, self.text, self.draw) = (part, object, text, draw)
            draw(part)
        }

        mutating func show(_ new: Part) {
            part = new
            draw(new)
        }
    }

    private var parts: [Part] {
        var parts: [Part] = []
        let body = ToolDetailText.body(of: call)
        if !body.isEmpty {
            parts.append(.markdown(ToolDetailText.capped(body, limit: limits.text)))
        }
        if look.showsDiffs, let diff = call.diff {
            parts.append(.changes(path: ChatVisibleText.visible(diff.path), old: ChatVisibleText.visible(diff.oldText ?? ""),
                                  new: ChatVisibleText.visible(diff.newText), lines: limits.diffLines))
        }
        for (title, text) in [("Input", call.rawInput), ("Output", call.rawOutput)] {
            if let text {
                parts.append(.code(title: title, text: ChatVisibleText.visible(ToolDetailText.capped(text, limit: limits.text))))
            }
        }
        return parts
    }

    /// Brings the unfolded details up to date. A part that is the same is left alone, with what is selected in it.
    private func showDetails() {
        guard let details else {
            return
        }
        let parts = parts
        for (index, part) in parts.enumerated() {
            if index < shown.count {
                if shown[index].part == part {
                    continue
                }
                if shown[index].part.isLike(part) {
                    shown[index].show(part)
                    continue
                }
                removeParts(from: index)
            }
            do throws(ChatWinUIFailure) {
                let made = try make(part)
                details.append(made.object)
                shown.append(made)
            } catch {
                context.log("Chat: \(error)", .error)
                return
            }
        }
        removeParts(from: parts.count)
        mark()
    }

    // MARK: - Find

    private func mark() {
        header.foundTitle.mark(found[.title])
        for part in shown {
            part.text?.mark(part.part.field.flatMap { found[$0] })
        }
    }

    /// Whether there is a drawn text for what a search has found in `field`.
    func hasText(of field: ChatSearchField) -> Bool {
        field == .title || shown.contains { $0.part.field == field }
    }

    /// Where the match is that the reader is on. None when its text is not shown.
    func place(of field: ChatSearchField, _ range: Range<Int>) -> ChatWinUIFoundPlace? {
        field == .title ? header.foundTitle.place(of: range) : shown.first { $0.part.field == field }?.text?.foundPlace
    }

    private func removeParts(from index: Int) {
        guard index < shown.count else {
            return
        }
        disclosure?.keepFocus()
        for part in shown[index...] {
            details?.remove(part.object)
        }
        shown.removeSubrange(index...)
    }

    private func make(_ part: Part) throws(ChatWinUIFailure) -> ShownPart {
        switch part {
        case .markdown:
            let (text, object) = try makeText()
            return ShownPart(part, object, text: text) { part in
                if case .markdown(let markdown) = part {
                    text.show(ChatVisibleText.document(markdown: markdown))
                }
            }
        case .changes(let path, _, _, _):
            let box = try ChatWinUIColumn(spacing: 2)
            box.append(try ChatWinUIStyle.caption(path))
            guard let changes = DiffWinUIView(log: context.log) else {
                throw ChatWinUIFailure(description: "making a view of changes failed: \(lastShimError())")
            }
            box.append(try made(actionUIWinUIRetain(changes.object), "a view of changes"))
            return ShownPart(part, box.object) { part in
                if case .changes(_, let old, let new, let lines) = part {
                    changes.show(oldText: old, newText: new, maxRenderedLines: lines)
                }
            }
        case .code(let title, _):
            let box = try ChatWinUIColumn(spacing: 2)
            box.append(try ChatWinUIStyle.caption(title))
            let (text, object) = try makeText()
            _ = actionUIWinUIElementSetAccessibleName(text.accessibleObject, title)
            box.append(object)
            // No space below the block: that is the box's.
            let theme = RichTextTheme(baseFontSize: ChatWinUIStyle.captionSize, blockSpacing: 2, syntaxHighlighting: false)
            return ShownPart(part, box.object, text: text) { part in
                if case .code(_, let code) = part {
                    text.show(RichTextDocument(blocks: [.codeBlock(language: nil, code: code)]), theme: theme)
                }
            }
        }
    }

    private func makeText() throws(ChatWinUIFailure) -> (RichTextWinUIView, ShimObject) {
        guard let text = RichTextWinUIView(log: context.log) else {
            throw ChatWinUIFailure(description: "making a text failed: \(lastShimError())")
        }
        text.setRemoteImageRule({ [pictures = look.pictures] in pictures.remoteMode(for: $0) }, key: "chat")
        text.setRemoteImages(look.pictures.remoteImages.richText)
        text.localImages = { [pictures = look.pictures] in pictures.mode(for: $0) }
        text.openLink = context.openLink
        return (text, try made(actionUIWinUIRetain(text.object), "a text"))
    }
}

#endif
