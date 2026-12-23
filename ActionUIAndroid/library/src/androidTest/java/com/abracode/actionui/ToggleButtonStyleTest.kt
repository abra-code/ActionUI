package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** A Toggle with style "button" is a push button holding its title. */
@RunWith(AndroidJUnit4::class)
class ToggleButtonStyleTest {
    @get:Rule
    val rule = createComposeRule()

    private val window = "toggle-button-style-${System.nanoTime()}"

    @Test
    fun aRowOfSevenDaysFitsAPhoneAndEachTurnsOnAndOff() {
        val days = listOf("Su", "Mo", "Tu", "We", "Th", "Fr", "Sa")
        val children = days.mapIndexed { i, day ->
            """{ "type": "Toggle", "id": ${i + 1}, "properties": { "title": "$day", "style": "button" } }"""
        }.joinToString()
        rule.setContent {
            Box(Modifier.width(328.dp)) {
                ActionUI.Render("""{ "type": "HStack", "properties": { "spacing": 4 }, "children": [$children] }""", windowUUID = window)
            }
        }
        rule.onNodeWithText("Sa").getUnclippedBoundsInRoot().let { assertTrue("Sa ends at ${it.right}", it.right <= 328.dp) }
        rule.onNodeWithText("Mo").assertIsOff().performClick()
        rule.onNodeWithText("Mo").assertIsOn()
        rule.onNodeWithText("Tu").assertIsOff()
        rule.onNodeWithText("Mo").performClick()
        rule.onNodeWithText("Mo").assertIsOff()
    }

    @Test
    fun theTitleStaysWithTheLabelsHidden() {
        rule.setContent {
            ActionUI.Render("""{ "type": "Toggle", "id": 1, "properties": { "title": "Bold", "style": "button", "labelsHidden": true } }""",
                windowUUID = window)
        }
        rule.onNodeWithText("Bold").assertExists()
    }
}
