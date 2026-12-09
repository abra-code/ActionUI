// Sources/Runtime/NodePresentations.swift
/*
 The presentations an element declares as subview keys: "sheet", "fullScreenCover" and "popover",
 shown while the element's view model state "sheetVisible", "fullScreenCoverVisible" or
 "popoverVisible" is true, as SheetHelper and PopoverHelper do on Apple. A Button's click sets the
 states (Core's Button.userTapped); a host sets them with setElementState.

 - sheet and fullScreenCover: an AdwDialog over the window, a header bar with a close button above
   the subview's element, as a window-level modal (WindowPresenter). fullScreenCover is a dialog
   too, as macOS makes it a sheet. Closing it sets the state false; any dismissal, by the user or by
   the host's state, fires sheetOnDismissActionID or fullScreenCoverOnDismissActionID.
 - popover: a GtkPopover on the element's box, on the side popoverArrowEdge names (measured on
   macOS 27: top puts it above the element, leading before it). Closing it (a click outside,
   Escape) sets the state false. An element other than a Button shows or hides it on a click,
   firing popoverActionID when it shows, as PopoverHelper's tap gesture does. Content with nothing
   to focus takes the focus itself, so the keyboard is in the popover and Escape closes it.

 The node reads the states while it syncs (so a change re-syncs it) and applies them after, when
 the subview nodes it makes can sync outside its observation. The subview's element is shown in a
 tree of its own, its root without a parent node, as a presentation is its own context on Apple.
 When the node leaves the tree its presentations come down, the states left as they are.
*/

import CAdwaita
import Dispatch
#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

@MainActor
final class NodePresentations {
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

    /// One presentation on screen: its GTK object (an AdwDialog or a GtkPopover), its tree, and the
    /// presentations it belongs to (nil while a row node made again for the row's own write has not
    /// taken it over yet).
    private final class Shown {
        let widget: OwnedObject
        var root: RenderNode
        weak var owner: NodePresentations?
        /// A dialog's AdwToolbarView and the header bar above its content (nil: a popover, or content
        /// that brings its own header bars).
        let toolbar: UnsafeMutablePointer<GtkWidget>?
        let header: UnsafeMutablePointer<GtkWidget>?

        init(widget: consuming OwnedObject, root: RenderNode, owner: NodePresentations,
             toolbar: UnsafeMutablePointer<GtkWidget>? = nil, header: UnsafeMutablePointer<GtkWidget>? = nil) {
            self.widget = widget
            self.root = root
            self.owner = owner
            self.toolbar = toolbar
            self.header = header
        }
    }

    private final class WeakPresentations {
        weak var presentations: NodePresentations?
        init(_ presentations: NodePresentations) { self.presentations = presentations }
    }

    /// Every NodePresentations alive, so the host's close of a window reaches the ones below
    /// template rows and toolbar items too, which are not child nodes (RenderNode.takeDownPresentations).
    private static var live: [ObjectIdentifier: WeakPresentations] = [:]

    /// The attached nodes at or below `ancestor` that declare a presentation, a node before those
    /// below it.
    static func nodes(below ancestor: RenderNode) -> [RenderNode] {
        live.values.compactMap { $0.presentations?.node }.filter { $0.isAttached && $0.isDescendant(of: ancestor) }
            .sorted { $0.depth < $1.depth }
    }

    /// The presentations `node`'s element declares; nil when it declares none.
    static func make(for node: RenderNode) -> NodePresentations? {
        let kinds = Kind.allCases.filter { node.element.subviews?[$0.subviewKey] is any ActionUIElementBase }
        return kinds.isEmpty ? nil : NodePresentations(node: node, kinds: kinds)
    }

    isolated deinit {
        Self.live[ObjectIdentifier(self)] = nil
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
        Self.live[ObjectIdentifier(self)] = WeakPresentations(self)
        if kinds.contains(.popover), node.element.type != "Button" {
            addClickToggle(node)
        }
    }

    /// Which presentations the states ask for: a tracked read, made in the node's sync. In a template
    /// row the states are in the window's holder for the row (ViewModel.presentationModel).
    func requested() -> Set<Kind> {
        guard let node else { return [] }
        return Set(kinds.filter { node.model.presentationModel.states[$0.stateKey] as? Bool ?? false })
    }

    /// Shows what `requested` holds and takes down the rest (after the node's sync). A presentation
    /// a row node left behind for the row's own write is taken over, its content made for the new data.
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

    /// Everything this node shows comes down, no action fires, the states stay (the host closes the
    /// window: RenderNode.takeDownPresentations).
    func detach() {
        for kind in Array(shown.keys) where shown[kind]?.owner === self {
            close(kind, fireDismiss: false)
        }
    }

    /// The node left the tree. Outside a template row, or with its container leaving too (the container
    /// removed, its window closing), as detach: no action, the states kept, as for any element. A row
    /// that left its still-attached container, by why it left:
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

    /// The root of `kind`'s tree while it is shown.
    func root(_ kind: Kind) -> RenderNode? { shown[kind]?.root }
    /// The AdwDialog or GtkPopover of `kind` while it is shown.
    func widget(_ kind: Kind) -> WidgetPointer? { shown[kind]?.widget.widget }

    // MARK: Showing

    private func show(_ kind: Kind) {
        // Attached: an action fired earlier in the same apply may have taken the node out.
        guard let node, node.isAttached,
              let element = node.element.subviews?[kind.subviewKey] as? any ActionUIElementBase else { return }
        // Less-trusted content presents no sheet, cover or popover of its own over the window.
        guard LinkTrust.allowsLoggingOnce(.presentModal, what: "presenting a sheet, cover or popover", node) else { return }
        guard gtk_widget_get_root(node.outerWidget) != nil else {
            ActionUIModel.shared.logger.log("NodePresentations: element \(node.element.id) is not in a window; its \(kind.subviewKey) is not shown", .warning)
            return
        }
        guard let root = makeRoot(kind, element, node) else { return }

        let widget: OwnedObject
        if kind == .popover {
            widget = OwnedObject(retaining: gtk_popover_new()!)
            let popover: UnsafeMutablePointer<GtkPopover> = widget.typed()
            gtk_popover_set_position(popover, Self.position(BaseModifiers(node.properties).popoverArrowEdge))
            let current = Shown(widget: widget, root: root, owner: self)
            shown[kind] = current
            placePopover(current, root, on: node)
        } else {
            // Sized by its content's natural size (the header bar's included), as AdwDialog does.
            widget = OwnedObject(retaining: UnsafeMutableRawPointer(adw_dialog_new()!))
            let dialog: UnsafeMutablePointer<AdwDialog> = widget.typed()
            let toolbar = adw_toolbar_view_new()!
            if let line = WindowSubtitle.line(overWindowOf: node.outerWidget) {
                adw_toolbar_view_add_top_bar(OpaquePointer(toolbar), line)
            }
            var header: UnsafeMutablePointer<GtkWidget>?
            if !root.isWindowRoot {
                let bar = adw_header_bar_new()!
                adw_toolbar_view_add_top_bar(OpaquePointer(toolbar), bar)
                header = bar
            }
            adw_dialog_set_child(dialog, toolbar)
            let current = Shown(widget: widget, root: root, owner: self, toolbar: toolbar, header: header)
            shown[kind] = current
            placeDialogContent(kind, current, root)
            adw_dialog_present(dialog, node.outerWidget)
        }
    }

    /// The tree of `kind`'s subview `element`, synced: with the element's view model, or in a
    /// template row with one made for the row (its "$1"... filled in from the row, its actions
    /// naming the container and the row), as the row's own children are.
    private func makeRoot(_ kind: Kind, _ element: any ActionUIElementBase, _ node: RenderNode) -> RenderNode? {
        let model: ViewModel
        if let context = node.model.templateContext {
            model = RenderNode.templateModel(element, context, windowModel: node.windowModel)
        } else if let registered = node.windowModel.viewModels[element.id] {
            model = registered
        } else {
            ActionUIModel.shared.logger.log("NodePresentations: no view model for the \(kind.subviewKey) element \(element.id) in window \(node.windowUUID)", .error)
            return nil
        }
        let root = RenderNode(element: element, model: model, windowModel: node.windowModel, parent: nil)
        // A NavigationStack in a sheet brings the dialog's header bars itself (its pages').
        root.isWindowRoot = kind != .popover && AdwaitaWindow.headerBarTypes.contains(element.type)
        root.sync()
        return root
    }

    /// Puts `root` in the popover, the popover on `node`'s box, and pops it up; "closed" reports to
    /// these presentations.
    private func placePopover(_ current: Shown, _ root: RenderNode, on node: RenderNode) {
        let popover: UnsafeMutablePointer<GtkPopover> = current.widget.typed()
        gtk_popover_set_child(popover, root.outerWidget)
        // Content with nothing to focus (text, an image) takes the focus itself, as a popover
        // does on macOS: the keyboard is in the popover, so Escape closes it, and GTK's focus
        // code, which expects a widget to focus, logs no critical.
        if !Self.hasFocusableWidget(root.outerWidget) {
            gtk_widget_set_focusable(root.outerWidget, 1)
        }
        gtk_widget_set_parent(current.widget.widget, node.outerWidget)
        connectSignal(current.widget.pointer, "closed", .instanceOnly) { [weak self] in
            self?.closedByUser(.popover, root: root)
        }
        gtk_popover_popup(popover)
    }

    /// Puts `root` in the dialog below its header bar; "closed" reports to these presentations.
    private func placeDialogContent(_ kind: Kind, _ current: Shown, _ root: RenderNode) {
        guard let toolbar = current.toolbar else { return }
        if let header = current.header {
            // The presented view's toolbars show in it.
            root.screenBar = ScreenBar(header: header, toolbarView: toolbar)
        }
        ToolbarContent.set(OpaquePointer(toolbar), root.outerWidget)
        connectSignal(current.widget.pointer, "closed", .instanceOnly) { [weak self] in
            self?.closedByUser(kind, root: root)
        }
    }

    /// Takes over a presentation the row's node left behind when the row's own control wrote the
    /// row (nodeLeft): the content is made again for the row's new data, a popover moves onto this
    /// node's box. The dialog stays on screen (it is the window's, not the old box's).
    private func adopt(_ kind: Kind, _ current: Shown) {
        guard let node, node.isAttached,
              let element = node.element.subviews?[kind.subviewKey] as? any ActionUIElementBase,
              let root = makeRoot(kind, element, node) else { return }
        let old = current.root
        current.root = root
        current.owner = self
        old.detach()
        if kind == .popover {
            // Its old box may be gone already, which unparented it (the closed it reported then
            // belonged to no one).
            if gtk_widget_get_parent(current.widget.widget) != nil {
                gtk_widget_unparent(current.widget.widget)
            }
            placePopover(current, root, on: node)
        } else {
            placeDialogContent(kind, current, root)
        }
    }

    /// Whether `widget` or a widget in it can take the keyboard focus. An invisible or insensitive
    /// widget, or one with can-focus false (a hidden or disabled element's), keeps it from all of
    /// its descendants.
    static func hasFocusableWidget(_ widget: WidgetPointer) -> Bool {
        guard gtk_widget_get_visible(widget) != 0, gtk_widget_get_sensitive(widget) != 0,
              gtk_widget_get_can_focus(widget) != 0 else { return false }
        if gtk_widget_get_focusable(widget) != 0 {
            return true
        }
        return Gtk.Widget(widget).children.contains { hasFocusableWidget($0.pointer) }
    }

    /// The GtkPopover position for SwiftUI's arrow edge, the edge of the element the arrow is at:
    /// the popover is on that side (measured on macOS 27: top above the element, bottom below,
    /// leading before it, trailing after).
    static func position(_ arrowEdge: BaseModifiers.EdgeName) -> GtkPositionType {
        let rightToLeft = gtk_widget_get_default_direction() == GTK_TEXT_DIR_RTL
        switch arrowEdge {
        case .top: return GTK_POS_TOP
        case .bottom: return GTK_POS_BOTTOM
        case .leading: return rightToLeft ? GTK_POS_RIGHT : GTK_POS_LEFT
        case .trailing: return rightToLeft ? GTK_POS_LEFT : GTK_POS_RIGHT
        }
    }

    // MARK: Closing

    /// "closed": the user closed it (a presentation the node closed itself is no longer in `shown`).
    private func closedByUser(_ kind: Kind, root: RenderNode) {
        guard let current = shown[kind], current.root === root, current.owner === self else { return }
        takeDown(kind, current)
        guard let node else { return }
        node.model.presentationModel.states[kind.stateKey] = false
        fireDismiss(kind, node)
    }

    private func close(_ kind: Kind, fireDismiss: Bool) {
        guard let current = shown[kind] else { return }
        takeDown(kind, current)
        if kind == .popover {
            gtk_popover_popdown(current.widget.typed())
        } else {
            adw_dialog_force_close(current.widget.typed())
        }
        if fireDismiss, let node {
            self.fireDismiss(kind, node)
        }
    }

    /// Forgets the presentation (so its "closed" changes nothing) and detaches its tree.
    private func takeDown(_ kind: Kind, _ current: Shown) {
        shown[kind] = nil
        current.root.detach()
        if kind == .popover {
            // Unparented once closed; a popover keeps its parent's reference until then. Held until
            // then too: a box disposed meanwhile (its node released) unparents and frees it.
            let popover = current.widget.widget
            g_object_ref(popover)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if gtk_widget_get_parent(popover) != nil {
                        gtk_widget_unparent(popover)
                    }
                    g_object_unref(popover)
                }
            }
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
        ActionUIModel.shared.actionHandler(actionID, windowUUID: node.windowUUID, viewID: row?.parentID ?? node.element.id,
                                           viewPartID: row?.rowIndex ?? 0, origin: LinkTrust.origin(node))
    }

    // MARK: A click on an element other than a Button

    private func addClickToggle(_ node: RenderNode) {
        let click = gtk_gesture_click_new()!
        connectUserSignal(UnsafeMutableRawPointer(click), "released", .press) { [weak node] in
            guard let node else { return }
            let flags = node.model.presentationModel
            let willShow = !(flags.states[Kind.popover.stateKey] as? Bool ?? false)
            flags.states[Kind.popover.stateKey] = willShow
            if willShow, let actionID = BaseModifiers(node.properties).popoverActionID, !actionID.isEmpty {
                let row = node.model.templateContext
                ActionUIModel.shared.actionHandler(actionID, windowUUID: node.windowUUID, viewID: row?.parentID ?? node.element.id,
                                                   viewPartID: row?.rowIndex ?? 0, origin: LinkTrust.origin(node))
            }
        }
        gtk_widget_add_controller(node.outerWidget, click)
    }
}
