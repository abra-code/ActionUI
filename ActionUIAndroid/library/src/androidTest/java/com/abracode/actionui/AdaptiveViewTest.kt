package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIModel
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** An AdaptiveView on screen: which layout it draws, when, where, and what it keeps (Views/AdaptiveView.kt). */
@RunWith(AndroidJUnit4::class)
class AdaptiveViewTest {
    @get:Rule
    val rule = createComposeRule()

    private val window = "adaptive-${System.nanoTime()}"
    private var size by mutableStateOf(DpSize(200.dp, 300.dp))

    @After
    fun tearDown() {
        ActionUIModel.unregisterActionHandler("layout")
        ActionUIModel.unregisterActionHandler("gone")
    }

    /** Shows [json] in a box of [size]. */
    private fun show(json: String) {
        rule.setContent {
            Box(Modifier.requiredSize(size).testTag("box"), propagateMinConstraints = true) {
                ActionUI.Render(json, windowUUID = window)
            }
        }
        rule.waitForIdle()
    }

    private fun resize(width: Int, height: Int) {
        rule.runOnIdle { size = DpSize(width.dp, height.dp) }
        rule.waitForIdle()
    }

    /** An AdaptiveView (2) in a stack: "wide" from 250 dp, else "narrow". */
    private fun adaptive(wide: String, narrow: String, properties: String = "{}") =
        """{"type": "VStack", "children": [{"type": "AdaptiveView", "id": 2, "properties": $properties, "layouts": [
            {"name": "wide", "when": {"minWidth": 250}, "content": $wide}, {"name": "narrow", "content": $narrow}]}]}"""

    private fun value(id: Int) = ActionUIModel.getElementValueAsString(window, id)

    @Test
    fun theActionFiresAfterEachSwitchWithTheNewValue() {
        val fired = mutableListOf<String?>()
        ActionUIModel.registerActionHandler("layout") { _, _, id, _, _ ->
            assertEquals(2, id)
            fired.add(value(2))
        }
        show(adaptive("""{"type": "Text", "properties": {"text": "W"}}""", """{"type": "Text", "properties": {"text": "N"}}""",
            """{"valueChangeActionID": "layout"}"""))
        rule.onNodeWithText("N").assertExists()
        resize(260, 300)
        rule.onNodeWithText("W").assertExists()
        rule.onAllNodesWithText("N").assertCountEquals(0)
        resize(280, 300)
        assertEquals(listOf<String?>("narrow", "wide"), fired)
    }

    /** The layout for a new size is drawn with that size, never a frame later. */
    @Test
    fun noFrameShowsAnotherLayoutOrNone() {
        fun fill(color: String) = """{"type": "Rectangle", "properties": {"foregroundStyle": "$color"}}"""
        show(adaptive(fill("#FF0000"), fill("#0000FF")))
        rule.mainClock.autoAdvance = false
        for (width in listOf(260, 200, 300, 249, 250)) {
            size = DpSize(width.dp, 300.dp)
            var pixels: androidx.compose.ui.graphics.PixelMap
            var frames = 0
            do {
                rule.mainClock.advanceTimeByFrame()
                pixels = rule.onNodeWithTag("box").captureToImage().toPixelMap()
                val drawn = with(rule.density) { pixels.width.toDp() }
                val expected = if (drawn >= 249.7.dp) Color.Red else Color.Blue
                assertEquals("$width: at $drawn", expected, pixels[pixels.width / 2, pixels.height / 2])
                frames += 1
            } while (frames < 3)
            assertEquals(width.toFloat(), with(rule.density) { pixels.width.toDp() }.value, 0.6f)
        }
    }

    @Test
    fun whatTheUserTypedMovesToTheOtherLayout() {
        show(adaptive("""{"type": "HStack", "children": [{"type": "TextField", "id": 10}]}""",
            """{"type": "VStack", "children": [{"type": "TextField", "id": 10}]}"""))
        rule.onNodeWithTagOrText().performTextInput("typed")
        rule.waitForIdle()
        assertEquals("typed", value(10))
        resize(300, 300)
        assertEquals("typed", value(10))
        rule.onNodeWithText("typed").assertExists()
    }

    private fun androidx.compose.ui.test.junit4.ComposeContentTestRule.onNodeWithTagOrText() =
        onNode(androidx.compose.ui.test.hasSetTextAction())

    @Test
    fun aLayoutThatIsLeftDisappears() {
        var gone = 0
        ActionUIModel.registerActionHandler("gone") { _, _, _, _, _ -> gone += 1 }
        show(adaptive("""{"type": "Text"}""", """{"type": "Text", "properties": {"text": "N", "onDisappearActionID": "gone"}}"""))
        assertEquals(0, gone)
        resize(300, 300)
        assertEquals(1, gone)
    }

    /** It fills its space whatever it shows, and centers a smaller layout and a larger one. */
    @Test
    fun aLayoutOfAnotherSizeIsCentered() {
        fun box(width: Int, text: String) =
            """{"type": "Text", "properties": {"text": "$text", "frame": {"width": $width, "height": 40}}}"""
        show("""{"type": "AdaptiveView", "id": 2, "properties": {"onAppearActionID": "x"}, "layouts": [
            {"name": "wide", "when": {"minWidth": 250}, "content": {"type": "ZStack", "properties": {"frame": {"width": 100, "height": 40}, "background": "#FF0000"}, "children": []}},
            {"name": "narrow", "content": {"type": "ZStack", "properties": {"frame": {"width": 400, "height": 40}}, "children": [${box(20, "mid")}]}}]}""")
        val middle = rule.onNodeWithText("mid").getUnclippedBoundsInRoot()
        val box = rule.onNodeWithTag("box").getUnclippedBoundsInRoot()
        assertEquals(((box.left + box.right) / 2).value, ((middle.left + middle.right) / 2).value, 1f)
        assertEquals(((box.top + box.bottom) / 2).value, ((middle.top + middle.bottom) / 2).value, 1f)
        resize(300, 300)
        val pixels = rule.onNodeWithTag("box").captureToImage().toPixelMap()
        val dp = pixels.width / 300f
        assertEquals(Color.Red, pixels[(105 * dp).toInt(), pixels.height / 2])
        assertEquals(Color.Red, pixels[(195 * dp).toInt(), pixels.height / 2])
        assertTrue(pixels[(95 * dp).toInt(), pixels.height / 2] != Color.Red)
    }

    @Test
    fun inATemplateItShowsNothing() {
        show("""{"type": "VStack", "id": 1, "template": {"type": "AdaptiveView", "layouts": [
            {"name": "a", "content": {"type": "Text", "properties": {"text": "$1"}}}]}}""".replace("$1", "\$1"))
        rule.runOnIdle { ActionUIModel.setElementRows(window, 1, listOf(listOf("row"))) }
        rule.waitForIdle()
        rule.onAllNodesWithText("row").assertCountEquals(0)
    }

    /** Material measures some content by its intrinsic size, which a layout that composes while measuring cannot tell. */
    @Test
    fun anIntrinsicSizeQueryIsAnswered() {
        rule.setContent {
            Box(Modifier.width(IntrinsicSize.Max).testTag("box")) {
                ActionUI.Render("""{"type": "AdaptiveView", "id": 2, "layouts": [{"name": "a", "content": {"type": "Text", "properties": {"text": "A"}}}]}""", windowUUID = window)
            }
        }
        rule.waitForIdle()
        assertEquals("a", value(2))
        assertEquals(10f, rule.onNodeWithTag("box").getUnclippedBoundsInRoot().let { it.right - it.left }.value, 1f)
    }

    /** The host's changes and a sheet belong to the element, whichever layout has it. */
    @Test
    fun aSheetOfTheLayoutShownOpens() {
        fun button(title: String) = """{"type": "Button", "id": 10, "properties": {"title": "$title"},
            "sheet": {"type": "Text", "properties": {"text": "Sheet of $title"}}}"""
        show(adaptive(button("W"), button("N")))
        resize(300, 300)
        rule.onNodeWithText("W").performClick()
        rule.waitForIdle()
        rule.onNodeWithText("Sheet of W").assertExists()
        rule.onAllNodesWithText("Sheet of N").assertCountEquals(0)
    }

    /** As on Apple its dismiss action fires; it does not open again by itself when the layout comes back. */
    @Test
    fun aSheetOfTheLayoutLeftCloses() {
        val gone = mutableListOf<Int>()
        ActionUIModel.registerActionHandler("gone") { _, _, id, _, _ -> gone.add(id) }
        show(adaptive(
            """{"type": "Button", "id": 10, "properties": {"title": "W", "sheetOnDismissActionID": "gone"},
                "sheet": {"type": "Text", "properties": {"text": "Sheet"}}}""",
            """{"type": "Text"}""",
        ))
        resize(300, 300)
        rule.onNodeWithText("W").performClick()
        rule.waitForIdle()
        rule.onNodeWithText("Sheet").assertExists()
        resize(200, 300)
        rule.onAllNodesWithText("Sheet").assertCountEquals(0)
        assertEquals(listOf(10), gone)
        resize(300, 300)
        rule.onAllNodesWithText("Sheet").assertCountEquals(0)
        assertEquals(listOf(10), gone)
    }

    @Test
    fun aClosedPaneChangesNothing() {
        size = DpSize(0.dp, 300.dp)
        show(adaptive("""{"type": "Text"}""", """{"type": "Text"}"""))
        assertNull(value(2))
        resize(200, 300)
        assertEquals("narrow", value(2))
        resize(0, 300)
        resize(300, 0)
        assertEquals("narrow", value(2))
    }
}
