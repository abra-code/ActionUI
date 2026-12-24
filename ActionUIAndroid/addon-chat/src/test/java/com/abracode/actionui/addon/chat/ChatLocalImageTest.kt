package com.abracode.actionui.addon.chat

import com.abracode.actionui.Common.ActionUICapability
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUITrustPolicy
import com.abracode.actionui.Common.DefaultTrustPolicy
import com.abracode.actionui.Common.JSONContentOrigin
import com.abracode.actionui.Common.LoggerLevel
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Which pictures on this device a chat shows: any in trusted content, else what the trust policy lets it read. */
class ChatLocalImageTest {
    private val remote = JSONContentOrigin(JSONContentOrigin.Source.Remote("https://example.com/v.json"), JSONContentOrigin.Trust.LESS_TRUSTED, 3)
    private val messages = mutableListOf<String>()
    private val logger = object : ActionUILogger {
        override fun log(message: String, level: LoggerLevel) { messages.add(message) }
    }
    private val asked = mutableListOf<ActionUICapability>()

    @After
    fun tearDown() { ActionUIModel.trustPolicy = DefaultTrustPolicy }

    private fun policy(answer: Boolean) {
        ActionUIModel.trustPolicy = object : ActionUITrustPolicy {
            override fun allows(capability: ActionUICapability, origin: JSONContentOrigin): Boolean {
                asked.add(capability)
                return answer
            }
        }
    }

    @Test
    fun `trusted content shows any without asking the policy`() {
        policy(false)
        assertTrue(showsLocalImage("file:///data/a.png", JSONContentOrigin.HOST, logger))
        assertTrue(showsLocalImage("content://media/1", JSONContentOrigin.HOST, logger))
        assertTrue(asked.isEmpty())
    }

    @Test
    fun `the policy decides about a file for less-trusted content, by its decoded path`() {
        policy(true)
        assertTrue(showsLocalImage("FILE:///data/a%20b.png", remote, logger))
        assertEquals(listOf<ActionUICapability>(ActionUICapability.ReadLocalFile("/data/a b.png")), asked)
        policy(false)
        assertFalse(showsLocalImage("file:///data/a.png", remote, logger))
    }

    @Test
    fun `an address without a path is refused to less-trusted content, and the log says so`() {
        policy(true)
        for (url in listOf("content://media/1", "file:a.png", "file:///a b.png")) {
            messages.clear()
            assertFalse(url, showsLocalImage(url, remote, logger))
            assertEquals(url, 1, messages.size)
        }
        assertTrue(asked.isEmpty())
    }
}
