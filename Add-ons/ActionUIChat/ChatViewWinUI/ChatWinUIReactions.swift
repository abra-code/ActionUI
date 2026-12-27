// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUIReactions.swift
/*
 What stands on and in a bubble for others' answers to it: the reactions at its upper corner, and the quote of the message
 that it replies to.
*/

#if os(Windows)

import CWinUI
import WinUISupport
@_spi(ChatViewHost) import ChatView

/// A chip for each emoji, with how many have sent it. A click adds the user's own or takes it back.
@MainActor
final class ChatWinUIReactions {
    struct Chip {
        let emoji: String
        let button: ShimObject
        let count: ShimObject
        fileprivate let paint: ShimObject
        fileprivate let content: ChatWinUIFlow
        fileprivate let label: ShimObject
        fileprivate(set) var isMine: Bool?
    }

    var object: ShimObject { flow.object }
    private(set) var chips: [Chip] = []

    var onToggle: @MainActor (String) -> Void = { _ in }
    /// Takes the keyboard from a chip that goes.
    var parkFocus: @MainActor () -> Void = {}

    private let flow: ChatWinUIFlow

    init() throws(ChatWinUIFailure) {
        flow = try ChatWinUIFlow(spacing: 4)
        _ = actionUIWinUIElementSetAccessibleName(flow.object.pointer, "Reactions")
    }

    /// A chip that stays keeps its button, and the keyboard with it.
    func show(_ reactions: [Reaction]) throws(ChatWinUIFailure) {
        var left = chips
        var new: [Chip] = []
        var failure: ChatWinUIFailure?
        for reaction in reactions where !new.contains(where: { $0.emoji == reaction.emoji }) {
            var chip: Chip
            if let known = left.firstIndex(where: { $0.emoji == reaction.emoji }) {
                chip = left.remove(at: known)
            } else {
                // The others still show, and `chips` says what they look like.
                do throws(ChatWinUIFailure) {
                    chip = try self.chip(reaction.emoji)
                } catch {
                    failure = error
                    continue
                }
            }
            _ = actionUIWinUITextBlockSetText(chip.count.pointer, "\(reaction.count)")
            // One needs no number.
            chip.content.show(reaction.count > 1 ? [chip.label, chip.count] : [chip.label])
            if chip.isMine != reaction.mine {
                chip.isMine = reaction.mine
                ChatWinUIStyle.paint(chip.paint, tint: reaction.mine ? "accent" : "primary", opacity: reaction.mine ? 0.35 : 0.12)
            }
            _ = actionUIWinUIElementSetAccessibleName(chip.button.pointer, "\(ChatVisibleText.visible(reaction.emoji)) \(reaction.count)"
                                                      + (reaction.mine ? ", also yours" : ""))
            new.append(chip)
        }
        if left.contains(where: { actionUIWinUIElementContainsFocus($0.button.pointer) }) {
            parkFocus()
        }
        chips = new
        flow.show(new.map(\.button))
        if let failure {
            throw failure
        }
    }

    private func chip(_ emoji: String) throws(ChatWinUIFailure) -> Chip {
        let label = try ChatWinUIStyle.caption(ChatVisibleText.visible(emoji), brush: ChatWinUIStyle.primary)
        let count = try ChatWinUIStyle.caption("", brush: ChatWinUIStyle.primary)
        let content = try ChatWinUIFlow(spacing: 3)
        let inner = try ChatWinUIColumn(padding: 7, top: 2, bottom: 3)
        inner.append(content.object, .center)
        let paint = try made(actionUIWinUIRoundedBoxCreate(inner.object.pointer), "a reaction's box")
        // It lies over a bubble and over the window, so nothing may shine through.
        let ground = try made(actionUIWinUIRoundedBoxCreate(paint.pointer), "a reaction's box")
        _ = actionUIWinUIRoundedBoxSetCornerRadius(ground.pointer, 10)
        _ = actionUIWinUIElementSetBrush(ground.pointer, ActionUIWinUIBrushBackground, nil, "SolidBackgroundFillColorBaseBrush")
        let button = try made(actionUIWinUIButtonCreate(), "a button")
        _ = actionUIWinUIButtonSetStyle(button.pointer, ActionUIWinUIButtonStylePlain)
        _ = actionUIWinUIButtonSetContent(button.pointer, ground.pointer)
        _ = actionUIWinUIElementSetFocusOnClick(button.pointer, false)
        button.on(actionUIWinUIButtonOnClick) { [weak self] in self?.onToggle(emoji) }
        return Chip(emoji: emoji, button: button, count: count, paint: paint, content: content, label: label)
    }
}

/// The message that one replies to, in short, beside a line. A click goes to it.
@MainActor
final class ChatWinUIQuote {
    let object: ShimObject
    let reply: ReplyRef

    init(_ reply: ReplyRef, _ onOpen: @escaping @MainActor (String) -> Void) throws(ChatWinUIFailure) {
        self.reply = reply
        let texts = try ChatWinUIColumn(spacing: 1)
        var name = ""
        if let sender = reply.senderName, !sender.isEmpty {
            name = ChatWinUIStyle.line(sender)
            let label = try ChatWinUIStyle.oneLine(sender)
            _ = actionUIWinUIElementSetFont(label.pointer, nil, ChatWinUIStyle.captionSize, 600)
            texts.append(label)
        }
        let excerpt = try ChatWinUIStyle.caption(reply.excerpt)
        _ = actionUIWinUITextBlockSetMaxLines(excerpt.pointer, 2)
        _ = actionUIWinUITextBlockSetTrimmed(excerpt.pointer, true)
        texts.append(excerpt)
        let bar = try made(actionUIWinUIShapeCreate(ActionUIWinUIShapeRectangle), "a quote's line")
        _ = actionUIWinUIElementSetBrush(bar.pointer, ActionUIWinUIBrushFill, nil, "AccentFillColorDefaultBrush@0.6")
        guard let content = makePanel(Layout(bar, texts.object)) else {
            throw ChatWinUIFailure(description: "making a quote's place failed: \(lastShimError())")
        }
        _ = actionUIWinUIPanelInsertChild(content.pointer, 0, bar.pointer)
        _ = actionUIWinUIPanelInsertChild(content.pointer, 1, texts.object.pointer)
        object = try made(actionUIWinUIButtonCreate(), "a button")
        _ = actionUIWinUIButtonSetStyle(object.pointer, ActionUIWinUIButtonStylePlain)
        _ = actionUIWinUIButtonSetContent(object.pointer, content.pointer)
        _ = actionUIWinUIElementSetFocusOnClick(object.pointer, false)
        _ = actionUIWinUIElementSetAccessibleName(object.pointer, (name.isEmpty ? "" : name + ": ") + ChatWinUIStyle.line(reply.excerpt))
        _ = actionUIWinUIElementSetAccessibilityHint(object.pointer, "Go to this message")
        object.on(actionUIWinUIButtonOnClick) { onOpen(reply.itemID) }
    }

    /// The line at the start, as high as the texts.
    private final class Layout: WinUIPanelLayout {
        private let bar: ShimObject
        private let texts: ShimObject
        private static let (line, space) = (3.0, 7.0)

        init(_ bar: ShimObject, _ texts: ShimObject) {
            self.bar = bar
            self.texts = texts
        }

        func measure(_ available: ActionUIWinUISize) -> ActionUIWinUISize {
            let left = max(available.width - Self.line - Self.space, 0)
            let size = actionUIWinUIElementMeasure(texts.pointer, ActionUIWinUISize(width: left, height: .infinity))
            _ = actionUIWinUIElementMeasure(bar.pointer, ActionUIWinUISize(width: Self.line, height: size.height))
            return ActionUIWinUISize(width: size.width + Self.line + Self.space, height: size.height)
        }

        func arrange(_ size: ActionUIWinUISize) {
            _ = actionUIWinUIElementArrange(bar.pointer, ActionUIWinUIRect(x: 0, y: 0, width: Self.line, height: size.height))
            let start = Self.line + Self.space
            _ = actionUIWinUIElementArrange(texts.pointer, ActionUIWinUIRect(x: start, y: 0, width: max(size.width - start, 0), height: size.height))
        }
    }
}

#endif
