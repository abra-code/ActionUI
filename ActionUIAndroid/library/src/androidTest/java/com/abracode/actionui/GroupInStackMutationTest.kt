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
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A Group in a stack takes one slot per child (Views/Group.kt, stackSlots). A host insertion
 * into the Group's children or a removal from them must still show each child once: the
 * slots follow the Group's live children, not the authored ones.
 */
@RunWith(AndroidJUnit4::class)
class GroupInStackMutationTest {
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

    private val window = "group-in-stack-mutation-${System.nanoTime()}"

    private val json = """
        { "type": "VStack", "id": 1, "children": [
            { "type": "Group", "id": 2, "children": [
                { "type": "GroupSlotProbe", "id": 3, "properties": { "frame": { "width": 100, "height": 40 } } },
                { "type": "GroupSlotProbe", "id": 4, "properties": { "frame": { "width": 100, "height": 40 } } }
            ] }
        ] }
    """.trimIndent()

    @Before
    fun setUp() {
        ActionUIRegistry.register("GroupSlotProbe", Probe())
        rule.setContent { ActionUI.Render(json, windowUUID = window) }
        rule.waitForIdle()
    }

    @Test
    fun insertionIntoAGroupInAStackShowsEachChildOnce() {
        assertEquals(mapOf(3 to 1, 4 to 1), live.toMap())
        rule.runOnIdle {
            ActionUIModel.insertElement(
                window, parentID = 2,
                element = ActionUIElement(id = 5, type = "GroupSlotProbe"),
            )
        }
        rule.waitForIdle()
        assertEquals(mapOf(3 to 1, 4 to 1, 5 to 1), live.toMap())
    }

    @Test
    fun removalFromAGroupInAStackShowsEachChildOnce() {
        rule.runOnIdle { ActionUIModel.removeElement(window, 4) }
        rule.waitForIdle()
        assertEquals(mapOf(3 to 1, 4 to 0), live.toMap())
    }
}
