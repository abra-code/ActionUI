package com.abracode.actionui.Common

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Only positive ids register. An element without an id gets a unique negative one when it is decoded, and so does
 * one with a negative id, with a warning; two elements of one ActionUI JSON with one id share a state, which is
 * logged. The same rules as the Swift core's.
 */
class ElementIDRuleTest {

    private class RecordingLogger : ActionUILogger {
        val warnings = mutableListOf<String>()
        val errors = mutableListOf<String>()
        override fun log(message: String, level: LoggerLevel) {
            if (level == LoggerLevel.warning) warnings += message
            if (level == LoggerLevel.error) errors += message
        }
    }

    @Test
    fun `a negative id from JSON is replaced by a generated one, with a warning`() {
        val logger = RecordingLogger()
        val decoded = ActionUIElement(id = 1, type = "VStack", children = listOf(
            ActionUIElement(id = -9, type = "Text"), ActionUIElement(id = 3, type = "Text"))).droppingUntypedElements(logger)
        val replaced = decoded.children!![0].id
        assertTrue("a generated id is negative, not -9 or -1: $replaced", replaced < -1 && replaced != -9)
        assertEquals(3, decoded.children!![1].id)
        assertEquals(listOf("Ignoring id -9 on Text: an id must be a positive integer"), logger.warnings)
        val window = WindowModel(windowUUID = "ids", logger = logger)
        window.loadDescription(decoded)
        assertNull(window.viewModels[-9])
        assertNull("a generated id registers no state", window.viewModels[replaced])
    }

    @Test
    fun `elements without an id get unique negative ids, quietly`() {
        val logger = RecordingLogger()
        val decoded = ActionUIElement(type = "VStack", children = listOf(
            ActionUIElement(type = "Text"), ActionUIElement(type = "Text"))).droppingUntypedElements(logger)
        val ids = listOf(decoded.id) + decoded.children!!.map { it.id }
        assertTrue("every generated id is below -1: $ids", ids.all { it < -1 })
        assertEquals("no two are the same: $ids", ids.size, ids.toSet().size)
        assertEquals(emptyList<String>(), logger.warnings)
    }

    @Test
    fun `a duplicate id within one load is logged`() {
        val logger = RecordingLogger()
        val window = WindowModel(windowUUID = "ids", logger = logger)
        window.loadDescription(ActionUIElement(id = 1, type = "VStack", children = listOf(
            ActionUIElement(id = 2, type = "Text"),
            ActionUIElement(id = 3, type = "HStack", children = listOf(ActionUIElement(id = 2, type = "Button"))))))
        assertEquals(listOf("Duplicate id 2 in window ids: its elements share one state"), logger.errors)
        // Elements without an id (0) are not counted.
        val quiet = RecordingLogger()
        WindowModel(windowUUID = "ids", logger = quiet).loadDescription(ActionUIElement(type = "VStack", children = listOf(
            ActionUIElement(type = "Text"), ActionUIElement(type = "Text"))))
        assertEquals(emptyList<String>(), quiet.errors + quiet.warnings)
    }
}
