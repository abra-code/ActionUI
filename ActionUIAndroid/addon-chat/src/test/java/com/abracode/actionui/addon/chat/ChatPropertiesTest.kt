package com.abracode.actionui.addon.chat

import com.abracode.chatview.ChatConfiguration
import com.abracode.chatview.ChatHostEvent
import com.abracode.chatview.ChatLogLevel
import com.abracode.chatview.ChatLogger
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The cases of the Swift add-on's ChatElementTests. */
class ChatPropertiesTest {
    private val warnings = mutableListOf<String>()
    private val logger = object : ChatLogger {
        override fun log(message: String, level: ChatLogLevel) {
            if (level == ChatLogLevel.WARNING) warnings.add(message)
        }
    }

    private fun properties(json: String) = ChatProperties(Json.parseToJsonElement(json).jsonObject, logger)

    @Test
    fun eachEventHasItsActionID() {
        val properties = properties(
            """{ "sendActionID": "send", "stopActionID": "stop", "messageActionID": "message", "errorActionID": "error",
                 "approveToolActionID": "tool", "entryActionID": "entry", "resumeCheckpointActionID": "checkpoint",
                 "attachActionID": "attach" }""",
        )
        val ids = listOf(
            ChatHostEvent.Send, ChatHostEvent.Stop, ChatHostEvent.MessageFinalized, ChatHostEvent.Error,
            ChatHostEvent.ToolApprovalRequested, ChatHostEvent.Entry("{}"), ChatHostEvent.ResumeCheckpoint("{}"), ChatHostEvent.Attach,
        ).map(properties::actionID)
        assertEquals(listOf("send", "stop", "message", "error", "tool", "entry", "checkpoint", "attach"), ids)
        assertNull(ChatProperties(null, logger).actionID(ChatHostEvent.Send))
    }

    @Test
    fun theAttachButtonAndTheEntriesNeedTheirActions() {
        val with = properties("""{ "entryActionID": "e", "attachActionID": "a" }""").configuration
        assertTrue(with.emitsEntryEvents)
        assertTrue(with.attachEnabled)
        // A host with the checkpoint alone would store a place in a conversation that it does not have.
        val without = properties("""{ "entryActionID": "", "attachActionID": "", "resumeCheckpointActionID": "c" }""").configuration
        assertFalse(without.emitsEntryEvents)
        assertFalse(without.attachEnabled)
        assertTrue(warnings.isEmpty())
    }

    @Test
    fun anActionIDMustBeAString() {
        val properties = properties("""{ "sendActionID": 1, "entryActionID": ["x"], "stopActionID": null }""")
        assertNull(properties.actionID(ChatHostEvent.Send))
        assertFalse(properties.configuration.emitsEntryEvents)
        assertEquals(listOf("Chat sendActionID must be a String; ignoring", "Chat entryActionID must be a String; ignoring"), warnings)
    }

    @Test
    fun chatViewReadsTheOthers() {
        val configuration = properties("""{ "appearance": { "alignment": "dual" }, "readOnly": true, "remoteImages": "off" }""").configuration
        assertEquals(ChatConfiguration.Alignment.DUAL, configuration.alignment)
        assertTrue(configuration.readOnly)
        assertEquals(ChatConfiguration.RemoteImages.ON_CLICK, configuration.remoteImages)
        assertEquals(1, warnings.size)
    }
}
