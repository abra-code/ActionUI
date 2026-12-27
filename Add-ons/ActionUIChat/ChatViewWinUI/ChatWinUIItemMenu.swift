// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUIItemMenu.swift
/*
 The menu of a message, a picture or a file in a chat between people: the quick reactions, Reply, Edit, Copy and Delete, as far
 as they are possible. It opens with a right click, with a long press on a touch screen, and with the Menu key or Shift+F10
 when the keyboard is in the bubble. It has its entries only while it is open: a conversation can have thousands of bubbles.

 It takes the place of the text's own menu, so Copy copies the selected part of the text when there is one.
*/

#if os(Windows)

import CWinUI
import WinUISupport
@_spi(ChatViewHost) import ChatView

@MainActor
final class ChatWinUIItemMenu {
    enum Choice: String, CaseIterable {
        case reply = "Reply"
        case edit = "Edit"
        case copy = "Copy"
        case delete = "Delete"
    }

    /// What there is to do with an item.
    struct Entries: Equatable {
        /// The user's own reactions to it. None where there are no reactions. Those of others change nothing in the menu.
        var ownReactions: Set<String>?
        var choices: [Choice] = []

        var isEmpty: Bool { ownReactions == nil && choices.isEmpty }
    }

    let object: ShimObject
    /// What it has now. None while it is closed.
    private(set) var shown: Entries?
    private(set) var choices: [Choice: ShimObject] = [:]
    private(set) var reactions: [ShimObject] = []

    var entries: @MainActor () -> Entries = { Entries() }
    var onReact: @MainActor (String) -> Void = { _ in }
    var onChoose: @MainActor (Choice) -> Void = { _ in }

    init() throws(ChatWinUIFailure) {
        object = try made(actionUIWinUIMenuCreate(), "a menu")
        object.on(actionUIWinUIMenuOnOpening) { [weak self] in self?.fill() }
        object.on(actionUIWinUIFlyoutOnClosed) { [weak self] in
            // The entry that closes it acts after this.
            onNextTurn {
                if let self, !actionUIWinUIFlyoutIsOpen(self.object.pointer) {
                    self.empty()
                }
            }
        }
    }

    private func empty() {
        _ = actionUIWinUIMenuClear(object.pointer)
        (shown, choices, reactions) = (nil, [:], [])
    }

    private func fill() {
        empty()
        let entries = entries()
        shown = entries
        if let own = entries.ownReactions, let submenu = append(ActionUIWinUIMenuItemSubmenu, "React", to: object) {
            for emoji in ChatDualText.quickReactions {
                guard let item = append(ActionUIWinUIMenuItemToggle, emoji, isChecked: own.contains(emoji), to: submenu) else {
                    continue
                }
                _ = actionUIWinUIElementSetAccessibleName(item.pointer, own.contains(emoji) ? "Take back \(emoji)" : "React with \(emoji)")
                item.on(actionUIWinUIMenuItemOnClick) { [weak self] in self?.onReact(emoji) }
                reactions.append(item)
            }
        }
        for choice in entries.choices {
            // Delete is by itself, away from the others.
            let isFirst = entries.choices.first == choice
            if choice == .delete && !isFirst || isFirst && entries.ownReactions != nil {
                _ = append(ActionUIWinUIMenuItemSeparator, nil, to: object)
            }
            guard let item = append(ActionUIWinUIMenuItem, choice.rawValue, to: object) else {
                continue
            }
            item.on(actionUIWinUIMenuItemOnClick) { [weak self] in self?.onChoose(choice) }
            choices[choice] = item
        }
    }

    private func append(_ kind: ActionUIWinUIMenuItemKind, _ title: String?, isChecked: Bool = false, to menu: ShimObject) -> ShimObject? {
        ShimObject(adopting: actionUIWinUIMenuAppend(menu.pointer, kind, title, true, isChecked, nil))
    }

    /// Closes it when what it offers is not possible any more. An entry must not act on something else than it says.
    func update() {
        if let shown, shown != entries() {
            _ = actionUIWinUIFlyoutHide(object.pointer)
        }
    }
}

/// Asks whether to go on with something that cannot be undone. Return and Escape cancel.
@MainActor
final class ChatWinUIQuestion {
    private(set) var dialog: ShimObject?
    private var onYes: (@MainActor () -> Void)?

    /// Runs `onYes` once when the user has chosen `action`. Says whether it asks: Windows shows one dialog at a time.
    func ask(_ question: String, action: String, over object: ShimObject, onYes: @escaping @MainActor () -> Void) -> Bool {
        close()
        self.onYes = onYes
        let context = Unmanaged.passRetained(self).toOpaque()
        let shown = action.withCString { yes in
            "Cancel".withCString { no in
                var titles: [UnsafePointer<CChar>?] = [yes, no]
                return actionUIWinUIAlertShow(object.pointer, question, nil, &titles, 2, 1, 1, Self.answered, context)
            }
        }
        dialog = ShimObject(adopting: shown)
        if dialog == nil {
            // It will not answer.
            Unmanaged<ChatWinUIQuestion>.fromOpaque(context).release()
            self.onYes = nil
        }
        return dialog != nil
    }

    /// Without an answer.
    func close() {
        if let dialog {
            _ = actionUIWinUIAlertDismiss(dialog.pointer)
        }
    }

    private static let answered: ActionUIWinUIAlertCompletion = { context, index in
        guard let context else {
            return
        }
        let question = Unmanaged<ChatWinUIQuestion>.fromOpaque(context).takeRetainedValue()
        // On the UI thread, once.
        MainActor.assumeIsolated {
            let act = question.onYes
            (question.dialog, question.onYes) = (nil, nil)
            if index == 0 {
                act?()
            }
        }
    }
}

#endif
