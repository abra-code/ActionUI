package com.abracode.actionui.Views

import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIJson
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.actionui.Common.subElements
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Unit tests for the pure half of `Grid.kt` - property validation
 * ([resolveGridConfig]), the line sizing ([sizeGridLines]), and the
 * `rows` named-container decoding. The custom [androidx.compose.ui.layout.Layout]
 * placement is verified by running the app, the stance the rest of the
 * renderer takes for Compose code.
 */
class GridTest {

    private class CapturingLogger : ActionUILogger {
        val warnings = mutableListOf<String>()
        override fun log(message: String, level: LoggerLevel) {
            if (level == LoggerLevel.warning) warnings.add(message)
        }
    }

    private fun props(json: String): JsonObject =
        Json.parseToJsonElement(json).jsonObject

    private fun element(json: String): ActionUIElement =
        ActionUIJson.decodeFromString(ActionUIElement.serializer(), json)

    @Test
    fun `Grid is registered`() {
        assertSame(Grid, ActionUIRegistry.lookup("Grid"))
    }

    @Test
    fun `rows decode as an array of arrays and register as sub elements`() {
        val grid = element(
            """{ "type": "Grid", "id": 1, "rows": [
                 [ { "type": "Text", "id": 2 }, { "type": "Text", "id": 3 } ],
                 [ { "type": "Image", "id": 4 } ]
               ] }"""
        )
        assertEquals(2, grid.rows?.size)
        assertEquals(2, grid.rows?.get(0)?.size)
        assertEquals(1, grid.rows?.get(1)?.size)
        // Flattened into subElements so populateViewModels reaches the cells.
        assertEquals(listOf(2, 3, 4), grid.subElements().map { it.id })
    }

    @Test
    fun `config defaults match Apple's builder`() {
        val config = resolveGridConfig(null, null)
        assertNull(config.alignment)
        assertEquals(GRID_DEFAULT_SPACING, config.horizontalSpacing, 0.0)   // Apple passes nil: SwiftUI's 8
        assertEquals(GRID_DEFAULT_SPACING, config.verticalSpacing, 0.0)
    }

    @Test
    fun `config reads all properties`() {
        val logger = CapturingLogger()
        val config = resolveGridConfig(
            props("""{ "alignment": "topLeading", "horizontalSpacing": 16, "verticalSpacing": 8 }"""),
            logger
        )
        assertEquals("topLeading", config.alignment)
        assertEquals(16.0, config.horizontalSpacing, 0.0)
        assertEquals(8.0, config.verticalSpacing, 0.0)
        assertTrue(logger.warnings.isEmpty())
    }

    @Test
    fun `invalid property types warn and fall back to defaults`() {
        val logger = CapturingLogger()
        val config = resolveGridConfig(
            props("""{ "alignment": "diagonal", "horizontalSpacing": "wide", "verticalSpacing": true }"""),
            logger
        )
        assertNull(config.alignment)
        assertEquals(GRID_DEFAULT_SPACING, config.horizontalSpacing, 0.0)
        assertEquals(GRID_DEFAULT_SPACING, config.verticalSpacing, 0.0)
        assertEquals(3, logger.warnings.size)
    }

    // sizeGridLines: SwiftUI's column / row sizing (measured on iOS, fixtures grid-flexible-*, grid-spacer-*).

    @Test
    fun `flexible lines share what the fixed lines and gaps leave, equally`() {
        // grid-flexible-lines: two flexible columns beside a 100-wide one in 400.
        val widths = sizeGridLines(listOf(emptyList(), listOf(60), listOf(100)), listOf(true, true, false), gaps = 0, available = 400, ideal = 10)
        assertEquals(listOf(150, 150, 100), widths)
    }

    @Test
    fun `a flexible line is at least as long as its longest fixed cell`() {
        val widths = sizeGridLines(listOf(listOf(250), emptyList()), listOf(true, true), gaps = 0, available = 300, ideal = 10)
        assertEquals(listOf(250, 150), widths)
    }

    @Test
    fun `a Spacer line yields to the other flexible lines, and shares when none is left`() {
        val beside = sizeGridLines(listOf(emptyList(), emptyList()), listOf(true, true), spacerOnly = listOf(false, true), gaps = 0, available = 200, ideal = 10)
        assertEquals(listOf(200, 0), beside)
        val alone = sizeGridLines(listOf(listOf(50), emptyList()), listOf(false, true), spacerOnly = listOf(false, true), gaps = 0, available = 200, ideal = 10)
        assertEquals(listOf(50, 150), alone)
    }

    @Test
    fun `a capped line longer than its share shares, and one shorter leaves the rest to the others`() {
        // grid-long-text-beside-flexible: a long Text (natural 500, longest word 40) beside a flexible Color
        // in 300 with an 8 gap shares the row, 146 and 146.
        val long = sizeGridLines(listOf(listOf(40), emptyList()), listOf(true, true), caps = listOf(500, null), gaps = 8, available = 300, ideal = 10)
        assertEquals(listOf(146, 146), long)
        // A short Text (natural 60) takes its natural width and the Color the rest.
        val short = sizeGridLines(listOf(listOf(30), emptyList()), listOf(true, true), caps = listOf(60, null), gaps = 8, available = 300, ideal = 10)
        assertEquals(listOf(60, 232), short)
        // Two Texts that both fit take their natural widths and leave the rest unused, as fixed lines do.
        val both = sizeGridLines(listOf(listOf(20), listOf(20)), listOf(true, true), caps = listOf(50, 70), gaps = 0, available = 300, ideal = 10)
        assertEquals(listOf(50, 70), both)
        // With no limit a capped line is its cap.
        val unbounded = sizeGridLines(listOf(listOf(20), emptyList()), listOf(true, true), caps = listOf(90, null), gaps = 0, available = null, ideal = 10)
        assertEquals(listOf(90, 10), unbounded)
    }

    @Test
    fun `a capped line with a fixed cell longer than its share is that long and the others share the rest`() {
        // A short Text (natural 40) over a 200-wide cell beside two flexible Colors in 400 with 8 gaps: 200, 92, 92
        // (measured on iOS and macOS); a long Text (natural 500) over it as well.
        val short = sizeGridLines(listOf(listOf(30, 200), emptyList(), emptyList()), listOf(true, true, true), caps = listOf(40, null, null), gaps = 16, available = 400, ideal = 10)
        assertEquals(listOf(200, 92, 92), short)
        val long = sizeGridLines(listOf(listOf(30, 200), emptyList(), emptyList()), listOf(true, true, true), caps = listOf(500, null, null), gaps = 16, available = 400, ideal = 10)
        assertEquals(listOf(200, 92, 92), long)
    }

    @Test
    fun `with no limit a flexible line takes the ideal size and fixed lines their longest cell`() {
        val widths = sizeGridLines(listOf(emptyList(), listOf(30)), listOf(true, false), gaps = 8, available = null, ideal = 10)
        assertEquals(listOf(10, 30), widths)
    }
}
