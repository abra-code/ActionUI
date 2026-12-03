package com.abracode.actionui.Views

import com.abracode.actionui.Common.ActionUIElement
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
    fun `the slots follow a Group's live children and each copy keeps its one child`() {
        val group = ActionUIElement(id = 9, type = "Group", children = listOf(color(1), color(2)))
        val live = listOf(color(1), color(4), color(5))
        val slots = stackSlots(listOf(group)) { if (it.id == 9) live else it.children.orEmpty() }
        assertEquals(listOf(listOf(1), listOf(4), listOf(5)), slots.map { slot -> slot.children!!.map { it.id } })
        assertTrue("a copy's child list is marked for effectiveElement", slots.all { it.children is GroupSlotChildren })
        assertEquals("a marked list equals the plain list", listOf(color(4)), slots[1].children)
    }
}
