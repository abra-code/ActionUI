// Core/Common/WindowModel.swift
#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import Observation

/*
 WindowModel manages the state for a single window, including its root element and associated view models.
*/

@MainActor @Observable
final class WindowModel {
    var element: (any ActionUIElementBase)?
    // Not observed: a view reaches a child's model through here while rendering, and structural
    // changes re-render the parent through its model's `dynamicSubviews`.
    @ObservationIgnored var viewModels: [Int: ViewModel] = [:]
    /// Maps a LoadableView's element ID to set of child view IDs it loaded
    @ObservationIgnored var loadedSubViewIDs: [Int: Set<Int>] = [:]
    /// What each LoadableView loaded, by its element ID, so that drawing it again shows that content
    /// and not a new load, which would drop the values the app set (ActionUIContentLoader.loadedContent).
    /// Kept and forgotten together with loadedSubViewIDs.
    @ObservationIgnored var loadedContents: [Int: LoadedContent] = [:]
    @ObservationIgnored private var lastLoad = 0
    /// The source each LoadableView shows now, where its renderer notes it (showSource), by its element ID.
    @ObservationIgnored private(set) var shownSources: [Int: ActionUIContentLoader.Source] = [:]
    /// Maps a parentID to the set of view IDs inserted at runtime via insertElement / insertRow.
    /// Used so the parent's bookkeeping survives subsequent removes and so a parent's removal
    /// can cascade-clean its dynamic descendants.
    @ObservationIgnored var dynamicallyInsertedIDs: [Int: Set<Int>] = [:]
    /// The presentation flags of template rows whose model the renderer builds again on every render
    /// (Apple), by container, row and carrier element: see rowPresentationModel.
    @ObservationIgnored private var rowPresentations: [RowPresentationKey: ViewModel] = [:]
    /// Active window-level modal (sheet or fullScreenCover). Set by ActionUIModel.presentModal.
    var windowModal: WindowModal? = nil
    /// Active window-level dialog (alert or confirmationDialog). Set by ActionUIModel.presentAlert / presentConfirmationDialog.
    var windowDialog: WindowDialog? = nil
    /// Currently visible window-level toast. Set by ActionUIModel.presentToast; cleared by dismissToast.
    var windowToast: WindowToast? = nil
    /// Pending toasts waiting for the current one to dismiss (coalesces rapid posts; shown one at a time).
    @ObservationIgnored var toastQueue: [WindowToast] = []
    let windowUUID: String
    private let logger: any ActionUILogger
    /// When the window's recent LoadableView loads happened, for the load budget
    /// (ActionUIConfiguration.limits.loadBudget). Here, outside the view tree, so rendering again does not reset it.
    /// A monotonic clock, not Date: setting the system clock back must not keep old loads counted. And
    /// SuspendingClock, which like systemUptime does not count time asleep, and is not one of Apple's
    /// required-reason APIs as systemUptime is: the load budget then needs no privacy-manifest reason.
    @ObservationIgnored private var recentLoads: [SuspendingClock.Instant] = []

    /// The largest ActionUI JSON any load takes, in bytes, whoever loads it
    /// (ActionUIConfiguration.limits.maximumJSONSize, 16 MB by default).
    static var maximumJSONSize: Int { ActionUIConfiguration.current.limits.maximumJSONSize }

    init(windowUUID: String, logger: any ActionUILogger) {
        self.windowUUID = windowUUID
        self.logger = logger
    }

    // Load description from JSON or plist data, populating viewModels. `origin` (nil: the host's)
    // goes on every view model it makes. `file`: the JSON file of content that is the host's own (a WindowGroup of the
    // app's), whose folder relative paths start from; with an origin, its file is taken.
    func loadDescription(from data: Data, format: String, origin: JSONContentOrigin? = nil, file: URL? = nil) throws -> ActionUIElement {
        try checkSize(data)
        let folder = RelativeFilePaths.folder(of: origin) ?? file.flatMap { RelativeFilePaths.folder(ofFile: $0.path) }
        let filtered = try applyPlatformFilter(data: data, format: format, folder: folder)
        if format == "json" {
            let element = try JSONDecoder(logger: logger).decode(ActionUIElement.self, from: filtered)
            self.element = element
            self.viewModels = Self.marked(populateViewModels(from: element), origin)
            forgetLoadedContents()
            logger.log("Loaded JSON description for windowUUID: \(windowUUID), element id: \(element.id)", .verbose)
            return element
        } else if format == "plist" {
            let element = try PropertyListDecoder(logger: logger).decode(ActionUIElement.self, from: filtered)
            self.element = element
            self.viewModels = Self.marked(populateViewModels(from: element), origin)
            forgetLoadedContents()
            logger.log("Loaded plist description for windowUUID: \(windowUUID), element id: \(element.id)", .verbose)
            return element
        } else {
            logger.log("Unsupported format: \(format)", .error)
            throw ActionUIError("Unsupported format: \(format)")
        }
    }

    // Refuses ActionUI JSON larger than maximumJSONSize before anything parses it.
    private func checkSize(_ data: Data) throws {
        guard data.count > Self.maximumJSONSize else { return }
        logger.log("Not loading ActionUI JSON of \(data.count) bytes in window \(windowUUID): the most is \(Self.maximumJSONSize)", .error)
        throw ActionUIError("the ActionUI JSON is larger than \(Self.maximumJSONSize / (1024 * 1024)) MB")
    }

    // Counts one LoadableView load against the configuration's load budget, or refuses it when the window has
    // used the budget up in the last span.
    func spendLoad() throws {
        let budget = ActionUIConfiguration.current.limits.loadBudget
        let now = SuspendingClock.now
        // Capped at about 31 million years: Duration.seconds traps above about 1.7e20 s, and the
        // configuration takes any finite span.
        let span = Duration.seconds(min(budget.seconds, 1e15))
        recentLoads.removeAll { now - $0 >= span }
        guard recentLoads.count < budget.loads else {
            logger.log("Not loading a LoadableView in window \(windowUUID): \(budget.loads) loads in \(Int(exactly: budget.seconds).map(String.init) ?? "\(budget.seconds)") s already", .error)
            throw ActionUIError("too many loads in this window")
        }
        recentLoads.append(now)
    }

    // `models`, each given `origin` when there is one (nil leaves them the host's).
    private static func marked(_ models: [Int: ViewModel], _ origin: JSONContentOrigin?) -> [Int: ViewModel] {
        if let origin {
            for model in models.values { model.origin = origin }
        }
        return models
    }

    // Applies PlatformFilter to raw JSON or plist data: parse -> filter -> re-serialize. Relative file paths then
    // start from `folder`, when there is one (RelativeFilePaths).
    // Returns the filtered Data, ready for the typed decoder. Unsupported formats
    // pass through unchanged (caller will fail on its own).
    private func applyPlatformFilter(data: Data, format: String, folder: String? = nil) throws -> Data {
        let filter = PlatformFilter(active: PlatformFilter.runtimeActiveSet, logger: logger)
        switch format {
        case "json":
            let parsed = try JSONValue(parsing: data)
            return Data(try filtered(parsed, by: filter, folder: folder).text().utf8)
        case "plist":
            // A property list holds no null, and ActionUI JSON uses neither its dates nor its
            // data (AnyCodable refuses them too): decoding one throws "Not a JSON value".
            let parsed = try PropertyListDecoder().decode(JSONValue.self, from: data)
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .xml
            return try encoder.encode(filtered(parsed, by: filter, folder: folder))
        default:
            return data
        }
    }

    // The JSON with PlatformFilter applied. The filter works on Swift-native values and
    // returns the same kinds, so converting back cannot fail for parsed JSON.
    private func filtered(_ json: JSONValue, by filter: PlatformFilter, folder: String?) throws -> JSONValue {
        let value = filter.filter(json.anyValue)
        guard let result = JSONValue(any: folder.map { RelativeFilePaths.resolved(value, in: $0) } ?? value) else {
            throw ActionUIError("Platform filter produced a value with no JSON form")
        }
        return result
    }

    // Load description from dictionary, populating viewModels
    func loadDescription(from dict: [String: Any]) throws -> ActionUIElement {
        let filter = PlatformFilter(active: PlatformFilter.runtimeActiveSet, logger: logger)
        let filtered = filter.filter(dict) as? [String: Any] ?? dict
        let element = try ActionUIElement(from: filtered, logger: logger)
        self.element = element
        self.viewModels = populateViewModels(from: element)
        forgetLoadedContents()
        return element
    }

    // Load a sub-view from JSON or plist data without overwriting the root element.
    // When parentID != 0, removes old child models owned by that parent before loading,
    // enabling dynamic content swapping without ID conflicts.
    // `origin` (nil: the host's) goes on the view models merged, not on those of conflicting ids,
    // which are another element's. Less-trusted content whose id is a trusted element's is refused whole.
    func loadSubViewDescription(from data: Data, format: String, parentID: Int = 0, origin: JSONContentOrigin? = nil) throws -> ActionUIElement {
        try checkSize(data)
        try spendLoad()
        // Remove old child models if replacing an existing parent's content
        if parentID != 0 {
            let oldIDs = collectAndRemoveSubViewIDs(for: parentID)
            if !oldIDs.isEmpty {
                var updated = self.viewModels
                for id in oldIDs { updated.removeValue(forKey: id) }
                dropRowPresentations(containerIDs: oldIDs)
                self.viewModels = updated
                logger.log("Removed \(oldIDs.count) old child models for parent \(parentID)", .debug)
            }
        }

        // Decode new element
        let filtered = try applyPlatformFilter(data: data, format: format, folder: RelativeFilePaths.folder(of: origin))
        let subElement: ActionUIElement
        if format == "json" {
            subElement = try JSONDecoder(logger: logger).decode(ActionUIElement.self, from: filtered)
        } else if format == "plist" {
            subElement = try PropertyListDecoder(logger: logger).decode(ActionUIElement.self, from: filtered)
        } else {
            logger.log("Unsupported format: \(format)", .error)
            throw ActionUIError("Unsupported format: \(format)")
        }

        // Populate new ViewModels; ownership is recorded after the merge
        let subViewModels = populateViewModels(from: subElement)

        // Less-trusted content may not share an id with a trusted element already in the window: its
        // element would be drawn with that element's view model and read as trusted. Sharing an id
        // with content as little trusted (two LoadableViews showing one JSON file) gains nothing.
        // Its templates' ids count too: a template row's elements get no view model, but keep the
        // ids their JSON gives them, and a container may find a row's child by its id.
        let lessTrustedIDs = origin?.trust == .lessTrusted ? Set(subViewModels.keys).union(Self.templateIDs(in: subElement)) : []
        if !lessTrustedIDs.isEmpty {
            let taken = lessTrustedIDs.filter(isTrustedElement).sorted()
            if !taken.isEmpty {
                let list = taken.map(String.init).joined(separator: ", ")
                let which = taken.count == 1 ? "id \(list) is" : "ids \(list) are"
                logger.log("Not loading a less-trusted sub-view\(parentID != 0 ? " for parent \(parentID)" : ""): \(which) already in the window", .error)
                throw ActionUIError("id conflict: \(list) already in the window")
            }
        }

        // Merge subViewModels into main viewModels, ensuring no ID conflicts.
        // Build the merged dictionary first, then assign once.
        var merged = self.viewModels
        var mergedIDs: Set<Int> = []
        for (id, viewModel) in subViewModels {
            if merged[id] == nil {
                if let origin { viewModel.origin = origin }
                merged[id] = viewModel
                mergedIDs.insert(id)
            } else {
                logger.log("ID conflict for sub-view \(id); skipping merge", .error)
            }
        }
        self.viewModels = merged
        // Only the ids merged here are this content's: a conflicting id is another element's, whose
        // view model a reload or a removal of this LoadableView must not delete.
        if parentID != 0 {
            loadedSubViewIDs[parentID] = mergedIDs
            lastLoad += 1
            loadedContents[parentID] = LoadedContent(load: lastLoad, element: subElement, origin: origin, lessTrustedIDs: lessTrustedIDs)
        }

        logger.log("Loaded sub-view with element id: \(subElement.id)" + (parentID != 0 ? " for parent \(parentID)" : ""), .debug)
        return subElement
    }

    /// Whether `id` is an element of the window whose content is trusted.
    func isTrustedElement(_ id: Int) -> Bool {
        guard let existing = viewModels[id] else { return false }
        return (existing.origin?.trust ?? .trusted) == .trusted
    }

    /// The content one load gave a LoadableView.
    struct LoadedContent {
        /// Another number for each load in the window.
        let load: Int
        let element: ActionUIElement
        let origin: JSONContentOrigin?
        /// Every id in less-trusted content, its templates' too (empty for trusted content): it is not
        /// shown again once one of them is a trusted element's, as it would not load.
        let lessTrustedIDs: Set<Int>
        /// The source the LoadableView named, and the one the content came from (after redirects), which
        /// decides its trust; nil when the content must not be shown again for a source: data the host
        /// held, or content whose LoadableView has shown another source since.
        var source: (named: ActionUIContentLoader.Source, final: ActionUIContentLoader.Source)?
        /// Whether viewDidLoadActionID was fired for this load.
        var firedViewDidLoad = false
    }

    /// Notes the source the LoadableView `parentID` shows now (nil: none). Content it loaded from
    /// another source is not shown again: a source that comes back is loaded again, also when the one
    /// in between loaded nothing.
    func showSource(_ source: ActionUIContentLoader.Source?, parentID: Int) {
        shownSources[parentID] = source
        if let named = loadedContents[parentID]?.source?.named, named != source {
            loadedContents[parentID]?.source = nil
        }
    }

    private func forgetLoadedContents() {
        loadedSubViewIDs = [:]
        loadedContents = [:]
        shownSources = [:]
    }

    /// Recursively collect all sub-view IDs owned by parentID (and their nested children)
    func collectAndRemoveSubViewIDs(for parentID: Int) -> Set<Int> {
        loadedContents.removeValue(forKey: parentID)
        guard let directChildren = loadedSubViewIDs.removeValue(forKey: parentID) else { return [] }
        var allIDs = directChildren
        for childID in directChildren {
            allIDs.formUnion(collectAndRemoveSubViewIDs(for: childID))
        }
        return allIDs
    }

    /// The ids of the elements in an element's templates, at any depth (a template's own templates
    /// too): those elements get no view model, so the view-model walk does not see them. Negative
    /// ids count as well: decoding renumbers only some of a template's negative ids (not those in
    /// an overlay, a sheet or a context menu, say), so one the JSON gives can be a trusted element's.
    /// The renumbered and generated ones are no view model's id, so they match nothing.
    /// A Chart's annotations count as templates: their views are drawn per mark the same way, from
    /// elements in the chart's description, not its subviews.
    static func templateIDs(in element: any ActionUIElementBase) -> [Int] {
        var ids: [Int] = []
        func walk(_ element: any ActionUIElementBase, inTemplate: Bool) {
            if inTemplate { ids.append(element.id) }
            if let template = element.subviews?["template"] as? any ActionUIElementBase {
                walk(template, inTemplate: true)
            }
            if element.type == "Chart", let description = element.properties["chart"] as? [String: Any] {
                let content = ChartDescription.parse(description, logger: nil).spec.content
                for annotation in ChartSpec.annotationContents(in: content) {
                    walk(annotation, inTemplate: true)
                }
            }
            for child in element.childElements {
                walk(child, inTemplate: inTemplate)
            }
        }
        walk(element, inTemplate: false)
        return ids
    }

    // Recursively populate viewModels for the element and its subviews, returning the populated
    // dictionary. The reads of the new models are not tracked: this can run while a view renders
    // (see UntrackedReads).
    internal func populateViewModels(from element: any ActionUIElementBase) -> [Int: ViewModel] {
        UntrackedReads.perform { populateViewModelsUntracked(from: element) }
    }

    private func populateViewModelsUntracked(from element: any ActionUIElementBase) -> [Int: ViewModel] {
        var targetViewModels: [Int: ViewModel] = [:]
        
        let viewModel = ViewModel()
        viewModel.elementType = element.type
        // The element's properties as loaded become its view model's store
        viewModel.seedProperties(element.properties)
        // Fetch initial value from properties early if the element supports it
        viewModel.value = ActionUIRegistry.shared.getInitialValue(forElementType: element.type, model: viewModel)
        // Fetch initial states from properties early if the element supports it
        viewModel.states = ActionUIRegistry.shared.getInitialStates(forElementType: element.type, model: viewModel)
        targetViewModels[element.id] = viewModel
        
        // A "toolbar" on a navigation container is the deprecated spelling of "persistentToolbar":
        // it was never a screen toolbar on any platform, and the hosts disagreed about what to do
        // with it. Warned here because this walk visits every element exactly once per load - so
        // once per ActionUI JSON, and once more each time a LoadableView or a modal reloads a subtree
        // that contains one, which is the right granularity for "this JSON needs editing".
        if ToolbarHelper.isNavigationContainer(element.type),
           let aliased = element.subviews?["toolbar"] as? [any ActionUIElementBase], !aliased.isEmpty {
            logger.log("Deprecated: 'toolbar' on \(element.type) (id \(element.id), window \(windowUUID)) is treated as 'persistentToolbar' - its items stay in the bar on every screen inside the container. Rename the key to silence this; declare a screen's own toolbar on that screen's element instead.", .warning)
        }

        // And the opposite mistake, which would otherwise be silent: only a navigation container
        // reads "persistentToolbar", so anywhere else the items decode, get view models, and
        // render nothing at all.
        if !ToolbarHelper.isNavigationContainer(element.type),
           let misplaced = element.subviews?["persistentToolbar"] as? [any ActionUIElementBase], !misplaced.isEmpty {
            logger.log("'persistentToolbar' on \(element.type) (id \(element.id), window \(windowUUID)) is ignored - only NavigationStack and NavigationSplitView have screens to keep it on. Use 'toolbar' for this view's own toolbar, or move the key to the enclosing navigation container.", .warning)
        }

        // If this element has a template, initialize states["content"] for data-driven rendering.
        // Do NOT recurse into template children — they are stateless blueprints, not live views.
        if element.subviews?["template"] != nil {
            if viewModel.states["content"] == nil {
                viewModel.states["content"] = [[String]]()
            }
        }

        // Recurse over every named container (children/destinations/toolbar/commands,
        // rows, and all single-child keys incl. overlay/background) via the single
        // shared traversal. "template" is excluded by design (stateless blueprint).
        // ToolbarItem/ToolbarItemGroup content & children are handled automatically
        // because childElements walks them too.
        for child in element.childElements {
            let childViewModels = populateViewModelsUntracked(from: child)
            for (id, childModel) in childViewModels {
                // Two elements of one ActionUI JSON with one id: both are drawn with one view model.
                if targetViewModels[id] != nil {
                    logger.log("Duplicate id \(id) in window \(windowUUID): its elements share one state", .error)
                }
                targetViewModels[id] = childModel
            }
        }

        return targetViewModels
    }

    // Decode JSON/plist for a window-level modal without touching the root element or loadedSubViewIDs.
    // Merges the new ViewModels into the window's pool; IDs are tracked externally by WindowModal.loadedViewIDs
    // so ActionUIModel.dismissModal can clean them up when the modal is dismissed.
    func loadModalDescription(from data: Data, format: String) throws -> ActionUIElement {
        try checkSize(data)
        let filtered = try applyPlatformFilter(data: data, format: format)
        let element: ActionUIElement
        if format == "json" {
            element = try JSONDecoder(logger: logger).decode(ActionUIElement.self, from: filtered)
        } else if format == "plist" {
            element = try PropertyListDecoder(logger: logger).decode(ActionUIElement.self, from: filtered)
        } else {
            logger.log("Unsupported format for modal: \(format)", .error)
            throw ActionUIError("Unsupported format: \(format)")
        }
        let newViewModels = populateViewModels(from: element)
        var merged = self.viewModels
        for (id, vm) in newViewModels {
            if merged[id] == nil {
                merged[id] = vm
            } else {
                logger.log("Modal ID conflict for element \(id); skipping merge", .error)
            }
        }
        self.viewModels = merged
        logger.log("Loaded modal description, element id: \(element.id)", .debug)
        return element
    }

    // MARK: - Runtime structural mutations (insertElement / insertRow / removeElement)
    //
    // These mutate `viewModels[parentID].dynamicSubviews[container]`, which the parent reads while
    // rendering, so the write re-renders the parent with a merged element and the new children
    // list. The static element graph is left untouched — the merge happens in
    // ActionUIRegistry.buildView via applyDynamicSubviews(to:from:).

    /// Runs a structural mutation through the renderer, animated when the inserted/removed
    /// `element` declares a `transition` so the renderer plays it (SwiftUI: `withAnimation`, so the
    /// element's `.transition()` runs). Without a declared transition the change applies instantly
    /// (the gap-#21 default - no behavior change).
    private func runStructuralMutation(animatedFor element: any ActionUIElementBase, _ body: () -> Void) {
        ActionUIRendererHooks.structuralMutation(element.properties["transition"] != nil, body)
    }

    /// Whether the element with `id` was inserted at run time (insertElement, insertRow) into the
    /// element with `parentID` and is still there, itself or inside an element inserted there.
    func wasDynamicallyInserted(_ id: Int, into parentID: Int) -> Bool {
        dynamicallyInsertedIDs[parentID]?.contains(id) == true
    }

    /// Insert an element into a flat container. Returns the inserted element's id.
    func insertElement(_ newElement: ActionUIElement, parentID: Int, container: String, position: InsertPosition) throws -> Int {
        guard let parent = locateElement(byID: parentID) else {
            throw InsertError.parentNotFound(parentID: parentID)
        }
        guard let parentModel = self.viewModels[parentID] else {
            throw InsertError.parentNotFound(parentID: parentID)
        }
        var current = effectiveFlatContainer(for: parent, model: parentModel, container: container)
        let index = try resolveFlatIndex(in: current, position: position, container: container)

        let newIDs = collectAllElementIDs(in: newElement)
        let conflicts = newIDs.intersection(Set(self.viewModels.keys))
        if !conflicts.isEmpty {
            throw InsertError.idConflict(ids: Array(conflicts).sorted())
        }

        current.insert(newElement, at: index)
        // The inserted view's `.transition()` plays only inside an animated transaction, so a
        // transition-bearing element animates its entrance; without one the insert is instant.
        runStructuralMutation(animatedFor: newElement) {
            self.setDynamicContainer(on: parentModel, container: container, value: current)

            let newVMs = self.populateViewModels(from: newElement)
            var merged = self.viewModels
            for (id, vm) in newVMs { merged[id] = vm }
            self.viewModels = merged

            self.dynamicallyInsertedIDs[parentID, default: []].formUnion(Set(newVMs.keys))
        }
        logger.log("Inserted element id \(newElement.id) into parent \(parentID).\(container) at index \(index)", .debug)
        return newElement.id
    }

    /// Insert a row of cells into a `rows` container. Returns the cell ids in order.
    func insertRow(_ cells: [ActionUIElement], parentID: Int, container: String, position: InsertPosition) throws -> [Int] {
        switch position {
        case .before, .after:
            throw InsertError.unsupportedPositionForRowContainer(container: container)
        default: break
        }
        guard let parent = locateElement(byID: parentID) else {
            throw InsertError.parentNotFound(parentID: parentID)
        }
        guard let parentModel = self.viewModels[parentID] else {
            throw InsertError.parentNotFound(parentID: parentID)
        }
        var current = effectiveRowsContainer(for: parent, model: parentModel, container: container)
        let index = try resolveRowIndex(in: current, position: position)

        var newIDs: Set<Int> = []
        for cell in cells { newIDs.formUnion(collectAllElementIDs(in: cell)) }
        let conflicts = newIDs.intersection(Set(self.viewModels.keys))
        if !conflicts.isEmpty {
            throw InsertError.idConflict(ids: Array(conflicts).sorted())
        }

        current.insert(cells, at: index)
        setDynamicContainer(on: parentModel, container: container, value: current)

        var merged = self.viewModels
        var insertedIDs: Set<Int> = []
        for cell in cells {
            let cellVMs = populateViewModels(from: cell)
            insertedIDs.formUnion(cellVMs.keys)
            for (id, vm) in cellVMs { merged[id] = vm }
        }
        self.viewModels = merged

        dynamicallyInsertedIDs[parentID, default: []].formUnion(insertedIDs)
        logger.log("Inserted row of \(cells.count) cells into parent \(parentID).\(container) at index \(index)", .debug)
        return cells.map { $0.id }
    }

    /// Remove an element by viewID. Refuses to remove the root.
    /// Note: For a Grid `rows` container, only individual cells (which carry ids) are addressable.
    /// Whole rows have no synthetic id and cannot be removed by viewID.
    func removeElement(viewID: Int) throws {
        if viewID == self.element?.id {
            throw InsertError.rootRemovalForbidden(rootID: viewID)
        }
        guard self.viewModels[viewID] != nil else {
            throw InsertError.viewNotFound(viewID: viewID)
        }
        guard let location = locateParent(of: viewID) else {
            throw InsertError.viewNotFound(viewID: viewID)
        }
        guard let parentModel = self.viewModels[location.parentID] else {
            throw InsertError.parentNotFound(parentID: location.parentID)
        }

        // The subtree as it is now, not as loaded: elements inserted inside it go with it, and an
        // element removed from it earlier may have had its id reused elsewhere, which must stay.
        // A LoadableView inside it takes the content it loaded along.
        var descendantIDs = collectEffectiveElementIDs(in: location.removedElement)
        for id in descendantIDs { descendantIDs.formUnion(collectAndRemoveSubViewIDs(for: id)) }
        // The removed view keeps its `.transition()`, so a transition-bearing element animates its
        // exit when the removal runs inside an animated transaction; otherwise the removal is instant.
        runStructuralMutation(animatedFor: location.removedElement) {
            switch location.shape {
            case .flat:
                var current = self.effectiveFlatContainer(for: location.parent, model: parentModel, container: location.container)
                if let idx = current.firstIndex(where: { $0.id == viewID }) {
                    current.remove(at: idx)
                    self.setDynamicContainer(on: parentModel, container: location.container, value: current)
                }
            case .rows:
                var current = self.effectiveRowsContainer(for: location.parent, model: parentModel, container: location.container)
                if let r = location.rowIndex, let c = location.colIndex,
                   r < current.count, c < current[r].count, current[r][c].id == viewID {
                    current[r].remove(at: c)
                    self.setDynamicContainer(on: parentModel, container: location.container, value: current)
                }
            }

            var updated = self.viewModels
            for id in descendantIDs { updated.removeValue(forKey: id) }
            self.dropRowPresentations(containerIDs: descendantIDs)
            self.viewModels = updated

            self.dynamicallyInsertedIDs[location.parentID]?.subtract(descendantIDs)
            if self.dynamicallyInsertedIDs[location.parentID]?.isEmpty == true {
                self.dynamicallyInsertedIDs.removeValue(forKey: location.parentID)
            }
            for id in descendantIDs {
                self.dynamicallyInsertedIDs.removeValue(forKey: id)
                self.loadedSubViewIDs.removeValue(forKey: id)
                self.loadedContents.removeValue(forKey: id)
                self.shownSources.removeValue(forKey: id)
            }
        }
        logger.log("Removed element id \(viewID) from parent \(location.parentID).\(location.container); cleaned \(descendantIDs.count) viewModels", .debug)
    }

    // MARK: - Effective tree helpers

    private func setDynamicContainer(on model: ViewModel, container: String, value: Any) {
        var dyn = model.dynamicSubviews ?? [:]
        dyn[container] = value
        model.dynamicSubviews = dyn
    }

    private func effectiveFlatContainer(for parent: any ActionUIElementBase, model: ViewModel, container: String) -> [ActionUIElement] {
        if let dyn = model.dynamicSubviews?[container] as? [ActionUIElement] { return dyn }
        if let stat = parent.subviews?[container] as? [ActionUIElement] { return stat }
        if let stat = parent.subviews?[container] as? [any ActionUIElementBase] {
            return stat.compactMap { $0 as? ActionUIElement }
        }
        return []
    }

    private func effectiveRowsContainer(for parent: any ActionUIElementBase, model: ViewModel, container: String) -> [[ActionUIElement]] {
        if let dyn = model.dynamicSubviews?[container] as? [[ActionUIElement]] { return dyn }
        if let stat = parent.subviews?[container] as? [[ActionUIElement]] { return stat }
        if let stat = parent.subviews?[container] as? [[any ActionUIElementBase]] {
            return stat.map { $0.compactMap { $0 as? ActionUIElement } }
        }
        return []
    }

    private func resolveFlatIndex(in arr: [ActionUIElement], position: InsertPosition, container: String) throws -> Int {
        switch position {
        case .append: return arr.count
        case .prepend: return 0
        case .at(let i):
            if i < 0 || i > arr.count { throw InsertError.positionOutOfBounds(index: i, count: arr.count) }
            return i
        case .before(let id):
            guard let idx = arr.firstIndex(where: { $0.id == id }) else {
                throw InsertError.siblingNotFound(siblingID: id, container: container)
            }
            return idx
        case .after(let id):
            guard let idx = arr.firstIndex(where: { $0.id == id }) else {
                throw InsertError.siblingNotFound(siblingID: id, container: container)
            }
            return idx + 1
        }
    }

    private func resolveRowIndex(in rows: [[ActionUIElement]], position: InsertPosition) throws -> Int {
        switch position {
        case .append: return rows.count
        case .prepend: return 0
        case .at(let i):
            if i < 0 || i > rows.count { throw InsertError.positionOutOfBounds(index: i, count: rows.count) }
            return i
        case .before, .after:
            throw InsertError.unsupportedPositionForRowContainer(container: "rows")
        }
    }

    // Ids of the element subtree rooted at viewID (including viewID itself), or nil if the
    // view is not in this window. Used by pull-to-refresh so a client mutation anywhere
    // inside a refreshing view (e.g. a ScrollView's content) is recognized as the end signal.
    func subtreeIDs(of viewID: Int) -> Set<Int>? {
        guard let element = locateElement(byID: viewID) else { return nil }
        return collectAllElementIDs(in: element)
    }

    // Collect ids from an element subtree (used for conflict checks and cascade
    // cleanup) via the single shared descendant traversal (see childElements).
    private func collectAllElementIDs(in element: any ActionUIElementBase) -> Set<Int> {
        var ids: Set<Int> = [element.id]
        for child in element.childElements {
            ids.formUnion(collectAllElementIDs(in: child))
        }
        return ids
    }

    // Ids of the element subtree rooted at `element` in the effective tree (static +
    // dynamicSubviews overrides per parent), the subtree as it is on screen now.
    private func collectEffectiveElementIDs(in element: ActionUIElement) -> Set<Int> {
        var ids: Set<Int> = [element.id]
        let subviews = effectiveSubviews(of: element)
        for key in ActionUISubviewContainers.arrayKeys {
            if let arr = subviews[key] as? [ActionUIElement] {
                for child in arr { ids.formUnion(collectEffectiveElementIDs(in: child)) }
            }
        }
        if let rows = subviews[ActionUISubviewContainers.rowsKey] as? [[ActionUIElement]] {
            for row in rows {
                for child in row { ids.formUnion(collectEffectiveElementIDs(in: child)) }
            }
        }
        for key in ActionUISubviewContainers.singleKeys {
            if let child = subviews[key] as? ActionUIElement {
                ids.formUnion(collectEffectiveElementIDs(in: child))
            }
        }
        return ids
    }

    // Walks the effective tree (static + dynamicSubviews overrides per parent) to find
    // an element by id.
    private func locateElement(byID id: Int) -> ActionUIElement? {
        guard let root = self.element as? ActionUIElement else { return nil }
        return locateElementHelper(in: root, id: id)
    }

    private func locateElementHelper(in element: ActionUIElement, id: Int) -> ActionUIElement? {
        if element.id == id { return element }
        let subviews = effectiveSubviews(of: element)
        for key in ActionUISubviewContainers.arrayKeys {
            if let arr = subviews[key] as? [ActionUIElement] {
                for child in arr {
                    if let found = locateElementHelper(in: child, id: id) { return found }
                }
            }
        }
        if let rows = subviews[ActionUISubviewContainers.rowsKey] as? [[ActionUIElement]] {
            for row in rows {
                for child in row {
                    if let found = locateElementHelper(in: child, id: id) { return found }
                }
            }
        }
        for key in ActionUISubviewContainers.singleKeys {
            if let child = subviews[key] as? ActionUIElement,
               let found = locateElementHelper(in: child, id: id) { return found }
        }
        return nil
    }

    private func effectiveSubviews(of element: ActionUIElement) -> [String: Any] {
        var merged = element.subviews ?? [:]
        if let dyn = self.viewModels[element.id]?.dynamicSubviews {
            for (k, v) in dyn { merged[k] = v }
        }
        return merged
    }

    private struct ParentLocation {
        let parent: ActionUIElement
        let parentID: Int
        let container: String
        let shape: ContainerShape
        let rowIndex: Int?
        let colIndex: Int?
        let removedElement: ActionUIElement
    }

    private func locateParent(of childID: Int) -> ParentLocation? {
        guard let root = self.element as? ActionUIElement else { return nil }
        return locateParentHelper(in: root, childID: childID)
    }

    private func locateParentHelper(in element: ActionUIElement, childID: Int) -> ParentLocation? {
        let subviews = effectiveSubviews(of: element)
        for key in ActionUISubviewContainers.arrayKeys {
            if let arr = subviews[key] as? [ActionUIElement] {
                for child in arr where child.id == childID {
                    return ParentLocation(parent: element, parentID: element.id, container: key, shape: .flat, rowIndex: nil, colIndex: nil, removedElement: child)
                }
                for child in arr {
                    if let found = locateParentHelper(in: child, childID: childID) { return found }
                }
            }
        }
        if let rows = subviews[ActionUISubviewContainers.rowsKey] as? [[ActionUIElement]] {
            for r in rows.indices {
                for c in rows[r].indices where rows[r][c].id == childID {
                    return ParentLocation(parent: element, parentID: element.id, container: "rows", shape: .rows, rowIndex: r, colIndex: c, removedElement: rows[r][c])
                }
            }
            for row in rows {
                for child in row {
                    if let found = locateParentHelper(in: child, childID: childID) { return found }
                }
            }
        }
        for key in ActionUISubviewContainers.singleKeys {
            if let child = subviews[key] as? ActionUIElement {
                // Single-element containers: child cannot be removed via removeElement (use setElementProperty / LoadableView swap).
                if child.id == childID { return nil }
                if let found = locateParentHelper(in: child, childID: childID) { return found }
            }
        }
        return nil
    }
}

/// A carrier element in one row of a template container.
struct RowPresentationKey: Hashable {
    let parentID: Int
    let rowIndex: Int
    let elementID: Int
}

extension WindowModel {
    /// The model holding the presentation flags (a shown popover, sheet or cover) of a carrier element
    /// in a template row, for a renderer that builds the row's model again on every render. It lives as
    /// long as the row shows the same data: when the row at that index changes, a new, closed holder
    /// replaces it, so a modal opened for the old data closes. One holder per container, row and carrier;
    /// the holders of rows past the end, or of a removed container, go (pruneRowPresentations).
    func rowPresentationModel(elementID: Int, context: TemplateContext) -> ViewModel {
        let key = RowPresentationKey(parentID: context.parentID, rowIndex: context.rowIndex, elementID: elementID)
        if let held = rowPresentations[key], held.templateContext?.row == context.row {
            return held
        }
        let held = ViewModel()
        held.templateContext = context
        rowPresentations[key] = held
        return held
    }

    /// The host gave the container `containerID` fewer rows: the holders of rows past the end go, with
    /// the content models they keep. A row added again later at that index starts closed, as it would
    /// anyway (its holder's data would not match, or RowPresentationReset closed it).
    /// Not for a Chart: its annotations' row index is into a ForEach's inline data, not into the rows
    /// the host sets, so pruning by the host's row count would close an open annotation popover.
    func pruneRowPresentations(containerID: Int, rowCount: Int) {
        guard !rowPresentations.isEmpty, viewModels[containerID]?.elementType != "Chart" else { return }
        rowPresentations = rowPresentations.filter { key, _ in key.parentID != containerID || key.rowIndex < rowCount }
    }

    /// The elements `containerIDs` left the window: the holders of their rows go.
    func dropRowPresentations(containerIDs: Set<Int>) {
        guard !rowPresentations.isEmpty else { return }
        rowPresentations = rowPresentations.filter { key, _ in !containerIDs.contains(key.parentID) }
    }

    /// A control in the row wrote the row (TemplateHelper.writeRowCell): the row's presentations
    /// follow the new data, as the selection does, so a row-bound Toggle in a row's open sheet does
    /// not close the sheet it is in.
    func rowPresentationsFollow(containerID: Int, rowIndex: Int, from oldRow: [String], to newRow: [String]) {
        for (key, held) in rowPresentations where key.parentID == containerID && key.rowIndex == rowIndex
            && held.templateContext?.row == oldRow {
            held.templateContext = TemplateContext(parentID: containerID, rowIndex: rowIndex, row: newRow)
        }
    }
}
