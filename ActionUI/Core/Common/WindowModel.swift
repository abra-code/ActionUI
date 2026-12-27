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
    let logger: any ActionUILogger
    /// Whether an element may be in the tree more than once: two layouts of an AdaptiveView have one id
    /// in common (LayoutPlacement). While false, a search of the tree ends at the first find. A new
    /// root clears it; content a LoadableView loaded and dropped since leaves it set (searches only slower).
    @ObservationIgnored var hasElementsInSeveralPlaces = false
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
            hasElementsInSeveralPlaces = false
            self.viewModels = Self.marked(populateViewModels(from: element), origin)
            forgetLoadedContents()
            logger.log("Loaded JSON description for windowUUID: \(windowUUID), element id: \(element.id)", .verbose)
            return element
        } else if format == "plist" {
            let element = try PropertyListDecoder(logger: logger).decode(ActionUIElement.self, from: filtered)
            self.element = element
            hasElementsInSeveralPlaces = false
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
        hasElementsInSeveralPlaces = false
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
        removeSubViewModels(of: parentID)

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
        return try addSubView(subElement, parentID: parentID, origin: origin)
    }

    /// Loads content that the element `parentID` made itself, an add-on's element showing ActionUI's elements, in
    /// place of what it had. `origin`: the element's own (nil: the host's), so its content may do what the element
    /// may. `rows` are the root's, when it shows rows. `file`: the one file that the root, a WebView, shows; the trust
    /// policy is asked about it as about a file the element reads (ActionUIModel.allows). Paths are absolute: there is
    /// no JSON file for relative ones to start from. Not counted as a load (spendLoad): the content is no source
    /// that could name itself again.
    func loadMadeSubView(from description: [String: Any], rows: [[String]]?, file: String?, parentID: Int,
                         origin: JSONContentOrigin?) throws -> ActionUIElement {
        removeSubViewModels(of: parentID)
        let filter = PlatformFilter(active: PlatformFilter.runtimeActiveSet, logger: logger)
        let element = try ActionUIElement(from: filter.filter(description) as? [String: Any] ?? description, logger: logger)
        _ = try addSubView(element, parentID: parentID, origin: origin)
        // An id that another element has is not this content's (addSubView logs it).
        if loadedSubViewIDs[parentID]?.contains(element.id) == true, let model = viewModels[element.id] {
            if let rows { model.states["content"] = rows }
            if let file { model.shownFile = file }
        }
        return element
    }

    /// Forgets the view models of the content that `parentID` loaded (0: a loader that owns none).
    func removeSubViewModels(of parentID: Int) {
        guard parentID != 0 else { return }
        let oldIDs = collectAndRemoveSubViewIDs(for: parentID)
        guard !oldIDs.isEmpty else { return }
        var updated = self.viewModels
        for id in oldIDs { updated.removeValue(forKey: id) }
        dropRowPresentations(containerIDs: oldIDs)
        self.viewModels = updated
        logger.log("Removed \(oldIDs.count) old child models for parent \(parentID)", .debug)
    }

    // Gives the window the view models of a sub-view's elements, as the content of `parentID`.
    private func addSubView(_ subElement: ActionUIElement, parentID: Int, origin: JSONContentOrigin?) throws -> ActionUIElement {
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
    // `path`: the layouts of AdaptiveViews that the element is in.
    internal func populateViewModels(from element: any ActionUIElementBase, path: LayoutPath = []) -> [Int: ViewModel] {
        UntrackedReads.perform { populateViewModelsUntracked(from: element, path: path) }
    }

    // A view model as the element's JSON starts it.
    func makeViewModel(for element: any ActionUIElementBase) -> ViewModel {
        let viewModel = ViewModel()
        viewModel.elementType = element.type
        // The element's properties as loaded become its view model's store
        viewModel.seedProperties(element.properties)
        // Fetch initial value from properties early if the element supports it
        viewModel.value = ActionUIRegistry.shared.getInitialValue(forElementType: element.type, model: viewModel)
        // Fetch initial states from properties early if the element supports it
        viewModel.states = ActionUIRegistry.shared.getInitialStates(forElementType: element.type, model: viewModel)

        // If this element has a template, initialize states["content"] for data-driven rendering.
        if element.subviews?["template"] != nil, viewModel.states["content"] == nil {
            viewModel.states["content"] = [[String]]()
        }
        return viewModel
    }

    func populateViewModelsUntracked(from element: any ActionUIElementBase, path: LayoutPath) -> [Int: ViewModel] {
        var targetViewModels: [Int: ViewModel] = [:]

        let viewModel = makeViewModel(for: element)
        if !path.isEmpty {
            viewModel.placement = LayoutPlacement(path: path)
        }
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

        // Do NOT recurse into template children — they are stateless blueprints, not live views.

        // Recurse over every named container (children/destinations/toolbar/commands,
        // rows, and all single-child keys incl. overlay/background) via the single
        // shared traversal. "template" is excluded by design (stateless blueprint).
        // ToolbarItem/ToolbarItemGroup content & children are handled automatically
        // because childElements walks them too. The layouts of an AdaptiveView may have ids in common,
        // so they are walked together.
        let isAdaptive = !AdaptiveView.layouts(of: element).isEmpty
        var childModels = isAdaptive ? [populateLayouts(of: element, path: path)] : []
        childModels += element.childElements(layouts: false).map { populateViewModelsUntracked(from: $0, path: path) }
        for childViewModels in childModels {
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
        let parents = locateElements(byID: parentID)
        guard let parentModel = self.viewModels[parentID], let shown = parents.first else {
            throw InsertError.parentNotFound(parentID: parentID)
        }
        let containers = parents.map { effectiveFlatContainer(for: $0, model: parentModel, container: container) }
        let indices = try insertionIndices(in: containers.map(\.count)) {
            try resolveFlatIndex(in: containers[$0], position: position, container: container)
        }

        let newIDs = collectAllElementIDs(in: newElement)
        let conflicts = newIDs.intersection(Set(self.viewModels.keys))
        if !conflicts.isEmpty {
            throw InsertError.idConflict(ids: Array(conflicts).sorted())
        }

        // The inserted view's `.transition()` plays only inside an animated transaction, so a
        // transition-bearing element animates its entrance; without one the insert is instant.
        runStructuralMutation(animatedFor: newElement) {
            for (place, parent) in parents.enumerated() {
                var children = containers[place]
                children.insert(newElement, at: indices[place])
                self.setDynamicContainer(of: parent, on: parentModel, container: container, value: children)
            }

            let newVMs = self.populateViewModels(from: newElement, path: shown.path)
            var merged = self.viewModels
            for (id, vm) in newVMs { merged[id] = vm }
            self.viewModels = merged

            self.dynamicallyInsertedIDs[parentID, default: []].formUnion(Set(newVMs.keys))
        }
        logger.log("Inserted element id \(newElement.id) into parent \(parentID).\(container) at index \(indices[0])", .debug)
        return newElement.id
    }

    /// Insert a row of cells into a `rows` container. Returns the cell ids in order.
    func insertRow(_ cells: [ActionUIElement], parentID: Int, container: String, position: InsertPosition) throws -> [Int] {
        switch position {
        case .before, .after:
            throw InsertError.unsupportedPositionForRowContainer(container: container)
        default: break
        }
        let parents = locateElements(byID: parentID)
        guard let parentModel = self.viewModels[parentID], let shown = parents.first else {
            throw InsertError.parentNotFound(parentID: parentID)
        }
        let containers = parents.map { effectiveRowsContainer(for: $0, model: parentModel, container: container) }
        let indices = try insertionIndices(in: containers.map(\.count)) {
            try resolveRowIndex(in: containers[$0], position: position)
        }

        var newIDs: Set<Int> = []
        for cell in cells { newIDs.formUnion(collectAllElementIDs(in: cell)) }
        let conflicts = newIDs.intersection(Set(self.viewModels.keys))
        if !conflicts.isEmpty {
            throw InsertError.idConflict(ids: Array(conflicts).sorted())
        }

        for (place, parent) in parents.enumerated() {
            var rows = containers[place]
            rows.insert(cells, at: indices[place])
            setDynamicContainer(of: parent, on: parentModel, container: container, value: rows)
        }

        var merged = self.viewModels
        var insertedIDs: Set<Int> = []
        for cell in cells {
            let cellVMs = populateViewModels(from: cell, path: shown.path)
            insertedIDs.formUnion(cellVMs.keys)
            for (id, vm) in cellVMs { merged[id] = vm }
        }
        self.viewModels = merged

        dynamicallyInsertedIDs[parentID, default: []].formUnion(insertedIDs)
        logger.log("Inserted row of \(cells.count) cells into parent \(parentID).\(container) at index \(indices[0])", .debug)
        return cells.map { $0.id }
    }

    /// Where to insert in each of a parent's places, whose containers hold `counts` children: the
    /// index `resolve` finds, or the end where the position means nothing (a sibling only another
    /// layout has). Throws when it means nothing in all of them, as for the place shown.
    private func insertionIndices(in counts: [Int], _ resolve: (Int) throws -> Int) throws -> [Int] {
        var firstError: (any Error)?
        var indices: [Int] = []
        var isResolved = false
        for place in counts.indices {
            do {
                indices.append(try resolve(place))
                isResolved = true
            } catch {
                firstError = firstError ?? error
                indices.append(counts[place])
            }
        }
        if let firstError, !isResolved { throw firstError }
        return indices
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
        // In every layout it is in, or not at all.
        guard let locations = locateParents(of: viewID), let shown = locations.first else {
            throw InsertError.viewNotFound(viewID: viewID)
        }
        for location in locations where self.viewModels[location.parent.element.id] == nil {
            throw InsertError.parentNotFound(parentID: location.parent.element.id)
        }

        // The subtree as it is now, not as loaded: elements inserted inside it go with it, and an
        // element removed from it earlier may have had its id reused elsewhere, which must stay.
        var descendantIDs: Set<Int> = []
        for location in locations { descendantIDs.formUnion(collectEffectiveElementIDs(in: location.removed)) }
        // The removed view keeps its `.transition()`, so a transition-bearing element animates its
        // exit when the removal runs inside an animated transaction; otherwise the removal is instant.
        runStructuralMutation(animatedFor: shown.removed.element) {
            for location in locations {
                self.removeChild(viewID, at: location)
            }
            // An element of the subtree that another layout has elsewhere stays.
            if self.hasElementsInSeveralPlaces, let root = self.element as? ActionUIElement {
                descendantIDs.subtract(self.collectEffectiveElementIDs(in: PlacedElement(element: root, path: [])))
            }
            // A LoadableView inside it takes the content it loaded along.
            for id in descendantIDs { descendantIDs.formUnion(self.collectAndRemoveSubViewIDs(for: id)) }

            var updated = self.viewModels
            for id in descendantIDs { updated.removeValue(forKey: id) }
            self.dropRowPresentations(containerIDs: descendantIDs)
            self.viewModels = updated

            for location in locations {
                let parentID = location.parent.element.id
                self.dynamicallyInsertedIDs[parentID]?.subtract(descendantIDs)
                if self.dynamicallyInsertedIDs[parentID]?.isEmpty == true {
                    self.dynamicallyInsertedIDs.removeValue(forKey: parentID)
                }
            }
            for id in descendantIDs {
                self.dynamicallyInsertedIDs.removeValue(forKey: id)
                self.loadedSubViewIDs.removeValue(forKey: id)
                self.loadedContents.removeValue(forKey: id)
                self.shownSources.removeValue(forKey: id)
            }
        }
        logger.log("Removed element id \(viewID) from parent \(shown.parent.element.id).\(shown.container); cleaned \(descendantIDs.count) viewModels", .debug)
    }

    private func removeChild(_ viewID: Int, at location: ParentLocation) {
        guard let parentModel = viewModels[location.parent.element.id] else { return }
        switch location.shape {
        case .flat:
            var current = effectiveFlatContainer(for: location.parent, model: parentModel, container: location.container)
            if let idx = current.firstIndex(where: { $0.id == viewID }) {
                current.remove(at: idx)
                setDynamicContainer(of: location.parent, on: parentModel, container: location.container, value: current)
            }
        case .rows:
            var current = effectiveRowsContainer(for: location.parent, model: parentModel, container: location.container)
            if let r = current.firstIndex(where: { $0.contains { $0.id == viewID } }),
               let c = current[r].firstIndex(where: { $0.id == viewID }) {
                current[r].remove(at: c)
                setDynamicContainer(of: location.parent, on: parentModel, container: location.container, value: current)
            }
        }
    }

    // MARK: - Effective tree helpers

    /// An element in the tree, and the layouts of AdaptiveViews it is in there.
    struct PlacedElement {
        let element: ActionUIElement
        let path: LayoutPath
    }

    /// A child as it is found in its parent.
    struct PlacedChild {
        let placed: PlacedElement
        let container: String
        /// nil: the parent has one child there, which cannot be removed.
        let shape: ContainerShape?
    }

    /// Which layouts of an AdaptiveView a walk of the tree goes into.
    enum LayoutScope {
        case all, inUse
    }

    /// The runtime structural mutations of an element (ViewModel.dynamicSubviews) in one of its places.
    private func dynamicSubviews(of parent: PlacedElement, model: ViewModel) -> [String: Any]? {
        if let placement = model.placement, placement.isShared {
            return placement.dynamicSubviews[parent.path]
        }
        return model.dynamicSubviews
    }

    private func setDynamicContainer(of parent: PlacedElement, on model: ViewModel, container: String, value: Any) {
        var dyn = dynamicSubviews(of: parent, model: model) ?? [:]
        dyn[container] = value
        if let placement = model.placement, placement.isShared {
            placement.dynamicSubviews[parent.path] = dyn
            // The view model describes one of the places, the one shown.
            guard placement.path == parent.path else { return }
        }
        model.dynamicSubviews = dyn
    }

    private func effectiveFlatContainer(for parent: PlacedElement, model: ViewModel, container: String) -> [ActionUIElement] {
        let subviews = parent.element.subviews
        if let dyn = dynamicSubviews(of: parent, model: model)?[container] as? [ActionUIElement] { return dyn }
        if let stat = subviews?[container] as? [ActionUIElement] { return stat }
        if let stat = subviews?[container] as? [any ActionUIElementBase] {
            return stat.compactMap { $0 as? ActionUIElement }
        }
        return []
    }

    private func effectiveRowsContainer(for parent: PlacedElement, model: ViewModel, container: String) -> [[ActionUIElement]] {
        let subviews = parent.element.subviews
        if let dyn = dynamicSubviews(of: parent, model: model)?[container] as? [[ActionUIElement]] { return dyn }
        if let stat = subviews?[container] as? [[ActionUIElement]] { return stat }
        if let stat = subviews?[container] as? [[any ActionUIElementBase]] {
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
        let places = locateElements(byID: viewID)
        guard !places.isEmpty else { return nil }
        return places.reduce(into: Set<Int>()) { $0.formUnion(collectAllElementIDs(in: $1.element)) }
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

    // Ids of the element subtree rooted at `placed` in the effective tree (static +
    // dynamicSubviews overrides per parent), the subtree as it is now, in every layout.
    private func collectEffectiveElementIDs(in placed: PlacedElement) -> Set<Int> {
        var ids: Set<Int> = [placed.element.id]
        for child in placedChildren(of: placed, layout: .all) {
            ids.formUnion(collectEffectiveElementIDs(in: child.placed))
        }
        return ids
    }

    /// The element's children in the effective tree (static + dynamicSubviews overrides), in the
    /// order of the container keys, and of `layout` for an AdaptiveView.
    func placedChildren(of parent: PlacedElement, layout scope: LayoutScope) -> [PlacedChild] {
        let element = parent.element
        let model = viewModels[element.id]
        var subviews = element.subviews ?? [:]
        if let model, let dyn = dynamicSubviews(of: parent, model: model) {
            for (k, v) in dyn { subviews[k] = v }
        }
        guard !subviews.isEmpty else { return [] }

        var children: [PlacedChild] = []
        func add(_ child: ActionUIElement, _ container: String, _ shape: ContainerShape?, path: LayoutPath) {
            children.append(PlacedChild(placed: PlacedElement(element: child, path: path), container: container, shape: shape))
        }
        for key in ActionUISubviewContainers.arrayKeys {
            for child in subviews[key] as? [ActionUIElement] ?? [] { add(child, key, .flat, path: parent.path) }
        }
        for row in subviews[ActionUISubviewContainers.rowsKey] as? [[ActionUIElement]] ?? [] {
            for child in row { add(child, ActionUISubviewContainers.rowsKey, .rows, path: parent.path) }
        }
        for key in ActionUISubviewContainers.singleKeys {
            if let child = subviews[key] as? ActionUIElement { add(child, key, nil, path: parent.path) }
        }
        for (index, layout) in AdaptiveView.layouts(of: element).enumerated() where scope == .all || model?.layoutInUse == index {
            guard let content = layout.content else { continue }
            let step = LayoutStep(adaptiveViewID: element.id, layout: index)
            add(content, ActionUISubviewContainers.layoutsKey, nil, path: parent.path + [step])
        }
        return children
    }

    /// Every place of the element with `id` in the effective tree: one, unless several layouts of an
    /// AdaptiveView have it. The place its view model describes, the one shown, comes first.
    private func locateElements(byID id: Int) -> [PlacedElement] {
        guard let root = self.element as? ActionUIElement else { return [] }
        var places: [PlacedElement] = []
        // True to stop.
        func walk(_ placed: PlacedElement) -> Bool {
            if placed.element.id == id {
                places.append(placed)
                return !hasElementsInSeveralPlaces
            }
            return placedChildren(of: placed, layout: .all).contains { walk($0.placed) }
        }
        _ = walk(PlacedElement(element: root, path: []))
        moveShownFirst(&places, path: \.path, id: id)
        return places
    }

    private struct ParentLocation {
        let parent: PlacedElement
        let container: String
        let shape: ContainerShape
        let removed: PlacedElement
    }

    /// The parent of the element with `id` in each of its places, the one shown first. nil when it is not
    /// in the tree, or when it cannot be removed from one of them because it is a single child there
    /// (use setElementProperty or a LoadableView instead).
    private func locateParents(of id: Int) -> [ParentLocation]? {
        guard let root = self.element as? ActionUIElement else { return nil }
        var locations: [ParentLocation] = []
        var isSingleChild = false
        // True to stop.
        func walk(_ parent: PlacedElement) -> Bool {
            let children = placedChildren(of: parent, layout: .all)
            if let child = children.first(where: { $0.placed.element.id == id }) {
                guard let shape = child.shape else {
                    isSingleChild = true
                    return true
                }
                locations.append(ParentLocation(parent: parent, container: child.container, shape: shape, removed: child.placed))
                if !hasElementsInSeveralPlaces { return true }
            }
            return children.contains { $0.placed.element.id != id && walk($0.placed) }
        }
        _ = walk(PlacedElement(element: root, path: []))
        guard !isSingleChild, !locations.isEmpty else { return nil }
        moveShownFirst(&locations, path: \.removed.path, id: id)
        return locations
    }

    private func moveShownFirst<Place>(_ places: inout [Place], path: (Place) -> LayoutPath, id: Int) {
        guard places.count > 1, let shown = viewModels[id]?.placement?.path,
              let index = places.firstIndex(where: { path($0) == shown }) else { return }
        places.insert(places.remove(at: index), at: 0)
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
