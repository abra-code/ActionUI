// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUIPlanPanel.swift
/*
 The plan of an agent, over the transcript: what it is going to do, how far each step is, and in the caption how many are
 done. The agent sends the whole plan each time. A long plan scrolls: it would leave no room for the conversation.
*/

#if os(Windows)

import CWinUI
import WinUISupport
@_spi(ChatViewHost) import ChatView

@MainActor
final class ChatWinUIPlanPanel {
    let object: ShimObject
    let disclosure: ChatWinUIDisclosure
    /// While it is unfolded.
    private(set) var list: ChatWinUIBoundedHeight?
    /// The height the steps may take.
    var limit: Double {
        didSet { list?.limit = limit }
    }

    private let caption: ShimObject
    private let context: ChatWinUIContext
    private var entries: [PlanEntry] = []
    private(set) var rows: [(entry: PlanEntry, object: ShimObject)] = []
    /// Has the rows, while it is unfolded.
    private var column: ChatWinUIColumn?

    init(isOpen: Bool, limit: Double, context: ChatWinUIContext) throws(ChatWinUIFailure) {
        self.limit = limit
        self.context = context
        caption = try ChatWinUIStyle.caption("")
        let icon = ChatWinUIStyle.symbol("list.bullet", size: 14, brush: ChatWinUIStyle.secondary)
        disclosure = try ChatWinUIDisclosure(try ChatWinUILine.make(icon.map { [$0] } ?? [], caption))
        let inner = try ChatWinUIColumn(padding: ChatWinUIStyle.padding)
        inner.append(disclosure.object)
        object = try made(actionUIWinUIRoundedBoxCreate(inner.object.pointer), "the plan")
        _ = actionUIWinUIRoundedBoxSetCornerRadius(object.pointer, 0)
        ChatWinUIStyle.paint(object, tint: "secondary", opacity: 0.05)
        disclosure.makeBody = { [weak self] () throws(ChatWinUIFailure) in try self?.makeList() }
        disclosure.onFold = { [weak self] in
            self?.list = nil
            self?.column = nil
            self?.rows = []
        }
        disclosure.onFailure = { context.log("Chat: \($0)", .error) }
        disclosure.isOpen = isOpen
    }

    func show(_ new: [PlanEntry]) {
        guard new != entries else {
            return
        }
        entries = new
        let text = ChatStatusText.plan(new)
        _ = actionUIWinUITextBlockSetText(caption.pointer, text)
        disclosure.title = text
        showRows()
    }

    private func makeList() throws(ChatWinUIFailure) -> ShimObject {
        let column = try ChatWinUIColumn(spacing: 4)
        let list = try ChatWinUIBoundedHeight(column.object, name: "Plan")
        list.limit = limit
        (self.column, self.list, rows) = (column, list, [])
        showRows()
        return list.object
    }

    /// A step that is as it was keeps its row: its ring would begin its turn again.
    private func showRows() {
        guard let column else {
            return
        }
        do throws(ChatWinUIFailure) {
            for (index, entry) in entries.enumerated() {
                if index < rows.count {
                    guard rows[index].entry != entry else {
                        continue
                    }
                    let row = try Self.row(entry)
                    column.remove(rows[index].object)
                    column.insert(row, at: index)
                    rows[index] = (entry, row)
                } else {
                    let row = try Self.row(entry)
                    column.append(row)
                    rows.append((entry, row))
                }
            }
        } catch {
            context.log("Chat: \(error)", .error)
        }
        for row in rows.dropFirst(entries.count) {
            column.remove(row.object)
        }
        rows.removeLast(max(rows.count - entries.count, 0))
    }

    private static func row(_ entry: PlanEntry) throws(ChatWinUIFailure) -> ShimObject {
        let isDone = entry.status == .completed
        let content = ChatVisibleText.visible(entry.content)
        let text = try ChatWinUIStyle.caption(content, brush: isDone ? ChatWinUIStyle.secondary : ChatWinUIStyle.primary)
        let status: ToolCallModel.Status = switch entry.status {
        case .pending: .pending
        case .inProgress: .inProgress
        case .completed: .completed
        }
        if isDone {
            _ = actionUIWinUITextBlockSetStrikethrough(text.pointer, true)
        }
        // A screen reader has no other word of the state.
        _ = actionUIWinUIElementSetAccessibleName(text.pointer, "\(content), \(ChatWinUIToolCard.text(status))")
        let sign = status == .pending ? ChatWinUIStyle.symbol("circle", size: 14, brush: ChatWinUIStyle.secondary)
            : ChatWinUIToolCard.sign(status)
        // The signs are not of one width, and the texts begin at one place.
        let place = try ChatWinUIColumn(minWidth: 16)
        if let sign {
            place.append(sign, .center)
        }
        return try ChatWinUILine.make([place.object], text)
    }
}

#endif
