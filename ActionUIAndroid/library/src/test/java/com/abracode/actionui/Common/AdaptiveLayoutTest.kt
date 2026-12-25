package com.abracode.actionui.Common

import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.ui.unit.Density
import com.abracode.actionui.Helpers.DescriptionLoad
import com.abracode.actionui.Helpers.RoomWithoutKeyboard
import com.abracode.actionui.Helpers.decodeDescription
import com.abracode.actionui.Helpers.keyboardHeight
import com.abracode.actionui.Views.lengthInDp
import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Which layout an AdaptiveView shows for a size, and how its `layouts` are read. */
class AdaptiveLayoutTest {
    private class CapturingLogger : ActionUILogger {
        val warnings = mutableListOf<String>()
        override fun log(message: String, level: LoggerLevel) {
            if (level == LoggerLevel.warning) warnings.add(message)
        }
    }

    private val logger = CapturingLogger()

    private fun layouts(json: String): List<AdaptiveLayout> {
        val load = decodeDescription("""{"type": "AdaptiveView", "id": 1, "layouts": $json}""", ActionUIJson, logger)
        return (load as DescriptionLoad.Loaded).element.layouts.orEmpty()
    }

    /** The cases every renderer checks (FormatParity/adaptive-layout-cases.json). */
    @Test
    fun `every parity case shows its layout`() {
        val file = generateSequence(File("").absoluteFile) { it.parentFile }
            .map { File(it, "FormatParity/adaptive-layout-cases.json") }.first { it.exists() }
        val cases = Json.parseToJsonElement(file.readText()).jsonObject.getValue("cases").jsonArray
        assertTrue(cases.size > 3)
        for (case in cases.map { it.jsonObject }) {
            val layouts = layouts(case.getValue("layouts").toString())
            for (size in case.getValue("sizes").jsonArray.map { it.jsonObject }) {
                val index = AdaptiveLayout.index(
                    layouts, size.getValue("width").jsonPrimitive.double, size.getValue("height").jsonPrimitive.double,
                )
                assertEquals("${case["note"]}: $size", size.getValue("expected").jsonPrimitive.content, layouts[index!!].name)
            }
        }
    }

    @Test
    fun `no layouts, no layout`() {
        assertNull(AdaptiveLayout.index(emptyList(), 100.0, 100.0))
    }

    /** What an older ActionUI does not know must not make a layout match more sizes than its author meant. */
    @Test
    fun `a condition that cannot be read never holds, with a warning`() {
        for (condition in listOf("""{"minWidth": 10, "minArea": 5}""", """{"minWidth": "10"}""", """{"orientation": "square"}""", "[3]", "3")) {
            logger.warnings.clear()
            val layout = layouts("""[{"name": "a", "when": $condition}]""").single()
            assertEquals(condition, 1, logger.warnings.size)
            assertEquals(condition, false, layout.matches(1000.0, 1000.0))
        }
    }

    @Test
    fun `an empty condition always holds, an empty list never`() {
        assertTrue(layouts("""[{"name": "a", "when": {}}]""").single().matches(1.0, 1.0))
        assertEquals(false, layouts("""[{"name": "a", "when": []}]""").single().matches(1.0, 1.0))
        assertTrue(layouts("""[{"name": "a", "when": null}]""").single().matches(1.0, 1.0))
    }

    @Test
    fun `a layout without a name or a view loads, with a warning for the name`() {
        val layout = layouts("""[{"name": 3, "content": {"type:ios": "Text"}}]""").single()
        assertEquals("", layout.name)
        assertNull(layout.content)
        assertEquals(1, logger.warnings.size)
    }

    // The view's own measure.

    @Test
    fun `a length is the whole number of dp it was rounded from`() {
        // 601 dp at 2.625 is 1577.6 pixels, drawn as 1578; at 1.3, 781.3 drawn as 781.
        assertEquals(601.0, lengthInDp(1578, Density(2.625f)), 0.0)
        assertEquals(601.0, lengthInDp(781, Density(1.3f)), 0.0)
        assertEquals(599.5, lengthInDp(1199, Density(2f)), 0.3)
    }

    @Test
    fun `the keyboard counts by what it took beyond the system bars`() {
        assertEquals(700, keyboardHeight(ime = 800, consumed = 800, bars = 100))
        assertEquals("no container made room for it", 0, keyboardHeight(ime = 800, consumed = 100, bars = 100))
        assertEquals("hidden", 0, keyboardHeight(ime = 0, consumed = 100, bars = 100))
    }

    @Test
    fun `the keyboard adds no more height than it took`() {
        val noInsets = WindowInsets(0, 0, 0, 0)
        val room = RoomWithoutKeyboard(noInsets, noInsets)
        assertEquals("shown with the keyboard up", 1000, room.height(width = 500, height = 700, keyboard = 300))
        assertEquals(1000, room.height(width = 500, height = 1000, keyboard = 0))
        assertEquals("it lost the height", 1000, room.height(width = 500, height = 700, keyboard = 300))
        assertEquals("half of it, the keyboard is on its way", 1000, room.height(width = 500, height = 850, keyboard = 150))
        assertEquals("turned with the keyboard up", 600, room.height(width = 1000, height = 300, keyboard = 300))

        val fixed = RoomWithoutKeyboard(noInsets, noInsets)
        assertEquals(340, fixed.height(width = 500, height = 340, keyboard = 0))
        assertEquals("a fixed height loses nothing", 340, fixed.height(width = 500, height = 340, keyboard = 300))

        val pane = RoomWithoutKeyboard(noInsets, noInsets)
        assertEquals(1000, pane.height(width = 500, height = 1000, keyboard = 0))
        assertEquals("closed", 0, pane.height(width = 500, height = 0, keyboard = 0))
        assertEquals("a closed pane is not the room", 1000, pane.height(width = 500, height = 700, keyboard = 300))
    }

    @Test
    fun `layouts of another shape do not fail the load`() {
        fun load(json: String) = (decodeDescription(json, ActionUIJson, logger) as DescriptionLoad.Loaded).element
        assertEquals(null, load("""{"type": "Text", "layouts": {"a": 1}}""").layouts)
        assertEquals(null, load("""{"type": "Text", "layouts": [1, {"content": 2}, {"content": {"type": "Text"}}]}""").layouts)
        val layouts = load("""{"type": "AdaptiveView", "layouts": ["x", {"name": "a", "content": {"type": "Text"}}]}""").layouts!!
        assertEquals("what cannot be read is for no size", listOf("Text"), layouts.map { it.content?.type })
    }
}
