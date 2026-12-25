package com.abracode.actionui.Common

import androidx.compose.runtime.ProvidableCompositionLocal
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import com.abracode.actionui.Helpers.DISMISS_ACTION_KEYS
import com.abracode.actionui.Helpers.PRESENTATION_FLAGS
import com.abracode.actionui.Helpers.SHEET_VISIBLE_STATE_KEY
import com.abracode.actionui.Helpers.isNavigationContainer
import com.abracode.actionui.Helpers.stringProperty

/**
 * Owns the runtime state for a single window: its root [element] and the pool of
 * [ViewModel]s keyed by element id. The Android counterpart of Swift's
 * `WindowModel` (`ActionUI/Common/WindowModel.swift`), trimmed to what the
 * Android renderer can actually drive today.
 *
 * `ActionUI.Render` builds one of these per window JSON (via
 * [ActionUIModel.loadDescription]) and exposes it to the element tree through
 * [LocalWindowModel], so a value-bearing builder can find *its* [ViewModel] by
 * `viewModels[element.id]`. Because the [ViewModel] fields are Compose snapshot
 * state, host-side mutations through the `ActionUIModel` value/state API
 * recompose the affected control with no explicit change notification.
 *
 * ## Structural mutation and the Swift WindowModel
 *
 * Runtime structural mutation (`insertElement` / `insertRow` / `removeElement`)
 * **is** ported (see the methods below), mirroring the Swift engine: each
 * mutation writes the whole new container into the parent's
 * [ViewModel.dynamicSubviews] (Compose snapshot state) and the shared build
 * entry point merges it back, so the declaring view recomposes with no
 * per-view wiring. JSON/plist decoding stays in `ActionUI.Render` / the loaders
 * (the caller decodes; [ActionUIModel.insertElement] also offers a JSON-string
 * overload that decodes + platform-filters). [populateViewModels] recurses over
 * [ActionUIElement.subElements], which flattens every named container the model
 * supports.
 */
class WindowModel(
    val windowUUID: String,
    private val logger: ActionUILogger,
) {
    /** The window's root element, set by [loadDescription]. */
    var element: ActionUIElement? = null
        private set

    /** Per-element runtime state, keyed by element id. */
    val viewModels: MutableMap<Int, ViewModel> = mutableMapOf()

    /**
     * Whether the host has set `collapsed` on an element of this window at run time. Until then the containers read
     * only the authored property of the views in them (Helpers/CollapsedHelper.kt). Compose state, so the first change
     * reaches them.
     */
    var changesCollapsed: Boolean by mutableStateOf(false)

    /**
     * Maps a parentID to the set of element ids inserted under it at runtime via
     * [insertElement] / [insertRow]. Mirrors Swift's `dynamicallyInsertedIDs`:
     * keeps the parent's id ledger across subsequent removes and lets a parent's
     * own removal cascade-clean its dynamic descendants. The live container
     * contents themselves live in [ViewModel.dynamicSubviews]; this is only the
     * cleanup ledger.
     */
    private val dynamicallyInsertedIDs: MutableMap<Int, MutableSet<Int>> = mutableMapOf()

    /**
     * Maps a LoadableView's id to the ids its loaded content merged into [viewModels].
     * Mirrors Swift's `loadedSubViewIDs`: a reload removes the content's own models
     * first, so new JSON reusing an id gets a fresh model of its own type, and
     * an id that collided with another element's is not recorded, so a reload never
     * removes that element's model.
     */
    private val loadedSubViewIDs: MutableMap<Int, Set<Int>> = mutableMapOf()

    /**
     * Whether an id is in several layouts of an AdaptiveView: a search of the tree for one then goes on after
     * the first it finds.
     */
    private var hasElementsInSeveralPlaces = false

    /**
     * Whether [id] belongs to a subtree inserted at runtime (via [insertElement] /
     * [insertRow]) and not yet removed. Gates the `transition` entrance
     * (`TransitionHelper.kt`) so only freshly-inserted views animate in, not
     * initial-load views - matching Apple, where the entrance plays only inside the
     * `withAnimation` transaction `WindowModel` wraps the insert in.
     */
    fun wasDynamicallyInserted(id: Int): Boolean =
        dynamicallyInsertedIDs.values.any { id in it }

    /**
     * Ids whose `transition` entrance has already played, so it runs at most once
     * (`TransitionHelper.kt` / `ViewModifierHelper.kt`). AnimatedVisibility's entrance
     * state is keyed by composition position; without this ledger, reordering the
     * container (e.g. a prepend that shifts an already-inserted row down a slot) would
     * re-init that state and replay the entrance. Not composition-scoped, so it
     * survives the reorder; cleared per id on [removeElement].
     */
    private val transitionPlayedIDs: MutableSet<Int> = mutableSetOf()

    fun hasPlayedTransition(id: Int): Boolean = id in transitionPlayedIDs

    fun markTransitionPlayed(id: Int) { transitionPlayedIDs.add(id) }

    /**
     * The active window-level dialog (alert / confirmationDialog), or `null` when
     * none is presented. Backed by Compose snapshot state so
     * [ActionUIModel.presentAlert] / [ActionUIModel.presentConfirmationDialog] /
     * [ActionUIModel.dismissDialog] recompose the dialog host
     * ([com.abracode.actionui.Helpers.WindowDialogHost]). Mirrors the Swift
     * `@Published var windowDialog`. (The `sheet` / `fullScreenCover` modal half -
     * Swift's `windowModal` - is not ported yet.)
     */
    var windowDialog: WindowDialog? by mutableStateOf(null)

    /**
     * The active window-level modal (sheet / fullScreenCover), or `null` when none
     * is presented. Backed by Compose snapshot state so [ActionUIModel.presentModal]
     * / [ActionUIModel.dismissModal] recompose the modal host
     * ([com.abracode.actionui.Helpers.WindowModalHost]). Mirrors the Swift
     * `@Published var windowModal`.
     */
    var windowModal: WindowModal? by mutableStateOf(null)

    /**
     * The currently visible window-level toast, or `null` when none is showing.
     * Backed by Compose snapshot state so [ActionUIModel.presentToast] /
     * [ActionUIModel.dismissToast] recompose the toast host
     * ([com.abracode.actionui.Helpers.WindowToastHost]). Mirrors the Swift
     * `@Published var windowToast`.
     */
    var windowToast: WindowToast? by mutableStateOf(null)

    /**
     * Toasts waiting for the current one to dismiss. `presentToast` appends here
     * when a toast is already visible and `dismissToast` promotes the head, so
     * rapid posts coalesce into an ordered, one-at-a-time sequence rather than
     * clobbering each other. Mutated only from the main thread; not snapshot state
     * (the host observes [windowToast], the queue is bookkeeping). Mirrors the
     * Swift `toastQueue`.
     */
    val toastQueue: MutableList<WindowToast> = mutableListOf()

    /**
     * Adopts [root] as the window's element and (re)builds the [ViewModel] pool
     * from it, seeding each value-bearing element's initial value. Mirrors the
     * Swift `loadDescription`, minus the decoding (the caller decodes). [origin] is where
     * the JSON came from; null for the host's own.
     */
    fun loadDescription(root: ActionUIElement, origin: JSONContentOrigin? = null): ActionUIElement {
        element = root
        viewModels.clear()
        loadedSubViewIDs.clear()
        hasElementsInSeveralPlaces = false
        populateViewModels(root, into = viewModels, origin = origin)
        logger.log(
            "Loaded description for windowUUID: $windowUUID, element id: ${root.id}, " +
                "${viewModels.size} view model(s)",
            LoggerLevel.verbose
        )
        return root
    }

    /**
     * Merges [subRoot] and its descendants into this window's existing [ViewModel]
     * pool **without clearing it** - the registration path for a sub-tree loaded at
     * runtime (a [com.abracode.actionui.Views.LoadableView]'s content), so the
     * value / state API reaches the loaded controls by id *within the same window*.
     * Mirrors the Swift `loadSubViewDescription`.
     *
     * Ids must be unique across the combined tree (Apple documents the same
     * assumption). As on Apple, an id that is already in the pool keeps its existing
     * model and is skipped with a warning, so loaded content cannot reset or replace
     * a parent control's value. When [parentID] (the LoadableView's own id) is not 0,
     * the models its previous content merged are removed first and the ids merged
     * now are recorded as its own. Unlike [loadDescription] it does not touch
     * [element] (the window root stays the originally-loaded JSON). [origin] is where
     * the sub-tree came from (null: the host's). Returns [subRoot]. Throws
     * [SubViewRefusedException], merging nothing, when less-trusted content uses the id of a
     * trusted element already in the window.
     */
    fun loadSubDescription(subRoot: ActionUIElement, parentID: Int = 0, origin: JSONContentOrigin? = null): ActionUIElement {
        if (parentID != 0) {
            val oldIDs = collectAndRemoveSubViewIDs(parentID)
            for (id in oldIDs) viewModels.remove(id)
        }
        val subViewModels = mutableMapOf<Int, ViewModel>()
        populateViewModels(subRoot, into = subViewModels, origin = origin)
        // Less-trusted content may not share an id with a trusted element already in the window:
        // its element would be drawn with that element's view model and read as trusted. Sharing
        // an id with content as little trusted (two LoadableViews showing one JSON) gains nothing.
        // Its templates' ids count too: a template row's elements get no view model, but keep the
        // ids their JSON gives them, and a container may find a row's child by its id.
        if (origin?.trust == JSONContentOrigin.Trust.LESS_TRUSTED) {
            val ids = subViewModels.keys + templateIDs(subRoot)
            val taken = ids.filter { id ->
                val existing = viewModels[id] ?: return@filter false
                (existing.origin?.trust ?: JSONContentOrigin.Trust.TRUSTED) == JSONContentOrigin.Trust.TRUSTED
            }.sorted()
            if (taken.isNotEmpty()) {
                val list = taken.joinToString(", ")
                val which = if (taken.size == 1) "id $list is" else "ids $list are"
                logger.log(
                    "Not loading a less-trusted sub-view${if (parentID != 0) " for parent $parentID" else ""}: $which already in the window",
                    LoggerLevel.error,
                )
                throw SubViewRefusedException("id conflict: $list already in the window")
            }
        }
        val mergedIDs = mutableSetOf<Int>()
        for ((id, viewModel) in subViewModels) {
            if (viewModels.containsKey(id)) {
                logger.log("ID conflict for sub-view $id in windowUUID: $windowUUID; skipping merge", LoggerLevel.warning)
            } else {
                viewModels[id] = viewModel
                mergedIDs += id
            }
        }
        if (parentID != 0) loadedSubViewIDs[parentID] = mergedIDs
        logger.log(
            "Merged sub-description into windowUUID: $windowUUID, sub-root id: ${subRoot.id}, " +
                "pool now ${viewModels.size} view model(s)",
            LoggerLevel.verbose
        )
        return subRoot
    }

    /** When this window's LoadableViews loaded, in nanoseconds of [System.nanoTime], within the budget's time. */
    private val recentLoads = ArrayDeque<Long>()

    /**
     * True, counting the load, when one more LoadableView load is within the configuration's load budget;
     * false (logged) when the window has used it up. Asked before anything is read.
     */
    fun spendLoad(now: Long = System.nanoTime()): Boolean {
        val budget = ActionUIConfiguration.current.limits.loadBudget
        val window = (budget.seconds * 1_000_000_000).toLong()
        while (recentLoads.isNotEmpty() && now - recentLoads.first() >= window) recentLoads.removeFirst()
        if (recentLoads.size >= budget.loads) {
            logger.log("Not loading a LoadableView in window $windowUUID: ${budget.loads} loads in ${budget.seconds.toInt()} s already", LoggerLevel.error)
            return false
        }
        recentLoads.addLast(now)
        return true
    }

    /** Why [loadSubDescription] refused a sub-tree (less-trusted content using a trusted element's id). */
    class SubViewRefusedException(message: String) : IllegalStateException(message)

    companion object {
        /**
         * The ids an element's JSON gives the elements in its templates, at any depth (a template's
         * own templates too): those elements get no view model, so the view-model walk does not see
         * them. Only positive ids, the ones a JSON gives.
         */
        fun templateIDs(element: ActionUIElement): Set<Int> {
            val ids = mutableSetOf<Int>()
            fun walk(e: ActionUIElement, inTemplate: Boolean) {
                if (inTemplate && e.id > 0) ids.add(e.id)
                e.template?.let { walk(it, true) }
                for (child in e.subElements()) walk(child, inTemplate)
            }
            walk(element, false)
            return ids
        }
    }

    /** The ids [parentID]'s loaded content owns, and those of LoadableViews inside it, removed from the record. */
    internal fun collectAndRemoveSubViewIDs(parentID: Int): Set<Int> {
        val direct = loadedSubViewIDs.remove(parentID) ?: return emptySet()
        val all = direct.toMutableSet()
        for (childID in direct) all += collectAndRemoveSubViewIDs(childID)
        return all
    }

    /**
     * Merges the nested JSON [modalRoot] of a modal into this window's [ViewModel] pool and
     * returns the set of element ids it **newly added**, so the caller
     * ([ActionUIModel.dismissModal]) can remove exactly those on dismiss. Ids that
     * collide with existing pool entries are skipped (with a warning) and excluded
     * from the returned set - so presenting then dismissing a modal can never evict
     * the underlying window's view models. (A safety improvement over Swift, which
     * tracks all ids and leans on the unique-id assumption; the Android merge still
     * follows Swift's conflict-skip.) Used by `presentModal`; does not touch
     * [element] (the modal is an overlay, not the window root).
     */
    fun loadModalDescription(modalRoot: ActionUIElement): Set<Int> {
        val modalViewModels = mutableMapOf<Int, ViewModel>()
        populateViewModels(modalRoot, into = modalViewModels)
        val addedIDs = mutableSetOf<Int>()
        for ((id, viewModel) in modalViewModels) {
            if (viewModels.containsKey(id)) {
                logger.log("Modal ID conflict for element $id; skipping merge", LoggerLevel.warning)
            } else {
                viewModels[id] = viewModel
                addedIDs += id
            }
        }
        logger.log(
            "Loaded modal description into windowUUID: $windowUUID, root id: ${modalRoot.id}, " +
                "added ${addedIDs.size} view model(s), pool now ${viewModels.size}",
            LoggerLevel.verbose
        )
        return addedIDs
    }

    /**
     * Recursively creates a [ViewModel] for [element] and every descendant across
     * its named containers ([ActionUIElement.subElements]: `children` and the
     * single-child `content`), seeding the initial value for value-bearing
     * elements and the initial [ViewModel.states] (e.g. a `DisclosureGroup`'s
     * `isExpanded`) from the registered builder. Only elements with a positive
     * `id` register (see the in-body comment); the value/state API is only
     * meaningful for elements that carry a positive, unique id, as on the
     * Apple side. [path]: the layouts of AdaptiveViews that the element is in.
     */
    private fun populateViewModels(
        element: ActionUIElement,
        into: MutableMap<Int, ViewModel>,
        origin: JSONContentOrigin? = null,
        path: LayoutPath = emptyList(),
    ) {
        // Only positive ids register - Apple's documented contract ("non-zero
        // positive integer for runtime programmatic interaction"). Elements
        // without an id default to 0 and would all collide on one map key,
        // last-one-wins: every id-less value control in the JSON would then
        // bind to the same ViewModel and read the last element's seeded value
        // (three id-less AsyncImages all loading the last one's url). Id-less
        // controls instead take their local-state fallback path.
        if (element.hasViewModel) {
            val viewModel = makeViewModel(element)
            viewModel.origin = origin
            if (path.isNotEmpty()) viewModel.placement = LayoutPlacement(path)
            register(viewModel, element.id, into)
        }

        // A `toolbar` on a navigation container is the deprecated spelling of
        // `persistentToolbar`: it was never a screen toolbar on any platform, and the hosts
        // disagreed about what to do with it (Android simply never read it). Warned here
        // because this walk visits every element exactly once per load - so once per
        // JSON, and once more when a sub- or modal description brings in another one.
        if (isNavigationContainer(element.type) && !element.toolbar.isNullOrEmpty()) {
            logger.log(
                "Deprecated: 'toolbar' on ${element.type} (id ${element.id}, window $windowUUID) is treated as " +
                    "'persistentToolbar' - its items stay in the bar on every screen inside the container. Rename " +
                    "the key to silence this; declare a screen's own toolbar on that screen's element instead.",
                LoggerLevel.warning,
            )
        }

        // And the opposite mistake, which would otherwise be silent: only a navigation
        // container reads `persistentToolbar`, so anywhere else the items decode, get view
        // models, and render nothing at all.
        if (!isNavigationContainer(element.type) && !element.persistentToolbar.isNullOrEmpty()) {
            logger.log(
                "'persistentToolbar' on ${element.type} (id ${element.id}, window $windowUUID) is ignored - only " +
                    "NavigationStack and NavigationSplitView have screens to keep it on. Use 'toolbar' for this " +
                    "view's own toolbar, or move the key to the enclosing navigation container.",
                LoggerLevel.warning,
            )
        }

        for (child in element.subElements(layouts = false)) populateViewModels(child, into, origin, path)
        // The layouts of an AdaptiveView may have ids in common, so they are walked together.
        if (!element.layouts.isNullOrEmpty()) {
            for ((id, viewModel) in populateLayouts(element, origin, path)) register(viewModel, id, into)
        }
    }

    private fun register(viewModel: ViewModel, id: Int, into: MutableMap<Int, ViewModel>) {
        // Two elements of one ActionUI JSON with one id: both are drawn with one state.
        if (into.containsKey(id)) {
            logger.log("Duplicate id $id in window $windowUUID: its elements share one state", LoggerLevel.error)
        }
        into[id] = viewModel
    }

    /** A view model as the element's JSON starts it. */
    private fun makeViewModel(element: ActionUIElement): ViewModel {
        val viewModel = ViewModel()
        viewModel.elementType = element.type
        viewModel.authoredProperties = element.properties
        val builder = ActionUIRegistry.lookup(element.type)
        if (builder != null) {
            if (builder.valueType != ActionUIValueType.NONE) {
                viewModel.value = builder.initialValue(element)
            }
            viewModel.states.putAll(builder.initialStates(element))
            builder.didPopulate(viewModel, logger)
        }
        return viewModel
    }

    // MARK: - The layouts of an AdaptiveView (Swift's LayoutPlacement.swift)

    /** The view models of the elements in an AdaptiveView's layouts, one for each id. */
    private fun populateLayouts(element: ActionUIElement, origin: JSONContentOrigin?, path: LayoutPath): Map<Int, ViewModel> {
        val models = mutableMapOf<Int, ViewModel>()
        element.layouts.orEmpty().forEachIndexed { index, layout ->
            val content = layout.content ?: return@forEachIndexed
            val layoutModels = mutableMapOf<Int, ViewModel>()
            populateViewModels(content, into = layoutModels, origin = origin, path = path + LayoutStep(element.id, index))
            for ((id, viewModel) in layoutModels) {
                val first = models[id]
                if (first == null) models[id] = viewModel else share(first, viewModel, id)
            }
        }
        return models
    }

    /** [other] was made for the same id in a later layout: the first one stands for both. */
    private fun share(viewModel: ViewModel, other: ViewModel, id: Int) {
        if (!canShareValue(viewModel.elementType, other.elementType)) {
            logger.log(
                "Id $id in window $windowUUID is a ${viewModel.elementType} in one layout of an AdaptiveView and a " +
                    "${other.elementType} in another: their values differ in kind, so they cannot share an id",
                LoggerLevel.error,
            )
        }
        viewModel.placement?.isShared = true
        hasElementsInSeveralPlaces = true
        // A state only one of them starts with.
        for ((key, state) in other.states) if (key !in viewModel.states) viewModel.states[key] = state
    }

    /**
     * Whether elements of the two types can be one element: a row of pictures in one layout and a column in
     * another, a Table and a List. Not when both have a value, of different kinds.
     */
    private fun canShareValue(type: String, other: String): Boolean {
        if (type == other) return true
        val (one, two) = listOf(type, other).map { ActionUIRegistry.lookup(it)?.valueType ?: ActionUIValueType.NONE }
        return one == two || one == ActionUIValueType.NONE || two == ActionUIValueType.NONE
    }

    /**
     * Shows layout [index] of the AdaptiveView [element] from now on. False when it is shown already. It
     * changes view models, so it is not for a composition; a layout pass may call it. An open sheet, cover or
     * popover of an element that only the layout left has closes for good: [onDismiss] gets its dismiss action
     * and the element's id.
     */
    internal fun useLayout(
        index: Int,
        element: ActionUIElement,
        viewModel: ViewModel,
        onDismiss: (actionID: String, viewID: Int) -> Unit = { _, _ -> },
    ): Boolean {
        val layout = element.layouts?.getOrNull(index) ?: return false
        if (viewModel.layoutInUse == index) return false
        closePresentations(element, viewModel, index, onDismiss)
        layout.content?.let { place(it, viewModel.placement?.path.orEmpty() + LayoutStep(element.id, index)) }
        viewModel.layoutInUse = index
        viewModel.value = layout.name
        logger.log("AdaptiveView ${element.id} in window $windowUUID shows layout '${layout.name}'", LoggerLevel.debug)
        return true
    }

    /** Marks as closed what elements of the layout shown present, when layout [next] of [element] has no such element. */
    private fun closePresentations(
        element: ActionUIElement,
        viewModel: ViewModel,
        next: Int,
        onDismiss: (actionID: String, viewID: Int) -> Unit,
    ) {
        val path = viewModel.placement?.path.orEmpty()
        fun walk(index: Int?, scope: LayoutScope, visit: (ActionUIElement) -> Unit) {
            val content = index?.let { element.layouts?.getOrNull(it)?.content } ?: return
            fun visitAll(placed: PlacedElement) {
                visit(placed.element)
                placedChildren(placed, scope).forEach { visitAll(it.placed) }
            }
            visitAll(PlacedElement(content, path + LayoutStep(element.id, index)))
        }
        val open = mutableListOf<ActionUIElement>()
        walk(viewModel.layoutInUse, LayoutScope.IN_USE) { one ->
            val states = viewModels[one.id]?.states
            if (states != null && PRESENTATION_FLAGS.any { states[it] == true }) open.add(one)
        }
        if (open.isEmpty()) return
        val staying = mutableSetOf<Int>()
        walk(next, LayoutScope.ALL) { staying.add(it.id) }
        for (one in open) {
            if (one.id in staying) continue
            val states = viewModels.getValue(one.id).states
            for (flag in PRESENTATION_FLAGS) {
                if (states[flag] != true) continue
                states[flag] = false
                val isDeclared = if (flag == SHEET_VISIBLE_STATE_KEY) one.sheet != null else one.fullScreenCover != null
                val actionID = DISMISS_ACTION_KEYS[flag]?.takeIf { isDeclared }?.let { one.properties?.stringProperty(it) }
                if (actionID != null) onDismiss(actionID, one.id)
            }
        }
    }

    /** The layout with [element] in it is shown: the element and those below it get its properties. */
    private fun place(element: ActionUIElement, path: LayoutPath) {
        val viewModel = viewModels[element.id]
        val placement = viewModel?.placement
        if (placement != null && placement.path != path) {
            placement.path = path
            if (placement.isShared) describe(viewModel, placement, element)
        }
        for (child in placedChildren(PlacedElement(element, path), LayoutScope.IN_USE)) place(child.placed.element, child.placed.path)
    }

    /**
     * The view model of an element in several layouts, brought to the JSON of the one now shown. What the host
     * or the user changed stays: the value, the properties set, the rows and states.
     */
    private fun describe(viewModel: ViewModel, placement: LayoutPlacement, element: ActionUIElement) {
        val fresh = makeViewModel(element)
        val takesValue = placement.valueIsFromJSON || !canShareValue(viewModel.elementType, fresh.elementType)
        if (element.type == "AdaptiveView") {
            // It has other layouts here. The one with the name shown so far goes on.
            viewModel.layoutInUse = element.layouts.orEmpty().indexOfFirst { it.name == viewModel.value }.takeIf { it >= 0 }
        }
        viewModel.redescribe(fresh, placement.dynamicSubviews[placement.path], takesValue)
        if (takesValue) placement.valueIsFromJSON = true
    }

    // MARK: - Runtime structural mutations (insertElement / insertRow / removeElement)
    //
    // The Android port of the Swift `WindowModel` mutation engine. Each mutation
    // writes the whole new container contents into the parent
    // [ViewModel.dynamicSubviews] - Compose snapshot state, so the write alone
    // recomposes the parent and its child loop re-runs with the merged container
    // (the shared build entry point's `effectiveElement` merges it back over the
    // authored subviews). The authored [element] graph is never mutated. There is
    // no `objectWillChange.send()` analog: snapshot state is the change signal,
    // exactly as for the value / state / property APIs.

    /**
     * Inserts [newElement] into the flat [container] (`children` / `destinations`)
     * of the element with [parentID], at [position]. Returns the inserted id.
     * Mirrors the Swift `WindowModel.insertElement`.
     */
    fun insertElement(
        newElement: ActionUIElement,
        parentID: Int,
        container: String,
        position: InsertPosition,
    ): Int {
        val parents = locateElements(parentID)
        if (parents.isEmpty() || !viewModels.containsKey(parentID)) throw InsertError.ParentNotFound(parentID)
        val containers = parents.map { effectiveFlatContainer(it, container) }
        val indices = insertionIndices(containers) { resolveFlatIndex(it, position, container) }

        val newIDs = collectAllElementIDs(newElement)
        val conflicts = newIDs.intersect(viewModels.keys)
        if (conflicts.isNotEmpty()) throw InsertError.IdConflict(conflicts.sorted())

        parents.forEachIndexed { place, parent ->
            setDynamicContainer(parent, container, containers[place].toMutableList().apply { add(indices[place], newElement) }.toList())
        }

        populateViewModels(newElement, into = viewModels, path = parents.first().path)
        dynamicallyInsertedIDs.getOrPut(parentID) { mutableSetOf() }.addAll(newIDs)
        logger.log(
            "Inserted element id ${newElement.id} into parent $parentID.$container at index ${indices.first()}",
            LoggerLevel.debug,
        )
        return newElement.id
    }

    /**
     * Inserts a row of [cells] into a `rows` [container] (`Grid`), at [position]
     * (before/after are rejected - rows have no synthetic id). Returns the cell
     * ids in order. Mirrors the Swift `WindowModel.insertRow`.
     */
    fun insertRow(
        cells: List<ActionUIElement>,
        parentID: Int,
        container: String,
        position: InsertPosition,
    ): List<Int> {
        if (position is InsertPosition.Before || position is InsertPosition.After) {
            throw InsertError.UnsupportedPositionForRowContainer(container)
        }
        val parents = locateElements(parentID)
        if (parents.isEmpty() || !viewModels.containsKey(parentID)) throw InsertError.ParentNotFound(parentID)
        val containers = parents.map { effectiveRowsContainer(it) }
        val indices = insertionIndices(containers) { resolveRowIndex(it, position) }

        val newIDs = mutableSetOf<Int>()
        for (cell in cells) newIDs.addAll(collectAllElementIDs(cell))
        val conflicts = newIDs.intersect(viewModels.keys)
        if (conflicts.isNotEmpty()) throw InsertError.IdConflict(conflicts.sorted())

        parents.forEachIndexed { place, parent ->
            setDynamicContainer(parent, container, containers[place].toMutableList().apply { add(indices[place], cells.toList()) }.toList())
        }

        for (cell in cells) populateViewModels(cell, into = viewModels, path = parents.first().path)
        dynamicallyInsertedIDs.getOrPut(parentID) { mutableSetOf() }.addAll(newIDs)
        logger.log(
            "Inserted row of ${cells.size} cells into parent $parentID.$container at row ${indices.first()}",
            LoggerLevel.debug,
        )
        return cells.map { it.id }
    }

    /**
     * Removes the element with [viewID] from its flat / rows container, cascade-
     * cleaning the view models of it and all descendants. Refuses the window root;
     * single-child containers (`content` / `sidebar` / ...) are not removable (swap
     * via property / LoadableView), nor is a direct member of `toolbar`, `contextMenu`
     * or `swipeActions` (Apple can remove those). For a `Grid` row, only individual cells (which
     * carry ids) are addressable. Mirrors the Swift `WindowModel.removeElement`.
     */
    fun removeElement(viewID: Int) {
        if (viewID == element?.id) throw InsertError.RootRemovalForbidden(viewID)
        if (!viewModels.containsKey(viewID)) throw InsertError.ViewNotFound(viewID)
        // From every layout it is in, or not at all.
        val locations = locateParents(viewID)
        if (locations.isEmpty()) throw InsertError.ViewNotFound(viewID)
        for (location in locations) {
            val parentID = location.parent.element.id
            if (!viewModels.containsKey(parentID)) throw InsertError.ParentNotFound(parentID)
        }

        // The subtree as it is now, not as loaded: elements inserted inside it go with it, and an
        // element removed from it earlier may have had its id reused elsewhere, which must stay.
        val descendantIDs = mutableSetOf<Int>()
        for (location in locations) descendantIDs += collectEffectiveElementIDs(location.removed)
        for (location in locations) removeChild(viewID, location)
        // An element of the subtree that another layout has elsewhere stays.
        if (hasElementsInSeveralPlaces) element?.let { descendantIDs -= collectEffectiveElementIDs(PlacedElement(it, emptyList())) }

        // A LoadableView inside the removed subtree takes the content it loaded along,
        // and its ownership record goes too, as on Apple: a record left behind would let
        // a later LoadableView with the same id remove models that now belong to others.
        for (id in descendantIDs.toList()) descendantIDs += collectAndRemoveSubViewIDs(id)
        for (id in descendantIDs) viewModels.remove(id)
        transitionPlayedIDs.removeAll(descendantIDs)
        for (location in locations) {
            val parentID = location.parent.element.id
            dynamicallyInsertedIDs[parentID]?.removeAll(descendantIDs)
            if (dynamicallyInsertedIDs[parentID]?.isEmpty() == true) dynamicallyInsertedIDs.remove(parentID)
        }
        for (id in descendantIDs) dynamicallyInsertedIDs.remove(id)
        logger.log(
            "Removed element id $viewID from parent ${locations.first().parent.element.id}.${locations.first().container}; " +
                "cleaned ${descendantIDs.size} view model(s)",
            LoggerLevel.debug,
        )
    }

    private fun removeChild(viewID: Int, location: ParentLocation) {
        when (location.shape) {
            ContainerShape.FLAT -> {
                val current = effectiveFlatContainer(location.parent, location.container)
                setDynamicContainer(location.parent, location.container, current.filterNot { it.id == viewID })
            }
            ContainerShape.ROWS -> {
                val current = effectiveRowsContainer(location.parent)
                setDynamicContainer(location.parent, location.container, current.map { row -> row.filterNot { it.id == viewID } })
            }
        }
    }

    /**
     * Where to insert in each of a parent's places, whose containers are [containers]: the index [resolve]
     * finds, or the end where the position means nothing (a sibling only another layout has). Throws when it
     * means nothing in all of them, as for the place shown.
     */
    private fun <T> insertionIndices(containers: List<List<T>>, resolve: (List<T>) -> Int): List<Int> {
        val results = containers.map { runCatching { resolve(it) } }
        if (results.none { it.isSuccess }) throw results.first().exceptionOrNull()!!
        return results.mapIndexed { place, result -> result.getOrElse { containers[place].size } }
    }

    // MARK: - Effective-tree helpers

    /** An element in the tree, and the layouts of AdaptiveViews it is in there. */
    private data class PlacedElement(val element: ActionUIElement, val path: LayoutPath)

    /** A child as it is found in its parent. [shape] null: it cannot be removed from there. */
    private data class PlacedChild(val placed: PlacedElement, val container: String, val shape: ContainerShape?)

    /** Which layouts of an AdaptiveView a walk of the tree goes into. */
    private enum class LayoutScope { ALL, IN_USE }

    /** The runtime structural mutations of an element ([ViewModel.dynamicSubviews]) in one of its places. */
    private fun dynamicSubviews(parent: PlacedElement): Map<String, Any>? {
        val viewModel = viewModels[parent.element.id] ?: return null
        val placement = viewModel.placement
        return if (placement?.isShared == true) placement.dynamicSubviews[parent.path] else viewModel.dynamicSubviews
    }

    /** Writes a container override of [parent], and into its [ViewModel.dynamicSubviews] for the place shown. */
    private fun setDynamicContainer(parent: PlacedElement, container: String, value: Any) {
        val viewModel = viewModels[parent.element.id] ?: return
        val placement = viewModel.placement
        if (placement?.isShared == true) {
            placement.dynamicSubviews[parent.path] = placement.dynamicSubviews[parent.path].orEmpty() + (container to value)
            // The view model describes one of the places, the one shown.
            if (placement.path != parent.path) return
        }
        viewModel.dynamicSubviews[container] = value
    }

    /**
     * The live contents of a flat [container] of [parent]: the runtime override if present, else the
     * authored field.
     */
    private fun effectiveFlatContainer(parent: PlacedElement, container: String): List<ActionUIElement> {
        @Suppress("UNCHECKED_CAST")
        (dynamicSubviews(parent)?.get(container) as? List<ActionUIElement>)?.let { return it }
        return when (container) {
            "children" -> parent.element.children.orEmpty()
            "destinations" -> parent.element.destinations.orEmpty()
            else -> emptyList()
        }
    }

    /** The live `rows` contents of [parent]: the override if present, else authored. */
    private fun effectiveRowsContainer(parent: PlacedElement): List<List<ActionUIElement>> {
        @Suppress("UNCHECKED_CAST")
        (dynamicSubviews(parent)?.get("rows") as? List<List<ActionUIElement>>)?.let { return it }
        return parent.element.rows.orEmpty()
    }

    /** The element's children in the effective tree, and of the layouts in [scope] for an AdaptiveView. */
    private fun placedChildren(parent: PlacedElement, scope: LayoutScope): List<PlacedChild> = buildList {
        fun add(child: ActionUIElement, container: String, shape: ContainerShape?) =
            add(PlacedChild(PlacedElement(child, parent.path), container, shape))
        for (container in listOf("children", "destinations")) {
            for (child in effectiveFlatContainer(parent, container)) add(child, container, ContainerShape.FLAT)
        }
        for (row in effectiveRowsContainer(parent)) for (child in row) add(child, "rows", ContainerShape.ROWS)
        for (child in nonInsertableSubElements(parent.element)) add(child, "", null)
        val shown = viewModels[parent.element.id]?.layoutInUse
        parent.element.layouts.orEmpty().forEachIndexed { index, layout ->
            val content = layout.content
            if (content != null && (scope == LayoutScope.ALL || shown == index)) {
                add(PlacedChild(PlacedElement(content, parent.path + LayoutStep(parent.element.id, index)), "layouts", null))
            }
        }
    }

    private fun resolveFlatIndex(arr: List<ActionUIElement>, position: InsertPosition, container: String): Int =
        when (position) {
            is InsertPosition.Append -> arr.size
            is InsertPosition.Prepend -> 0
            is InsertPosition.At -> {
                if (position.index < 0 || position.index > arr.size) {
                    throw InsertError.PositionOutOfBounds(position.index, arr.size)
                }
                position.index
            }
            is InsertPosition.Before -> {
                val idx = arr.indexOfFirst { it.id == position.siblingID }
                if (idx < 0) throw InsertError.SiblingNotFound(position.siblingID, container)
                idx
            }
            is InsertPosition.After -> {
                val idx = arr.indexOfFirst { it.id == position.siblingID }
                if (idx < 0) throw InsertError.SiblingNotFound(position.siblingID, container)
                idx + 1
            }
        }

    private fun resolveRowIndex(rows: List<List<ActionUIElement>>, position: InsertPosition): Int =
        when (position) {
            is InsertPosition.Append -> rows.size
            is InsertPosition.Prepend -> 0
            is InsertPosition.At -> {
                if (position.index < 0 || position.index > rows.size) {
                    throw InsertError.PositionOutOfBounds(position.index, rows.size)
                }
                position.index
            }
            is InsertPosition.Before, is InsertPosition.After ->
                throw InsertError.UnsupportedPositionForRowContainer("rows")
        }

    /**
     * Ids of the subtree rooted at [viewID] (including itself), or null if the view is not in
     * this window. Pull-to-refresh uses it so a client mutation anywhere inside a refreshing
     * view (e.g. a `ScrollView`'s content) is recognized as the end signal. Mirrors Swift's
     * `WindowModel.subtreeIDs(of:)`.
     */
    internal fun subtreeIDs(viewID: Int): Set<Int>? =
        locateElements(viewID).takeIf { it.isNotEmpty() }?.flatMapTo(mutableSetOf()) { collectAllElementIDs(it.element) }

    /**
     * Every positive element id within [element]'s subtree (itself + descendants
     * across all registered containers; the per-row `template` excepted, as in
     * [populateViewModels]). Used for id-conflict checks and cascade cleanup.
     */
    private fun collectAllElementIDs(element: ActionUIElement): Set<Int> {
        val ids = mutableSetOf<Int>()
        fun walk(e: ActionUIElement) {
            if (e.hasViewModel) ids.add(e.id)
            e.subElements().forEach { walk(it) }
        }
        walk(element)
        return ids
    }

    /**
     * The ids of the elements with a view model within [placed]'s subtree in the effective tree (each
     * container's override, else the authored one), the subtree as it is now, in every layout. Used for
     * cascade cleanup on removal. Mirrors Swift's `collectEffectiveElementIDs(in:)`.
     */
    private fun collectEffectiveElementIDs(placed: PlacedElement): Set<Int> {
        val ids = mutableSetOf<Int>()
        fun walk(p: PlacedElement) {
            if (p.element.hasViewModel) ids.add(p.element.id)
            for (child in placedChildren(p, LayoutScope.ALL)) walk(child.placed)
        }
        walk(placed)
        return ids
    }

    /**
     * Single-child, toolbar and decoration members - the non-insertable containers, walked for
     * nested-parent lookup, so a stack inside one of them takes inserts and removals. Apple walks
     * the same containers (ActionUISubviewContainers), but there a member of contextMenu, swipeActions or
     * toolbar is in a flat container it can be removed from; on Android it is not.
     */
    private fun nonInsertableSubElements(e: ActionUIElement): List<ActionUIElement> = buildList {
        e.content?.let { add(it) }
        e.destination?.let { add(it) }
        e.sidebar?.let { add(it) }
        e.detail?.let { add(it) }
        e.toolbar?.let { addAll(it) }
        e.persistentToolbar?.let { addAll(it) }
        e.sheet?.let { add(it) }
        e.fullScreenCover?.let { add(it) }
        e.popover?.let { add(it) }
        e.overlay?.let { add(it) }
        e.background?.let { add(it) }
        e.label?.let { add(it) }
        e.contextMenu?.let { addAll(it) }
        e.contextMenuPreview?.let { add(it) }
        e.swipeActions?.let { addAll(it) }
        e.safeAreaInset?.let { add(it) }
    }

    /**
     * Every place of the element with [id] in the effective tree: one, unless several layouts of an
     * AdaptiveView have it. The place its view model describes, the one shown, comes first.
     */
    private fun locateElements(id: Int): List<PlacedElement> {
        val root = element ?: return emptyList()
        val places = mutableListOf<PlacedElement>()
        // True to stop.
        fun walk(placed: PlacedElement): Boolean {
            if (placed.element.id == id) {
                places.add(placed)
                return !hasElementsInSeveralPlaces
            }
            return placedChildren(placed, LayoutScope.ALL).any { walk(it.placed) }
        }
        walk(PlacedElement(root, emptyList()))
        return shownFirst(places, id) { it.path }
    }

    /** Where a child lives in the effective tree: its owning flat / rows container. */
    private data class ParentLocation(
        val parent: PlacedElement,
        val container: String,
        val shape: ContainerShape,
        val removed: PlacedElement,
    )

    /**
     * The parent of the element with [id] in each of its places, the one shown first. Empty when it is not in
     * the tree, or when it cannot be removed from one of them (a single-element or toolbar member).
     */
    private fun locateParents(id: Int): List<ParentLocation> {
        val root = element ?: return emptyList()
        val locations = mutableListOf<ParentLocation>()
        var isFixed = false
        // True to stop.
        fun walk(parent: PlacedElement): Boolean {
            val children = placedChildren(parent, LayoutScope.ALL)
            val child = children.firstOrNull { it.placed.element.id == id }
            if (child != null) {
                if (child.shape == null) {
                    isFixed = true
                    return true
                }
                locations.add(ParentLocation(parent, child.container, child.shape, child.placed))
                if (!hasElementsInSeveralPlaces) return true
            }
            return children.any { it.placed.element.id != id && walk(it.placed) }
        }
        walk(PlacedElement(root, emptyList()))
        return if (isFixed) emptyList() else shownFirst(locations, id) { it.removed.path }
    }

    private fun <Place> shownFirst(places: List<Place>, id: Int, path: (Place) -> LayoutPath): List<Place> {
        val shown = viewModels[id]?.placement?.path ?: return places
        return places.sortedByDescending { path(it) == shown }
    }
}

/**
 * CompositionLocal carrying the active [WindowModel] through the rendered tree.
 * `ActionUI.Render` provides it; value-bearing builders read
 * `LocalWindowModel.current?.viewModels?.get(element.id)` to bind to their
 * runtime [ViewModel]. The same pattern as [LocalActionUILogger] /
 * `LocalStackAxis`.
 *
 * Defaults to `null` so a control rendered without a hosting window (or in a
 * context that never set one up) degrades gracefully to local composition state
 * instead of crashing. `staticCompositionLocalOf` because the value is set once
 * at the render root and does not change within the tree.
 */
val LocalWindowModel: ProvidableCompositionLocal<WindowModel?> =
    staticCompositionLocalOf { null }
