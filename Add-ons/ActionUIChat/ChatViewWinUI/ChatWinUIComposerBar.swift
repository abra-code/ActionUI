// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUIComposerBar.swift
/*
 Over the field of the composer: that the text is for an answer to a message, or a new text for one, with a button that ends
 that.
*/

#if os(Windows)

import CWinUI
import WinUISupport
@_spi(ChatViewHost) import ChatView

@MainActor
final class ChatWinUIComposerBar {
    let object: ShimObject
    let title: ShimObject
    let detail: ShimObject
    let cancel: ShimObject
    private let iconPlace: ChatWinUIColumn
    private var icon: ShimObject?
    /// What it says.
    private(set) var text = ""

    var onCancel: @MainActor () -> Void = {}

    init() throws(ChatWinUIFailure) {
        iconPlace = try ChatWinUIColumn()
        title = try ChatWinUIStyle.oneLine("", brush: ChatWinUIStyle.primary)
        _ = actionUIWinUIElementSetFont(title.pointer, nil, ChatWinUIStyle.captionSize, 600)
        detail = try ChatWinUIStyle.oneLine("")
        let texts = try ChatWinUIColumn(spacing: 1)
        texts.append(title)
        texts.append(detail)
        cancel = try made(actionUIWinUIButtonCreate(), "a button")
        _ = actionUIWinUIButtonSetStyle(cancel.pointer, ActionUIWinUIButtonStyleBorderless)
        if let symbol = ChatWinUIStyle.symbol("xmark", size: 12) {
            _ = actionUIWinUIButtonSetContent(cancel.pointer, symbol.pointer)
        } else {
            _ = actionUIWinUIButtonSetTitle(cancel.pointer, "Cancel")
        }
        _ = actionUIWinUIElementSetFocusOnClick(cancel.pointer, false)
        let line = try ChatWinUILine.make([iconPlace.object], texts.object, trail: cancel, spacing: 8)
        let inner = try ChatWinUIColumn(padding: 10, top: 4, bottom: 4)
        inner.append(line)
        object = try made(actionUIWinUIRoundedBoxCreate(inner.object.pointer), "a bar")
        _ = actionUIWinUIRoundedBoxSetCornerRadius(object.pointer, ChatWinUIStyle.cornerRadius)
        ChatWinUIStyle.paint(object, tint: "primary", opacity: 0.06)
        _ = actionUIWinUIElementSetCollapsed(object.pointer, true)
        cancel.on(actionUIWinUIButtonOnClick) { [weak self] in self?.onCancel() }
    }

    func show(_ task: ChatWinUIComposer.Task?) {
        _ = actionUIWinUIElementSetCollapsed(object.pointer, task == nil)
        guard let task else {
            text = ""
            return
        }
        let (name, excerpt, sign, end) = switch task {
        case .reply(let target): (target.title, target.excerpt, "arrowshape.turn.up.left", "Cancel reply")
        case .edit: ("Editing message", "", "pencil", "Cancel editing")
        }
        if let icon {
            iconPlace.remove(icon)
        }
        icon = ChatWinUIStyle.symbol(sign, size: 14, brush: ChatWinUIStyle.secondary)
        if let icon {
            iconPlace.append(icon)
        }
        text = ChatWinUIStyle.line(name)
        _ = actionUIWinUITextBlockSetText(title.pointer, text)
        _ = actionUIWinUITextBlockSetText(detail.pointer, ChatWinUIStyle.line(excerpt))
        _ = actionUIWinUIElementSetCollapsed(detail.pointer, excerpt.isEmpty)
        _ = actionUIWinUIElementSetToolTip(cancel.pointer, end)
        _ = actionUIWinUIElementSetAccessibleName(cancel.pointer, end)
    }
}

#endif
