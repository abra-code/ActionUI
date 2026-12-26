// Sources/Elements/GeometryReader+WinUI.swift
/*
 GeometryReader on WinUI, as on Apple and Linux (the Linux renderer's geometry-* layout parity
 fixtures, measured on macOS): greedy, it takes the room it is offered in both axes and shares a stack
 like a Color, SwiftUI's ideal 10 x 10 when offered unbounded room, whatever its content; it offers its
 content its whole size, which the content takes (all of it, up to its cap, where it expands; what it
 asks for elsewhere), and places the content at its alignment (top leading unless set; content larger
 than the reader starts at its top leading corner in that axis). Its size goes to states["size"] as
 [width, height] after each layout that changes it, as SwiftUI reports it on appear and on change, and
 to sizeChangeActionID (its first size, then each one that settles).
*/

import Dispatch
import CWinUI

/// The panel of a GeometryReader or an AdaptiveView: its content placed in the room it takes.
@MainActor final class GeometryLayout {
    let panel: LayoutPanel
    var alignment = (horizontal: StackSolver.Alignment.start, vertical: StackSolver.Alignment.start)
    /// Whether content larger than the panel keeps its alignment (an AdaptiveView's is centered); else it
    /// starts at the top leading corner in that axis.
    var alignsOverflow = false
    /// The size of the last layout.
    private(set) var size: (width: Int, height: Int)?
    /// Called in each layout with its size.
    var arranged: ((_ width: Int, _ height: Int) -> Void)?
    /// The place of the AdaptiveView's layout whose content is in the panel.
    var shownLayout: Int?
    private(set) var item: ZStackLayout.Item?
    /// The content's desired size when it was last measured, for arrange, and the size it was offered then.
    private var desired = ActionUIWinUISize(width: 0, height: 0)
    private var offered = ActionUIWinUISize(width: 0, height: 0)
    /// The room the panel was last measured in, and that room with the size it was then arranged in.
    private var available = ActionUIWinUISize(width: 0, height: 0)
    private var settled: (available: ActionUIWinUISize, size: ActionUIWinUISize)?

    init() throws(WinUIError) {
        panel = try LayoutPanel()
        panel.measure = { [unowned self] available in measure(available) }
        panel.arrange = { [unowned self] finalSize in arrange(finalSize) }
    }

    /// Shows `child`, or nothing.
    func setItem(_ child: RenderNode?) {
        let newItem: ZStackLayout.Item? = child.flatMap { child in
            guard !child.takesNoPlace, let view = child.outerView else { return nil }
            return ZStackLayout.Item(view: view, expansion: child.expansion, cap: child.caps)
        }
        let changed = newItem?.view !== item?.view
        let reshaped = newItem?.expansion != item?.expansion || newItem?.cap.horizontal != item?.cap.horizontal
            || newItem?.cap.vertical != item?.cap.vertical
        item = newItem
        if changed {
            do {
                while !panel.children.isEmpty {
                    try panel.remove(at: panel.children.count - 1)
                }
                if let newItem {
                    try panel.append(newItem.view)
                }
            } catch {
                ActionUIModel.shared.logger.log("GeometryLayout: \(error)", .error)
            }
        }
        if changed || reshaped {
            panel.invalidateLayout()
        }
    }

    /// The panel's size does not depend on its content. In a stack it is measured in unbounded room and
    /// arranged in its share: the content is then measured again for that (arrange), or a Text would stay
    /// wrapped to the ideal 10 points. WinUI answers a new desired size in arrange with another measure
    /// pass, so the same room gives the content the arranged size at once, and the layout settles.
    private func measure(_ available: ActionUIWinUISize) -> ActionUIWinUISize {
        let size = ActionUIWinUISize(width: available.width.isFinite ? available.width : FillLayout.idealLength,
                                     height: available.height.isFinite ? available.height : FillLayout.idealLength)
        self.available = available
        if let settled, Self.isEqual(settled.available, available) {
            measureContent(settled.size)
        } else {
            measureContent(size)
        }
        return size
    }

    private static func isEqual(_ one: ActionUIWinUISize, _ other: ActionUIWinUISize) -> Bool {
        one.width == other.width && one.height == other.height
    }

    /// The content is offered the reader's own size, never unbounded room, as SwiftUI's frame of the
    /// proxy's size does (what it asks beyond it overflows at arrange).
    private func measureContent(_ size: ActionUIWinUISize) {
        offered = size
        desired = item?.view.measureRequested(size) ?? ActionUIWinUISize(width: 0, height: 0)
    }

    /// The content's length in one axis of the reader's `size`: all of it (up to its cap) when it
    /// expands there, and at least what it asked for.
    private func length(desired: Double, size: Int, expands: Bool, cap: Int?) -> Int {
        let asked = StackSolver.length(desired, rounding: .up)
        return expands ? max(min(size, cap ?? size), asked) : asked
    }

    private func arrange(_ finalSize: ActionUIWinUISize) {
        let width = StackSolver.length(finalSize.width)
        let height = StackSolver.length(finalSize.height)
        size = (width, height)
        arranged?(width, height)
        guard let item else { return }
        let room = ActionUIWinUISize(width: Double(width), height: Double(height))
        settled = (available, room)
        if !Self.isEqual(offered, room) {
            measureContent(room)
        }
        let contentWidth = length(desired: desired.width, size: width, expands: item.expansion.contains(.horizontal), cap: item.cap.horizontal)
        let contentHeight = length(desired: desired.height, size: height, expands: item.expansion.contains(.vertical), cap: item.cap.vertical)
        // Content larger than a GeometryReader starts at its top leading corner whatever the alignment
        // (measured: geometry-overflow-center), as SwiftUI aligns it in a frame at least its size.
        var x = StackSolver.alignedOffset(size: contentWidth, block: width, alignment: alignment.horizontal)
        var y = StackSolver.alignedOffset(size: contentHeight, block: height, alignment: alignment.vertical)
        if !alignsOverflow {
            x = max(0, x)
            y = max(0, y)
        }
        item.view.arrange(ActionUIWinUIRect(x: Double(x), y: Double(y), width: Double(contentWidth), height: Double(contentHeight)))
    }
}

/// Reports a GeometryReader's size to its sizeChangeActionID and its states["size"].
@MainActor private final class SizeReport {
    weak var node: RenderNode?
    /// The size last reported (or waiting to be).
    private var reported: [Double]?

    init(node: RenderNode) {
        self.node = node
    }

    /// Reports the size after this layout, when it changed: a write during the layout would sync the
    /// window while WinUI lays it out.
    func arranged(width: Int, height: Int) {
        let size = [Double(width), Double(height)]
        guard size != reported else { return }
        reported = size
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let node = self.node, node.isAttached, self.reported == size else { return }
                GeometryReader.sizeChanged(width: size[0], height: size[1], element: node.element, model: node.model, windowUUID: node.windowModel.windowUUID)
                if node.model.states["size"] as? [Double] != size {
                    node.model.states["size"] = size
                }
            }
        }
    }
}

extension GeometryReader: ActionUIWinUIRenderer {
    static var defaultExpansion: Expansion { .both }

    static func makeView(_ node: RenderNode) throws(WinUIError) -> WinUIObject {
        let layout = try GeometryLayout()
        let report = SizeReport(node: node)
        layout.arranged = { report.arranged(width: $0, height: $1) }
        node.state = layout
        return layout.panel.object
    }

    static func update(_ view: WinUIObject, _ node: RenderNode) {
        guard let layout = node.state as? GeometryLayout else { return }
        let content = node.effectiveElement.subviews?["content"] as? any ActionUIElementBase
        layout.setItem(node.syncChildren(content.map { [$0] } ?? []).first)
        let alignment = alignment(Props(node.properties).alignment)
        if alignment.0 != layout.alignment.horizontal || alignment.1 != layout.alignment.vertical {
            layout.alignment = (alignment.0, alignment.1)
            layout.panel.invalidateLayout()
        }
    }

    private static func alignment(_ alignment: Props.Alignment) -> (StackSolver.Alignment, StackSolver.Alignment) {
        switch alignment {
        case .topLeading: return (.start, .start)
        case .top: return (.center, .start)
        case .topTrailing: return (.end, .start)
        case .leading: return (.start, .center)
        case .center: return (.center, .center)
        case .trailing: return (.end, .center)
        case .bottomLeading: return (.start, .end)
        case .bottom: return (.center, .end)
        case .bottomTrailing: return (.end, .end)
        }
    }
}
