package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Views.SIZE_SETTLES_AFTER
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** A GeometryReader's sizeChangeActionID: fired with the first size, then once a change has settled. */
@RunWith(AndroidJUnit4::class)
class GeometryReaderSizeActionTest {
    @get:Rule
    val rule = createComposeRule()

    private val window = "sizes-${System.nanoTime()}"
    private var size by mutableStateOf(DpSize(200.dp, 100.dp))

    /** viewID, viewPartID, width and height of each action. */
    private val fired = mutableListOf<List<Any?>>()

    @After
    fun tearDown() {
        ActionUIModel.unregisterActionHandler("resized")
    }

    private fun show(json: String) {
        ActionUIModel.registerActionHandler("resized") { _, _, id, part, context ->
            val sent = context as Map<*, *>
            fired += listOf(id, part, sent["width"], sent["height"])
        }
        rule.setContent {
            Box(Modifier.requiredSize(size), propagateMinConstraints = true) { ActionUI.Render(json, windowUUID = window) }
        }
        rule.waitForIdle()
    }

    private val reader = """{"type": "GeometryReader", "id": 2, "properties": {"sizeChangeActionID": "resized"}, "content": {"type": "Text"}}"""

    private fun resize(width: Int, height: Int = 100) {
        rule.runOnIdle { size = DpSize(width.dp, height.dp) }
        rule.mainClock.advanceTimeByFrame()
        rule.mainClock.advanceTimeByFrame()
    }

    private fun settle() {
        rule.mainClock.advanceTimeBy(2 * SIZE_SETTLES_AFTER)
        rule.waitForIdle()
    }

    @Test
    fun theFirstSizeThenEachSettledOne() {
        show(reader)
        assertEquals(listOf(listOf<Any?>(2, 0, 200.0, 100.0)), fired)
        rule.mainClock.autoAdvance = false
        for (width in 201..206) resize(width)
        assertEquals("no action while the size changes", 1, fired.size)
        settle()
        assertEquals(listOf(200.0, 206.0), fired.map { it[2] })
        assertEquals(listOf(206.0, 100.0), ActionUIModel.getElementState(window, 2, "size"))
    }

    @Test
    fun aSizeThatComesBackOrHasNoAreaFiresNothing() {
        show(reader)
        rule.mainClock.autoAdvance = false
        resize(250)
        resize(200)
        settle()
        resize(200, 0)
        settle()
        assertEquals(1, fired.size)
    }

    @Test
    fun shownAgainAtTheSameSizeItFiresNothing() {
        size = DpSize(600.dp, 100.dp)
        val shared = reader.replace("\"Text\"", "\"Spacer\"")
        show("""{"type": "AdaptiveView", "id": 1, "layouts": [
            {"name": "wide", "when": {"minWidth": 500}, "content": $shared},
            {"name": "narrow", "content": {"type": "Text"}}]}""")
        resize(300)
        settle()
        resize(600)
        settle()
        assertEquals(listOf(600.0), fired.map { it[2] })
    }

    @Test
    fun aRowsReaderFiresAsItsContainer() {
        show("""{"type": "HStack", "id": 1, "properties": {"spacing": 0}, "template":
            {"type": "GeometryReader", "properties": {"sizeChangeActionID": "resized"}, "content": {"type": "Text", "properties": {"text": "$1"}}}}""")
        rule.runOnIdle { ActionUIModel.setElementRows(window, 1, listOf(listOf("a"), listOf("b"))) }
        settle()
        assertEquals(setOf(listOf<Any?>(1, 0, 100.0, 100.0), listOf<Any?>(1, 1, 100.0, 100.0)), fired.toSet())
    }
}
