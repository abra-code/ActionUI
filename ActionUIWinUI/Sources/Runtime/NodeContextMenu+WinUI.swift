// Sources/Runtime/NodeContextMenu+WinUI.swift
/*
 A view's contextMenu on WinUI: the element's frame and its overlay view get a MenuFlyout as their
 context menu (ContextFlyout), built from the contextMenu elements as a Menu's flyout is from its
 children (Menu.entries: the same items, actions and sections: a Button runs its action, a Toggle
 toggles, a Picker picks, a Divider separates, a Section or nested Menu groups), as macOS opens a
 view's context menu on a right click and NodeContextMenu does on Linux. Windows opens it on a right
 click (at the pointer), a touch long press, and Shift+F10 or the Menu key while focus is inside the
 element; the innermost element with a context menu opens its own.

 A List row's swipeActions are in the same menu, as on Linux: a mouse, a touchpad and the keyboard
 cannot swipe (Windows' SwipeControl takes touch only, and its guidance offers swipe commands in the
 item's context menu too), so the leading edge's Buttons and then the trailing edge's follow the row's
 own contextMenu items, each group after a separator, in the order declared. As in SwiftUI, only a
 List's row (its child, or its template's row) has them; an action declaring no edge is trailing;
 tint, role and allowsFullSwipe are not shown.

 - The frame is the box's group, as for onHover and onDrop (NodeHover, NodeDrop): all of it, with a
   clear background where it paints none. The overlay view opens the menu where it draws (a clear
   background there would take the clicks meant for the content under it).
 - The menu is rebuilt when what it shows changes; a Toggle's state and a Picker's choice are shown on
   its items as they change.
 - A disabled or hidden view opens nothing: its areas lose the menu, and a right click goes to the
   views around it, as on Linux. A menu with no item to show (only Dividers) is not given.
 - contextMenuPreview is iOS's and is not shown, as on macOS.

 Only an element declaring contextMenu items (or a List row declaring swipeActions) when its node is
 made has a context menu. Not yet: touch swiping (a SwipeControl); a List row's menu opening anywhere
 on the row (Linux), not only on its content; a text box's own menu (cut, copy, paste) wins over one
 declared on it or around it.
*/

import CWinUI

@MainActor
final class NodeContextMenu {
    private weak var node: RenderNode?
    /// The menu, what it was built from, and the items that show a state, as a Menu's.
    private let state: MenuState
    /// The frame and the overlay view, which open the menu.
    private let areas: [WinUIObject]
    /// Whether the areas hold the menu now (not while the view is disabled).
    private var attached = false

    /// A node's context menu, or nil when its element declares none. Called while the node is made,
    /// which may be in its parent's sync: the read is untracked.
    static func make(for node: RenderNode) -> NodeContextMenu? {
        let declared = UntrackedReads.perform { !node.subviews("contextMenu").isEmpty || !swipeActions(node).isEmpty }
        guard declared else { return nil }
        guard let menu = WinUIObject(adopting: actionUIWinUIMenuCreate()) else {
            ActionUIModel.shared.logger.log("contextMenu: \(WinUIError.last("creating a context menu"))", .error)
            return nil
        }
        var areas: [WinUIObject] = []
        if let box = node.box {
            // Kept when the box paints the group or rounds it later (the shim's clear background only
            // covers the group as it is now).
            box.keepsGroupHitArea = true
            areas.append(box.group.object)
            if let overlay = box.overlayObject {
                areas.append(overlay)
            }
        } else if let view = node.view {
            areas.append(view)
        }
        return NodeContextMenu(node, MenuState(menu: menu), areas)
    }

    /// `node`'s swipeActions when it is a List's row: the leading edge's, then the trailing edge's (an
    /// action declaring no edge is trailing, as in SwiftUI). An action declaring another edge is on
    /// neither, as on Apple and Linux.
    private static func swipeActions(_ node: RenderNode) -> [[any ActionUIElementBase]] {
        // A List's row: its child or its template's row, not a background or overlay view on the List.
        guard !node.isDecoration, node.parent?.element.type == "List" else { return [] }
        let actions = node.subviews("swipeActions")
        guard !actions.isEmpty else { return [] }
        return ["leading", "trailing"].map { edge in
            actions.filter { ($0.properties["edge"] as? String ?? "trailing") == edge }
        }.filter { !$0.isEmpty }
    }

    private init(_ node: RenderNode, _ state: MenuState, _ areas: [WinUIObject]) {
        self.node = node
        self.state = state
        self.areas = areas
    }

    /// Builds the items from the contextMenu elements (a tracked read in the node's sync, so a changed
    /// item updates the menu), shows their states, and gives the areas the menu while the view is
    /// enabled.
    func update() {
        guard let node else { return }
        var elements: [Int: any ActionUIElementBase] = [:]
        var entries = Menu.entries(node.subviews("contextMenu"), node, &elements)
        for group in Self.swipeActions(node) {
            let groupEntries = Menu.entries(group, node, &elements)
            if Menu.showsItems(entries), Menu.showsItems(groupEntries) {
                entries.append(.divider)
            }
            entries += groupEntries
        }
        state.elements = elements
        if entries != state.entries {
            Menu.rebuild(state, entries, node)
        }
        Menu.showStates(state, node)
        let wanted = !(node.isDisabled || node.isHidden) && Menu.showsItems(entries)
        guard wanted != attached else { return }
        var done = true
        // The frame (first) takes a click anywhere in it; the overlay view only where it draws.
        for (index, area) in areas.enumerated()
            where !actionUIWinUIElementSetContextMenu(area.pointer, wanted ? state.menu.pointer : nil, index == 0) {
            done = false
            ActionUIModel.shared.logger.log("contextMenu: \(WinUIError.last(wanted ? "giving a context menu" : "taking a context menu away"))", .error)
        }
        // Tried again at the next sync when it failed.
        attached = done ? wanted : attached
    }
}
