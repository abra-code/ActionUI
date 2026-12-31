package com.abracode.actionui.addon.chat

import com.abracode.actionui.Common.ActionUIConfiguration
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
    fun theHostsDefaultLimitAndImageOrigins() {
        fun with(json: String, trust: ActionUIConfiguration.Trust) = ChatProperties(Json.parseToJsonElement(json).jsonObject, logger, trust)
        var trust = ActionUIConfiguration.Trust()
        assertEquals(ChatConfiguration.RemoteImages.ON_CLICK, with("{}", trust).configuration.remoteImages)
        assertEquals(ChatConfiguration.RemoteImages.AUTOMATIC, with("""{ "remoteImages": "automatic" }""", trust).configuration.remoteImages)
        assertNull("no origin is named: nothing to ask", with("{}", trust).remoteImageRule)
        assertEquals("avatars do not follow remoteImages", ChatConfiguration.RemoteAvatars.AUTOMATIC, with("""{ "remoteImages": "never" }""", trust).configuration.remoteAvatars)

        trust = trust.copy(remoteImageOrigins = listOf("https://img.example.com"))
        val rule = with("{}", trust).remoteImageRule!!
        assertEquals(ChatConfiguration.RemoteImages.AUTOMATIC, rule("https://img.example.com/a.png"))
        assertNull(rule("https://other.example.com/a.png"))
        assertNull("an element's never stays", with("""{ "remoteImages": "never" }""", trust).remoteImageRule)
        assertNull("nothing to pass where all load", with("""{ "remoteImages": "automatic" }""", trust).remoteImageRule)

        trust = trust.copy(remoteImagesLimit = ActionUIConfiguration.Trust.RemoteImages.ON_CLICK)
        assertEquals("the limit holds", ChatConfiguration.RemoteImages.ON_CLICK, with("""{ "remoteImages": "automatic" }""", trust).configuration.remoteImages)
        assertEquals(ChatConfiguration.RemoteAvatars.AUTOMATIC, with("{}", trust).configuration.remoteAvatars)

        trust = trust.copy(remoteImagesLimit = ActionUIConfiguration.Trust.RemoteImages.NEVER)
        val never = with("""{ "remoteImages": "automatic", "remoteAvatars": "automatic" }""", trust)
        assertEquals(ChatConfiguration.RemoteImages.NEVER, never.configuration.remoteImages)
        assertEquals("a host that loads no web images loads no avatars", ChatConfiguration.RemoteAvatars.NEVER, never.configuration.remoteAvatars)
        assertNull("the limit's never stays", never.remoteImageRule)
        assertTrue(warnings.isEmpty())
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
