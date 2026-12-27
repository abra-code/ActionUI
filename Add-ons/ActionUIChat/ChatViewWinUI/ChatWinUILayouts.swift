// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUILayouts.swift
/*
 The two layouts the chat is made of: a column, and a line. A layout is kept by its panel (WinUISupport's makePanel), so
 it must not hold the panel itself.
*/

#if os(Windows)

import CWinUI
import WinUISupport

/// Parts one under the other.
@MainActor
final class ChatWinUIColumn {
    enum Place {
        /// As wide as the column.
        case fill
        /// As wide as it wants to be, at the start or in the middle.
        case start, center
    }

    let object: ShimObject
    private let layout = Layout()

    init(spacing: Double = 0, padding: Double = 0) throws(ChatWinUIFailure) {
        layout.spacing = spacing
        layout.padding = padding
        guard let panel = makePanel(layout) else {
            throw ChatWinUIFailure(description: "making a column failed: \(lastShimError())")
        }
        object = panel
    }

    var count: Int { layout.items.count }

    func append(_ child: ShimObject, _ place: Place = .fill) {
        insert(child, at: count, place)
    }

    func insert(_ child: ShimObject, at index: Int, _ place: Place = .fill) {
        guard actionUIWinUIPanelInsertChild(object.pointer, Int32(index), child.pointer) else {
            return
        }
        layout.items.insert(.init(object: child, place: place), at: index)
        layout.frames = []
    }

    func remove(_ child: ShimObject) {
        guard let index = layout.items.firstIndex(where: { $0.object === child }),
              actionUIWinUIPanelRemoveChild(object.pointer, Int32(index)) else {
            return
        }
        layout.items.remove(at: index)
        layout.frames = []
    }

    /// Where a child has been placed, in the column's coordinates. None before the layout that places it.
    func frame(of child: ShimObject) -> ActionUIWinUIRect? {
        guard layout.frames.count == count, let index = layout.items.firstIndex(where: { $0.object === child }) else {
            return nil
        }
        return layout.frames[index]
    }

    func child(at index: Int) -> ShimObject? {
        index < count ? layout.items[index].object : nil
    }

    private final class Layout: WinUIPanelLayout {
        struct Item {
            let object: ShimObject
            let place: Place
        }

        var items: [Item] = []
        var spacing = 0.0
        var padding = 0.0
        var frames: [ActionUIWinUIRect] = []
        private var sizes: [ActionUIWinUISize] = []

        func measure(_ available: ActionUIWinUISize) -> ActionUIWinUISize {
            let offered = ActionUIWinUISize(width: max(available.width - 2 * padding, 0), height: .infinity)
            sizes = items.map { actionUIWinUIElementMeasure($0.object.pointer, offered) }
            let width = sizes.map(\.width).max() ?? 0
            let height = sizes.reduce(0) { $0 + $1.height } + spacing * Double(max(items.count - 1, 0))
            return ActionUIWinUISize(width: width + 2 * padding, height: height + 2 * padding)
        }

        func arrange(_ size: ActionUIWinUISize) {
            guard sizes.count == items.count else { return }
            let inner = max(size.width - 2 * padding, 0)
            var y = padding
            var placed: [ActionUIWinUIRect] = []
            placed.reserveCapacity(items.count)
            for (item, wanted) in zip(items, sizes) {
                let width = item.place == .fill ? inner : min(wanted.width, inner)
                let x = item.place == .center ? ((inner - width) / 2).rounded(.down) : 0
                let frame = ActionUIWinUIRect(x: padding + x, y: y, width: width, height: wanted.height)
                _ = actionUIWinUIElementArrange(item.object.pointer, frame)
                placed.append(frame)
                y += wanted.height + spacing
            }
            frames = placed
        }
    }
}

/// Small parts and then a text side by side, their middles in one line. The text gets the room that is left.
@MainActor
final class ChatWinUILine: WinUIPanelLayout {
    private let lead: [ShimObject]
    private let text: ShimObject
    private let spacing: Double
    private var sizes: [ActionUIWinUISize] = []

    static func make(_ lead: [ShimObject], _ text: ShimObject, spacing: Double = 6) throws(ChatWinUIFailure) -> ShimObject {
        guard let panel = makePanel(ChatWinUILine(lead, text, spacing: spacing)) else {
            throw ChatWinUIFailure(description: "making a line failed: \(lastShimError())")
        }
        for (index, part) in (lead + [text]).enumerated() {
            _ = actionUIWinUIPanelInsertChild(panel.pointer, Int32(index), part.pointer)
        }
        return panel
    }

    private init(_ lead: [ShimObject], _ text: ShimObject, spacing: Double) {
        self.lead = lead
        self.text = text
        self.spacing = spacing
    }

    func measure(_ available: ActionUIWinUISize) -> ActionUIWinUISize {
        var used = 0.0
        sizes = lead.map { part in
            let size = actionUIWinUIElementMeasure(part.pointer, ActionUIWinUISize(width: .infinity, height: .infinity))
            used += size.width + spacing
            return size
        }
        let rest = actionUIWinUIElementMeasure(text.pointer, ActionUIWinUISize(width: max(available.width - used, 0), height: .infinity))
        sizes.append(rest)
        return ActionUIWinUISize(width: used + rest.width, height: sizes.map(\.height).max() ?? 0)
    }

    func arrange(_ size: ActionUIWinUISize) {
        guard sizes.count == lead.count + 1 else { return }
        var x = 0.0
        for (part, wanted) in zip(lead + [text], sizes) {
            let width = part === text ? max(size.width - x, 0) : wanted.width
            _ = actionUIWinUIElementArrange(part.pointer, ActionUIWinUIRect(x: x, y: ((size.height - wanted.height) / 2).rounded(.down),
                                                                            width: width, height: wanted.height))
            x += wanted.width + spacing
        }
    }
}

/// The transcript, and over its end a button.
@MainActor
final class ChatWinUIOverlay: WinUIPanelLayout {
    private let content: ShimObject
    private let button: ShimObject
    private var buttonSize = ActionUIWinUISize(width: 0, height: 0)
    /// Clear of the scroll bar.
    private static let margin = (right: 18.0, bottom: 12.0)

    static func make(_ content: ShimObject, button: ShimObject) throws(ChatWinUIFailure) -> ShimObject {
        guard let panel = makePanel(ChatWinUIOverlay(content, button)) else {
            throw ChatWinUIFailure(description: "making the transcript's place failed: \(lastShimError())")
        }
        _ = actionUIWinUIPanelInsertChild(panel.pointer, 0, content.pointer)
        _ = actionUIWinUIPanelInsertChild(panel.pointer, 1, button.pointer)
        return panel
    }

    private init(_ content: ShimObject, _ button: ShimObject) {
        self.content = content
        self.button = button
    }

    func measure(_ available: ActionUIWinUISize) -> ActionUIWinUISize {
        let size = actionUIWinUIElementMeasure(content.pointer, available)
        buttonSize = actionUIWinUIElementMeasure(button.pointer, available)
        // The space it is offered, as the SwiftUI view takes it.
        return ActionUIWinUISize(width: available.width.isFinite ? available.width : size.width,
                                 height: available.height.isFinite ? available.height : size.height)
    }

    func arrange(_ size: ActionUIWinUISize) {
        _ = actionUIWinUIElementArrange(content.pointer, ActionUIWinUIRect(x: 0, y: 0, width: size.width, height: size.height))
        _ = actionUIWinUIElementArrange(button.pointer, ActionUIWinUIRect(x: max(size.width - buttonSize.width - Self.margin.right, 0),
                                                                          y: max(size.height - buttonSize.height - Self.margin.bottom, 0),
                                                                          width: buttonSize.width, height: buttonSize.height))
    }
}

#endif
