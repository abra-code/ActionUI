package com.abracode.actionui.Common

import com.abracode.actionui.Helpers.Chart.ChartDescription
import com.abracode.actionui.Helpers.Chart.ChartSpec
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * A `frame` Apple ignores (ModifierParsing.frame: one mixing the fixed and flexible forms, or with a size
 * that is not a number or "infinity") is ignored as a whole here too: dropped when the JSON is decoded,
 * and no frame when the host sets one at run time, each with a warning.
 */
class FrameValidityTest {

    private class RecordingLogger : ActionUILogger {
        val warnings = mutableListOf<String>()
        override fun log(message: String, level: LoggerLevel) {
            if (level == LoggerLevel.warning) warnings += message
        }
    }

    private fun frame(json: String) = Json.parseToJsonElement(json)

    @After
    fun tearDown() {
        ActionUIModel.unregisterWindow("frames")
        ActionUIModel.logger = ConsoleLogger()
    }

    @Test
    fun `a frame of one form with numbers or infinity is valid`() {
        assertNull(invalidFrameReason(frame("""{"width": 100, "height": 40.5}""")))
        assertNull(invalidFrameReason(frame("""{"minWidth": 0, "maxWidth": "infinity", "idealHeight": 20, "alignment": "leading"}""")))
        assertNull(invalidFrameReason(frame("""{"width": "Infinity", "height": "inf"}""")))
        // A frame that only aligns, and a value that is not an object (not a frame), are not invalid frames.
        assertNull(invalidFrameReason(frame("""{"alignment": "top"}""")))
        assertNull(invalidFrameReason(JsonPrimitive(100)))
        assertNull(invalidFrameReason(null))
    }

    @Test
    fun `a frame mixing the two forms, or with a size that is not a number, is ignored`() {
        assertEquals(
            "it mixes the fixed form (width, height) with the flexible form (minimum, ideal and maximum sizes)",
            invalidFrameReason(frame("""{"height": 20, "maxWidth": 50}""")),
        )
        assertEquals("its \"width\" is not a number or \"infinity\"", invalidFrameReason(frame("""{"width": "100"}""")))
        assertEquals("its \"maxHeight\" is not a number or \"infinity\"", invalidFrameReason(frame("""{"minHeight": 0, "maxHeight": true}""")))
        assertEquals("its \"height\" is not a number or \"infinity\"", invalidFrameReason(frame("""{"height": null}""")))
        assertEquals("its \"width\" is not a number or \"infinity\"", invalidFrameReason(frame("""{"width": {"value": 1}}""")))
    }

    @Test
    fun `decoding drops an invalid frame and keeps the other properties, at any depth`() {
        val logger = RecordingLogger()
        val child = ActionUIElement(
            id = 3, type = "Color",
            properties = frame("""{"color": "#FF0000", "frame": {"height": 20, "maxWidth": 50}}""").jsonObject,
        )
        val template = ActionUIElement(type = "Color", properties = frame("""{"frame": {"width": "${'$'}1"}}""").jsonObject)
        val valid = ActionUIElement(id = 4, type = "Color", properties = frame("""{"frame": {"width": 10}}""").jsonObject)
        val decoded = ActionUIElement(id = 1, type = "VStack", children = listOf(
            child, valid, ActionUIElement(id = 5, type = "Group", template = template),
        )).droppingUntypedElements(logger)
        val children = decoded.children!!
        assertEquals(JsonObject(mapOf("color" to JsonPrimitive("#FF0000"))), children[0].properties)
        assertEquals(valid.properties, children[1].properties)
        assertEquals(JsonObject(emptyMap()), children[2].template?.properties)
        assertEquals(
            listOf(
                "Ignoring the frame of Color (id 3): it mixes the fixed form (width, height) with the flexible form (minimum, ideal and maximum sizes)",
                "Ignoring the frame of Color: its \"width\" is not a number or \"infinity\"",
            ),
            logger.warnings,
        )
    }

    @Test
    fun `a frame set at run time that Apple ignores is no frame, also over an authored one`() {
        val logger = RecordingLogger()
        ActionUIModel.logger = logger
        ActionUIModel.loadDescription(
            ActionUIElement(id = 1, type = "Color", properties = frame("""{"frame": {"width": 10}}""").jsonObject),
            windowUUID = "frames",
        )
        val viewModel = ActionUIModel.windowModels["frames"]!!.viewModels[1]!!
        ActionUIModel.setElementProperty("frames", viewID = 1, propertyName = "frame", value = mapOf("height" to 20, "maxWidth" to 50))
        assertEquals(JsonNull, viewModel.propertyOverrides["frame"])
        assertEquals(
            listOf("Ignoring the frame of Color (id 1): it mixes the fixed form (width, height) with the flexible form (minimum, ideal and maximum sizes)"),
            logger.warnings,
        )
        ActionUIModel.setElementProperty("frames", viewID = 1, propertyName = "frame", value = mapOf("width" to 30))
        assertNotNull(viewModel.propertyOverrides["frame"] as? JsonObject)
        assertEquals(1, logger.warnings.size)
    }

    @Test
    fun `a chart annotation's content drops an invalid frame as any decoded element does`() {
        val logger = RecordingLogger()
        val description = frame("""
            {"columns": ["day", {"name": "visits", "type": "number"}], "data": [["Mon", 1]],
             "content": [{"type": "BarMark", "x": {"label": "Day", "value": "Mon"}, "y": {"label": "Visits", "value": 1},
               "annotation": {"content": {"type": "Color", "properties": {"color": "red", "frame": {"width": 10, "maxHeight": 5}}}}}]}
        """).jsonObject
        val (_, spec) = ChartDescription.parse(description, logger)
        val contents = ChartSpec.annotationContents(spec.content)
        assertEquals(listOf(JsonObject(mapOf("color" to JsonPrimitive("red")))), contents.map { it.properties })
        assertTrue(logger.warnings.any { it.startsWith("Ignoring the frame of Color:") })
    }

    @Test
    fun `an ignored frame set at run time does not hide a stack's edge Spacer`() {
        val spacer = ActionUIElement(id = 3, type = "Spacer")
        fun stack(frame: kotlinx.serialization.json.JsonElement) = ActionUIElement(
            id = 2, type = "HStack", properties = JsonObject(mapOf("frame" to frame)), children = listOf(spacer),
        )
        // The JsonNull setElementProperty stores for an ignored frame is no frame; a real frame hides the edge.
        assertTrue(spacerAtEdge(stack(JsonNull), horizontal = true, leading = true))
        assertFalse(spacerAtEdge(stack(frame("""{"width": 10}""")), horizontal = true, leading = true))
    }

    @Test
    fun `every spelling of infinity is written infinity, and other values are kept`() {
        assertEquals(
            frame("""{"maxWidth": "infinity", "maxHeight": "infinity", "minWidth": 10, "alignment": "leading"}"""),
            normalizingInfinity(frame("""{"maxWidth": "Infinity", "maxHeight": "INF", "minWidth": 10, "alignment": "leading"}""")),
        )
        assertEquals(frame("""{"width": "infinity", "height": 30}"""), normalizingInfinity(frame("""{"width": "inf", "height": 30}""")))
        val plain = frame("""{"maxWidth": "infinity", "minHeight": 5}""")
        assertTrue(plain === normalizingInfinity(plain))
    }

    @Test
    fun `a decoded frame and one set at run time have infinity spelled once`() {
        val element = ActionUIElement(
            id = 2, type = "VStack", properties = JsonObject(mapOf("frame" to frame("""{"maxWidth": "Inf"}"""))),
        ).droppingUntypedElements(null)
        assertEquals(frame("""{"maxWidth": "infinity"}"""), element.properties?.get("frame"))

        ActionUIModel.logger = RecordingLogger()
        ActionUIModel.loadDescription(ActionUIElement(id = 1, type = "Color"), windowUUID = "frames")
        val viewModel = ActionUIModel.windowModels["frames"]!!.viewModels[1]!!
        ActionUIModel.setElementProperty("frames", viewID = 1, propertyName = "frame", value = mapOf("maxHeight" to "INFINITY"))
        assertEquals(frame("""{"maxHeight": "infinity"}"""), viewModel.propertyOverrides["frame"])
    }
}
