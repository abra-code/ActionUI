// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUIFindBar.swift
/*
 The bar that searches the conversation: a field, "3 of 12", the buttons to the match before and after, the options, and one
 that closes it. As ChatFindBar in the SwiftUI view: the store has the search and the place in it. It is not RichText's bar,
 which searches one document.
*/

#if os(Windows)

import CWinUI
import RichText
import WinSDK
import WinUISupport
@_spi(ChatViewHost) import ChatView

@MainActor
final class ChatWinUIFindBar {
    let object: ShimObject
    let field: ShimObject
    let count: ShimObject
    let previous: ShimObject
    let next: ShimObject
    let options: ShimObject
    let close: ShimObject
    private(set) var checks: [(item: ShimObject, choice: Choice)] = []

    /// Told when the bar goes with the keyboard in it.
    var parkFocus: @MainActor () -> Void = {}

    enum Choice {
        case option(WritableKeyPath<RichTextSearchOptions, Bool>)
        case scope(ChatSearchScope)
    }

    private let store: ChatStore
    private let column: ChatWinUIColumn
    private var separator: ShimObject?
    private var isOpen = false
    /// An input method is composing text in the field.
    private var isComposing = false
    private var shownSummary = ""
    /// The last query that was shown or typed.
    private var knownQuery = ""

    private static let typingPause = 0.15

    init(store: ChatStore) throws(ChatWinUIFailure) {
        self.store = store
        field = try made(actionUIWinUITextBoxCreate(), "a field")
        count = try ChatWinUIStyle.caption("")
        _ = actionUIWinUITextBlockSetWraps(count.pointer, false)
        previous = try Self.button("chevron.up", "Previous match")
        next = try Self.button("chevron.down", "Next match")
        close = try Self.button("xmark", "Close find")
        options = try made(actionUIWinUIMenuButtonCreate(), "a menu's button")
        Self.dress(options, "ellipsis", "Find options")
        let icon = ChatWinUIStyle.symbol("magnifyingglass", size: 16, brush: ChatWinUIStyle.secondary)
        if let icon {
            _ = actionUIWinUIElementSetAccessibilityHidden(icon.pointer, true)
        }
        let trail = try ChatWinUILine.make([count, previous, next, options], close, spacing: 4)
        let line = try ChatWinUILine.make(icon.map { [$0] } ?? [], field, trail: trail, spacing: 8)
        column = try ChatWinUIColumn(padding: 8, top: 6, bottom: 6)
        column.append(line)
        object = column.object
        _ = actionUIWinUIElementSetBrush(object.pointer, ActionUIWinUIBrushBackground, nil, "SubtleFillColorSecondaryBrush")
        _ = actionUIWinUIElementSetCollapsed(object.pointer, true)
        _ = actionUIWinUITextBoxSetPlaceholder(field.pointer, "Find in conversation")
        _ = actionUIWinUIElementSetAccessibleName(field.pointer, "Find in conversation")
        try addOptions()
        field.on(actionUIWinUITextBoxOnTextChanged) { [weak self] in self?.typed() }
        field.on(actionUIWinUITextBoxOnCompositionStarted) { [weak self] in self?.isComposing = true }
        field.on(actionUIWinUITextBoxOnCompositionEnded) { [weak self] in self?.isComposing = false }
        field.on(actionUIWinUIElementOnFocusChanged) { [weak self] in
            // Nothing is composed in a field without the keyboard, whether it was told or not.
            if let self, !actionUIWinUIElementHasFocus(field.pointer) {
                isComposing = false
            }
        }
        previous.on(actionUIWinUIButtonOnClick) { [weak self] in self?.store.findPrevious() }
        next.on(actionUIWinUIButtonOnClick) { [weak self] in self?.store.findNext() }
        close.on(actionUIWinUIButtonOnClick) { [weak self] in self?.store.dismissFind() }
    }

    private static func button(_ symbol: String, _ title: String) throws(ChatWinUIFailure) -> ShimObject {
        let button = try made(actionUIWinUIButtonCreate(), "a button")
        dress(button, symbol, title)
        return button
    }

    private static func dress(_ button: ShimObject, _ symbol: String, _ title: String) {
        _ = actionUIWinUIButtonSetStyle(button.pointer, ActionUIWinUIButtonStyleBorderless)
        _ = actionUIWinUIElementSetFocusOnClick(button.pointer, false)
        if let symbol = ChatWinUIStyle.symbol(symbol, size: 16) {
            _ = actionUIWinUIButtonSetContent(button.pointer, symbol.pointer)
        } else {
            _ = actionUIWinUIButtonSetTitle(button.pointer, title)
        }
        _ = actionUIWinUIElementSetToolTip(button.pointer, title)
        _ = actionUIWinUIElementSetAccessibleName(button.pointer, title)
    }

    // MARK: - Options

    private func addOptions() throws(ChatWinUIFailure) {
        let menu = try made(actionUIWinUIMenuButtonCopyMenu(options.pointer), "a menu")
        let titles: [(String, Choice)] = [("Match case", .option(\.caseSensitive)), ("Match diacritics", .option(\.diacriticSensitive)),
                                          ("Whole words", .option(\.wholeWord)), ("Regular expression", .option(\.regularExpression)),
                                          ("Include thoughts", .scope(.thoughts)), ("Include tool calls", .scope(.toolCalls))]
        for (title, choice) in titles {
            if case .scope = choice, separator == nil {
                separator = ShimObject(adopting: actionUIWinUIMenuAppend(menu.pointer, ActionUIWinUIMenuItemSeparator, nil, true, false, nil))
            }
            let item = try made(actionUIWinUIMenuAppend(menu.pointer, ActionUIWinUIMenuItemToggle, title, true, isOn(choice), nil), "a menu's item")
            item.on(actionUIWinUIMenuItemOnClick) { [weak self] in self?.toggle(choice) }
            checks.append((item, choice))
        }
    }

    private func isOn(_ choice: Choice) -> Bool {
        switch choice {
        case .option(let path): store.find.options[keyPath: path]
        case .scope(let part): store.find.scope.contains(part)
        }
    }

    private func toggle(_ choice: Choice) {
        switch choice {
        case .option(let path):
            var options = store.find.options
            options[keyPath: path].toggle()
            store.setFindOptions(options)
        case .scope(let part):
            store.setFindScope(isOn(choice) ? store.find.scope.subtracting(part) : store.find.scope.union(part))
        }
    }

    // MARK: - Typing

    var text: String {
        guard let copied = actionUIWinUITextBoxCopyText(field.pointer) else {
            return ""
        }
        defer { actionUIWinUIFreeString(copied) }
        return String(cString: copied)
    }

    /// Also some time after the text was set here, and then it is known already.
    private func typed() {
        let text = text
        guard isOpen, text != knownQuery else {
            return
        }
        knownQuery = text
        store.setFindQuery(text, debounce: Self.typingPause)
    }

    var hasFocus: Bool { actionUIWinUIElementContainsFocus(object.pointer) }

    /// Return in the field goes to the next match, with Shift to the one before. Says whether it was for the bar.
    func returnPressed(_ modifiers: UInt32) -> Bool {
        guard !isComposing, actionUIWinUIElementHasFocus(field.pointer) else {
            return false
        }
        switch modifiers & ~UInt32(ActionUIWinUIModifierCapsLock) {
        case 0: store.findNext()
        case UInt32(ActionUIWinUIModifierShift): store.findPrevious()
        default: return false
        }
        return true
    }

    /// Escape is the input method's while it composes.
    var takesEscape: Bool { isOpen && !isComposing }

    // MARK: - Showing

    /// The scopes are for what agents do, which a chat between people does not show.
    func show(_ find: ChatFindState, hasScopes: Bool) {
        if isOpen != find.isPresented {
            if !find.isPresented, hasFocus {
                parkFocus()
            }
            isOpen = find.isPresented
            _ = actionUIWinUIElementSetCollapsed(object.pointer, !isOpen)
        }
        if find.query != knownQuery {
            knownQuery = find.query
            _ = actionUIWinUITextBoxSetText(field.pointer, find.query)
        }
        if isOpen, find.focusRequests != find.focusHonored {
            store.markFindFocusHonored()
            _ = actionUIWinUIElementFocus(field.pointer)
        }
        let summary = find.summary
        if summary != shownSummary {
            shownSummary = summary
            _ = actionUIWinUITextBlockSetText(count.pointer, summary)
            if isOpen, !summary.isEmpty {
                _ = actionUIWinUIElementAnnounce(count.pointer, summary)
            }
        }
        for button in [previous, next] {
            // WinUI would give the keyboard to another control.
            if find.hits.isEmpty, actionUIWinUIElementHasFocus(button.pointer) {
                _ = actionUIWinUIElementFocus(field.pointer)
            }
            _ = actionUIWinUIElementSetEnabled(button.pointer, !find.hits.isEmpty)
        }
        for (item, choice) in checks {
            _ = actionUIWinUIMenuItemSetChecked(item.pointer, isOn(choice))
            if case .scope = choice {
                _ = actionUIWinUIElementSetCollapsed(item.pointer, !hasScopes)
            }
        }
        if let separator {
            _ = actionUIWinUIElementSetCollapsed(separator.pointer, !hasScopes)
        }
    }
}

#endif
