package com.abracode.actionui.Helpers

import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIJson
import com.abracode.actionui.Common.expandsAlong
import com.abracode.actionui.Common.stackCap
import com.abracode.actionui.Views.buildDestinationMap
import com.abracode.actionui.Views.stackSlots
import com.abracode.actionui.Views.templateRowSlots
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** Unit tests for the `collapsed` property as the containers read it: [laidOut], [shownTemplateSlots] and the stack sizes. */
class CollapsedHelperTest {
    private fun element(text: String): ActionUIElement = ActionUIJson.decodeFromString(ActionUIElement.serializer(), text)
    private fun ActionUIElement.now(changes: Map<Int, Boolean> = emptyMap()) = laidOut { changes[it.id] }

    private val nested = element(
        """{"type":"VStack","id":1,"children":[
            {"type":"HStack","id":2,"children":[
                {"type":"Text","id":3},
                {"type":"Color","id":4,"properties":{"color":"red","collapsed":true}}]},
            {"type":"Text","id":5}]}""",
    )

    @Test
    fun `an element with nothing collapsed is itself`() {
        val plain = element("""{"type":"VStack","id":1,"children":[{"type":"Text","id":2,"properties":{"collapsed":false}}]}""")
        assertSame(plain, plain.now())
        assertSame(plain, plain.now(mapOf(2 to false)))
    }

    @Test
    fun `a collapsed view is left out at any depth, so its stack does not expand for it`() {
        val shown = nested.now()
        assertEquals(listOf(3), shown.children!![0].children!!.map { it.id })
        assertFalse(expandsAlong(shown, horizontal = true, stackHorizontal = null))
    }

    @Test
    fun `the host's change wins over the authored property, both ways`() {
        val shown = nested.now(mapOf(4 to false, 5 to true))
        assertEquals(listOf(2), shown.children!!.map { it.id })
        assertEquals(listOf(3, 4), shown.children!![0].children!!.map { it.id })
        assertTrue(expandsAlong(shown, horizontal = true, stackHorizontal = null))
        assertEquals("the stack keeps the slot of a view that was shown", 1, stackSlots(listOf(shown.children!![0].children!![1])).size)
    }

    @Test
    fun `the element itself stays, with its property up to date`() {
        assertTrue(nested.now(mapOf(1 to true)).isCollapsed())
        assertFalse(element("""{"type":"Text","id":1,"properties":{"collapsed":true}}""").now(mapOf(1 to false)).isCollapsed())
    }

    @Test
    fun `cells and a content are left out as children are`() {
        val grid = element("""{"type":"Grid","id":1,"rows":[[{"type":"Text","id":2,"properties":{"collapsed":true}},{"type":"Text","id":3}]]}""")
        assertEquals(listOf(listOf(3)), grid.now().rows!!.map { row -> row.map { it.id } })
        val scroll = element("""{"type":"ScrollView","id":1,"content":{"type":"VStack","id":2,"children":[{"type":"Text","id":3}]}}""")
        assertTrue(scroll.now(mapOf(2 to true)).content!!.isCollapsed())
        assertEquals(emptyList<Int>(), scroll.now(mapOf(3 to true)).content!!.children!!.map { it.id })
    }

    @Test
    fun `a collapsed view takes no stack slot and no gap in a stack's cap`() {
        val stack = element(
            """{"type":"HStack","children":[
                {"type":"Color","properties":{"color":"red","frame":{"maxWidth":40}}},
                {"type":"Text","properties":{"collapsed":true}}]}""",
        )
        assertEquals(1, stackSlots(stack.children!!).size)
        assertEquals(40f, stackCap(stack, horizontal = true)!!, 0f)
    }

    @Test
    fun `a Group's template row whose view is collapsed takes no stack slot`() {
        val group = element("""{"type":"Group","id":1,"template":{"type":"Text","properties":{"text":"$1","collapsed":"$2"}}}""")
        val slots = stackSlots(listOf(group), liveRows = { listOf(listOf("a", "true"), listOf("b", "false"), listOf("c", "")) })
        assertEquals(2, slots.size)
    }

    @Test
    fun `a collapsed link's inline destination stays in its NavigationStack`() {
        val stack = element(
            """{"type":"VStack","id":1,"children":[{"type":"NavigationStack","id":2,"content":{"type":"VStack","id":3,"children":[
                {"type":"NavigationLink","id":4,"destination":{"type":"Text","id":5}}]}}]}""",
        ).now(mapOf(4 to true)).children!![0]
        assertEquals(setOf(5), buildDestinationMap(stack.now(mapOf(4 to true))).keys)
        assertEquals("its content is laid out as it is built", 0, stack.content!!.now(mapOf(4 to true)).children!!.size)
    }

    @Test
    fun `a Tab keeps its place, and its content is collapsed`() {
        val tabs = element(
            """{"type":"TabView","id":1,"children":[{"type":"Tab","id":2,"properties":{"collapsed":true},"content":{"type":"Text","id":3}},
                {"type":"Tab","id":4,"content":{"type":"Text","id":5}}]}""",
        ).now(mapOf(5 to true))
        assertEquals(listOf(2, 4), tabs.children!!.map { it.id })
        assertTrue(tabs.children!![1].content!!.isCollapsed())
    }

    @Test
    fun `a template row whose view is collapsed takes no place`() {
        val rows = listOf(listOf("a", "0"), listOf("b", "true"), listOf("c", ""))
        val one = templateRowSlots(element("""{"type":"Text","properties":{"text":"$1","collapsed":"$2"}}"""))
        assertEquals(listOf(0, 2), shownTemplateSlots(rows, one))
        val group = templateRowSlots(element("""{"type":"Group","children":[{"type":"Text"},{"type":"Text","properties":{"collapsed":"$2"}}]}"""))
        assertEquals(listOf(0, 1, 2, 4, 5), shownTemplateSlots(rows, group))
        assertEquals(listOf(0, 1, 2), shownTemplateSlots(rows, listOf(element("""{"type":"Text"}"""))))
    }
}
