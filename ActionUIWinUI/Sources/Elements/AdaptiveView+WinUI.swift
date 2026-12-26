// Sources/Elements/AdaptiveView+WinUI.swift
/*
 AdaptiveView on WinUI: a panel laid out as a GeometryReader's (greedy, offering its content its whole
 size), with the content centered, that shows one of its layouts. Core chooses the layout for a size
 (AdaptiveView.sizeChanged).

 The layout is changed before WinUI draws: elements may not be replaced while WinUI lays them out, so it
 happens in the panel's SizeChanged, which WinUI raises once everything is arranged. What changed there
 is laid out again before the frame is drawn, so neither the old layout at the new size nor an empty
 first frame is seen.
*/

import CWinUI
import Dispatch

extension AdaptiveView: ActionUIWinUIRenderer {
    static var defaultExpansion: Expansion { .both }

    static func takesNoPlace(_ node: RenderNode) -> Bool { node.model.templateContext != nil }

    static func makeView(_ node: RenderNode) throws(WinUIError) -> WinUIObject {
        let layout = try GeometryLayout()
        node.state = layout
        guard node.model.templateContext == nil else {
            ActionUIModel.shared.logger.log(templateWarning, .warning)
            return layout.panel.object
        }
        layout.alignment = (.center, .center)
        layout.alignsOverflow = true
        WinUIEvents.connect(layout.panel.object, actionUIWinUIElementOnSizeChanged, "an AdaptiveView's size") { [weak node] in
            guard let node else { return }
            chooseLayout(node)
        }
        return layout.panel.object
    }

    static func update(_ view: WinUIObject, _ node: RenderNode) {
        guard node.model.templateContext == nil, let layout = node.state as? GeometryLayout else { return }
        // The value is set with the layout in use (WindowModel.useLayout).
        _ = node.model.value
        if layout.shownLayout != node.model.layoutInUse {
            // Two layouts may have one id in common at their root: new elements all the same.
            layout.shownLayout = node.model.layoutInUse
            _ = node.syncChildren([])
        }
        layout.setItem(node.syncChildren(content(of: node.element, model: node.model).map { [$0] } ?? []).first)
    }

    private static func chooseLayout(_ node: RenderNode) {
        guard node.isAttached, let size = (node.state as? GeometryLayout)?.size else { return }
        let element = node.element
        let model = node.model
        let windowUUID = node.windowModel.windowUUID
        var dismissActions: [PresentationDismissal] = []
        guard sizeChanged(width: Double(size.width), height: Double(size.height), element: element, model: model,
                          windowUUID: windowUUID, leaving: {
                              dismissActions = $0
                              _ = node.syncChildren([])
                          }) else { return }
        // The change marked the node; its new elements are made now, not after the frame is drawn.
        SyncScheduler.shared.flush()
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                layoutChanged(element: element, model: model, windowUUID: windowUUID)
                for action in dismissActions { action.fire(windowUUID: windowUUID) }
            }
        }
    }
}
