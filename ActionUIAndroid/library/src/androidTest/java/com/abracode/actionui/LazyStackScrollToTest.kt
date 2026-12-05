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
 * A ScrollViewReader scrolls a lazy stack to the item holding the target (Helpers/ScrollReaderHelper.kt). The
 * items are the stack's slots (Views/Group.kt, stackSlots): each child of a Group is an item of its own and an
 * EmptyView is none, so the item is looked up among the slots, not among the authored children.
 */
@RunWith(AndroidJUnit4::class)
class LazyStackScrollToTest {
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
        ActionUIRegistry.register("StackScrollProbe", Probe())
    }

    // Before 60 probes (ids 200 to 259), 40 long each in a 200-long viewport: a Group of 30 probes (ids 100 to
    // 129; read as one child, the target's item was 29 too early) or 30 EmptyViews (read as children, 30 too late).
    private fun json(stack: String, frame: String, item: String, leading: String): String {
        fun probes(ids: IntRange) = ids.joinToString(",") { """{ "type": "StackScrollProbe", "id": $it, "properties": { "frame": $item } }""" }
        val before = if (leading == "Group") {
            """{ "type": "Group", "id": 3, "children": [ ${probes(100 until 130)} ] }"""
        } else {
            (300 until 330).joinToString(",") { """{ "type": "EmptyView", "id": $it }""" }
        }
        return """
            { "type": "ScrollViewReader", "id": 1, "content":
                { "type": "$stack", "id": 2, "properties": { "frame": $frame }, "children": [ $before, ${probes(200 until 260)} ] } }
        """.trimIndent()
    }

    private fun scrollsToTheTarget(json: String) {
        val window = "lazy-stack-scroll-to-${System.nanoTime()}"
        rule.setContent { ActionUI.Render(json, windowUUID = window) }
        rule.waitForIdle()
        assertNull("the target is composed before the scroll", live[230])
        rule.runOnIdle {
            ActionUIModel.setElementProperty(windowUUID = window, viewID = 1, propertyName = "scrollTo", value = 230)
        }
        rule.waitForIdle()
        assertEquals(1, live[230])
    }

    private val vertical = arrayOf("LazyVStack", """{ "width": 300, "height": 200 }""", """{ "width": 100, "height": 40 }""")
    private val horizontal = arrayOf("LazyHStack", """{ "width": 200, "height": 300 }""", """{ "width": 40, "height": 100 }""")

    @Test
    fun aLazyVStackScrollsToAnItemAfterAGroup() = scrollsToTheTarget(json(vertical[0], vertical[1], vertical[2], "Group"))

    @Test
    fun aLazyVStackScrollsToAnItemAfterEmptyViews() = scrollsToTheTarget(json(vertical[0], vertical[1], vertical[2], "EmptyView"))

    @Test
    fun aLazyHStackScrollsToAnItemAfterAGroup() = scrollsToTheTarget(json(horizontal[0], horizontal[1], horizontal[2], "Group"))

    @Test
    fun aLazyHStackScrollsToAnItemAfterEmptyViews() = scrollsToTheTarget(json(horizontal[0], horizontal[1], horizontal[2], "EmptyView"))
}
