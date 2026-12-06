package com.abracode.actionui.Helpers

import com.abracode.actionui.Common.ActionUIElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Unit tests for the pure substitution core of [TemplateHelper]: column-reference
 * replacement in strings, recursive substitution through JSON, and whole-element
 * substitution. The `@Composable` [TemplateHelper.BuildTemplateRow] is exercised
 * by the app.
 */
class TemplateHelperTest {

    private val row = listOf("Mercury", "1", "rocky")

    @Test
    fun `substitutes 1-based column references`() {
        assertEquals("Mercury", TemplateHelper.substituteString("$1", row))
        assertEquals("1", TemplateHelper.substituteString("$2", row))
        assertEquals("rocky", TemplateHelper.substituteString("$3", row))
    }

    @Test
    fun `dollar-zero joins all columns`() {
        assertEquals("Mercury, 1, rocky", TemplateHelper.substituteString("$0", row))
    }

    @Test
    fun `substitution is embedded and combines multiple refs`() {
        assertEquals("Mercury (rocky)", TemplateHelper.substituteString("$1 ($3)", row))
    }

    @Test
    fun `out-of-range reference is left literal`() {
        assertEquals("$9", TemplateHelper.substituteString("$9", row))
        // A reference too large for an Int is out of range too, not a crash.
        assertEquals("$99999999999", TemplateHelper.substituteString("$99999999999", row))
    }

    @Test
    fun `multi-digit reference reads the right column (not dollar-1 then 2)`() {
        val wide = (1..12).map { "c$it" } // c1..c12
        assertEquals("c12", TemplateHelper.substituteString("$12", wide))
    }

    @Test
    fun `single pass does not re-substitute a column value containing a reference`() {
        // Column 0 itself contains "$2"; single-pass means it is not re-expanded.
        assertEquals("$2", TemplateHelper.substituteString("$1", listOf("\$2", "evil")))
    }

    @Test
    fun `substituteJson reaches nested strings and leaves non-strings alone`() {
        val input = buildJsonObject {
            put("text", "$1")
            put("count", 7)            // number untouched
            put("flag", true)          // boolean untouched
            put("nested", buildJsonObject { put("label", "$3") })
            put("list", buildJsonArray { add(JsonPrimitive("$2")); add(JsonPrimitive(5)) })
        }

        val out = TemplateHelper.substituteJson(input, row) as JsonObject
        assertEquals("Mercury", (out["text"] as JsonPrimitive).content)
        assertEquals("7", (out["count"] as JsonPrimitive).content)
        assertEquals("true", (out["flag"] as JsonPrimitive).content)
        assertEquals("rocky", (out["nested"]!!.jsonObject["label"] as JsonPrimitive).content)
        assertEquals("1", (out["list"]!!.jsonArray[0] as JsonPrimitive).content)
        assertEquals("5", (out["list"]!!.jsonArray[1] as JsonPrimitive).content)
    }

    @Test
    fun `substituteElement substitutes properties, children, and content`() {
        val template = ActionUIElement(
            id = 1, type = "HStack",
            properties = buildJsonObject { put("title", "$1") },
            children = listOf(
                ActionUIElement(type = "Text", properties = buildJsonObject { put("text", "$2") }),
            ),
            content = ActionUIElement(type = "Text", properties = buildJsonObject { put("text", "$3") }),
        )

        val out = TemplateHelper.substituteElement(template, row)

        assertEquals("Mercury", (out.properties!!["title"] as JsonPrimitive).content)
        assertEquals("1", (out.children!![0].properties!!["text"] as JsonPrimitive).content)
        assertEquals("rocky", (out.content!!.properties!!["text"] as JsonPrimitive).content)
    }

    @Test
    fun `substituteElement reaches every contained element but a nested template`() {
        fun t(text: String) = ActionUIElement(type = "Text", properties = buildJsonObject { put("text", text) })
        val template = ActionUIElement(
            type = "Menu",
            destination = t("\$1"), destinations = listOf(t("\$1")),
            sidebar = t("\$1"), detail = t("\$1"),
            toolbar = listOf(t("\$1")), persistentToolbar = listOf(t("\$1")),
            sheet = t("\$1"), fullScreenCover = t("\$1"), popover = t("\$1"),
            rows = listOf(listOf(t("\$1"))),
            overlay = t("\$1"), background = t("\$1"),
            contextMenu = listOf(t("\$1")), contextMenuPreview = t("\$1"),
            swipeActions = listOf(t("\$1")), safeAreaInset = t("\$1"), label = t("\$1"),
            template = t("\$1"),
        )

        val out = TemplateHelper.substituteElement(template, row)

        fun text(e: ActionUIElement?) = (e!!.properties!!["text"] as JsonPrimitive).content
        val slots = listOf(
            out.destination, out.destinations!![0], out.sidebar, out.detail, out.toolbar!![0],
            out.persistentToolbar!![0], out.sheet, out.fullScreenCover, out.popover, out.rows!![0][0],
            out.overlay, out.background, out.contextMenu!![0], out.contextMenuPreview,
            out.swipeActions!![0], out.safeAreaInset, out.label,
        )
        slots.forEachIndexed { i, e -> assertEquals("slot $i", "Mercury", text(e)) }
        assertEquals("\$1", text(out.template))
    }

    // stackSlots (Views/Group.kt) substitutes a Group's rows with no logger before the rows are built with one:
    // that unlogged pass must not use up the warning.
    @Test
    fun `a warning met with no logger is still logged later`() {
        val message = "TemplateHelperTest: a warning first met with no logger"
        TemplateHelper.warnOnce(message, null)
        val logged = mutableListOf<String>()
        val logger = object : com.abracode.actionui.Common.ActionUILogger {
            override fun log(message: String, level: com.abracode.actionui.Common.LoggerLevel) { logged.add(message) }
        }
        TemplateHelper.warnOnce(message, logger)
        TemplateHelper.warnOnce(message, logger)
        assertEquals(listOf(message), logged)
    }
}
