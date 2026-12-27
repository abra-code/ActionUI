// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUILayouts.swift
/*
 The layouts the chat is made of. A layout is kept by its panel (WinUISupport's makePanel), so
 it must not hold the panel itself.
*/

#if os(Windows)

import CWinUI
import WinUISupport

/// Parts one under the other. One without a height, such as a collapsed one, takes no space between them either.
@MainActor
final class ChatWinUIColumn {
    enum Place {
        /// As wide as the column.
        case fill
        /// As wide as it wants to be, at the start or in the middle.
        case start, center
        /// As wide as it wants to be, this far from the start or from the end.
        case indented(Double)
        case end(inset: Double)

        var inset: Double {
            switch self {
            case .indented(let inset), .end(let inset): inset
            case .fill, .start, .center: 0
            }
        }
    }

    let object: ShimObject
    private let layout = Layout()

    /// `top` and `bottom` are the padding over the first child and under the last one, where it is another one.
    init(spacing: Double = 0, padding: Double = 0, top: Double? = nil, bottom: Double? = nil,
         minWidth: Double = 0) throws(ChatWinUIFailure) {
        layout.top = top ?? padding
        layout.bottom = bottom ?? padding
        layout.minWidth = minWidth
        layout.spacing = spacing
        layout.padding = padding
        guard let panel = makePanel(layout) else {
            throw ChatWinUIFailure(description: "making a column failed: \(lastShimError())")
        }
        object = panel
    }

    var count: Int { layout.items.count }

    /// The padding over the first child.
    var top: Double {
        get { layout.top }
        set {
            if newValue != layout.top {
                layout.top = newValue
                _ = actionUIWinUIElementInvalidateMeasure(object.pointer)
            }
        }
    }

    var spacing: Double {
        get { layout.spacing }
        set {
            if newValue != layout.spacing {
                layout.spacing = newValue
                _ = actionUIWinUIElementInvalidateMeasure(object.pointer)
            }
        }
    }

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
        var top = 0.0
        var bottom = 0.0
        var minWidth = 0.0
        var frames: [ActionUIWinUIRect] = []
        private var sizes: [ActionUIWinUISize] = []

        func measure(_ available: ActionUIWinUISize) -> ActionUIWinUISize {
            let inner = available.width - 2 * padding
            sizes = items.map {
                actionUIWinUIElementMeasure($0.object.pointer, ActionUIWinUISize(width: max(inner - $0.place.inset, 0), height: .infinity))
            }
            let width = zip(items, sizes).map { $0.place.inset + $1.width }.max() ?? 0
            let heights = sizes.map(\.height).filter { $0 > 0 }
            let height = heights.reduce(0, +) + spacing * Double(max(heights.count - 1, 0))
            return ActionUIWinUISize(width: max(width + 2 * padding, minWidth), height: height + top + bottom)
        }

        func arrange(_ size: ActionUIWinUISize) {
            guard sizes.count == items.count else { return }
            let inner = max(size.width - 2 * padding, 0)
            var y = top
            var placed: [ActionUIWinUIRect] = []
            placed.reserveCapacity(items.count)
            for (item, wanted) in zip(items, sizes) {
                let width: Double
                if case .fill = item.place {
                    width = inner
                } else {
                    width = min(wanted.width, max(inner - item.place.inset, 0))
                }
                let x = switch item.place {
                case .fill, .start: 0.0
                case .center: ((inner - width) / 2).rounded(.down)
                case .indented(let inset): inset
                case .end(let inset): inner - inset - width
                }
                let frame = ActionUIWinUIRect(x: padding + x, y: y, width: width, height: wanted.height)
                _ = actionUIWinUIElementArrange(item.object.pointer, frame)
                placed.append(frame)
                y += wanted.height > 0 ? wanted.height + spacing : 0
            }
            frames = placed
        }
    }
}

/// Small parts, then a text, and at the other end one more part, if there is one, their middles in one line. The text gets the
/// room that is left.
@MainActor
final class ChatWinUILine: WinUIPanelLayout {
    private let lead: [ShimObject]
    private let text: ShimObject
    private let trail: ShimObject?
    private let spacing: Double
    private var sizes: [ActionUIWinUISize] = []
    private var parts: [ShimObject] { lead + [text] + (trail.map { [$0] } ?? []) }

    static func make(_ lead: [ShimObject], _ text: ShimObject, trail: ShimObject? = nil,
                     spacing: Double = 6) throws(ChatWinUIFailure) -> ShimObject {
        let line = ChatWinUILine(lead, text, trail, spacing: spacing)
        guard let panel = makePanel(line) else {
            throw ChatWinUIFailure(description: "making a line failed: \(lastShimError())")
        }
        for (index, part) in line.parts.enumerated() {
            _ = actionUIWinUIPanelInsertChild(panel.pointer, Int32(index), part.pointer)
        }
        return panel
    }

    private init(_ lead: [ShimObject], _ text: ShimObject, _ trail: ShimObject?, spacing: Double) {
        self.lead = lead
        self.text = text
        self.trail = trail
        self.spacing = spacing
    }

    func measure(_ available: ActionUIWinUISize) -> ActionUIWinUISize {
        let parts = parts
        // Not wider than the line: a text is cut there.
        let free = ActionUIWinUISize(width: available.width, height: .infinity)
        sizes = parts.map { $0 === text ? ActionUIWinUISize(width: 0, height: 0) : actionUIWinUIElementMeasure($0.pointer, free) }
        let used = sizes.reduce(0) { $0 + $1.width } + spacing * Double(parts.count - 1)
        let rest = ActionUIWinUISize(width: max(available.width - used, 0), height: .infinity)
        sizes[lead.count] = actionUIWinUIElementMeasure(text.pointer, rest)
        return ActionUIWinUISize(width: used + sizes[lead.count].width, height: sizes.map(\.height).max() ?? 0)
    }

    func arrange(_ size: ActionUIWinUISize) {
        let parts = parts
        guard sizes.count == parts.count else { return }
        let end = trail == nil ? size.width : size.width - sizes[parts.count - 1].width - spacing
        var x = 0.0
        for (part, wanted) in zip(parts, sizes) {
            let width = part === text ? max(end - x, 0) : wanted.width
            _ = actionUIWinUIElementArrange(part.pointer, ActionUIWinUIRect(x: x, y: ((size.height - wanted.height) / 2).rounded(.down),
                                                                            width: width, height: wanted.height))
            x += width + spacing
        }
    }
}

/// The transcript, and under it the composer as high as it wants to be.
@MainActor
final class ChatWinUIStack: WinUIPanelLayout {
    private let head: ShimObject
    private let main: ShimObject
    private let foot: ShimObject
    private var headHeight = 0.0
    private var footHeight = 0.0

    static func make(_ main: ShimObject, head: ShimObject, foot: ShimObject) throws(ChatWinUIFailure) -> ShimObject {
        guard let panel = makePanel(ChatWinUIStack(main, head, foot)) else {
            throw ChatWinUIFailure(description: "making the chat's place failed: \(lastShimError())")
        }
        for (index, part) in [head, main, foot].enumerated() {
            _ = actionUIWinUIPanelInsertChild(panel.pointer, Int32(index), part.pointer)
        }
        return panel
    }

    private init(_ main: ShimObject, _ head: ShimObject, _ foot: ShimObject) {
        self.head = head
        self.main = main
        self.foot = foot
    }

    func measure(_ available: ActionUIWinUISize) -> ActionUIWinUISize {
        let free = ActionUIWinUISize(width: available.width, height: .infinity)
        let (above, below) = (actionUIWinUIElementMeasure(head.pointer, free), actionUIWinUIElementMeasure(foot.pointer, free))
        (headHeight, footHeight) = (above.height, below.height)
        let rest = max(available.height - headHeight - footHeight, 0)
        let middle = actionUIWinUIElementMeasure(main.pointer, ActionUIWinUISize(width: available.width, height: rest))
        return ActionUIWinUISize(width: max(above.width, middle.width, below.width), height: headHeight + middle.height + footHeight)
    }

    func arrange(_ size: ActionUIWinUISize) {
        let end = max(size.height - footHeight, headHeight)
        _ = actionUIWinUIElementArrange(head.pointer, ActionUIWinUIRect(x: 0, y: 0, width: size.width, height: headHeight))
        _ = actionUIWinUIElementArrange(main.pointer, ActionUIWinUIRect(x: 0, y: headHeight, width: size.width, height: end - headHeight))
        _ = actionUIWinUIElementArrange(foot.pointer, ActionUIWinUIRect(x: 0, y: end, width: size.width, height: footHeight))
    }
}

/// The field of the composer between its buttons, which stay at its last line. The field gets the room that is left.
@MainActor
final class ChatWinUIEntry: WinUIPanelLayout {
    private let parts: [ShimObject]
    private let field: ShimObject
    private var sizes: [ActionUIWinUISize] = []
    private static let spacing = 8.0

    static func make(lead: ShimObject, field: ShimObject, trail: [ShimObject]) throws(ChatWinUIFailure) -> ShimObject {
        let parts = [lead, field] + trail
        guard let panel = makePanel(ChatWinUIEntry(parts, field: field)) else {
            throw ChatWinUIFailure(description: "making the composer's line failed: \(lastShimError())")
        }
        for (index, part) in parts.enumerated() {
            _ = actionUIWinUIPanelInsertChild(panel.pointer, Int32(index), part.pointer)
        }
        return panel
    }

    private init(_ parts: [ShimObject], field: ShimObject) {
        self.parts = parts
        self.field = field
    }

    func measure(_ available: ActionUIWinUISize) -> ActionUIWinUISize {
        var used = 0.0
        sizes = parts.map { part in
            guard part !== field else {
                return ActionUIWinUISize(width: 0, height: 0)
            }
            // A collapsed button has no size and takes no space.
            let size = actionUIWinUIElementMeasure(part.pointer, ActionUIWinUISize(width: .infinity, height: .infinity))
            used += size.width > 0 ? size.width + Self.spacing : 0
            return size
        }
        guard let index = parts.firstIndex(where: { $0 === field }) else {
            return ActionUIWinUISize(width: used, height: 0)
        }
        let rest = ActionUIWinUISize(width: max(available.width - used, 0), height: .infinity)
        sizes[index] = actionUIWinUIElementMeasure(field.pointer, rest)
        return ActionUIWinUISize(width: used + sizes[index].width, height: sizes.map(\.height).max() ?? 0)
    }

    func arrange(_ size: ActionUIWinUISize) {
        guard sizes.count == parts.count else { return }
        let used = zip(parts, sizes).reduce(0) { $0 + ($1.0 !== field && $1.1.width > 0 ? $1.1.width + Self.spacing : 0) }
        var x = 0.0
        for (part, wanted) in zip(parts, sizes) {
            let width = part === field ? max(size.width - used, 0) : wanted.width
            _ = actionUIWinUIElementArrange(part.pointer, ActionUIWinUIRect(x: x, y: max(size.height - wanted.height, 0), width: width,
                                                                            height: wanted.height))
            x += width > 0 ? width + Self.spacing : 0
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
