// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUIFound.swift
/*
 Marks what a search has found in the texts of the rows, in the colors of RichText's own find, and says where a match is.
 The places are in UTF-16 units of the text as it is drawn, as ChatSearch gives them.
*/

#if os(Windows)

import CWinUI
import RichTextWinUI
import WinUISupport
@_spi(ChatViewHost) import ChatView

/// The places in one text, and which of them the reader is on.
struct ChatWinUIFound: Equatable {
    var ranges: [Range<Int>]
    var current: Int?

    var currentRange: Range<Int>? {
        current.flatMap { ranges.indices.contains($0) ? ranges[$0] : nil }
    }
}

extension ChatFindState {
    /// What is found in an item, by the text it is in.
    func found(in itemID: String) -> [ChatSearchField: ChatWinUIFound] {
        guard let indices = hitIndicesByItem[itemID] else {
            return [:]
        }
        var found: [ChatSearchField: ChatWinUIFound] = [:]
        for field in Set(indices.map { hits[$0].field }) {
            found[field] = ranges(for: itemID, field: field).map { ChatWinUIFound(ranges: $0.ranges, current: $0.current) }
        }
        return found
    }
}

/// The part of an object that a reader is to see.
struct ChatWinUIFoundPlace {
    let object: OpaquePointer
    let top: Double
    let height: Double
}

extension RichTextWinUIView {
    func mark(_ found: ChatWinUIFound?) {
        highlight(found?.ranges ?? [], current: found?.current)
    }

    /// Where the match is that the reader is on. The top of the text before the layout, and when the match is not drawn: past the
    /// end of a long text that was cut, or between two paragraphs.
    var foundPlace: ChatWinUIFoundPlace {
        let bounds = currentHighlightBounds
        return ChatWinUIFoundPlace(object: accessibleObject, top: bounds?.y ?? 0, height: bounds?.height ?? 0)
    }
}

/// A plain text that can have marks.
@MainActor
struct ChatWinUIFoundLabel {
    let label: ShimObject
    /// UTF-16 units before the text that is searched.
    var offset = 0

    func mark(_ found: ChatWinUIFound?) {
        let ranges = found?.ranges ?? []
        _ = actionUIWinUITextBlockSetHighlights(label.pointer, ranges.map { Int32(clamping: $0.lowerBound + offset) },
                                                ranges.map { Int32(clamping: $0.count) }, Int32(clamping: ranges.count),
                                                Int32(clamping: found?.current ?? -1), RichTextWinUIView.foundColor,
                                                RichTextWinUIView.currentFoundColor)
    }

    /// The top of the text before the layout, and when the place is not drawn.
    func place(of range: Range<Int>) -> ChatWinUIFoundPlace {
        var bounds = ActionUIWinUIRect(x: 0, y: 0, width: 0, height: 0)
        guard actionUIWinUITextBlockPositionBounds(label.pointer, Int32(clamping: range.lowerBound + offset), &bounds) else {
            return ChatWinUIFoundPlace(object: label.pointer, top: 0, height: 0)
        }
        return ChatWinUIFoundPlace(object: label.pointer, top: bounds.y, height: bounds.height)
    }
}

#endif
