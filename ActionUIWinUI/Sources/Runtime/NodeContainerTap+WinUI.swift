// Sources/Runtime/NodeContainerTap+WinUI.swift
/*
 A VStack, HStack or ZStack carrying an actionID is tappable as a whole on WinUI, as on Apple and Linux
 (ContainerTap there; Core's ContainerAction decides which and what it dispatches): a tap anywhere in the
 element's frame, padding and background included (the box's group, which keeps a clear background so
 its empty part takes the tap), or on its overlay view, fires the action, with the template row's
 container id and row index inside a template row, else its own id and 0.

 - A control inside the cell (a Button, a toggle, a Canvas) handles its own tap, which does not reach
   the cell: the innermost action wins, as in SwiftUI.
 - The cell handles every tap in it (the shim's Tapped), so an enclosing tappable container does not
   fire as well.
 - A tap is a press and release in the element (WinUI's Tapped); one dragged out of it does nothing.
 - A disabled or hidden container does nothing, nor one inside a disabled ancestor. Known gap: it still
   takes the tap, so an enabled container around a disabled one does not fire either (the shim's
   Tapped always marks the tap handled); Linux passes it on.
 - Only an element that declares an actionID when its node is made is watched (disabled or not); one
   given an actionID later stays untappable, as NodeHover watches only what is declared when the node is
   made. A disabled cell still takes the tap in its padding, so what is behind it does not get it.
 - A tap on a button inside the frame (a Button, a Toggle's CheckBox, a Link) is the button's: the shim
   does not fire for it, as WinUI leaves a button's tap unhandled.
*/

import CWinUI

@MainActor
enum NodeContainerTap {
    /// Makes `node`'s frame and overlay view fire the container's action on a tap when its element
    /// dispatches one. Called while the node is made, which may be in its parent's sync: the reads are
    /// untracked.
    static func watch(_ node: RenderNode) {
        guard ContainerAction.tappableTypes.contains(node.element.type), let box = node.box else { return }
        // Disabled or not: a cell enabled later (once its data loads) is tappable then, as on Linux, which
        // installs the tap on every update. The tap reads disabled when it comes.
        let declares = UntrackedReads.perform { () -> Bool in
            var properties = node.properties
            properties["disabled"] = nil
            return ContainerAction.resolve(element: node.element, properties: properties, templateContext: nil) != nil
        }
        guard declares else { return }
        // Before the box's first update, which paints the group's clear background.
        box.keepsGroupHitArea = true
        var areas = [box.group.object]
        if let overlay = box.overlayObject {
            areas.append(overlay)
        }
        for area in areas {
            WinUIEvents.connect(area, actionUIWinUIElementOnTapped, "a container's tap") { [weak node] in
                // Untracked: the tap can come during another node's sync.
                guard let node, node.isAttached,
                      let dispatch = UntrackedReads.perform({ () -> ContainerAction.Dispatch? in
                          node.isDisabled || node.isHidden ? nil : resolve(node)
                      }) else { return }
                ActionUIModel.shared.actionHandler(dispatch.actionID, windowUUID: node.windowModel.windowUUID,
                                                   viewID: dispatch.viewID, viewPartID: dispatch.viewPartID,
                                                   origin: LinkTrust.origin(node))
            }
        }
    }

    /// What a tap on `node` dispatches now (Core's rule), or nil.
    private static func resolve(_ node: RenderNode) -> ContainerAction.Dispatch? {
        ContainerAction.resolve(element: node.element, properties: node.properties,
                                templateContext: node.model.templateContext)
    }
}
