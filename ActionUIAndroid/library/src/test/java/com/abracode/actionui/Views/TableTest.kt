package com.abracode.actionui.Views

import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.ActionUIValueType
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.actionui.Helpers.TemplateHelper
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Unit tests for [Table]: registry resolution, the selection value and the empty-rows seed, and the pure
 * helpers for the first column's cell ([resolveFirstColumn], [tableImageProperties], [tableButtonContext]).
 * The `@Composable` list is exercised by the app and the layout parity test.
 */
class TableTest {

    private class CapturingLogger : ActionUILogger {
        val warnings = mutableListOf<String>()
        override fun log(message: String, level: LoggerLevel) {
            if (level == LoggerLevel.warning) warnings.add(message)
        }
    }

    private fun props(json: String): JsonObject = Json.parseToJsonElement(json).jsonObject

    @Test
    fun `Table resolves and exposes the selected row as its value`() {
        assertSame(Table, ActionUIRegistry.lookup("Table"))
        assertEquals(ActionUIValueType.STRING_LIST, Table.valueType)
        assertEquals(emptyList<String>(), Table.initialValue(ActionUIElement(id = 1, type = "Table")))
        assertEquals(
            mapOf("content" to emptyList<List<String>>()),
            Table.initialStates(ActionUIElement(id = 1, type = "Table")),
        )
    }

    @Test
    fun `the first column is Text without a columnTypes entry`() {
        val logger = CapturingLogger()
        val cell = resolveFirstColumn(props("""{"columns":["Name","Role"]}"""), logger)
        assertEquals("Text", cell.viewType)
        assertEquals("title", cell.actionContext)
        assertNull(cell.actionID)
        assertTrue(logger.warnings.isEmpty())
    }

    @Test
    fun `the first columnTypes entry gives the cell, the others are not shown`() {
        val logger = CapturingLogger()
        val cell = resolveFirstColumn(props("""{"columns":["On","Name"],"columnTypes":[
            {"viewType":"Toggle","style":"switch","actionID":"row.toggled","disabledColumn":3},{"viewType":"Button"}]}"""), logger)
        assertEquals("Toggle", cell.viewType)
        assertEquals("switch", cell.style)
        assertEquals("row.toggled", cell.actionID)
        assertEquals(3, cell.disabledColumn)
        assertTrue(logger.warnings.isEmpty())
    }

    @Test
    fun `an unknown viewType or actionContext warns and takes the default`() {
        val logger = CapturingLogger()
        val cell = resolveFirstColumn(props("""{"columns":["A"],"columnTypes":[{"viewType":"Slider","actionContext":"cell","disabledColumn":0}]}"""), logger)
        assertEquals("Text", cell.viewType)
        assertEquals("title", cell.actionContext)
        assertNull(cell.disabledColumn)
        assertEquals(2, logger.warnings.size)
    }

    @Test
    fun `an image cell reads its text as its dataInterpretation says`() {
        assertEquals(props("""{"systemName":"star"}"""), tableImageProperties("star", null))
        assertEquals(props("""{"filePath":"/tmp/a.png"}"""), tableImageProperties("/tmp/a.png", "path"))
        assertEquals(props("""{"assetName":"Logo"}"""), tableImageProperties("Logo", "assetName"))
        assertEquals(props("""{"resourceName":"a.png"}"""), tableImageProperties("a.png", "resourceName"))
        assertEquals(props("""{"resourceName":"a.png"}"""), tableImageProperties("a.png", "mixed"))
    }

    @Test
    fun `an unknown dataInterpretation is none, so a Button keeps its text`() {
        val cell = resolveFirstColumn(props("""{"columns":["A"],"columnTypes":[{"viewType":"Button","dataInterpretation":"bogus"}]}"""), CapturingLogger())
        assertNull(cell.dataInterpretation)
        val known = resolveFirstColumn(props("""{"columns":["A"],"columnTypes":[{"viewType":"Button","dataInterpretation":"path"}]}"""), CapturingLogger())
        assertEquals("path", known.dataInterpretation)
    }

    @Test
    fun `an image cell's text is not read as a column reference`() {
        for ((viewType, key) in listOf("Image" to "filePath", "AsyncImage" to "url")) {
            val value = "/tmp/a\$2b\$0.png"
            val template = tableImageTemplateProperties(value, viewType, "path")
            val built = TemplateHelper.instanceProperties(viewType, template, listOf(value))
            assertEquals(props("""{"$key":"/tmp/a${'$'}2b${'$'}0.png"}"""), built)
        }
        assertEquals(props("""{"systemName":""}"""),
            TemplateHelper.instanceProperties("Image", tableImageTemplateProperties("", "Image", null), listOf("")))
    }

    @Test
    fun `a Button cell's context follows its actionContext`() {
        assertEquals("Alice", tableButtonContext("title", "Alice", 2, 0))
        assertEquals(2, tableButtonContext("rowIndex", "Alice", 2, 0))
        assertEquals(0, tableButtonContext("columnIndex", "Alice", 2, 0))
        assertEquals(mapOf("row" to 2, "column" to 0), tableButtonContext("rowColumnIndex", "Alice", 2, 0))
    }
}
