package com.abracode.actionui.Common

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.SnapshotStateMap
import com.abracode.actionui.Helpers.ModalEnvironment
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import java.util.concurrent.CopyOnWriteArrayList

/**
 * Per-view runtime state holder. The Android counterpart of Swift's
 * `ViewModel` (`ActionUI/Common/ViewModel.swift`), one instance per element id,
 * owned by the enclosing [WindowModel] and looked up by element builders via
 * [LocalWindowModel].
 *
 * ## Compose state interop (the load-bearing decision)
 *
 * Swift's `ViewModel` is an `ObservableObject` whose `@Published var value` /
 * `var states` drive SwiftUI refresh through `objectWillChange.send()`. The
 * Android analog uses **Compose snapshot state**: [value] is backed by
 * `mutableStateOf` and [states] by `mutableStateMapOf`. A `@Composable` builder
 * that reads `viewModel.value` is automatically subscribed, so when the host
 * calls `ActionUIModel.setElementValue(...)` and that writes [value], the field
 * recomposes - exactly the role `@Published` + `objectWillChange` plays on
 * Apple, with no `objectWillChange.send()` call needed.
 *
 * Snapshot state was chosen over a `StateFlow`-backed holder because the value
 * is read *directly inside composition* (a `StateFlow` would force a
 * `collectAsState` indirection) and because all mutation happens on the main
 * thread from Compose callbacks or host handlers - the same single-threaded,
 * no-`@MainActor`-analog stance [ActionUIModel] already takes. There is no async
 * model layer, which is also why TextEditor needs no cursor-jump hardening.
 *
 * ## Properties at runtime
 *
 * Swift's `validatedProperties` is one mutable dictionary holding the authored
 * (validated) properties that `setElementProperty` then mutates in place. The
 * Android split keeps the authored JSON immutable and observes only the runtime
 * writes: [authoredProperties] is the element's decoded `properties` object
 * (seeded by `WindowModel.populateViewModels`), and [propertyOverrides] is a
 * [SnapshotStateMap] of host-set values layered over it. The shared build entry
 * point (`Helpers/ViewModifierHelper.kt`) merges the two into the element each
 * recomposition, so a `setElementProperty` write reaches every property consumer
 * - the modifier chain and the element builder alike - exactly as on Apple,
 * where views read `validatedProperties`. Android has no central validation
 * stage (not decided yet); overridden values are
 * validated warn-and-skip at read time like authored ones.
 *
 * [mutationToken] increments on every `setElementProperty` / `setElementState`
 * / `setElementValue` call, mirroring the Swift member: it is the default
 * watched value of the `animation` modifier ("animate any mutation",
 * `Helpers/AnimationHelper.kt`). The Apple-side `PendingUpdateTracker`
 * cursor-jump guard it also feeds has no Android analog (no async model layer,
 * see above).
 *
 * ## Deferred vs. the Swift ViewModel
 *
 * The following Swift members are intentionally **not** ported here, because the
 * Android features that drive them are themselves not ported:
 *
 *   * `templateContext` - data-driven template rendering (List rows, ZStack
 *     templates) is not ported.
 *
 * [dynamicSubviews] - runtime structural mutation - **is** now ported (see its
 * doc below).
 */
class ViewModel {
    /**
     * Where this element's content came from (see [JSONContentOrigin]); null for the host's own
     * content: ActionUI JSON that the host passed in, or an element it inserted at run time. Set
     * when the model is made, by the load that brought the element in.
     */
    var origin: JSONContentOrigin? = null
        internal set

    /**
     * The element's current value (e.g. a text field's string). Backed by
     * Compose snapshot state so reads inside composition subscribe and host-side
     * writes through [ActionUIModel.setElementValue] trigger recomposition.
     */
    var value: Any?
        get() = storedValue
        set(newValue) {
            storedValue = newValue
            placement?.valueIsFromJSON = false
        }

    private var storedValue: Any? by mutableStateOf(null)

    /** For an element in an AdaptiveView's layouts (see [LayoutPlacement]). */
    internal var placement: LayoutPlacement? = null

    /**
     * An AdaptiveView's: the layout it shows, by its place in `layouts`; null before the first size.
     * Set by [WindowModel.useLayout], with the value.
     */
    internal var layoutInUse: Int? by mutableStateOf(null)

    /** A GeometryReader's: the `[width, height]` its `sizeChangeActionID` was last fired with. */
    internal var sentSize: List<Double>? = null

    /**
     * Describes the element as another layout of an AdaptiveView has it ([WindowModel.useLayout]), [fresh]
     * being a view model as that layout's JSON starts it. The host's properties, the states and the rows stay.
     */
    internal fun redescribe(fresh: ViewModel, dynamicSubviews: Map<String, Any>?, takingValue: Boolean) {
        elementType = fresh.elementType
        authoredProperties = fresh.authoredProperties
        val hostProperties = placement?.hostProperties.orEmpty()
        propertyOverrides.keys.retainAll { it in hostProperties }
        for ((name, override) in fresh.propertyOverrides) if (name !in hostProperties) propertyOverrides[name] = override
        this.dynamicSubviews.clear()
        dynamicSubviews?.let { this.dynamicSubviews.putAll(it) }
        if (takingValue) storedValue = fresh.value
    }

    /**
     * View-specific state keyed by name (e.g. a future ProgressView's
     * `"progress"`). Backed by a [SnapshotStateMap] for per-key observability,
     * mirroring the Swift `@Published var states`.
     */
    val states: SnapshotStateMap<String, Any> = mutableStateMapOf()

    private val stateObservers = CopyOnWriteArrayList<Pair<String, (Any?) -> Unit>>()

    /**
     * Calls [handler] now with the state [key] (null when it was never set), then once each time the host sets it, in
     * that order and on the host's thread, until the result is closed. For an element whose state is a message and not
     * something to draw, such as a line to append: reading [states] in a composition or a snapshotFlow sees only the
     * last of two values set one right after the other. A value the element itself puts in [states] is not told,
     * and neither are rows, which ActionUIModel writes in another way.
     * The counterpart of Swift's `observeStates`.
     */
    fun observeState(key: String, handler: (Any?) -> Unit): AutoCloseable {
        val observer = Pair(key, handler)
        stateObservers.add(observer)
        handler(states[key])
        return AutoCloseable { stateObservers.removeAll { it === observer } }
    }

    /** The host's write of a state. */
    internal fun setState(key: String, value: Any) {
        states[key] = value
        for ((observed, handler) in stateObservers) if (observed == key) handler(value)
    }

    /**
     * The environment around this element, which its sheet, full-screen cover or popover takes (null before the
     * element is first composed); set where the element is composed, outside its own (ViewModifierHelper.kt).
     */
    internal var modalEnvironment: ModalEnvironment? by mutableStateOf(null)

    /**
     * The element-level modal host presenting this element's sheet and cover (ElementModalHost.kt), null while
     * none has claimed them. Several hosts can see one model (two LoadableViews showing one JSON share their
     * elements' models); only the one that claimed it presents, so one tap opens one sheet.
     */
    internal var modalPresenter: Any? by mutableStateOf(null)

    /**
     * For a template container: the last row a row-bound control in it wrote (TemplateHelper.writeRowCell): its
     * index, the row before and the row after. A row's open sheet or popover stays open for its own write (that
     * exact change) and closes for the host's (RowModalCarrier.kt). Not observed.
     */
    internal var lastRowWrite: RowWrite? = null

    /** One row-bound control's write into a template container's rows ([lastRowWrite]). */
    internal data class RowWrite(val index: Int, val oldRow: List<String>, val newRow: List<String>)

    /** The element's type name (e.g. "TextField"). Used by the value-string API. */
    var elementType: String = ""

    /**
     * The element's authored `properties` JSON, as decoded (and platform-
     * filtered) from the JSON. Immutable; the read-side base layer of
     * [ActionUIModel.getElementProperty] and of the effective-properties merge.
     */
    var authoredProperties: JsonObject? = null
        internal set

    /**
     * Host-set property values ([ActionUIModel.setElementProperty]) layered over
     * [authoredProperties], stored as [JsonElement] so the merge back into the
     * element's `properties` object is direct. Backed by a [SnapshotStateMap]:
     * the shared build entry point reads it during composition, so a property
     * write recomposes the element with the new value.
     */
    val propertyOverrides: SnapshotStateMap<String, JsonElement> = mutableStateMapOf()

    /**
     * Increments on every `setElementProperty` / `setElementState` /
     * `setElementValue` call (the Swift `mutationToken` contract). Snapshot
     * state: the `animation` modifier watches it (its default "animate any
     * mutation" trigger) by reading it during composition.
     */
    var mutationToken: Int by mutableStateOf(0)
        internal set

    /**
     * Runtime structural-mutation overrides, keyed by named container
     * (`children` / `destinations` / `rows`). The Android analog of Swift's
     * `ViewModel.dynamicSubviews`: [WindowModel.insertElement] /
     * [WindowModel.insertRow] / [WindowModel.removeElement] write the *whole* new
     * container contents here (a `List<ActionUIElement>` for a flat container, a
     * `List<List<ActionUIElement>>` for `rows`), and the shared build entry point
     * (`Helpers/ViewModifierHelper.kt` `effectiveElement`) merges them back over
     * the element's authored subviews each recomposition.
     *
     * Backed by a [SnapshotStateMap], so a mutation recomposes the declaring
     * parent (its `effectiveElement` read subscribes) and its child loop re-runs
     * with the new container - the same change-propagation `value` / `states`
     * use, with no explicit notification (Swift needs `objectWillChange.send()`).
     * Empty for the overwhelmingly common case of a never-mutated element.
     */
    val dynamicSubviews: SnapshotStateMap<String, Any> = mutableStateMapOf()

    /**
     * Pull-to-refresh: this view and all its descendant ids, captured when a refresh starts
     * (see [ActionUIModel.beginRefresh]). A client mutation to any of them ends the refresh, so
     * updating a `ScrollView`'s inner content counts, not only a mutation to the container's own
     * id. Null when no refresh is in flight. Plain (not snapshot) state - only the boolean
     * `states[`[ActionUIModel.REFRESHING_STATE_KEY]`]` drives the indicator's recomposition.
     */
    var refreshSubtreeIDs: Set<Int>? = null
}
