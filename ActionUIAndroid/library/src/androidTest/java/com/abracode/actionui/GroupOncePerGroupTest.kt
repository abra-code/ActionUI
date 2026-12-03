package com.abracode.actionui

import android.view.View
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.viewinterop.AndroidView
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.ActionUIViewConstruction
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A Group in a stack takes one slot per child as a single-child copy of the Group (Views/Group.kt,
 * stackSlots). What acts once per Group on iOS (measured: a Group of three Texts in a VStack) must act
 * once here too: its onAppear and onDisappear actions, its openURL action, its search field, and a
 * popover, which on a Group of several children shows on none of them. Also with runtime property
 * overrides on the Group's id and with the first child removed at runtime.
 */
@RunWith(AndroidJUnit4::class)
class GroupOncePerGroupTest {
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

    private val window = "group-once-per-group-${System.nanoTime()}"

    // Calls of each actionID in this window.
    private val calls = mutableMapOf<String, Int>()
    private val actionIDs = listOf("g.appear", "g.disappear", "g.disappear2", "g.url")

    // 2: the action hooks and a search field. 6: a popover on three children. 10: on one child.
    private val json = """
        { "type": "VStack", "id": 1, "children": [
            { "type": "Group", "id": 2, "properties": {
                "onAppearActionID": "g.appear", "onDisappearActionID": "g.disappear",
                "openURLActionID": "g.url", "searchable": { "actionID": "g.search" } },
              "children": [
                { "type": "OnceProbe", "id": 3, "properties": { "frame": { "width": 100, "height": 20 } } },
                { "type": "OnceProbe", "id": 4, "properties": { "frame": { "width": 100, "height": 20 } } },
                { "type": "OnceProbe", "id": 5, "properties": { "frame": { "width": 100, "height": 20 } } }
            ] },
            { "type": "Group", "id": 6,
              "popover": { "type": "OnceProbe", "id": 20, "properties": { "frame": { "width": 50, "height": 20 } } },
              "children": [
                { "type": "OnceProbe", "id": 7, "properties": { "frame": { "width": 100, "height": 20 } } },
                { "type": "OnceProbe", "id": 8, "properties": { "frame": { "width": 100, "height": 20 } } },
                { "type": "OnceProbe", "id": 9, "properties": { "frame": { "width": 100, "height": 20 } } }
            ] },
            { "type": "Group", "id": 10,
              "popover": { "type": "OnceProbe", "id": 21, "properties": { "frame": { "width": 50, "height": 20 } } },
              "children": [
                { "type": "OnceProbe", "id": 11, "properties": { "frame": { "width": 100, "height": 20 } } }
            ] }
        ] }
    """.trimIndent()

    @Before
    fun setUp() {
        ActionUIRegistry.register("OnceProbe", Probe())
        for (id in actionIDs) {
            ActionUIModel.registerActionHandler(id) { actionID, windowUUID, _, _, _ ->
                if (windowUUID == window) calls[actionID] = (calls[actionID] ?: 0) + 1
            }
        }
        rule.setContent { ActionUI.Render(json, windowUUID = window) }
        rule.waitForIdle()
    }

    @After
    fun tearDown() {
        for (id in actionIDs) ActionUIModel.unregisterActionHandler(id)
    }

    private fun count(actionID: String) = calls[actionID] ?: 0

    @Test
    fun actionsAndTheSearchFieldActOncePerGroup() {
        assertEquals("each child shown once", listOf(1, 1, 1), listOf(3, 4, 5).map { live[it] })
        assertEquals("onAppear fires once", 1, count("g.appear"))
        rule.onAllNodes(hasSetTextAction()).assertCountEquals(1)
        rule.runOnIdle { ActionUIModel.onOpenURL("probe://once") }
        assertEquals("openURL fires once", 1, count("g.url"))
        rule.runOnIdle { ActionUIModel.removeElement(window, 2) }
        rule.waitForIdle()
        assertEquals("onDisappear fires once", 1, count("g.disappear"))
    }

    @Test
    fun runtimeOverridesStillActOncePerGroup() {
        rule.runOnIdle {
            ActionUIModel.setElementProperty(window, 2, "onDisappearActionID", "g.disappear2")
            ActionUIModel.setElementProperty(window, 2, "openURLActionID", "g.url")
            ActionUIModel.setElementProperty(window, 2, "searchable", mapOf("actionID" to "g.search"))
        }
        rule.waitForIdle()
        rule.onAllNodes(hasSetTextAction()).assertCountEquals(1)
        rule.runOnIdle { ActionUIModel.onOpenURL("probe://once") }
        assertEquals("openURL fires once", 1, count("g.url"))
        rule.runOnIdle { ActionUIModel.removeElement(window, 2) }
        rule.waitForIdle()
        assertEquals("onDisappear fires once, retargeted", 1, count("g.disappear2"))
        assertEquals("the authored onDisappear is replaced", 0, count("g.disappear"))
    }

    @Test
    fun removingTheFirstChildKeepsTheGroupAppeared() {
        rule.runOnIdle { ActionUIModel.removeElement(window, 3) }
        rule.waitForIdle()
        assertEquals(listOf(0, 1, 1), listOf(3, 4, 5).map { live[it] })
        assertEquals("no second onAppear", 1, count("g.appear"))
        assertEquals("no onDisappear", 0, count("g.disappear"))
        rule.onAllNodes(hasSetTextAction()).assertCountEquals(1)
        rule.runOnIdle { ActionUIModel.onOpenURL("probe://once") }
        assertEquals("openURL still fires once", 1, count("g.url"))
    }

    @Test
    fun aPopoverShowsOnNoneOfSeveralChildrenAndOnAnOnlyChild() {
        rule.runOnIdle {
            ActionUIModel.setElementState(window, 6, "popoverVisible", true)
            ActionUIModel.setElementState(window, 10, "popoverVisible", true)
        }
        rule.waitForIdle()
        assertEquals("several children: no popover", 0, live[20] ?: 0)
        assertEquals("one child: the popover shows", 1, live[21] ?: 0)
    }
}
