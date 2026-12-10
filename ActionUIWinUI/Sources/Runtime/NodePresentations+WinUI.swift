// Sources/Runtime/NodePresentations+WinUI.swift
/*
 The presentations an element declares as subview keys: "sheet", "fullScreenCover" and "popover",
 shown while the element's view model state "sheetVisible", "fullScreenCoverVisible" or
 "popoverVisible" is true, as SheetHelper and PopoverHelper do on Apple and NodePresentations on
 Linux. A Button's click sets the states (Core's Button.userTapped); a host sets them with
 setElementState.

 - sheet and fullScreenCover: a ContentDialog over the window (WinUI's modal dialog, the window
   dimmed behind it), as large as its content, with no title or buttons, as a macOS sheet shows its
   view alone. fullScreenCover is a dialog too, as macOS makes it a sheet. WinUI shows one dialog at
   a time in a window: a second one, or one asked for while another is still closing, is not shown
   (logged). The dialog keeps WinUI's minimum size (320 by 184) and padding (24). WinUI draws it within its
   window, where a macOS sheet can reach past the window: a window fit sized (WinUIWindow.fit) smaller
   than the dialog grows to its size once the sheet's content has loaded, and gets its size back when
   the sheet goes (unless the user resized it meanwhile). Closing it (Escape) sets the state
   false; any dismissal, by the user or by the host's state, fires sheetOnDismissActionID or
   fullScreenCoverOnDismissActionID.
 - popover: a Flyout on the element's box, in a window of its own that can reach past the window's
   edges as a macOS popover does (inside the window's content when popoversKeptInWindow or for a
   window in windowsKeepingPopovers, for a rendering of the window to include it), on the side
   popoverArrowEdge names (measured on macOS 27
   for Linux: top puts it above the element, leading before it). Closing it (a click outside,
   Escape) sets the state false. An element other than a Button shows or hides it on a tap, firing
   popoverActionID when it shows, as PopoverHelper's tap gesture does.

 Less-trusted content (ActionUI JSON from a server or from a file outside the app's resources, by
 the host's trust policy: .presentModal) presents no sheet, cover or popover of its own, as on Apple
 and Linux, so it cannot cover the window with a dialog that looks like the app's; a host's
 setElementState still changes its states, nothing is shown, and a tap changes none of them and fires
 no popoverActionID (Core's Button.userTapped asks the same question). Logged once per element.

 The node reads the states while it syncs (so a change re-syncs it) and applies them after, when
 the subview nodes it makes can sync outside its observation. The subview's element is shown in a
 tree of its own, its root without a parent node, as a presentation is its own context on Apple.
 A presentation asked for before the element is in a window (a state true from the start) is
 shown once it is. When the node leaves the tree its presentations come down, the states left as
 they are. In a template row the states are in the window's holder for the row, the content is made
 for the row, and the actions name the container and the row index; a write by the row's own control
 keeps what is shown (the row's new node takes it over), while new data from the host or the row going
 closes it and fires the dismiss action, as on Apple and Linux.
*/

import CWinUI
import Dispatch

@MainActor
package final class NodePresentations {
    /// Whether popovers stay inside their window's content, where a rendering of the window includes
    /// them (the preview tool, which renders windows to PNG files), rather than reaching past the
    /// window's edges as a macOS popover does (the default).
    package static var popoversKeptInWindow = false
    /// The windows (by UUID) whose popovers stay inside their content whatever popoversKeptInWindow says:
    /// a window drawn past every monitor's edge (WinUIApplication's offscreen rendering), where a popover
    /// in a window of its own would show on the user's screen and be left out of the capture.
    package static var windowsKeepingPopovers: Set<String> = []

    /// A presentation an element can declare: its subview key and its visibility state.
    enum Kind: CaseIterable {
        case sheet, fullScreenCover, popover

        var subviewKey: String {
            switch self {
            case .sheet: return "sheet"
            case .fullScreenCover: return "fullScreenCover"
            case .popover: return "popover"
            }
        }

        var stateKey: String {
            switch self {
            case .sheet: return "sheetVisible"
            case .fullScreenCover: return "fullScreenCoverVisible"
            case .popover: return "popoverVisible"
            }
        }
    }

    private weak var node: RenderNode?
    /// The kinds the element declares.
    let kinds: [Kind]
    /// What is on screen. A carrier in a template row shares it through the window's holder for the
    /// row (ViewModel.presentedSurfaces), with the node made again for the row's own write.
    private let store: Store
    private var shown: [Kind: Shown] {
        get { store.shown }
        set { store.shown = newValue }
    }

    private final class Store {
        var shown: [Kind: Shown] = [:]
    }
    /// Whether the element's box entering a window (its Loaded) applies the states again: connected
    /// the first time a show finds it in no window, once.
    private var watchesLoaded = false

    /// One presentation on screen: its WinUI object (a ContentDialog or a Flyout), its tree, and the
    /// presentations it belongs to (nil while a row node made again for the row's own write has not
    /// taken it over yet). Also the window presenter's modal (WindowPresenter), a dialog as a sheet is.
    final class Shown {
        let host: WinUIObject
        var root: RenderNode
        weak var owner: NodePresentations?
        /// The window's content size before a sheet grew it, and the size it grew to.
        var grown: (before: ActionUIWinUISize, after: ActionUIWinUISize)?

        init(host: WinUIObject, root: RenderNode, owner: NodePresentations? = nil) {
            self.host = host
            self.root = root
            self.owner = owner
        }
    }

    /// The presentations `node`'s element declares; nil when it declares none, or when its content
    /// may not present them.
    static func make(for node: RenderNode) -> NodePresentations? {
        let kinds = Kind.allCases.filter { node.element.subviews?[$0.subviewKey] is any ActionUIElementBase }
        guard !kinds.isEmpty else { return nil }
        // Less-trusted content presents no sheet, cover or popover of its own over the window, and a
        // tap on it changes no state (Button.userTapped asks the same question), as on Apple; a host's
        // setElementState still changes them, and nothing is shown.
        guard LinkTrust.allowsLoggingOnce(.presentModal, what: "presenting a sheet, cover or popover", node) else { return nil }
        return NodePresentations(node: node, kinds: kinds)
    }

    private init(node: RenderNode, kinds: [Kind]) {
        self.node = node
        self.kinds = kinds
        if let holder = node.model.presentationHolder {
            if let existing = holder.presentedSurfaces as? Store {
                store = existing
            } else {
                store = Store()
                holder.presentedSurfaces = store
            }
        } else {
            store = Store()
        }
        if kinds.contains(.popover), node.element.type != "Button", let outer = node.outerView {
            WinUIEvents.connect(outer, actionUIWinUIElementOnTapped, "a popover's tap") { [weak node] in
                guard let node, node.isAttached else { return }
                let flags = node.model.presentationModel
                let willShow = !(flags.states[Kind.popover.stateKey] as? Bool ?? false)
                flags.states[Kind.popover.stateKey] = willShow
                if willShow, let actionID = BaseModifiers(node.properties).popoverActionID, !actionID.isEmpty {
                    // In a template row it names the container and the row, as the row's actionID does.
                    let row = node.model.templateContext
                    ActionUIModel.shared.actionHandler(actionID, windowUUID: node.windowModel.windowUUID, viewID: row?.parentID ?? node.element.id,
                                                       viewPartID: row?.rowIndex ?? 0, origin: LinkTrust.origin(node))
                }
            }
        }
    }

    /// Which presentations the states ask for: a tracked read, made in the node's sync. In a template
    /// row the states are in the window's holder for the row (ViewModel.presentationModel).
    func requested() -> Set<Kind> {
        guard let node else { return [] }
        return Set(kinds.filter { node.model.presentationModel.states[$0.stateKey] as? Bool ?? false })
    }

    /// Shows what `requested` holds and takes down the rest (after the node's sync). A presentation
    /// a row node left behind for the row's own write is taken over (adopt).
    func apply(_ requested: Set<Kind>) {
        for kind in kinds {
            if requested.contains(kind) {
                if let current = shown[kind] {
                    if current.owner !== self {
                        adopt(kind, current)
                    }
                } else {
                    show(kind)
                }
            } else if let current = shown[kind], current.owner === self || current.owner == nil {
                // nil: left by a row node for the row's own write, and closed meanwhile.
                close(kind, fireDismiss: true)
            }
        }
    }

    /// Everything this node shows comes down, no action fires, the states stay.
    func detach() {
        for kind in Array(shown.keys) where shown[kind]?.owner === self {
            close(kind, fireDismiss: false)
        }
    }

    /// The node left the tree. Outside a template row, or with its container leaving too (the window
    /// closing), as detach. A row that left its still-attached container, by why it left:
    /// - the row's own control wrote the row (the holder followed the row to its new data): what is
    ///   shown stays, for the row's node made for the new data to take over;
    /// - the host gave the row other data, or the row went: it closes, its dismiss action fires, and
    ///   the holder's flags are cleared, so the same data coming back does not open it again (as on
    ///   Apple, where SwiftUI fires onDismiss when the presenting row goes).
    func nodeLeft() {
        guard let node, let holder = node.model.presentationHolder, let context = node.model.templateContext,
              let container = Self.container(of: node, context), container.isAttached else {
            detach()
            return
        }
        // Followed, and the container still shows that data there: the host may have answered the
        // write with other data for the row in the same turn (its action handler), and the row's
        // next node then gets a new holder, which would leave what is shown here to no one.
        let followed = holder.templateContext?.row != context.row
            && holder.templateContext?.row == Self.currentRow(context, container)
        for kind in Array(shown.keys) where shown[kind]?.owner === self {
            if followed {
                shown[kind]?.owner = nil
            } else {
                close(kind, fireDismiss: true)
            }
        }
        if !followed {
            for kind in kinds {
                holder.states[kind.stateKey] = false
            }
        }
    }

    /// The template container whose row `node` is in, or is: the first node above it with the container's
    /// id (a carrier can be inside the row's element, which has left with it).
    private static func container(of node: RenderNode, _ context: TemplateContext) -> RenderNode? {
        var current = node.parent
        while let candidate = current {
            if candidate.element.id == context.parentID {
                return candidate
            }
            current = candidate.parent
        }
        return nil
    }

    /// The row `container` holds now at the index of `context` (untracked: nodeLeft runs in the
    /// container's sync). Its node's model, not the registered one: a container in a template row has
    /// a model of its own.
    private static func currentRow(_ context: TemplateContext, _ container: RenderNode) -> [String]? {
        UntrackedReads.perform {
            let rows = container.model.states["content"] as? [[String]] ?? []
            return context.rowIndex < rows.count ? rows[context.rowIndex] : nil
        }
    }

    /// The roots of the trees this node shows now (the preview finds elements in them).
    package var roots: [RenderNode] { Kind.allCases.compactMap { kind in shown[kind].flatMap { $0.owner === self ? $0.root : nil } } }

    // MARK: Showing

    private func show(_ kind: Kind) {
        // Attached: an action fired earlier in the same apply may have taken the node out.
        guard let node, node.isAttached, let anchor = node.outerView,
              let element = node.element.subviews?[kind.subviewKey] as? any ActionUIElementBase else { return }
        guard actionUIWinUIElementIsInWindow(anchor.pointer) else {
            // Not in a window yet (the window is being built, its tab not shown): again once it is.
            showWhenLoaded(anchor)
            return
        }
        guard let (root, content) = makeRoot(kind, element, node) else { return }
        if kind == .popover {
            guard let flyout = WinUIObject(adopting: actionUIWinUIFlyoutCreate(content.pointer)) else {
                ActionUIModel.shared.logger.log("NodePresentations: \(WinUIError.last("making a popover"))", .error)
                root.detach()
                return
            }
            let kept = Self.popoversKeptInWindow || Self.windowsKeepingPopovers.contains(node.windowModel.windowUUID)
            if kept, !actionUIWinUIFlyoutSetKeptInWindow(flyout.pointer, true) {
                ActionUIModel.shared.logger.log("NodePresentations: \(WinUIError.last("keeping a popover in its window"))", .warning)
            }
            WinUIEvents.connect(flyout, actionUIWinUIFlyoutOnClosed, "a popover's closing") { [weak self, weak root] in
                guard let root else { return }
                self?.closedByUser(kind, root: root)
            }
            shown[kind] = Shown(host: flyout, root: root, owner: self)
            let placement = Self.placement(BaseModifiers(node.properties).popoverArrowEdge)
            if !actionUIWinUIFlyoutShow(flyout.pointer, anchor.pointer, placement) {
                ActionUIModel.shared.logger.log("NodePresentations: \(WinUIError.last("showing a popover"))", .error)
                takeDown(kind)
            }
        } else {
            guard let dialog = WinUIObject(adopting: actionUIWinUIDialogCreate(content.pointer)) else {
                ActionUIModel.shared.logger.log("NodePresentations: \(WinUIError.last("making a \(kind.subviewKey)"))", .error)
                root.detach()
                return
            }
            WinUIEvents.connect(dialog, actionUIWinUIDialogOnClosed, "a \(kind.subviewKey)'s closing") { [weak self, weak root] in
                guard let root else { return }
                self?.closedByUser(kind, root: root)
            }
            let presented = Shown(host: dialog, root: root, owner: self)
            shown[kind] = presented
            if !actionUIWinUIDialogShow(dialog.pointer, anchor.pointer) {
                ActionUIModel.shared.logger.log("NodePresentations: \(WinUIError.last("showing a \(kind.subviewKey)")); it is not shown", .warning)
                takeDown(kind)
                return
            }
            Self.growWindow(for: presented, content: content, windowUUID: node.windowModel.windowUUID)
        }
    }

    /// The tree of `kind`'s subview `element`, synced, and its box: with the element's view model, or
    /// in a template row with one made for the row (its "$1"... filled in from the row, its actions
    /// naming the container and the row), as the row's own children are. Nil when it cannot be made.
    private func makeRoot(_ kind: Kind, _ element: any ActionUIElementBase, _ node: RenderNode) -> (RenderNode, WinUIObject)? {
        let model: ViewModel
        if let context = node.model.templateContext {
            model = RenderNode.templateModel(element, context, windowModel: node.windowModel)
        } else if let registered = node.windowModel.viewModels[element.id] {
            model = registered
        } else {
            ActionUIModel.shared.logger.log("NodePresentations: no view model for the \(kind.subviewKey) element \(element.id) in window \(node.windowModel.windowUUID)", .error)
            return nil
        }
        let root = RenderNode(element: element, model: model, windowModel: node.windowModel, parent: nil)
        root.sync()
        guard let content = root.outerView else {
            root.detach()
            return nil
        }
        return (root, content)
    }

    /// Takes over a presentation the row's node left behind when the row's own control wrote the row
    /// (nodeLeft). A sheet's dialog belongs to the window: it stays, its content made again for the
    /// row's new data. A popover's Flyout belongs to the element it showed at, which left the tree, and
    /// WinUI closes it in its own time: it is taken down without an action and shown again on this
    /// node's box.
    private func adopt(_ kind: Kind, _ current: Shown) {
        guard let node, node.isAttached,
              let element = node.element.subviews?[kind.subviewKey] as? any ActionUIElementBase else { return }
        if kind == .popover {
            takeDown(kind)
            if !actionUIWinUIFlyoutHide(current.host.pointer) {
                ActionUIModel.shared.logger.log("NodePresentations: \(WinUIError.last("closing a popover"))", .warning)
            }
            show(kind)
            return
        }
        current.owner = self
        if let (root, content) = makeRoot(kind, element, node) {
            if actionUIWinUIDialogSetContent(current.host.pointer, content.pointer) {
                let old = current.root
                current.root = root
                old.detach()
            } else {
                // The old content stays, with the old data.
                ActionUIModel.shared.logger.log("NodePresentations: \(WinUIError.last("showing a \(kind.subviewKey)'s new content"))", .error)
                root.detach()
            }
        }
        // Its closing reports here now, whatever content it shows: the old node's handler goes to
        // presentations that no longer own it, and a closing no one takes would leave the state true.
        let shownRoot = current.root
        WinUIEvents.connect(current.host, actionUIWinUIDialogOnClosed, "a \(kind.subviewKey)'s closing") { [weak self, weak shownRoot] in
            guard let shownRoot else { return }
            self?.closedByUser(kind, root: shownRoot)
        }
    }

    /// WinUI's dialog around a sheet's content (ContentDialog's template): its padding (24) and its border
    /// (1) on each side, a separator line (1) below the content, and its least size.
    static let dialogPadding = 24.0
    static let dialogBorder = 1.0
    static let dialogSeparator = 1.0
    static let dialogMinimum = ActionUIWinUISize(width: 320, height: 184)
    /// Room left around a dialog that grew its window: a dimmed edge, the dialog's shadow, and high
    /// contrast's border of 2.
    static let dialogMargin = 8.0

    /// Grows the window to the dialog's size once the sheet's content has loaded (its controls have their
    /// styles then): WinUI draws the dialog within its window, so a window smaller than it cut it at both
    /// ends, where a macOS sheet can reach past its window. After the layout pass, as WinUIWindow grows.
    /// The window presenter's modal grows its window the same way.
    static func growWindow(for presented: Shown, content: WinUIObject, windowUUID: String) {
        var once = false
        WinUIEvents.connect(content, actionUIWinUIElementOnLoaded, "a sheet's content loading") { [weak presented, weak content] in
            guard !once else { return }
            once = true
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let presented, let content, presented.grown == nil else { return }
                    let around = 2 * (Self.dialogPadding + Self.dialogBorder)
                    // Within the window's width, or the width a window opens at when that is more, as a window
                    // measures its own content: unbounded, a long Text would ask for one line and grow the
                    // window past the screen.
                    let windowWidth = WinUIWindow.presentedContentSize(windowUUID: windowUUID)?.width ?? 0
                    let room = max(windowWidth, WinUIWindow.openingWidth) - around - 2 * Self.dialogMargin
                    let needed = content.measureRequested(ActionUIWinUISize(width: max(room, 0), height: .infinity))
                    guard needed.width.isFinite, needed.height.isFinite else { return }
                    let size = ActionUIWinUISize(width: max(needed.width + around, Self.dialogMinimum.width) + 2 * Self.dialogMargin,
                                                 height: max(needed.height + around + Self.dialogSeparator, Self.dialogMinimum.height)
                                                     + 2 * Self.dialogMargin)
                    presented.grown = WinUIWindow.growForPresentation(windowUUID: windowUUID, to: size)
                }
            }
        }
    }

    /// Applies the states again each time `anchor` enters a window (WinUI's Loaded), on the main
    /// queue's next turn: a Loaded can come during another node's sync, whose observation would take
    /// the reads. Not a retry each turn, which would spin while the element stays out of a window.
    private func showWhenLoaded(_ anchor: WinUIObject) {
        guard !watchesLoaded else { return }
        watchesLoaded = true
        WinUIEvents.connect(anchor, actionUIWinUIElementOnLoaded, "a presentation's element loading") { [weak self] in
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.apply(self.requested())
                }
            }
        }
    }

    /// The flyout's side for SwiftUI's arrow edge, the edge of the element the arrow is at: the
    /// popover is on that side (top above the element, bottom below, leading before it, trailing
    /// after; left to right).
    static func placement(_ arrowEdge: BaseModifiers.EdgeName) -> ActionUIWinUIFlyoutPlacement {
        switch arrowEdge {
        case .top: return ActionUIWinUIFlyoutPlacementTop
        case .bottom: return ActionUIWinUIFlyoutPlacementBottom
        case .leading: return ActionUIWinUIFlyoutPlacementLeft
        case .trailing: return ActionUIWinUIFlyoutPlacementRight
        }
    }

    // MARK: Closing

    /// Closed: the user closed it (a presentation the node closed itself is no longer in `shown`).
    private func closedByUser(_ kind: Kind, root: RenderNode) {
        guard let current = shown[kind], current.root === root, current.owner === self else { return }
        takeDown(kind)
        guard let node else { return }
        node.model.presentationModel.states[kind.stateKey] = false
        fireDismiss(kind, node)
    }

    private func close(_ kind: Kind, fireDismiss: Bool) {
        guard let current = shown[kind] else { return }
        takeDown(kind)
        let hidden = kind == .popover ? actionUIWinUIFlyoutHide(current.host.pointer) : actionUIWinUIDialogHide(current.host.pointer)
        if !hidden {
            ActionUIModel.shared.logger.log("NodePresentations: \(WinUIError.last("closing a \(kind.subviewKey)"))", .error)
        }
        if fireDismiss, let node {
            self.fireDismiss(kind, node)
        }
    }

    /// Forgets the presentation (so its Closed changes nothing) and detaches its tree; a window a sheet
    /// grew gets its size back.
    private func takeDown(_ kind: Kind) {
        guard let current = shown.removeValue(forKey: kind) else { return }
        current.root.detach()
        if let grown = current.grown, let node {
            WinUIWindow.shrinkAfterPresentation(windowUUID: node.windowModel.windowUUID, from: grown)
        }
    }

    private func fireDismiss(_ kind: Kind, _ node: RenderNode) {
        let modifiers = BaseModifiers(node.properties)
        let actionID: String?
        switch kind {
        case .sheet: actionID = modifiers.sheetOnDismissActionID
        case .fullScreenCover: actionID = modifiers.fullScreenCoverOnDismissActionID
        case .popover: actionID = nil
        }
        guard let actionID, !actionID.isEmpty else { return }
        // In a template row it names the container and the row, as the row's actionID does.
        let row = node.model.templateContext
        ActionUIModel.shared.actionHandler(actionID, windowUUID: node.windowModel.windowUUID, viewID: row?.parentID ?? node.element.id,
                                           viewPartID: row?.rowIndex ?? 0, origin: LinkTrust.origin(node))
    }
}
