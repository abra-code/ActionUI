package com.abracode.actionui

import android.view.View
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.viewinterop.AndroidView
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.ActionUIViewConstruction
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A ScrollViewReader scrolls a lazy grid to a cell (Helpers/ScrollReaderHelper.kt, lazyLineIndexOf): the
 * grid's lazy list holds lines of cells, and the line holding the target cell is composed.
 */
@RunWith(AndroidJUnit4::class)
class LazyGridScrollToTest {
    @get:Rule
    val rule = createComposeRule()

    // How many compositions of each probe id are live.
    private val live = mutableMapOf<Int, Int>()

    private inner class Probe : ActionUIViewConstruction {
        @Composable
        override fun BuildView(element: ActionUIElement, modifier: Modifier) {
            DisposableEffect(element.id) {
                live[element.id] = (live[element.id] ?: 0) + 1
                onDispose { live[element.id] = (live[element.id] ?: 0) - 1 }
            }
            AndroidView(modifier = modifier, factory = { context -> View(context) })
        }
    }

    @Before
    fun setUp() {
        ActionUIRegistry.register("GridScrollProbe", Probe())
    }

    // 60 cells, ids 100 to 159, three to a line, 40 long each, in a 200-long viewport.
    private fun json(grid: String, tracks: String, frame: String, cell: String): String {
        val cells = (100 until 160).joinToString(",") { """{ "type": "GridScrollProbe", "id": $it, "properties": { "frame": $cell } }""" }
        return """
            { "type": "ScrollViewReader", "id": 1, "content":
                { "type": "$grid", "id": 2, "properties": { "$tracks": [{ "flexible": true }, { "flexible": true }, { "flexible": true }], "frame": $frame },
                  "children": [ $cells ] } }
        """.trimIndent()
    }

    private fun scrollsToTheLastCell(json: String) {
        val window = "lazy-grid-scroll-to-${System.nanoTime()}"
        rule.setContent { ActionUI.Render(json, windowUUID = window) }
        rule.waitForIdle()
        assertEquals(1, live[100])
        assertNull("the last cell is composed before the scroll", live[159])
        rule.runOnIdle {
            ActionUIModel.setElementProperty(windowUUID = window, viewID = 1, propertyName = "scrollTo", value = 159)
        }
        rule.waitForIdle()
        assertEquals(1, live[159])
    }

    @Test
    fun aLazyVGridScrollsToACellsRow() =
        scrollsToTheLastCell(json("LazyVGrid", "columns", """{ "width": 300, "height": 200 }""", """{ "height": 40 }"""))

    @Test
    fun aLazyHGridScrollsToACellsColumn() =
        scrollsToTheLastCell(json("LazyHGrid", "rows", """{ "width": 200, "height": 300 }""", """{ "width": 40 }"""))
}
