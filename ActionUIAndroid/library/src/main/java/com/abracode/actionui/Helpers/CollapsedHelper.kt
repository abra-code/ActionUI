package com.abracode.actionui.Helpers

import androidx.compose.runtime.Composable
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.LocalWindowModel
import com.abracode.actionui.Views.GroupSlotChildren
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull

/**
 * The `collapsed` property: an element that is taken out of the layout, as if it were an `EmptyView` - no room, no
 * spacing, no row, no cell - while its view model stays, so its value and properties can be read and set and it can be
 * shown again with `setElementProperty`. Mirror of `ActionUIView.swift`, which returns an `EmptyView` for one.
 *
 * A container sizes its children from the element tree (Common/StackFlexibility.kt), so it is not enough that a
 * collapsed element draws nothing: the tree each view is built from holds none ([laidOut], called by
 * [effectiveElement]), at any depth. The element itself draws nothing either ([BuildViewWithModifiers]), for a view
 * held in another way than as a child.
 */
internal const val COLLAPSED_KEY = "collapsed"

/** Whether the element's own properties collapse it (after [laidOut] or [effectiveElement]: with the host's changes). */
internal fun ActionUIElement.isCollapsed(): Boolean = properties?.booleanProperty(COLLAPSED_KEY) == true

/**
 * A function that gives an element as it is laid out now: without its collapsed descendants, authored so or by the host
 * at run time, and with one that the host has shown again. The element itself stays, its `collapsed` up to date.
 *
 * It reads the host's changes in the calling composition, so a view is built again when a descendant is collapsed or
 * shown: its size can depend on it. In a window where the host has changed no `collapsed`, only the authored ones are
 * looked at; the element itself is returned when there are none.
 */
@Composable
internal fun laidOut(): (ActionUIElement) -> ActionUIElement {
    val windowModel = LocalWindowModel.current
    val viewModels = windowModel?.viewModels?.takeIf { windowModel.changesCollapsed }
    fun live(element: ActionUIElement): Boolean? =
        if (viewModels == null || element.id <= 0) null
        else (viewModels[element.id]?.propertyOverrides?.get(COLLAPSED_KEY) as? JsonPrimitive)?.booleanOrNull
    return { element -> element.laidOut(::live) }
}

/** [laidOut] with the host's changes given by [live]: null where the authored property holds. */
internal fun ActionUIElement.laidOut(live: (ActionUIElement) -> Boolean?): ActionUIElement {
    val now = live(this)
    val withProperty = if (now == null || now == isCollapsed()) this
        else copy(properties = JsonObject(properties.orEmpty() + (COLLAPSED_KEY to JsonPrimitive(now))))
    fun List<ActionUIElement>.shown(): List<ActionUIElement> {
        // A Group's copy for one slot (Views/Group.kt, stackSlots): made of children that are laid out already.
        if (this is GroupSlotChildren) return this
        // A Tab is no view, and its place is the TabView's value: only its content can be collapsed, as on Apple.
        val shown = map { it.laidOut(live) }.filterNot { it.isCollapsed() && it.type != "Tab" }
        return if (shown.size == size && indices.all { shown[it] === this[it] }) this else shown
    }
    val children = withProperty.children?.shown()
    val rows = withProperty.rows?.let { rows ->
        val shown = rows.map { it.shown() }
        if (rows.indices.all { shown[it] === rows[it] }) rows else shown
    }
    // A NavigationStack keeps its content whole: it finds there the inline destinations of its links, and a screen pushed
    // from a link that is collapsed since stays. The content is laid out as it is built.
    val content = if (type == "NavigationStack") withProperty.content else withProperty.content?.laidOut(live)
    return if (children === withProperty.children && rows === withProperty.rows && content === withProperty.content) withProperty
        else withProperty.copy(children = children, rows = rows, content = content)
}

/**
 * What a lazy container or a list of rows builds for its template: the places of the [rows] times [slots]
 * (`templateRowSlots`) that show something, each as row * slots.size + slot. A slot whose `collapsed` the row turns on
 * is left out: an item for it would get the item spacing, or the padding of a row.
 */
internal fun shownTemplateSlots(rows: List<List<String>>, slots: List<ActionUIElement>): List<Int> {
    val all = (0 until rows.size * slots.size).toList()
    if (slots.none { slot -> slot.withGroupChild().any { it.properties?.containsKey(COLLAPSED_KEY) == true } }) return all
    return all.filterNot { index ->
        val row = rows[index / slots.size]
        slots[index % slots.size].withGroupChild().any { element ->
            val value = element.properties?.get(COLLAPSED_KEY) as? JsonPrimitive
            value != null && TemplateHelper.rowBool(TemplateHelper.substituteString(value.content, row)) == true
        }
    }
}

/** The element and, for a Group's copy for one slot, the view it stands for, through nested Groups. */
internal fun ActionUIElement.withGroupChild(): Sequence<ActionUIElement> =
    generateSequence(this) { (it.children as? GroupSlotChildren)?.firstOrNull() }
