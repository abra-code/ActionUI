// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUIPlace.swift
/*
 What stands around the items of a chat between people ("alignment": "dual"): whose side it is on, the name, the picture of
 the sender and the time where they are shown, and the day over the first item of one.
*/

#if os(Windows)

import CWinUI
import FoundationEssentials
import WinUISupport
@_spi(ChatViewHost) import ChatView

/// An item, and in a chat between people what stands around it.
struct ChatWinUIRowEntry: Equatable {
    var item: ChatItem
    var place: ChatWinUIPlace?
}

/// What stands around an item. It changes with the items before and after it.
struct ChatWinUIPlace: Equatable {
    var isSelf = false
    var isFirstInRun = true
    var isLastInRun = true
    /// Over it, when a day begins with it.
    var day: String?
    var sender: String?
    /// The sender is shown over it.
    var showsSender = false
    var avatarURL: String?
    /// Under a message.
    var time: String?
    var reactions: [Reaction] = []

    /// The entries of a conversation. What agents do has no place in one between people.
    static func entries(_ items: [ChatItem], _ participants: [Participant], _ configuration: ChatConfiguration,
                        showsReactions: Bool = false) -> [ChatWinUIRowEntry] {
        let senders = ChatSenders(participants, configuration)
        return DualRowContext.rows(items, senders).compactMap { row in
            var time: String?
            switch row.item {
            case .thought, .toolCall:
                return nil
            case .message(let message) where row.info.isLastInRun:
                time = ChatDualText.time(row.timestamp, isEdited: message.editedAt != nil, showsTime: configuration.showTimestamps)
            default:
                break
            }
            return ChatWinUIRowEntry(item: row.item, place: ChatWinUIPlace(
                isSelf: row.isSelf, isFirstInRun: row.info.isFirstInRun, isLastInRun: row.info.isLastInRun,
                day: row.info.startsNewDay ? row.timestamp.map(ChatDateFormat.daySeparator) : nil, sender: row.senderName,
                showsSender: !row.isSelf && row.info.isFirstInRun && senders.showsNames && row.senderName?.isEmpty == false,
                avatarURL: row.avatarURL, time: time, reactions: showsReactions ? row.item.reactions : []))
        }
    }
}

/// The frame of a row: the day over it, and its distance from the row before.
@MainActor
final class ChatWinUIPlacedRow {
    var object: ShimObject { column.object }
    private(set) var day: ShimObject?
    private let column: ChatWinUIColumn
    private var dayBox: ShimObject?
    private let onFailure: @MainActor (ChatWinUIFailure) -> Void

    init(_ body: ShimObject, _ place: ChatWinUIColumn.Place,
         onFailure: @escaping @MainActor (ChatWinUIFailure) -> Void) throws(ChatWinUIFailure) {
        column = try ChatWinUIColumn(spacing: 8)
        self.onFailure = onFailure
        column.append(body, place)
    }

    func show(_ place: ChatWinUIPlace) {
        column.top = place.isFirstInRun ? 8 : 4
        guard let text = place.day else {
            if let dayBox {
                column.remove(dayBox)
                (day, self.dayBox) = (nil, nil)
            }
            return
        }
        if let day {
            _ = actionUIWinUITextBlockSetText(day.pointer, text)
            return
        }
        do throws(ChatWinUIFailure) {
            let label = try ChatWinUIStyle.caption(text)
            let inner = try ChatWinUIColumn(padding: 10, top: 3, bottom: 4)
            inner.append(label)
            let box = try made(actionUIWinUIRoundedBoxCreate(inner.object.pointer), "a day's box")
            _ = actionUIWinUIRoundedBoxSetCornerRadius(box.pointer, 10)
            ChatWinUIStyle.paint(box, tint: "primary", opacity: 0.06)
            column.insert(box, at: 0, .center)
            (day, dayBox) = (label, box)
        } catch {
            onFailure(error)
        }
    }
}

#endif
