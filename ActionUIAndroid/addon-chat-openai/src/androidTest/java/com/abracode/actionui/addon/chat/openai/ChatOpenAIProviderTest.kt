package com.abracode.actionui.addon.chat.openai

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.chatview.ChatTransportRegistry
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Nothing here registers the transport: [ChatOpenAIProvider] did when the test app started. */
@RunWith(AndroidJUnit4::class)
class ChatOpenAIProviderTest {
    @Test
    fun anAppThatLinksTheModuleHasTheTransport() {
        assertTrue(ChatTransportRegistry.shared.isRegistered("openai-sse"))
    }
}
