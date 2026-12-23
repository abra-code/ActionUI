package com.abracode.actionui

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIModel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A collapsed view and the host's changes of it at run time: the views around it close the gap and make room again, in
 * a stack, and in one that holds a stack that holds it. The layout itself is checked by the collapsed-* fixtures of
 * LayoutParity.
 */
@RunWith(AndroidJUnit4::class)
class CollapsedTest {
    @get:Rule
    val rule = createComposeRule()

    private val window = "collapsed-${System.nanoTime()}"

    private fun top(text: String): Dp = rule.onNodeWithText(text).getUnclippedBoundsInRoot().top
    private fun collapse(id: Int, value: Boolean) {
        rule.runOnIdle { ActionUIModel.setElementProperty(window, id, "collapsed", value) }
        rule.waitForIdle()
    }

    @Test
    fun theViewsAroundItCloseTheGapAndMakeRoomAgain() {
        rule.setContent {
            ActionUI.Render(
                """{"type":"VStack","id":1,"properties":{"spacing":10,"frame":{"width":300,"height":400}},"children":[
                    {"type":"Text","id":2,"properties":{"text":"Above","frame":{"height":40}}},
                    {"type":"Text","id":3,"properties":{"text":"Between","frame":{"height":50}}},
                    {"type":"Text","id":4,"properties":{"text":"Below","frame":{"height":40}}}]}""",
                windowUUID = window,
            )
        }
        val gap = { top("Below") - top("Above") }
        assertEquals(110.dp.value, gap().value, 1f)
        collapse(3, true)
        assertEquals(50.dp.value, gap().value, 1f)
        rule.onNodeWithText("Between").assertDoesNotExist()
        // Its value can be set while it is out of the layout.
        rule.runOnIdle { ActionUIModel.setElementValue(window, 3, value = "Changed") }
        collapse(3, false)
        rule.onNodeWithText("Changed").assertIsDisplayed()
        assertEquals(110.dp.value, gap().value, 1f)
    }

    @Test
    fun aStackFollowsAViewDeepInIt() {
        // The Color fills, so the inner stack fills and pushes "Below" down; collapsed, the stack is as tall as its Text.
        rule.setContent {
            ActionUI.Render(
                """{"type":"VStack","id":1,"properties":{"frame":{"width":300,"height":400}},"children":[
                    {"type":"VStack","id":2,"children":[
                        {"type":"Text","id":3,"properties":{"text":"Above"}},
                        {"type":"HStack","id":4,"children":[{"type":"Color","id":5,"properties":{"color":"#FF0000","collapsed":true}}]}]},
                    {"type":"Text","id":6,"properties":{"text":"Below"}}]}""",
                windowUUID = window,
            )
        }
        assertTrue(top("Below") - top("Above") < 60.dp)
        collapse(5, false)
        assertTrue(top("Below") - top("Above") > 250.dp)
        collapse(4, true)
        assertTrue(top("Below") - top("Above") < 60.dp)
    }

    @Test
    fun aSplitViewsSidebarHasNoRowForIt() {
        rule.setContent {
            ActionUI.Render(
                """{"type":"NavigationSplitView","id":1,"sidebar":{"type":"List","id":2,"children":[
                    {"type":"Text","id":3,"properties":{"text":"One","destinationViewId":10}},
                    {"type":"Text","id":4,"properties":{"text":"Two","destinationViewId":11}},
                    {"type":"Text","id":5,"properties":{"text":"Three","destinationViewId":12}}]},
                    "destinations":[{"type":"Text","id":10},{"type":"Text","id":11},{"type":"Text","id":12}]}""",
                windowUUID = window,
            )
        }
        val row = top("Two") - top("One")
        collapse(4, true)
        assertEquals(row.value, (top("Three") - top("One")).value, 1f)
        collapse(4, false)
        assertEquals(2 * row.value, (top("Three") - top("One")).value, 1f)
    }

    @Test
    fun aScreenPushedFromALinkCollapsedSinceStays() {
        rule.setContent {
            ActionUI.Render(
                """{"type":"NavigationStack","id":1,"content":{"type":"VStack","id":2,"children":[
                    {"type":"NavigationLink","id":3,"properties":{"title":"Open"},"destination":{"type":"Text","id":4,"properties":{"text":"Pushed"}}}]}}""",
                windowUUID = window,
            )
        }
        rule.onNodeWithText("Open").performClick()
        rule.onNodeWithText("Pushed").assertIsDisplayed()
        collapse(3, true)
        rule.onNodeWithText("Pushed").assertIsDisplayed()
        rule.runOnIdle { ActionUIModel.setElementState(window, 1, "navigationPath", emptyList<Int>()) }
        rule.waitForIdle()
        rule.onNodeWithText("Open").assertDoesNotExist()
    }
}
