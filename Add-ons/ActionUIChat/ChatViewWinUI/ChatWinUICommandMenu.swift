// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUICommandMenu.swift
/*
 The slash commands of an agent that the user's draft may become, over the composer: "/" lists them, and each further letter
 leaves fewer. A chosen command goes into the field, and is sent as an ordinary message.
*/

#if os(Windows)

import CWinUI
import WinUISupport
@_spi(ChatViewHost) import ChatView

@MainActor
final class ChatWinUICommandMenu {
    let object: ShimObject
    private(set) var rows: [ShimObject] = []
    let moreLabel: ShimObject
    /// As high as its rows, up to a limit: in a chat that is not high they scroll.
    let list: ChatWinUIBoundedHeight

    var onChoose: @MainActor (SlashCommand) -> Void = { _ in }
    /// Takes the keyboard from a row that goes.
    var parkFocus: @MainActor () -> Void = {}

    private var matches: [SlashCommand] = []
    private let column: ChatWinUIColumn
    /// Has the label where the texts of the rows begin.
    private let more: ChatWinUIColumn
    private let context: ChatWinUIContext

    init(context: ChatWinUIContext) throws(ChatWinUIFailure) {
        self.context = context
        column = try ChatWinUIColumn(padding: 4)
        moreLabel = try ChatWinUIStyle.caption("")
        more = try ChatWinUIColumn(padding: 8, top: 0)
        more.append(moreLabel)
        column.append(more.object)
        list = try ChatWinUIBoundedHeight(column.object, name: "Commands")
        object = try made(actionUIWinUIRoundedBoxCreate(list.object.pointer), "the commands")
        _ = actionUIWinUIRoundedBoxSetCornerRadius(object.pointer, 0)
        ChatWinUIStyle.paint(object, tint: "secondary", opacity: 0.05)
        _ = actionUIWinUIElementSetAccessibleName(object.pointer, "Commands")
        _ = actionUIWinUIElementSetCollapsed(object.pointer, true)
    }

    func show(_ new: [SlashCommand]) {
        guard new != matches else {
            return
        }
        matches = new
        if actionUIWinUIElementContainsFocus(object.pointer) {
            parkFocus()
        }
        for row in rows {
            column.remove(row)
        }
        rows = []
        do throws(ChatWinUIFailure) {
            for command in new.prefix(SlashCommandMenu.visibleLimit) {
                let row = try makeRow(command)
                column.insert(row, at: rows.count)
                rows.append(row)
            }
        } catch {
            context.log("Chat: \(error)", .error)
        }
        let text = SlashCommandMenu.more(new.count)
        _ = actionUIWinUITextBlockSetText(moreLabel.pointer, text ?? "")
        _ = actionUIWinUIElementSetCollapsed(more.object.pointer, text == nil)
        _ = actionUIWinUIElementSetCollapsed(object.pointer, new.isEmpty)
    }

    private func makeRow(_ command: SlashCommand) throws(ChatWinUIFailure) -> ShimObject {
        let name = try ChatWinUIStyle.oneLine("/" + command.name, brush: ChatWinUIStyle.primary)
        _ = actionUIWinUIElementSetFont(name.pointer, nil, 14, 500)
        let about = try ChatWinUIStyle.oneLine(command.description)
        let line = try ChatWinUILine.make([name], about, spacing: 8)
        let button = try made(actionUIWinUIButtonCreate(), "a button")
        _ = actionUIWinUIButtonSetStyle(button.pointer, ActionUIWinUIButtonStylePlain)
        _ = actionUIWinUIButtonSetContent(button.pointer, line.pointer)
        _ = actionUIWinUIButtonSetContentFills(button.pointer, true)
        _ = actionUIWinUIElementSetAlignment(button.pointer, ActionUIWinUIAlignStretch, ActionUIWinUIAlignStretch)
        _ = actionUIWinUIControlSetBox(button.pointer, 28, 8, 4, 8, 4)
        _ = actionUIWinUIElementSetAccessibleName(button.pointer, ChatWinUIStyle.line("/\(command.name), \(command.description)"))
        // A click leaves the keyboard in the field.
        _ = actionUIWinUIElementSetFocusOnClick(button.pointer, false)
        button.on(actionUIWinUIButtonOnClick) { [weak self] in self?.onChoose(command) }
        return button
    }
}

#endif
