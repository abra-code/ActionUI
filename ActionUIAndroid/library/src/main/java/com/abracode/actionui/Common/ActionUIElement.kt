package com.abracode.actionui.Common

import java.util.concurrent.atomic.AtomicInteger
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject

/**
 * Base shape of a decoded ActionUI element.
 *
 * ## Named containers
 *
 * SwiftUI's `ActionUIElement` stores every nested view under a stringly-typed
 * `subviews: [String: Any]?` dictionary whose keys are *named containers* - some
 * holding an **array** of elements (`children`, `destinations`, `toolbar`,
 * `commands`, and `rows` as an array-of-arrays) and some a **single** child
 * element (`content`, `destination`, `sidebar`, `detail`, `label`, `popover`,
 * `template`, `sheet`, `fullScreenCover`, `overlay`, `background`). See
 * `ActionUI/Common/ActionUIElement.swift`.
 *
 * Android models these as explicit, typed fields rather than one untyped map:
 * it is idiomatic Kotlin, decodes natively with `kotlinx.serialization` (a JSON
 * array -> `List<ActionUIElement>`, a JSON object -> `ActionUIElement`), and the
 * existing renderer already reads `element.children` directly everywhere. New
 * named containers are added here one field at a time, as the elements that use
 * them are ported - the same incremental stance the rest of the port takes.
 *
 * Implemented so far:
 *   * [children] - the array container (stacks, Group, ...).
 *   * [content]  - the first **single-child** container (ScrollView, and the
 *     GroupBox / LabeledContent / DisclosureGroup family). A single child,
 *     never an array on Android: author multiple children by wrapping them in a
 *     `VStack` / `Group`.
 *   * [template] - the data-driven repeater container (`List`, `Section`): a
 *     single element rendered once per data row, with `$1`/`$2`/`$0` column
 *     substitution (see `Helpers/TemplateHelper.kt`). Unlike [children] /
 *     [content] it is **excluded from [subElements]**: a template is instanced
 *     per row through throw-away rendering, not registered once in the window's
 *     [ViewModel] pool, so its own id (and its descendants') must not collide
 *     with the rest of the tree. Mirrors Swift, where template instances use
 *     throw-away `ViewModel`s rather than the window pool.
 *   * [destination] - a `NavigationLink`'s inline push target (a single view).
 *   * [destinations] - a `NavigationStack`'s array of push targets, each
 *     addressed by its `id` via a link/row's `destinationViewId`. Both
 *     navigation containers are registered (included in [subElements]) so their
 *     descendants get [ViewModel]s and are host-addressable.
 *   * [sidebar] / [detail] - a `NavigationSplitView`'s two single-child panes
 *     (the list pane and the detail pane). Registered (in [subElements]); the
 *     detail pane is driven by the sidebar selection (`destinationViewId` ->
 *     `destinations`) on tablets/foldables, collapsing to one pane on phones.
 *   * [toolbar] - the array of `ToolbarItem`/`ToolbarItemGroup` declared on any
 *     element; consumed by the navigation screen's `ToolbarHost` (Scaffold top/
 *     bottom bar), not rendered inline. Registered (in [subElements]) so each
 *     item's `content`/`children` get [ViewModel]s.
 *   * [persistentToolbar] - the same `ToolbarItem`/`ToolbarItemGroup` shapes, but
 *     declared on a `NavigationStack` / `NavigationSplitView` and kept in the bar
 *     on EVERY screen inside that container rather than on the one screen that
 *     declares them. Read only by those two containers (see
 *     `Helpers/ToolbarHelper.kt`); anywhere else it renders nothing and
 *     `WindowModel` warns at load. A `toolbar` on one of those two types is a
 *     deprecated alias for it. Registered (in [subElements]) like [toolbar].
 *   * [sheet] / [fullScreenCover] - the element-level modal subviews any element
 *     may declare; presented by `Helpers/ElementModalHost.kt` when the carrier's
 *     `states["sheetVisible"]` / `states["fullScreenCoverVisible"]` flips true,
 *     not rendered inline. Registered (in [subElements]) so the modal content's
 *     controls get [ViewModel]s and are host-addressable, like on Apple.
 *   * [popover] - the anchored-presentation subview any element may declare;
 *     presented by `Helpers/PopoverHelper.kt` as a [androidx.compose.ui.window.Popup]
 *     anchored at the carrier when `states["popoverVisible"]` flips true (a tap
 *     on the carrier toggles it, Apple's `PopoverHelper.swift` contract).
 *     Registered (in [subElements]) like the modal containers.
 *   * [rows] - `Grid`'s array-of-arrays container: each inner array is one
 *     grid row's cells, in column order. Registered (flattened into
 *     [subElements]) so cells get [ViewModel]s like any other child.
 *   * [overlay] / [background] - the decoration subviews any element may
 *     declare (SwiftUI's `.overlay(alignment:)` / `.background(alignment:)`,
 *     positioned by the `overlayAlignment` / `backgroundAlignment` properties).
 *     Composed at the carrier by `Helpers/ViewModifierHelper.kt` as
 *     size-matched siblings in a `Box` - behind the element ([background]) or
 *     above it ([overlay]) - never affecting its layout size. Registered (in
 *     [subElements]) so decoration content (e.g. a badge `Button`) gets
 *     [ViewModel]s and is host-addressable.
 *   * [layouts] - an `AdaptiveView`'s arrangements, each with a view ([AdaptiveLayout]).
 *     Registered (in [subElements]); the same id in two of them is one element, with one
 *     [ViewModel].
 *
 * Any traversal of the element tree (id registration, etc.) should iterate
 * [subElements] so it automatically covers every named container as more are
 * added (the per-row [template] excepted, by design).
 */
interface ActionUIElementBase {
    val id: Int
    val type: String
    val properties: JsonObject?
    val children: List<ActionUIElement>?
    val content: ActionUIElement?
    val template: ActionUIElement?
    val destination: ActionUIElement?
    val destinations: List<ActionUIElement>?
    val sidebar: ActionUIElement?
    val detail: ActionUIElement?
    val toolbar: List<ActionUIElement>?
    val persistentToolbar: List<ActionUIElement>?
    val sheet: ActionUIElement?
    val fullScreenCover: ActionUIElement?
    val popover: ActionUIElement?
    val rows: List<List<ActionUIElement>>?
    val overlay: ActionUIElement?
    val background: ActionUIElement?
    // contextMenu / contextMenuPreview mirror SwiftUI's `.contextMenu(menuItems:preview:)`,
    // which is two ViewBuilders: contextMenu is the action-item array (real Button / Divider
    // elements), contextMenuPreview is the optional single arbitrary view shown above the menu.
    val contextMenu: List<ActionUIElement>?
    val contextMenuPreview: ActionUIElement?
    // swipeActions mirrors SwiftUI's `.swipeActions(edge:allowsFullSwipe:)`: an array of real
    // Button elements revealed by swiping a List row (delete / complete / flag). Each Button
    // carries its own title / systemImage / role / tint / actionID, plus an optional `edge`
    // ("leading"/"trailing", default trailing) and `allowsFullSwipe`.
    val swipeActions: List<ActionUIElement>?
    // safeAreaInset mirrors SwiftUI's `.safeAreaInset(edge:alignment:spacing:)`: a single view placed
    // in the safe area on an edge, with the main content insetting to avoid it. The inset view's own
    // properties parameterize it: `safeAreaEdge` ("top"/"bottom"/"leading"/"trailing", default bottom).
    val safeAreaInset: ActionUIElement?
    // label: a Menu's trigger view, shown instead of its title (SwiftUI `Menu { } label: { }`).
    val label: ActionUIElement?
    // layouts: the arrangements an AdaptiveView chooses from by its size.
    val layouts: List<AdaptiveLayout>?
}

@Serializable
data class ActionUIElement(
    override val id: Int = 0,
    override val type: String = "",
    override val properties: JsonObject? = null,
    override val children: List<ActionUIElement>? = null,
    override val content: ActionUIElement? = null,
    override val template: ActionUIElement? = null,
    override val destination: ActionUIElement? = null,
    override val destinations: List<ActionUIElement>? = null,
    override val sidebar: ActionUIElement? = null,
    override val detail: ActionUIElement? = null,
    override val toolbar: List<ActionUIElement>? = null,
    override val persistentToolbar: List<ActionUIElement>? = null,
    override val sheet: ActionUIElement? = null,
    override val fullScreenCover: ActionUIElement? = null,
    override val popover: ActionUIElement? = null,
    override val rows: List<List<ActionUIElement>>? = null,
    override val overlay: ActionUIElement? = null,
    override val background: ActionUIElement? = null,
    override val contextMenu: List<ActionUIElement>? = null,
    override val contextMenuPreview: ActionUIElement? = null,
    override val swipeActions: List<ActionUIElement>? = null,
    override val safeAreaInset: ActionUIElement? = null,
    override val label: ActionUIElement? = null,
    @Serializable(with = AdaptiveLayoutsSerializer::class)
    override val layouts: List<AdaptiveLayout>? = null
) : ActionUIElementBase

/**
 * Whether the element gets a [ViewModel] when its window loads. Only a positive id can be read and set by the
 * host; an AdaptiveView needs its view model in any case, for the layout it shows.
 */
internal val ActionUIElement.hasViewModel: Boolean
    get() = id > 0 || (id < 0 && type == "AdaptiveView")

/**
 * This element with every contained element that has no `type` left out, at any depth: from the
 * arrays, and a single-element slot set to null. [PlatformFilter] leaves such an element when its
 * type is given only for other platforms (`"type:macos"` and no `type`), and it is not shown here,
 * as Swift's `ElementSlot` and the Web renderer skip it when the JSON loads: it takes no
 * place in a container and its id is not registered. The element itself is kept whatever its
 * type (the caller decides what a root with none means). Each one left out is logged at info.
 *
 * Every decode of ActionUI JSON runs through here, so it also gives each element without an id a unique
 * negative one ([generateNegativeID]), as Swift and the Web renderer do: a List selects a child row by its id.
 * Ids in JSON are positive, so a negative one is replaced the same way, with a warning. Only positive ids
 * register a state; an element built in Kotlin without an id keeps 0.
 *
 * And it drops a `frame` that Apple ignores (one mixing the fixed and flexible forms, or with a size that
 * is not a number: [invalidFrameReason]), with a warning, so no reader here applies part of it. A frame it
 * keeps has every spelling of infinity written "infinity" ([normalizingInfinity]).
 */
fun ActionUIElement.droppingUntypedElements(logger: ActionUILogger?): ActionUIElement {
    fun one(element: ActionUIElement?): ActionUIElement? = when {
        element == null -> null
        element.type.isEmpty() -> {
            logger?.log(SKIPPED_UNTYPED_ELEMENT, LoggerLevel.info)
            null
        }
        else -> element.droppingUntypedElements(logger)
    }
    fun list(elements: List<ActionUIElement>?): List<ActionUIElement>? = elements?.mapNotNull { one(it) }
    if (id < 0) logger?.log("Ignoring id $id on $type: an id must be a positive integer", LoggerLevel.warning)
    val frameIssue = invalidFrameReason(properties?.get("frame"))
    if (frameIssue != null) logger?.log(ignoredFrameMessage(type, id, frameIssue), LoggerLevel.warning)
    return copy(
        id = if (id > 0) id else generateNegativeID(),
        properties = when {
            frameIssue != null -> properties?.let { JsonObject(it - "frame") }
            else -> properties?.get("frame")
                ?.let { frame -> normalizingInfinity(frame).takeIf { it !== frame } }
                ?.let { frame -> JsonObject(properties + ("frame" to frame)) }
                ?: properties
        },
        children = list(children),
        content = one(content),
        template = one(template),
        destination = one(destination),
        destinations = list(destinations),
        sidebar = one(sidebar),
        detail = one(detail),
        toolbar = list(toolbar),
        persistentToolbar = list(persistentToolbar),
        sheet = one(sheet),
        fullScreenCover = one(fullScreenCover),
        popover = one(popover),
        rows = rows?.map { row -> row.mapNotNull { one(it) } },
        overlay = one(overlay),
        background = one(background),
        contextMenu = list(contextMenu),
        contextMenuPreview = one(contextMenuPreview),
        swipeActions = list(swipeActions),
        safeAreaInset = one(safeAreaInset),
        label = one(label),
        // Only an AdaptiveView's: an add-on's element may have a key of that name too.
        layouts = layouts?.takeIf { type == "AdaptiveView" }?.map { layout ->
            layout.logIssues(logger)
            layout.copy(content = one(layout.content))
        },
    )
}

// Starts at -2, as in Swift (ActionUIElement.generateNegativeID): -1 is never handed out.
private val negativeIDCounter = AtomicInteger(-2)

/** A unique negative id for an element whose JSON gives none (or an invalid one), as Swift's generateNegativeID. */
internal fun generateNegativeID(): Int = negativeIDCounter.getAndDecrement()

internal const val SKIPPED_UNTYPED_ELEMENT =
    "Skipped an element with no type (its type is given only for other platforms, or missing)"

/**
 * Every directly-contained child element, flattened across all named containers
 * in a stable order, for tree traversal (e.g. seeding view models by id). Add
 * each new single-child / array container here so existing walks pick it up
 * without change. The [template] container is intentionally **not** included:
 * its instances are rendered per row and never registered in the window pool.
 */
fun ActionUIElement.subElements(): List<ActionUIElement> = subElements(layouts = true)

/** [subElements], and whether with the views in an AdaptiveView's layouts. */
internal fun ActionUIElement.subElements(layouts: Boolean): List<ActionUIElement> = buildList {
    children?.let { addAll(it) }
    content?.let { add(it) }
    destination?.let { add(it) }
    destinations?.let { addAll(it) }
    sidebar?.let { add(it) }
    detail?.let { add(it) }
    toolbar?.let { addAll(it) }
    persistentToolbar?.let { addAll(it) }
    sheet?.let { add(it) }
    fullScreenCover?.let { add(it) }
    popover?.let { add(it) }
    rows?.forEach { addAll(it) }
    overlay?.let { add(it) }
    background?.let { add(it) }
    contextMenu?.let { addAll(it) }
    contextMenuPreview?.let { add(it) }
    swipeActions?.let { addAll(it) }
    safeAreaInset?.let { add(it) }
    label?.let { add(it) }
    if (layouts) this@subElements.layouts?.forEach { layout -> layout.content?.let { add(it) } }
}
