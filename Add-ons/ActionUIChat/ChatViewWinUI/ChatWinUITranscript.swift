// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUITranscript.swift
/*
 The scrolling transcript: one row for each item, and the rule for following its end.

 Every row is built, as in the GTK view: a list that makes only the rows in view guesses the height of the others, and with
 rows of very different heights its scroll bar and its end are far off.

 Following: while the end is followed, a layout that changes the height of the content or of the window scrolls to the new
 end. WinUI tells of the new size after the layout and before the drawing, so no frame shows the old place. A scroll up of
 any size ends the following, and one down that comes near the end starts it again. A part that the reader unfolds while the
 end is followed stays in view from its beginning, even when the end is then out of view and no longer followed.

 When something comes or goes above what a reader sees who does not follow the end, the rows in view stay where they are.

 The viewer tells of each change of its place, also of those made here, and some time after them. A place asked for here is
 kept until the viewer tells of it, so it is not taken for the reader's.
*/

#if os(Windows)

import CWinUI
import FoundationEssentials
import WinSDK
import WinUISupport
@_spi(ChatViewHost) import ChatView

@MainActor
final class ChatWinUITranscript {
    /// The scrolled rows, with the "Jump to latest" button over them.
    let object: ShimObject
    let scroll: ShimObject
    /// The button's box, which has the page's color, as Windows' button lets a text shine through.
    let jump: ShimObject
    let jumpButton: ShimObject
    private let column: ChatWinUIColumn
    private let context: ChatWinUIContext
    private(set) var rows: [ChatWinUIRow] = []

    /// How the rows look. A new look makes every row anew, and one of the other alignment leaves none until the next entries.
    var look: ChatWinUIRowLook {
        didSet {
            guard look != oldValue else { return }
            // Entries of the other alignment would only be replaced by the next ones.
            let entries = look.isDual == oldValue.isDual ? rows.map(\.entry) : []
            show(entries: [])
            column.spacing = Self.spacing(look)
            show(entries: entries)
            // The waiting row has the agent's label and tint too.
            if isWaiting {
                isWaiting = false
                isWaiting = true
            }
        }
    }
    var allowsLocalImage: (@MainActor (URL) -> Bool)?
    var remoteImageRule: (@MainActor (URL) -> ChatConfiguration.RemoteImages?)?

    /// Whether the end is followed. It is at first.
    private(set) var isFollowing = true
    /// Told each time the following starts or ends.
    var onFollowingChanged: @MainActor (Bool) -> Void = { _ in }

    /// The place and the sizes the viewer had when it last told of them.
    private var offset = 0.0
    private var extent = 0.0
    private var page = 0.0
    /// The places asked for that the viewer has not told of yet, the latest last.
    private var asked: [Double] = []

    /// A row that unfolds, until its layout has settled or the reader scrolls.
    private struct Unfolding {
        let row: ChatWinUIRow
        let start = GetTickCount64()
        /// The heights of the content and of the row before it unfolds. What else grows meanwhile does not count.
        let extent: Double
        let height: Double
        var lastHeight: Double
    }
    private var unfolding: Unfolding?

    /// A row that stays where the reader sees it while the content above it changes, until its layout has settled or the
    /// reader scrolls.
    private struct Kept {
        let row: ChatWinUIRow
        /// From the place of the viewer down to the row.
        let offset: Double
        let start = GetTickCount64()
        var isOver: Bool { GetTickCount64() - start > 1000 }
    }
    private var kept: Kept?

    /// A match that is brought into view, until the layout of its row has settled or the reader scrolls. The time begins when
    /// there is a layout.
    private struct Sought {
        let row: ChatWinUIRow
        let field: ChatSearchField
        var start: UInt64?
    }
    private var sought: Sought?

    /// In a chat between people each row knows its distance from the one before.
    private static func spacing(_ look: ChatWinUIRowLook) -> Double {
        look.isDual ? 0 : ChatWinUIStyle.spacing
    }

    /// Gets the id of a message or a file that is to be sent again.
    var onResend: @MainActor (String) -> Void = { _ in }
    /// Gets the id of a file whose transfer is to end.
    var onCancel: @MainActor (String) -> Void = { _ in }
    /// Gets the id of what a reaction is for, and the emoji.
    var onReact: @MainActor (String, String) -> Void = { _, _ in }
    /// Gets the id of a message that is quoted, for `showItem`.
    var onOpenQuote: @MainActor (String) -> Void = { _ in }
    /// Says what there is to do with what has an id.
    var menuEntries: @MainActor (String) -> ChatWinUIItemMenu.Entries = { _ in .init() }
    var onChoose: @MainActor (String, ChatWinUIItemMenu.Choice) -> Void = { _, _ in }

    /// Coming this near to the end, going down, starts the following again.
    private static let nearEnd = 24.0

    init(look: ChatWinUIRowLook, context: ChatWinUIContext) throws(ChatWinUIFailure) {
        self.look = look
        self.context = context
        column = try ChatWinUIColumn(spacing: Self.spacing(look), padding: ChatWinUIStyle.spacing)
        scroll = try made(actionUIWinUIScrollViewerCreate(), "the scrolling")
        _ = actionUIWinUIScrollViewerSetAxes(scroll.pointer, false, true, true)
        _ = actionUIWinUIScrollViewerSetContent(scroll.pointer, column.object.pointer)
        _ = actionUIWinUIElementSetFocusable(scroll.pointer, true)
        _ = actionUIWinUIElementSetAccessibleName(scroll.pointer, "Conversation")

        jumpButton = try made(actionUIWinUIButtonCreate(), "a button")
        if let symbol = ChatWinUIStyle.symbol("chevron.down", size: 16) {
            _ = actionUIWinUIButtonSetContent(jumpButton.pointer, symbol.pointer)
            _ = actionUIWinUIElementSetToolTip(jumpButton.pointer, "Jump to latest")
        } else {
            _ = actionUIWinUIButtonSetTitle(jumpButton.pointer, "Jump to latest")
        }
        _ = actionUIWinUIElementSetAccessibleName(jumpButton.pointer, "Jump to latest")
        jump = try made(actionUIWinUIRoundedBoxCreate(jumpButton.pointer), "a button's box")
        _ = actionUIWinUIRoundedBoxSetCornerRadius(jump.pointer, 4)
        _ = actionUIWinUIElementSetBrush(jump.pointer, ActionUIWinUIBrushBackground, nil, "SolidBackgroundFillColorBaseBrush")
        _ = actionUIWinUIElementSetCollapsed(jump.pointer, true)
        object = try ChatWinUIOverlay.make(scroll, button: jump)

        jumpButton.on(actionUIWinUIButtonOnClick) { [weak self] in self?.follow() }
        for part in [column.object, scroll] {
            part.on(actionUIWinUIElementOnSizeChanged) { [weak self] in
                self?.sizesChanged()
                self?.onViewChanged()
            }
        }
        scroll.on(actionUIWinUIScrollViewerOnViewChanged) { [weak self] in
            self?.placeChanged()
            self?.onViewChanged()
        }
    }

    /// A row at the end that says an answer is awaited.
    var isWaiting: Bool {
        get { waitingRow != nil }
        set {
            guard newValue != isWaiting else {
                return
            }
            if let row = waitingRow {
                column.remove(row.object)
                waitingRow = nil
                return
            }
            do throws(ChatWinUIFailure) {
                let row = try ChatWinUIWaitingRow(look: look)
                column.append(row.object)
                waitingRow = row
            } catch {
                context.log("Chat: \(error)", .error)
            }
        }
    }
    private(set) var waitingRow: ChatWinUIWaitingRow?

    /// The names of those who are typing, below the last row. A person can have none.
    var typing: [String?] = [] {
        didSet {
            guard typing != oldValue else {
                return
            }
            if typing.isEmpty {
                if let row = typingRow {
                    column.remove(row.object)
                }
                typingRow = nil
                return
            }
            do throws(ChatWinUIFailure) {
                if typingRow == nil {
                    let row = try ChatWinUITypingRow()
                    column.insert(row.object, at: rows.count)
                    typingRow = row
                }
            } catch {
                context.log("Chat: \(error)", .error)
            }
            typingRow?.show(typing)
        }
    }
    private(set) var typingRow: ChatWinUITypingRow?

    // MARK: - Tool calls that are asked about

    private var requests: [String: ChatWinUIToolCard.Request] = [:]
    /// Told when a tool call has unfolded or folded, or the reader sees another part of the conversation.
    var onViewChanged: @MainActor () -> Void = {}

    func setRequests(_ new: [String: ChatWinUIToolCard.Request]) {
        guard new != requests else {
            return
        }
        requests = new
        for row in rows {
            row.toolCard?.setRequest(new[row.item.id] ?? .init())
        }
    }

    private func callRow(_ id: String) -> ChatWinUIRow? {
        rows.last { $0.item.id == id && $0.toolCard != nil }
    }

    /// Whether the card of a call is unfolded, and whether all of its row is in view.
    func place(ofCall id: String) -> (isOpen: Bool, isInView: Bool) {
        guard let row = callRow(id), let card = row.toolCard, let frame = column.frame(of: row.object) else {
            return (false, false)
        }
        return (card.isOpen, frame.y >= offset - 1 && frame.y + frame.height <= offset + page + 1)
    }

    /// Unfolds a call and brings it into view from its beginning.
    func showCall(_ id: String) {
        guard let row = callRow(id), let height = column.frame(of: row.object)?.height else {
            return
        }
        unfolding = Unfolding(row: row, extent: extent, height: height, lastHeight: height)
        (kept, sought) = (nil, nil)
        row.toolCard?.open()
        // Now, and again with each layout of what has unfolded.
        sizesChanged()
    }

    /// Closes a menu that offers what is not possible any more.
    func updateMenus() {
        for row in rows {
            row.bubble?.menu.update()
        }
    }

    /// The selected part of its text, or all of it.
    func copy(_ message: ChatMessage) {
        if let text = rows.first(where: { $0.item.id == message.id })?.bubble?.markdown?.body,
           actionUIWinUIRichTextBlockCopySelection(text.accessibleObject) {
            return
        }
        _ = actionUIWinUIClipboardSetText(message.text)
    }

    /// Brings an item into view, in the middle, and marks it. Says whether there is one.
    @discardableResult
    func showItem(_ id: String) -> Bool {
        guard let row = rows.first(where: { $0.item.id == id }), let frame = column.frame(of: row.object) else {
            return false
        }
        row.bubble?.highlight()
        guard frame.y < offset || frame.y + frame.height > offset + page else {
            return true
        }
        (unfolding, kept, sought) = (nil, nil, nil)
        let place = min(max(frame.y - max(page - frame.height, 0) / 2, 0), max(extent - page, 0))
        // Else the next message would take the reader back to the end.
        setFollowing(extent - page - place <= Self.nearEnd)
        go(to: place)
        return true
    }

    // MARK: - Keyboard

    /// With the keyboard here, the arrows and the page keys scroll.
    func takeFocus() {
        _ = actionUIWinUIElementFocus(scroll.pointer)
    }

    var hasFocus: Bool { actionUIWinUIElementHasFocus(scroll.pointer) }

    // MARK: - Rows

    /// Shows the items. A row whose item is the same is left alone, one with the same id and kind takes the new item,
    /// and only the others are made or removed.
    func show(_ items: [ChatItem]) {
        show(entries: items.map { ChatWinUIRowEntry(item: $0) })
    }

    func show(entries: [ChatWinUIRowEntry]) {
        var start = 0
        while start < rows.count, start < entries.count, rows[start].entry == entries[start] {
            start += 1
        }
        var oldEnd = rows.count
        var newEnd = entries.count
        while oldEnd > start, newEnd > start, rows[oldEnd - 1].entry == entries[newEnd - 1] {
            oldEnd -= 1
            newEnd -= 1
        }
        guard oldEnd > start || newEnd > start else {
            return
        }
        if start < rows.count, let frame = column.frame(of: rows[start].object), frame.y <= offset {
            keepPlace()
        }

        var reusable: [String: ChatWinUIRow] = [:]
        for row in rows[start..<oldEnd] {
            // Should two rows have one id, the second is made anew.
            if reusable[row.item.id] == nil {
                reusable[row.item.id] = row
            } else {
                remove(row)
            }
        }
        // What stays in its order stays in the column. A row that changes its place is made anew, which is rare.
        var shown: [ChatWinUIRow] = []
        var lastOld = -1
        let places = Dictionary(rows[start..<oldEnd].enumerated().map { ($1.item.id, $0) }, uniquingKeysWith: { first, _ in first })
        for entry in entries[start..<newEnd] {
            let id = entry.item.id
            if let known = reusable[id], let place = places[id], place > lastOld, known.update(entry) {
                reusable[id] = nil
                lastOld = place
                shown.append(known)
            } else if let row = makeRow(entry) {
                shown.append(row)
            }
        }
        for row in reusable.values {
            remove(row)
        }
        for (index, row) in shown.enumerated() where !row.isPlaced {
            column.insert(row.object, at: start + index, row.place)
            row.isPlaced = true
        }
        rows.replaceSubrange(start..<oldEnd, with: shown)
        mark(shown)
    }

    private func makeRow(_ entry: ChatWinUIRowEntry) -> ChatWinUIRow? {
        var look = look
        look.pictures.allowsLocalImage = { [weak self] url in self?.allowsLocalImage?(url) ?? true }
        look.pictures.remoteImageRule = { [weak self] url in self?.remoteImageRule?(url) }
        do throws(ChatWinUIFailure) {
            let row = try ChatWinUIRow(entry, look: look, context: context)
            row.toolCard?.parkFocus = { [weak self] in self?.takeFocus() }
            row.picture?.parkFocus = { [weak self] in self?.takeFocus() }
            row.bubble?.parkFocus = { [weak self] in self?.takeFocus() }
            row.bubble?.onResend = { [weak self] in self?.onResend($0) }
            row.bubble?.onCancel = { [weak self] in self?.onCancel($0) }
            row.bubble?.onReact = { [weak self] in self?.onReact($0, $1) }
            row.bubble?.onOpenQuote = { [weak self] in self?.onOpenQuote($0) }
            row.bubble?.menuEntries = { [weak self] in self?.menuEntries($0) ?? .init() }
            row.bubble?.onChoose = { [weak self] in self?.onChoose($0, $1) }
            row.toolCard?.onToggle = { [weak self] in self?.onViewChanged() }
            if case .toolCall(let call) = entry.item {
                row.toolCard?.setRequest(requests[call.id] ?? .init())
            }
            row.onOpen = { [weak self, weak row] in
                if let self, let row {
                    keepTopInView(of: row)
                }
            }
            return row
        } catch {
            context.log("Chat: \(error)", .error)
            return nil
        }
    }

    private func remove(_ row: ChatWinUIRow) {
        // Its place goes now, and the next layout would ask for it.
        if unfolding?.row === row {
            unfolding = nil
        }
        if kept?.row === row {
            kept = nil
        }
        if sought?.row === row {
            sought = nil
        }
        // WinUI would give the keyboard to another control, and scroll there.
        if actionUIWinUIElementContainsFocus(row.object.pointer) {
            takeFocus()
        }
        column.remove(row.object)
    }

    /// Where a row is in the scrolled content.
    func frame(of row: ChatWinUIRow) -> ActionUIWinUIRect? {
        column.frame(of: row.object)
    }

    /// Whether the column has the rows as they are here.
    var rowsAreInOrder: Bool {
        column.count == rows.count + (typingRow == nil ? 0 : 1) + (isWaiting ? 1 : 0)
            && zip(rows.indices, rows).allSatisfy { column.child(at: $0) === $1.object }
    }

    // MARK: - Find

    /// What a search has found, which the rows mark.
    var find: ChatFindState? {
        didSet {
            if find?.hits != oldValue?.hits || find?.currentIndex != oldValue?.currentIndex {
                mark(rows, always: false)
            }
        }
    }

    /// A row that is new or has taken a new item is marked `always`, as its text can be another one. Else only a row whose
    /// marks have changed is: each step to the next match changes two rows, and a row of plain text paints its marks anew.
    private func mark(_ rows: [ChatWinUIRow], always: Bool = true) {
        for row in rows {
            let found = find?.found(in: row.item.id) ?? [:]
            if always || found != row.found {
                row.found = found
            }
        }
    }

    /// Unfolds what has the match the reader is on, and brings the match into view.
    func showFound() {
        guard let hit = find?.current, let row = rows.first(where: { $0.item.id == hit.itemID }) else {
            sought = nil
            return
        }
        row.openFound(in: hit.field)
        (unfolding, kept) = (nil, nil)
        sought = Sought(row: row, field: hit.field)
        // Now, and again with each layout of what has unfolded.
        placeSought()
    }

    private func isOver(_ sought: Sought) -> Bool {
        sought.start.map { GetTickCount64() - $0 >= 1000 } ?? false
    }

    /// A match in view stays where it is, and else it comes to the middle.
    private func placeSought() {
        guard let now = sought else {
            return
        }
        guard !isOver(now) else {
            sought = nil
            return
        }
        var bounds = ActionUIWinUIRect(x: 0, y: 0, width: 0, height: 0)
        guard page > 0, let place = now.row.place(of: now.field),
              actionUIWinUIElementBoundsIn(place.object, column.object.pointer, &bounds), bounds.height > 0 else {
            return
        }
        sought?.start = now.start ?? GetTickCount64()
        let top = bounds.y + place.top
        let from = asked.last ?? offset
        var new = from
        if top < from + ChatWinUIStyle.spacing || top + place.height > from + page - ChatWinUIStyle.spacing {
            new = min(max(top - max(page - place.height, 0) / 2, 0), max(extent - page, 0))
        }
        // Else the next message would take the reader back to the end. A match that stays in view changes nothing later, when
        // an answer grows.
        if now.start == nil || new != from {
            setFollowing(extent - page - new <= Self.nearEnd)
        }
        go(to: new)
    }

    // MARK: - Following the end

    /// Goes to the end and stays there.
    func follow() {
        unfolding = nil
        kept = nil
        sought = nil
        setFollowing(true)
        goToEnd()
    }

    private func goToEnd() {
        go(to: extent - page)
    }

    private func go(to place: Double) {
        let place = min(max(place, 0), max(extent - page, 0))
        guard abs(place - (asked.last ?? offset)) >= 0.5 else {
            return
        }
        if actionUIWinUIScrollViewerScrollTo(scroll.pointer, 0, place) {
            asked.append(place)
        }
    }

    /// For a row that is about to become higher.
    private func keepTopInView(of row: ChatWinUIRow) {
        if isFollowing, let height = column.frame(of: row.object)?.height {
            unfolding = Unfolding(row: row, extent: extent, height: height, lastHeight: height)
        }
    }

    /// For a change above what the reader sees. The first row in view stays.
    private func keepPlace() {
        // What has unfolded and settled is in its place, and only a layout would end it: by the rule of `place`.
        if let now = unfolding {
            let age = GetTickCount64() - now.start
            let height = column.frame(of: now.row.object)?.height
            if height == nil || age >= 1000 || age >= 250 && height == now.lastHeight {
                unfolding = nil
            }
        }
        guard !isFollowing, unfolding == nil, sought.map({ isOver($0) }) ?? true, kept?.isOver ?? true else {
            return
        }
        kept = nil
        for row in rows {
            if let frame = column.frame(of: row.object), frame.y + frame.height > offset {
                kept = Kept(row: row, offset: frame.y - offset)
                return
            }
        }
    }

    /// After a layout that has changed the height of the content or of the window.
    private func sizesChanged() {
        let state = actionUIWinUIScrollViewerState(scroll.pointer)
        (extent, page) = (state.extentHeight, state.viewportHeight)
        // A transcript that fits has its end in sight.
        if extent <= page {
            setFollowing(true)
        }
        if let unfolding {
            place(unfolding)
        }
        placeSought()
        if isFollowing {
            kept = nil
            goToEnd()
        } else if let kept {
            if !kept.isOver, let frame = column.frame(of: kept.row.object) {
                go(to: frame.y - kept.offset)
            } else {
                self.kept = nil
            }
        }
    }

    /// Keeps the beginning of a row that unfolds in view, or the end when that is nearer. In each layout: the height of a
    /// text can change until it is right.
    private func place(_ now: Unfolding) {
        let age = GetTickCount64() - now.start
        guard let frame = column.frame(of: now.row.object), age < 1000, age < 250 || frame.height != now.lastHeight else {
            unfolding = nil
            return
        }
        unfolding?.lastHeight = frame.height
        // As much space above it as above the first row.
        let top = max(frame.y - ChatWinUIStyle.spacing, 0)
        setFollowing(now.extent + frame.height - now.height - page <= top)
        if !isFollowing {
            go(to: top)
        }
    }

    /// The viewer's place has changed.
    private func placeChanged() {
        let state = actionUIWinUIScrollViewerState(scroll.pointer)
        let moved = state.offsetY - offset
        offset = state.offsetY
        if let index = asked.lastIndex(where: { abs($0 - offset) < 1 }) {
            // Asked for here, and all that was asked for before it is past.
            asked.removeSubrange(...index)
            return
        }
        let end = state.extentHeight - state.viewportHeight
        // The end of a content that has become shorter is no scroll of the reader's.
        guard abs(moved) >= 0.5, moved > 0 || offset < end - 1 else {
            return
        }
        asked = []
        unfolding = nil
        kept = nil
        sought = nil
        if moved < 0 {
            setFollowing(false)
        } else if end - offset <= Self.nearEnd {
            setFollowing(true)
        }
    }

    private func setFollowing(_ following: Bool) {
        guard following != isFollowing else {
            return
        }
        isFollowing = following
        if following, actionUIWinUIElementHasFocus(jumpButton.pointer) {
            // Before the button goes, or the keyboard goes to some other control of the window.
            takeFocus()
        }
        _ = actionUIWinUIElementSetCollapsed(jump.pointer, following)
        onFollowingChanged(following)
    }
}

#endif
