package com.abracode.actionui.Views

import com.abracode.actionui.Common.ActionUIElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class GroupStackSlotsTest {
    private fun color(id: Int) = ActionUIElement(id = id, type = "Color")

    @Test
    fun `plain children are their own slots and an EmptyView takes none`() {
        val slots = stackSlots(listOf(color(1), ActionUIElement(id = 2, type = "EmptyView"), color(3)))
        assertEquals(listOf(1, 3), slots.map { it.id })
    }

    @Test
    fun `each child of a Group takes a slot, wrapped in a copy of the Group`() {
        val padding = buildJsonObject { put("padding", JsonPrimitive(10)) }
        val group = ActionUIElement(id = 9, type = "Group", properties = padding, children = listOf(color(1), color(2)))
        val slots = stackSlots(listOf(group, color(3)))
        assertEquals(listOf(9, 9, 3), slots.map { it.id })
        assertEquals(listOf(1), slots[0].children!!.map { it.id })
        assertEquals(listOf(2), slots[1].children!!.map { it.id })
        assertEquals("the Group's modifiers go with each child", padding, slots[1].properties)
    }

    @Test
    fun `a Group in a Group wraps each child in both`() {
        val inner = ActionUIElement(id = 8, type = "Group", children = listOf(color(1), color(2)))
        val outer = ActionUIElement(id = 9, type = "Group", children = listOf(inner, ActionUIElement(id = 3, type = "EmptyView")))
        val slots = stackSlots(listOf(outer))
        assertEquals(2, slots.size)
        assertEquals(listOf(8), slots[0].children!!.map { it.id })
        assertEquals(listOf(2), slots[1].children!!.single().children!!.map { it.id })
    }

    @Test
    fun `an empty Group takes no slot and a template Group stays one`() {
        val empty = ActionUIElement(id = 9, type = "Group", children = emptyList())
        val templated = ActionUIElement(id = 7, type = "Group", template = color(1))
        assertTrue(stackSlots(listOf(empty)).isEmpty())
        assertEquals(listOf(7), stackSlots(listOf(templated)).map { it.id })
    }

    @Test
    fun `a Section with no header is a Group in a stack, one with a header stays one slot`() {
        val section = ActionUIElement(id = 9, type = "Section", children = listOf(color(1), color(2)))
        val slots = stackSlots(listOf(section))
        assertEquals(listOf(9, 9), slots.map { it.id })
        assertEquals(listOf("Group", "Group"), slots.map { it.type })
        assertEquals(listOf(listOf(1), listOf(2)), slots.map { slot -> slot.children!!.map { it.id } })

        val headed = section.copy(properties = buildJsonObject { put("header", JsonPrimitive("Title")) })
        assertEquals(listOf(headed), stackSlots(listOf(headed)))
        val templated = ActionUIElement(id = 7, type = "Section", template = color(1))
        assertEquals(listOf(templated), stackSlots(listOf(templated)))
        // A null header is no header, as Section.kt draws it.
        val nullHeader = section.copy(properties = buildJsonObject { put("header", JsonNull) })
        assertEquals(listOf("Group", "Group"), stackSlots(listOf(nullHeader)).map { it.type })
    }

    @Test
    fun `in a List or Form a Group's children are rows and a Section stays one, also inside a Group`() {
        val section = ActionUIElement(id = 9, type = "Section", children = listOf(color(1), color(2)))
        val group = ActionUIElement(id = 8, type = "Group", children = listOf(color(3), section))
        val slots = stackSlots(listOf(group, color(4)), sectionsAsGroups = false)
        assertEquals(listOf(8, 8, 4), slots.map { it.id })
        assertEquals(listOf(3), slots[0].children!!.map { it.id })
        assertEquals(listOf(section), slots[1].children)
        assertEquals(listOf(section), stackSlots(listOf(section), sectionsAsGroups = false))
    }

    @Test
    fun `a Group's row for a labeled control is given the row's width, unless the Group's frame sizes it`() {
        val toggle = ActionUIElement(id = 1, type = "Toggle")
        val group = ActionUIElement(id = 8, type = "Group", children = listOf(toggle))
        assertTrue(formRowFills(toggle))
        assertTrue(formRowFills(stackSlots(listOf(group), sectionsAsGroups = false).single()))
        val framed = group.copy(properties = buildJsonObject { put("frame", buildJsonObject { put("width", JsonPrimitive(200)) }) })
        assertEquals(false, formRowFills(stackSlots(listOf(framed), sectionsAsGroups = false).single()))
    }

    @Test
    fun `the slots follow a Group's live children and each copy keeps its one child`() {
        val group = ActionUIElement(id = 9, type = "Group", children = listOf(color(1), color(2)))
        val live = listOf(color(1), color(4), color(5))
        val slots = stackSlots(listOf(group), liveChildren = { if (it.id == 9) live else it.children.orEmpty() })
        assertEquals(listOf(listOf(1), listOf(4), listOf(5)), slots.map { slot -> slot.children!!.map { it.id } })
        assertTrue("a copy's child list is marked for effectiveElement", slots.all { it.children is GroupSlotChildren })
        assertEquals("a marked list equals the plain list", listOf(color(4)), slots[1].children)
    }

    // Measured on macOS (TemplateStackRowsTests): a Group's template rows in a stack are the stack's own children.
    @Test
    fun `a Group's template rows take a slot each when the caller reads them`() {
        val template = ActionUIElement(id = 3, type = "Color", properties = kotlinx.serialization.json.JsonObject(
            mapOf("color" to kotlinx.serialization.json.JsonPrimitive("\$1"))))
        val group = ActionUIElement(id = 2, type = "Group", template = template)
        assertEquals("without rows read: one slot, as before", listOf(group), stackSlots(listOf(group)))
        val slots = stackSlots(listOf(group), liveRows = { listOf(listOf("#00FF00"), listOf("#0000FF")) })
        assertEquals(2, slots.size)
        assertEquals(listOf(0, 1), slots.map { (it.children as GroupSlotChildren).templateRow?.index })
        assertEquals("the copy stands for the substituted row", listOf("#00FF00", "#0000FF"),
            slots.map { slotLeaf(it).properties?.get("color")?.let { c -> (c as kotlinx.serialization.json.JsonPrimitive).content } })
        assertTrue("copies of different rows differ", slots[0].children != slots[1].children)
        assertEquals("no rows: no slot", emptyList<ActionUIElement>(), stackSlots(listOf(group), liveRows = { emptyList() }))
    }

    @Test
    fun `only the first copy keeps what acts once per Group, as on iOS`() {
        val props = buildJsonObject {
            put("padding", JsonPrimitive(10))
            put("onAppearActionID", JsonPrimitive("appear"))
            put("onDisappearActionID", JsonPrimitive("disappear"))
            put("openURLActionID", JsonPrimitive("url"))
            put("searchable", buildJsonObject { put("actionID", JsonPrimitive("search")) })
        }
        val group = ActionUIElement(id = 9, type = "Group", properties = props, children = listOf(color(1), color(2)))
        val slots = stackSlots(listOf(group))
        assertEquals(props, slots[0].properties)
        assertEquals("a later copy keeps only what applies per child", setOf("padding"), slots[1].properties!!.keys)
        assertEquals("only the first copy takes runtime overrides of them", listOf(true, false),
            slots.map { (it.children as GroupSlotChildren).keepsOncePerGroup })
    }

    @Test
    fun `a popover stays only on a Group with one child, as on iOS`() {
        val popover = color(8)
        val two = ActionUIElement(id = 9, type = "Group", popover = popover, children = listOf(color(1), color(2)))
        val one = ActionUIElement(id = 7, type = "Group", popover = popover, children = listOf(color(3)))
        assertTrue("several children: shown on none", stackSlots(listOf(two)).all { it.popover == null })
        assertEquals(popover, stackSlots(listOf(one)).single().popover)
    }
}
