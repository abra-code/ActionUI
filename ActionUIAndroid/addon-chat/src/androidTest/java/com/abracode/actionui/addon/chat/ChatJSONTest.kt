package com.abracode.actionui.addon.chat

import android.content.Context
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.ActionUI
import com.abracode.actionui.Common.ActionUIModel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The element in real ActionUI JSON on a device. Nothing here registers it: [ChatProvider] did when the test app started.
 */
@RunWith(AndroidJUnit4::class)
class ChatJSONTest {
    @get:Rule
    val rule = createComposeRule()

    private val window = "chat-${System.nanoTime()}"

    private fun chat(properties: String = "") = """{ "type": "Chat", "id": 5, "properties": { $properties } }"""

    private fun show(json: String) {
        rule.setContent {
            Box(Modifier.size(360.dp, 600.dp)) { ActionUI.Render(json, windowUUID = window) }
        }
        rule.waitForIdle()
    }

    private fun set(state: String, value: Any) = rule.runOnIdle { ActionUIModel.setElementState(window, 5, state, value) }

    private fun waitForText(text: String) =
        rule.waitUntil(5_000) { rule.onAllNodesWithText(text, substring = true).fetchSemanticsNodes().isNotEmpty() }

    private fun message(id: String, text: String) =
        """{"type":"message","message":{"id":"$id","role":"agent","text":"$text","isStreaming":false}}"""

    private val input get() = rule.onNodeWithTag("chat.composer.input")

    @Test
    fun theHostSetsTheTransportAndGetsTheEvents() {
        val events = mutableListOf<Pair<String, Any?>>()
        for (id in listOf("test.send", "test.entry")) {
            ActionUIModel.registerActionHandler(id) { actionID, windowUUID, viewID, _, context ->
                assertEquals(window to 5, windowUUID to viewID)
                events.add(actionID to context)
            }
        }
        show(chat(""" "sendActionID": "test.send", "entryActionID": "test.entry" """))
        input.assertIsNotEnabled()   // inert until the config
        set("config", mapOf("protocol" to "local", "transport" to mapOf("echo" to false)))
        input.assertIsEnabled()
        input.performTextInput("Hello")
        input.performImeAction()
        waitForText("Hello")
        rule.waitUntil(5_000) { events.size >= 2 }
        assertTrue("test.send" to null in events)
        assertTrue((events.first { it.first == "test.entry" }.second as String).contains("Hello"))
    }

    @Test
    fun everyAppendedLineArrives() {
        show(chat())
        set("content", """{"version":2,"items":[${message("m1", "restored")}]}""")
        waitForText("restored")
        rule.runOnIdle {
            ActionUIModel.setElementState(window, 5, "append", message("m2", "second"))
            ActionUIModel.setElementState(window, 5, "append", message("m3", "third"))
        }
        // From another thread, as a host may.
        Thread { ActionUIModel.setElementState(window, 5, "append", message("m4", "fourth")) }.apply { start(); join() }
        waitForText("fourth")
        rule.onNodeWithText("second").assertExists()
        rule.onNodeWithText("third").assertExists()
    }

    @Test
    fun itTakesTheRoomTheOthersLeaveInAStack() {
        show("""{ "type": "VStack", "children": [
            { "type": "Text", "properties": { "text": "above" } }, ${chat()}, { "type": "Text", "properties": { "text": "below" } } ] }""")
        rule.onNodeWithTag("chat.transcript").assertHeightIsAtLeast(400.dp)
        rule.onNodeWithText("below").assertExists()
    }

    @Test
    fun aScrollViewGivesItAHeightAndDisabledStopsItsControls() {
        show("""{ "type": "ScrollView", "content": ${chat(""" "disabled": true """)} }""")
        rule.onNodeWithTag("chat.transcript").assertHeightIsAtLeast(200.dp)
        set("config", """{"protocol":"local"}""")
        input.assertIsNotEnabled()
        rule.runOnIdle { ActionUIModel.setElementProperty(window, 5, "disabled", false) }
        input.assertIsEnabled()
    }

    @Test
    fun aTouchGoesThroughAHiddenChatWhichKeepsItsConversation() {
        var taps = 0
        ActionUIModel.registerActionHandler("test.behind") { _, _, _, _, _ -> taps += 1 }
        show("""{ "type": "ZStack", "children": [
            { "type": "Button", "properties": { "title": "Behind", "actionID": "test.behind" } }, ${chat(""" "hidden": true """)} ] }""")
        set("append", message("m1", "kept"))
        rule.onNodeWithText("Behind").performClick()
        rule.runOnIdle { assertEquals(1, taps) }
        rule.runOnIdle { ActionUIModel.setElementProperty(window, 5, "hidden", false) }
        waitForText("kept")
    }

    @Test
    fun aChatThatComesBackHasItsStates() {
        var isShown by mutableStateOf(true)
        // A window the app loaded itself keeps its states while it is off the screen.
        val assets = ApplicationProvider.getApplicationContext<Context>().assets
        val loaded = ActionUI.loadWindow(source = null, jsonString = chat(), assets = assets, windowUUID = window)
        rule.setContent {
            Box(Modifier.size(360.dp, 600.dp)) { if (isShown) ActionUI.RenderLoaded(loaded) }
        }
        set("content", """{"version":2,"items":[${message("m1", "restored")}]}""")
        set("config", """{"protocol":"local"}""")
        waitForText("restored")
        isShown = false
        rule.waitForIdle()
        rule.onNodeWithText("restored").assertDoesNotExist()
        isShown = true
        waitForText("restored")
        input.assertIsEnabled()
    }
}
