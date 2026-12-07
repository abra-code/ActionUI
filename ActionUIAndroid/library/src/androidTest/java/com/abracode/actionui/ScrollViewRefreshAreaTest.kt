package com.abracode.actionui

import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeDown
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIModel
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A refreshable ScrollView around a short lazy list refreshes from a pull anywhere in it, as on iOS, also one
 * that starts in the room below the rows (Views/ScrollView.kt). There nothing scrollable took the drag, so the
 * refresh box never saw it.
 */
@RunWith(AndroidJUnit4::class)
class ScrollViewRefreshAreaTest {
    @get:Rule
    val rule = createComposeRule()

    // Halfway between the last row and the bottom of the screen.
    @Test
    fun aPullBelowAShortLazyListsRowsRefreshes() = pull { rows, height -> (rows.bottom + height) / 2 }

    // On the rows: the lazy list hands the drag on, as before.
    @Test
    fun aPullOnAShortLazyListsRowsRefreshes() = pull { rows, _ -> (rows.top + rows.bottom) / 2 }

    /** [startY] gets the rows' bounds in the root and the root height, in pixels. */
    private fun pull(startY: (rows: Rect, height: Float) -> Float) {
        val fired = mutableListOf<Int>()
        ActionUIModel.registerActionHandler("refresh.pulled") { _, windowUUID, viewID, _, _ ->
            if (windowUUID == "scroll-refresh-area") fired += viewID
        }
        try {
            rule.setContent {
                ActionUI.Render("""{"type": "ScrollView", "id": 1, "properties": {"onRefreshActionID": "refresh.pulled"},
                    "content": {"type": "LazyVStack", "id": 2, "children": [
                        {"type": "Text", "id": 3, "properties": {"text": "Mercury"}},
                        {"type": "Text", "id": 4, "properties": {"text": "Venus"}}]}}""", windowUUID = "scroll-refresh-area")
            }
            rule.waitForIdle()
            val first = rule.onNodeWithText("Mercury").fetchSemanticsNode().boundsInRoot
            val last = rule.onNodeWithText("Venus").fetchSemanticsNode().boundsInRoot
            val rows = Rect(first.left, first.top, last.right, last.bottom)
            rule.onRoot().performTouchInput { swipeDown(startY = startY(rows, height.toFloat()), endY = height * 0.98f, durationMillis = 400) }
            rule.waitForIdle()
            assertEquals(listOf(1), fired)
        } finally {
            ActionUIModel.unregisterActionHandler("refresh.pulled")
        }
    }
}
