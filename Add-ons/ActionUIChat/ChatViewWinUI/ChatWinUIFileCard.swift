// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUIFileCard.swift
/*
 A file or a voice message in a bubble: its name, its size or length, and its transfer, which can be ended, or tried again
 when it has failed. A voice message cannot be played yet, so it has no button for that.
*/

#if os(Windows)

import CWinUI
import WinUISupport
@_spi(ChatViewHost) import ChatView

@MainActor
final class ChatWinUIFileCard {
    var object: ShimObject { column.object }
    let name: ShimObject
    let detail: ShimObject
    private(set) var progress: ShimObject?
    private(set) var cancel: ShimObject?
    private(set) var retry: ShimObject?
    /// What a search has found in the name, which a voice message does not show.
    var found: ChatWinUIFound? {
        didSet { foundLabel.mark(showsName ? found : nil) }
    }
    private var foundLabel: ChatWinUIFoundLabel { ChatWinUIFoundLabel(label: name) }
    /// The name is shown as it is, so the places in it are right: not for a voice message, and not when a character of the
    /// name is shown by its number.
    private var showsName = false

    /// The top of the name before the layout, and of the card when the name is not shown.
    func place(of range: Range<Int>) -> ChatWinUIFoundPlace? {
        showsName ? foundLabel.place(of: range) : ChatWinUIFoundPlace(object: object.pointer, top: 0, height: 0)
    }

    private(set) var shownName = ""
    private(set) var shownDetail = ""

    var onCancel: @MainActor () -> Void = {}
    var onRetry: @MainActor () -> Void = {}
    /// Takes the keyboard from a part that goes.
    var parkFocus: @MainActor () -> Void = {}

    private let column: ChatWinUIColumn
    private let context: ChatWinUIContext
    private let iconPlace: ChatWinUIColumn
    private var icon: ShimObject?
    private var isVoice: Bool?
    private var transfer: ShimObject?
    private var shownStatus: FileTransferStatus?

    init(context: ChatWinUIContext) throws(ChatWinUIFailure) {
        self.context = context
        column = try ChatWinUIColumn(spacing: 4)
        iconPlace = try ChatWinUIColumn()
        // The end of a file's name says what it is, and Windows cuts a text only at its end. So a long one has more lines.
        name = try ChatWinUIStyle.caption("", brush: ChatWinUIStyle.primary)
        _ = actionUIWinUIElementSetFont(name.pointer, nil, 14, 600)
        _ = actionUIWinUITextBlockSetMaxLines(name.pointer, 4)
        _ = actionUIWinUITextBlockSetTrimmed(name.pointer, true)
        detail = try ChatWinUIStyle.caption("")
        let texts = try ChatWinUIColumn()
        texts.append(name)
        texts.append(detail)
        column.append(try ChatWinUILine.make([iconPlace.object], texts.object, spacing: 8))
    }

    func show(_ file: ChatFile) {
        let isVoice = file.kind == .voice
        if isVoice != self.isVoice {
            self.isVoice = isVoice
            if let icon {
                iconPlace.remove(icon)
            }
            icon = ChatWinUIStyle.symbol(isVoice ? "mic" : "doc", size: 20, brush: ChatWinUIStyle.secondary)
            if let icon {
                iconPlace.append(icon)
            }
        }
        // A voice message is a recording. The name of its file says nothing.
        let title = isVoice ? "Voice message" : ChatWinUIStyle.line(file.name)
        if title != shownName {
            shownName = title
            _ = actionUIWinUITextBlockSetText(name.pointer, title)
            _ = actionUIWinUIElementSetToolTip(name.pointer, isVoice ? nil : title)
        }
        let showsName = !isVoice && ChatVisibleText.visible(file.name) == file.name
        if showsName != self.showsName {
            self.showsName = showsName
            foundLabel.mark(showsName ? found : nil)
        }
        shownDetail = ChatDualText.fileDetail(file)
        _ = actionUIWinUITextBlockSetText(detail.pointer, shownDetail)
        _ = actionUIWinUIElementSetCollapsed(detail.pointer, shownDetail.isEmpty)
        // The buttons stay while the numbers change.
        if file.transferStatus != shownStatus {
            shownStatus = file.transferStatus
            do throws(ChatWinUIFailure) {
                try showTransfer(file.transferStatus)
            } catch {
                context.log("Chat: \(error)", .error)
            }
        }
        if let progress {
            _ = actionUIWinUIProgressSet(progress.pointer, true, ChatDualText.transferred(file), 1)
        }
    }

    private func showTransfer(_ status: FileTransferStatus) throws(ChatWinUIFailure) {
        if let transfer {
            if actionUIWinUIElementContainsFocus(transfer.pointer) {
                parkFocus()
            }
            column.remove(transfer)
        }
        (transfer, progress, cancel, retry) = (nil, nil, nil, nil)
        switch status {
        case .transferring:
            let bar = try made(actionUIWinUIProgressCreate(ActionUIWinUIProgressBar), "a progress bar")
            _ = actionUIWinUIElementSetAccessibleName(bar.pointer, "Transferred")
            let button = try made(actionUIWinUIButtonCreate(), "a button")
            _ = actionUIWinUIButtonSetStyle(button.pointer, ActionUIWinUIButtonStylePlain)
            if let symbol = ChatWinUIStyle.symbol("xmark", size: 12, brush: ChatWinUIStyle.secondary) {
                _ = actionUIWinUIButtonSetContent(button.pointer, symbol.pointer)
                _ = actionUIWinUIElementSetToolTip(button.pointer, "Cancel")
            } else {
                _ = actionUIWinUIButtonSetTitle(button.pointer, "Cancel")
            }
            _ = actionUIWinUIElementSetFocusOnClick(button.pointer, false)
            _ = actionUIWinUIElementSetAccessibleName(button.pointer, "Cancel")
            button.on(actionUIWinUIButtonOnClick) { [weak self] in self?.onCancel() }
            let line = try ChatWinUILine.make([], bar, trail: button, spacing: 8)
            column.append(line)
            (transfer, progress, cancel) = (line, bar, button)
        case .failed:
            let button = try ChatWinUIRetry.button(ChatDualText.transferFailed(action: "click")) { [weak self] in self?.onRetry() }
            column.append(button, .start)
            (transfer, retry) = (button, button)
        case .pending, .completed, .cancelled:
            break
        }
    }
}

#endif
