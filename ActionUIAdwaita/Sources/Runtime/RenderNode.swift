// Sources/Runtime/RenderNode.swift
/*
 One element instance in a window's render tree: the element, its view model, its renderer, the
 widget the renderer made, and the ModifierBox around it, which applies the base modifiers and is
 what the parent lays out.

 Syncing a node runs its renderer's update inside UpdateGuard (so the signals GTK emits for the
 renderer's own widget changes reach no action) and inside withObservationTracking (so a change to
 anything the update read marks the node dirty, and SyncScheduler syncs it again). The sheet,
 full-screen cover and popover an element declares (NodePresentations) follow its view model's
 visibility states, read in the same sync. Its toolbar (NodeToolbar) shows in the header bar of its
 screen (ScreenBar).

 Ownership: a node keeps a reference on its widget and its box, so they live as long as the node even
 when GTK drops its own (a closed window); a parent keeps its child nodes; the window keeps the
 root. Closures handed to GTK capture nodes weakly. A node that leaves the tree is detached: its
 widget is unparented and a pending sync of it is skipped.
*/

import CAdwaita
import Observation

@MainActor
public final class RenderNode {
    public let element: any ActionUIElementBase
    public let model: ViewModel
    let windowModel: WindowModel
    private(set) weak var parent: RenderNode?
    /// Set for a background or overlay view's node (NodeDecorations), whose parent is the element it
    /// decorates: it inherits only what SwiftUI's modifier order gives it.
    let decoration: DecorationMarker.Place?
    /// The number of ancestors: SyncScheduler syncs parents before children.
    let depth: Int
    let renderer: any ActionUIAdwaitaRenderer.Type
    /// The renderer's widget, whose reference the node holds (released with the node, or when the
    /// widget is replaced). Set at the end of init: makeWidget receives the node itself, so a
    /// renderer can connect signals that capture it. Replaced when the renderer's widgetKind
    /// changes.
    var widget: WidgetPointer! { ownedWidget?.widget }
    private var ownedWidget: OwnedObject?
    /// The renderer's widgetKind when `widget` was made: the kind makeWidget makes.
    private(set) var widgetKind = 0
    /// The ModifierBox holding `widget`: what a parent places among its children. The node holds its
    /// reference too.
    var outerWidget: WidgetPointer! { ownedOuterWidget?.widget }
    private var ownedOuterWidget: OwnedObject?
    /// False once the node has left the tree.
    private(set) var isAttached = true
    /// True once the node has synced.
    private(set) var hasSynced = false
    /// Set for a node made for an element the host inserted at run time into a node shown before
    /// (not for what the inserted element holds, nor in a List): its first sync plays the
    /// element's insertion transition, as SwiftUI's withAnimation around the insert does.
    private var entersWithTransition = false
    /// The inherited base modifiers, with what the renderer adds (a Form's inForm; Environment),
    /// computed at the start of each sync.
    private(set) var environment = Environment()
    /// The environment inherited at the last sync (inheritedEnvironment): a change in it re-syncs
    /// the background and overlay views, which inherit the parent's environment, not this node's.
    private var lastInheritedEnvironment = Environment()
    /// The child nodes, keyed by element id.
    private(set) var childNodes: [Int: RenderNode] = [:]
    /// Child nodes made during this node's sync, synced after it, outside its observation
    /// tracking: what a child reads must mark the child dirty, not its parent.
    private var unsyncedChildren: [RenderNode] = []
    /// The sheet, full-screen cover and popover the element declares; nil when it declares none.
    private(set) var presentations: NodePresentations?
    /// The toolbar the element declares, shown in its screen's header bar; nil when it declares none.
    private(set) var toolbar: NodeToolbar?
    /// The context menu the element declares, opened on a right click; nil when it declares none.
    private(set) var contextMenu: NodeContextMenu?
    /// The background and overlay views the element declares; nil when it declares neither.
    private(set) var decorations: NodeDecorations?
    /// True when NodeAppearance watches the box for the element's onAppearActionID and
    /// onDisappearActionID.
    private var watchesAppearance = false
    /// The persistent toolbar of the navigation container this node is a screen of, set by the
    /// container before the node's first sync (NodeToolbar.persistent(on:items:)).
    var persistentToolbar: NodeToolbar? {
        didSet {
            guard persistentToolbar !== oldValue else { return }
            oldValue?.detach()
            SyncScheduler.shared.markDirty(self)
        }
    }
    /// The header bar of the screen this node is the root of (a page's, a column's, a window's), set
    /// by whoever made the bar. Setting it shows the toolbars of the nodes below in it.
    package var screenBar: ScreenBar? {
        didSet { markToolbarsDirty() }
    }
    /// True for the root of a window's content, and for a NavigationStack at the root of a dialog
    /// (set before the first sync): a NavigationStack there takes the window's or the dialog's place
    /// for a header bar.
    var isWindowRoot = false
    /// True for the node whose header bar carries the window's primary menu (AppCommands) because
    /// the window shows none of its own: a NavigationStack or NavigationSplitView that is a window's
    /// content, and from a split view the column carrying the menu when that is a
    /// NavigationStack. The application sets it on a window's content after the first sync, so a
    /// change syncs the node again.
    package var showsPrimaryMenu = false {
        didSet {
            if showsPrimaryMenu != oldValue {
                SyncScheduler.shared.markDirty(self)
            }
        }
    }

    /// True for a window's NavigationStack or NavigationSplitView whose content needs more height than
    /// the screen has (WindowAssembly): the content of each of its screens and columns scrolls under
    /// its header bar, which stays in place (ToolbarContent). Passed on to a screen or column that
    /// brings header bars of its own. Set after the first sync, so a change syncs the node again.
    var scrollsUnderHeaderBars = false {
        didSet {
            if scrollsUnderHeaderBars != oldValue {
                SyncScheduler.shared.markDirty(self)
            }
        }
    }

    public var windowUUID: String { windowModel.windowUUID }

    /// What an add-on's element keeps for this instance (ActionUIAdwaitaElement), set in makeWidget and
    /// released with the node. Built-in renderers attach theirs to the widget.
    public var state: AnyObject?

    /// In a template row, the id the window keeps this node's own content by (showContent): the rows' nodes share
    /// their element's id. Nil until it shows some.
    var rowContentID: Int?

    /// The environment this node inherits: its parent's; a background or overlay view's from its
    /// element (NodeDecorations.environment).
    private var inheritedEnvironment: Environment {
        guard let parent else { return Environment() }
        guard let decoration else { return parent.environment }
        return NodeDecorations.environment(for: decoration, of: parent)
    }

    /// The element's current properties: its view model's store once seeded. A tracked read.
    public var properties: [String: Any] {
        ActionUIRegistry.shared.currentProperties(element: element, model: model)
    }

    /// The element with the subviews inserted or removed at run time merged in. A tracked read.
    var effectiveElement: any ActionUIElementBase {
        ActionUIRegistry.shared.applyDynamicSubviews(to: element, model: model)
    }

    /// The base modifiers the box applies: all of them, less those the element applies itself
    /// (ActionUIElementSpec.handledBaseModifiers). It still reads those in its own properties.
    private func baseModifiers(_ properties: [String: Any]) -> BaseModifiers {
        BaseModifiers(ActionUIRegistry.shared.baseModifierProperties(properties, forElementType: element.type))
    }

    /// The elements in one of the effective element's subview lists ("children", "rows"). A
    /// tracked read.
    func subviews(_ key: String) -> [any ActionUIElementBase] {
        effectiveElement.subviews?[key] as? [any ActionUIElementBase] ?? []
    }

    /// Whether the element is out of the layout (its `collapsed` property): its box is not visible, so
    /// its container gives it no place and no spacing, as an EmptyView's, and nothing of it is drawn,
    /// read or reached. Set by sync, before the renderer's update.
    private(set) var isCollapsed = false

    /// Makes the node and its widget; the caller syncs it (sync) once it is placed.
    init(element: any ActionUIElementBase, model: ViewModel, windowModel: WindowModel, parent: RenderNode?,
         decoration: DecorationMarker.Place? = nil) {
        self.element = element
        self.decoration = decoration
        self.model = model
        self.windowModel = windowModel
        self.parent = parent
        self.depth = parent.map { $0.depth + 1 } ?? 0
        self.renderer = ActionUIRegistry.shared.adwaitaRenderer(forElementType: element.type)
        // As sync computes it, so a widget kind that depends on the environment (a TextField in a
        // Form) is made right the first time; sync recomputes it under observation. Untracked: a
        // child is made during its parent's sync, whose observation would take these reads as the
        // parent's.
        UntrackedReads.perform {
            let modifiers = baseModifiers(ActionUIRegistry.shared.currentProperties(element: element, model: model))
            self.lastInheritedEnvironment = inheritedEnvironment
            self.environment = renderer.environment(lastInheritedEnvironment.applying(modifiers))
            self.widgetKind = renderer.widgetKind(self)
            self.isCollapsed = modifiers.collapsed
        }
        let widget = renderer.makeWidget(self)
        // GTK's floating references become the node's own.
        ownedWidget = OwnedObject(retaining: widget)
        ownedOuterWidget = OwnedObject(retaining: ModifierBox.wrap(widget))
        if isCollapsed {
            // Before it is placed: in a window on screen it would appear, and its children, until its first sync.
            Gtk.Widget(outerWidget).isVisible = false
        }
        // Before the pointer's handlers, which cover the overlay view too (NodeDecorations.pointerAreas).
        decorations = NodeDecorations.make(for: self)
        presentations = NodePresentations.make(for: self)
        toolbar = NodeToolbar.make(for: self)
        contextMenu = NodeContextMenu.make(for: self)
        watchesAppearance = NodeAppearance.watch(self)
        NodeHover.watch(self)
        NodeDrop.watch(self)
    }

    isolated deinit {
        // Released here, on the main actor (GTK's thread), the box before the widget it holds.
        ownedOuterWidget = nil
        ownedWidget = nil
    }

    // MARK: Syncing

    /// Syncs the node again soon, for a change the model cannot report: an image an add-on's element
    /// asked for has arrived. Does nothing once the node has left the tree, so what holds the node
    /// may call it after the window closed.
    public func setNeedsUpdate() {
        SyncScheduler.shared.markDirty(self)
    }

    /// Whether this node and every node above it are attached. detach does not reach a template
    /// row: its container keeps it, not childNodes, and its box's unmap still reports its
    /// disappearance (NodeAppearance), so it goes out of the tree with the container here.
    private var isInTree: Bool {
        guard isAttached else { return false }
        guard depth > 0 else { return true }
        return parent?.isInTree ?? false
    }

    /// Makes the widget show the model, and watches what that read.
    func sync() {
        guard isInTree else { return }
        let previousEnvironment = environment
        let previousInherited = lastInheritedEnvironment
        let wasCollapsed = isCollapsed
        var requestedPresentations: Set<NodePresentations.Kind> = []
        UpdateGuard.applying {
            withObservationTracking {
                requestedPresentations = presentations?.requested() ?? []
                let modifiers = baseModifiers(properties)
                lastInheritedEnvironment = inheritedEnvironment
                environment = renderer.environment(lastInheritedEnvironment.applying(modifiers))
                let kind = renderer.widgetKind(self)
                if kind != widgetKind {
                    replaceWidget(kind: kind)
                }
                isCollapsed = modifiers.collapsed
                // Before the update: an element that hides its own box (a Link with no URL, an
                // EmptyView) decides after this.
                if wasCollapsed && !isCollapsed {
                    Gtk.Widget(outerWidget).isVisible = true
                }
                renderer.update(widget, self)
                toolbar?.update()
                contextMenu?.update()
                persistentToolbar?.update()
                decorations?.update(modifiers)
                // The parent filters its own children's boxes only, not its decorations or toolbar
                // items, which have it as their parent too.
                let boxModifiers = renderer.boxModifiers(modifiers)
                let childOf = parent.flatMap { $0.childNodes[element.id] === self ? $0 : nil }
                ModifierBox.update(outerWidget, self, childOf.map { $0.renderer.childBoxModifiers(boxModifiers) } ?? boxModifiers)
                // A changed zIndex sorts the parent's children again (ZOrder); a background or
                // overlay view's is not applied.
                if decoration == nil, ZOrder.record(boxModifiers.zIndex, on: outerWidget), let parent {
                    SyncScheduler.shared.markDirty(parent)
                }
                if isCollapsed {
                    Gtk.Widget(outerWidget).isVisible = false
                }
            } onChange: { [weak self] in
                // The model is main-actor isolated, so changes, and this call, happen on the
                // main thread, before the new value is stored.
                MainActor.assumeIsolated {
                    guard let self else { return }
                    SyncScheduler.shared.markDirty(self)
                }
            }
        }
        if isCollapsed != wasCollapsed {
            // Every widget above it: GTK's own resize stops at one it has not measured since the last
            // (a Group's child box around a collapsed child, which its stack leaves out).
            var ancestor = gtk_widget_get_parent(outerWidget)
            while let current = ancestor {
                gtk_widget_queue_resize(current)
                ancestor = gtk_widget_get_parent(current)
            }
            // A List has no row for a collapsed child, so it places its rows again.
            if let parent {
                SyncScheduler.shared.markDirty(parent)
            }
        }
        let created = unsyncedChildren
        unsyncedChildren = []
        // A changed environment reaches the existing children (new ones compute theirs below);
        // the background and overlay views inherit the parent's environment with some of this
        // node's settings (NodeDecorations.environment), whose changes their own sync tracks, so a
        // change in the inherited environment reaches them though this node's may stay the same.
        // A set: a linear search per child is quadratic in a wide container's first sync.
        let environmentChanged = environment != previousEnvironment
        if environmentChanged || lastInheritedEnvironment != previousInherited {
            let new = Set(created.map(ObjectIdentifier.init))
            let inheriting = environmentChanged ? Array(childNodes.values) + (toolbar?.nodes ?? []) + (persistentToolbar?.nodes ?? []) : []
            for child in inheriting + (decorations?.nodes ?? [])
            where !new.contains(ObjectIdentifier(child)) {
                SyncScheduler.shared.markDirty(child)
            }
        }
        hasSynced = true
        for child in created {
            child.sync()
        }
        // After the children, outside the observation: the presentations' trees track their own reads.
        presentations?.apply(requestedPresentations)
    }

    /// Puts a new widget of `kind` from the renderer in the box, in place of the current one. The
    /// update that follows makes it show the model, and ModifierBox's update, which compares with
    /// the widget itself, applies the base modifiers to it. Child boxes in the old widget are taken
    /// out; the update puts them in the new one.
    private func replaceWidget(kind: Int) {
        widgetKind = kind
        // Made while `widget` is still the old one, as before the node owned it through OwnedObject.
        let new = renderer.makeWidget(self)
        // The old widget's reference, released when this returns (at the end of the scope, not at
        // its last use), after the widget left its box.
        guard let old = ownedWidget.take() else { return }
        // Set before the new widget is placed, so signals its mapping emits see it.
        ownedWidget = OwnedObject(retaining: new)
        for child in childNodes.values where gtk_widget_is_ancestor(child.outerWidget, old.widget) != 0 {
            gtk_widget_unparent(child.outerWidget)
        }
        if let content = ModifierBox.content(of: outerWidget) {
            gtk_widget_unparent(old.widget)
            gtk_widget_set_parent(new, content)
        }
    }

    // MARK: Children

    /// The child node for `element`: the existing one with its id, or a new one with the element's
    /// view model, synced right after this node's sync. Containers reconcile their children through
    /// syncChildren, also a container of one child, so a child that leaves is taken out.
    func childNode(for element: any ActionUIElementBase) -> RenderNode {
        if let existing = childNodes[element.id] {
            return existing
        }
        let child = RenderNode(element: element, model: childModel(for: element), windowModel: windowModel, parent: self)
        // SwiftUI's List substitutes its own row animation for its rows (none on macOS), also in a
        // Section or Group of the List, so they play no transition; an inserted List plays its own.
        // Inserted into this node: a node made later for what an inserted element holds (a
        // destination pushed on its NavigationStack) plays none.
        let isListRow = self.element.type == "List"
            || ((self.element.type == "Section" || self.element.type == "Group") && parent?.element.type == "List")
        child.entersWithTransition = hasSynced && !isListRow
            && windowModel.wasDynamicallyInserted(element.id, into: self.element.id)
        childNodes[element.id] = child
        unsyncedChildren.append(child)
        return child
    }

    /// Whether this sync plays the insertion transition (once: the first sync after the insert).
    func takeEntrance() -> Bool {
        defer { entersWithTransition = false }
        return entersWithTransition
    }

    /// A node for `element`, with a view model as a child's, that is not one of the child nodes: a
    /// toolbar item's content, kept by NodeToolbar. Synced right after this node's sync, like a new
    /// child; its keeper detaches it.
    func auxiliaryNode(for element: any ActionUIElementBase, decoration: DecorationMarker.Place? = nil) -> RenderNode {
        let node = RenderNode(element: element, model: childModel(for: element), windowModel: windowModel, parent: self,
                              decoration: decoration)
        unsyncedChildren.append(node)
        return node
    }

    /// The view model of a node made for `element` below this one: its registered one, or inside a
    /// template row one of its own.
    private func childModel(for element: any ActionUIElementBase) -> ViewModel {
        // The content a template row's node shows (showContent) is no blueprint: it has view models in the window.
        if let rowContentID, windowModel.loadedSubViewIDs[rowContentID]?.contains(element.id) == true,
           let registered = windowModel.viewModels[element.id] {
            return registered
        } else if let context = model.templateContext {
            // Inside a template row: the child is a blueprint too, shown with the row's data in a view
            // model of its own, as on Apple (TemplateHelper).
            return Self.templateModel(element, context, windowModel: windowModel)
        } else if let registered = windowModel.viewModels[element.id] {
            return registered
        }
        ActionUIModel.shared.logger.log("RenderNode: no view model for element \(element.id) (\(element.type)) in window \(windowUUID); rendering it with an empty one", .warning)
        return ViewModel()
    }

    /// A node for one row of a template container: `template` shown with the row's data, in a view
    /// model of its own whose TemplateContext names this node as the parent (the id actions report)
    /// and the row's index and data. Synced right after this node's sync, like a new child. The
    /// container keeps it, not childNodes (every row has the template's ids), and detaches it when
    /// its row goes.
    func templateRowNode(_ template: any ActionUIElementBase, row: [String], rowIndex: Int) -> RenderNode {
        let node = lazyTemplateRowNode(template, row: row, rowIndex: rowIndex)
        unsyncedChildren.append(node)
        return node
    }

    /// A node for one row of a lazy stack's template (LazyRows), made outside this node's sync as
    /// the row comes into view: as templateRowNode's, but not queued to sync after this node's sync
    /// (it may be let go before that sync comes, and the queue would keep it); the caller places its
    /// box and syncs it at once.
    func lazyTemplateRowNode(_ template: any ActionUIElementBase, row: [String], rowIndex: Int) -> RenderNode {
        let context = TemplateContext(parentID: element.id, rowIndex: rowIndex, row: row)
        return RenderNode(element: template, model: Self.templateModel(template, context, windowModel: windowModel), windowModel: windowModel, parent: self)
    }

    /// A template instance's view model: the element's properties with the row's data substituted. A
    /// carrier of a sheet, cover or popover keeps its shown flags, and what it has on screen, in the
    /// window's holder for the row (WindowModel.rowPresentationModel), not in this model: the row's
    /// node is made again when its data changes, and for the row's own write the new node takes the
    /// open sheet over (NodePresentations).
    static func templateModel(_ element: any ActionUIElementBase, _ context: TemplateContext, windowModel: WindowModel) -> ViewModel {
        let model = ViewModel()
        model.templateContext = context
        if NodePresentations.Kind.allCases.contains(where: { element.subviews?[$0.subviewKey] is any ActionUIElementBase }) {
            model.presentationHolder = windowModel.rowPresentationModel(elementID: element.id, context: context)
        }
        model.seedProperties(TemplateHelper.instanceProperties(of: element, row: context.row, logger: ActionUIModel.shared.logger))
        return model
    }

    /// Reconciles the child nodes with `elements`, keyed by element id, in order. `insert` places a
    /// child's widget at an index among the container's children (also for a child already
    /// there, which may have moved); `remove` takes a removed child's widget out. Removed nodes are
    /// detached and dropped.
    func syncChildren(_ elements: [any ActionUIElementBase],
                      insert: (RenderNode, Int) -> Void,
                      remove: (RenderNode) -> Void) {
        let kept = Set(elements.map(\.id))
        // A child whose id now has another view model was removed and an element inserted under
        // its id before this sync (one turn): it is replaced, not reused.
        for (id, child) in childNodes where !kept.contains(id) || child.isReplaced {
            remove(child)
            child.detach()
            childNodes[id] = nil
        }
        for (index, element) in elements.enumerated() {
            insert(childNode(for: element), index)
        }
    }

    /// True when the window has another view model for this node's element id.
    private var isReplaced: Bool {
        // A template instance's model is its own; the id may name the blueprint's registered one.
        guard model.templateContext == nil else { return false }
        guard let registered = windowModel.viewModels[element.id] else { return false }
        return registered !== model
    }

    /// Marks this node and its descendants as out of the tree.
    func detach() {
        // Once: a closing window's tree is detached again when it is released.
        if isAttached && watchesAppearance {
            NodeAppearance.left(self)
        }
        isAttached = false
        presentations?.nodeLeft()
        toolbar?.detach()
        persistentToolbar?.detach()
        contextMenu?.detach()
        decorations?.detach()
        if let rowContentID {
            windowModel.removeSubViewModels(of: rowContentID)
        }
        for child in childNodes.values {
            child.detach()
        }
    }

    /// The screen bar of this node or of the nearest node above it that has one.
    var nearestScreenBar: ScreenBar? {
        var current: RenderNode? = self
        while let node = current {
            if let bar = node.screenBar {
                return bar
            }
            current = node.parent
        }
        return nil
    }

    /// Syncs again the nodes from this one down that declare a toolbar: their screen bar changed.
    /// Also those below template rows and toolbar items, which are not child nodes (NodeToolbar
    /// keeps the list).
    private func markToolbarsDirty() {
        for node in NodeToolbar.nodes(below: self) {
            SyncScheduler.shared.markDirty(node)
        }
    }

    /// Whether `ancestor` is this node or one above it.
    func isDescendant(of ancestor: RenderNode) -> Bool {
        var current: RenderNode? = self
        while let node = current {
            if node === ancestor {
                return true
            }
            current = node.parent
        }
        return false
    }

    /// Takes down the presentations of this node and its descendants, as detach does (no action,
    /// the states stay), the nodes staying in the tree: the host closes the window, which
    /// AdwDialogHost would answer by closing a sheet instead.
    package func takeDownPresentations() {
        // Template rows and toolbar items are not child nodes: the live presentations are walked.
        for node in NodePresentations.nodes(below: self) {
            node.presentations?.detach()
        }
    }

    /// Shows again what the states of this node and its descendants ask for, after
    /// takeDownPresentations (a window that did not close after all).
    package func restorePresentations() {
        for node in NodePresentations.nodes(below: self) {
            if let presentations = node.presentations {
                presentations.apply(presentations.requested())
            }
        }
    }

    // MARK: Actions

    /// Fires `actionID` for this element, unless a renderer update is running (user signals only).
    func fire(_ actionID: String?, viewPartID: Int = 0, context: Any? = nil) {
        guard let actionID, !actionID.isEmpty, !UpdateGuard.isApplying else { return }
        // Judged by the content the element belongs to (a template row's by its container's).
        ActionUIModel.shared.actionHandler(actionID, windowUUID: windowUUID, viewID: element.id,
                                           viewPartID: viewPartID, context: context, origin: LinkTrust.origin(self))
    }
}
