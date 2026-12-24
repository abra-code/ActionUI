package com.abracode.actionui.addon.chat

import android.os.Handler
import android.os.Looper
import com.abracode.actionui.Common.ViewModel
import com.abracode.chatview.Cancellable
import com.abracode.chatview.ChatContentSource
import com.abracode.chatview.ChatLogLevel
import com.abracode.chatview.ChatLogger

/**
 * The element's states as ChatView's content source. ChatView gets each value the host sets, also of two set one right
 * after the other, as each may be a line to append. An element without an id has no states, and its chat stays inert.
 *
 * With [takesConfig] false, which is for less trusted content, `config` does not arrive: it can hold a key, and it
 * names the server that everything written goes to.
 */
internal class ChatStates(
    private val viewModel: ViewModel?,
    private val takesConfig: Boolean,
    private val logger: ChatLogger,
) : ChatContentSource {
    override fun observeChatContent(handler: (Any?) -> Unit) = observe("content", handler)

    override fun observeChatAppend(handler: (Any?) -> Unit) = observe("append", handler)

    override fun observeChatLead(handler: (Any?) -> Unit) = observe("lead", handler)

    override fun observeChatSearch(handler: (Any?) -> Unit) = observe("search", handler)

    override fun observeChatConfig(handler: (Any?) -> Unit) = observe("config") { value ->
        if (takesConfig) {
            handler(value)
        } else if (value != null) {
            logger.log("This Chat is in less trusted content and takes no config; ignoring it", ChatLogLevel.WARNING)
        }
    }

    /** ChatView wants to be told on the main thread, and a host may set a state from any. */
    private fun observe(key: String, handler: (Any?) -> Unit): Cancellable {
        val main = Handler(Looper.getMainLooper())
        var isObserved = true   // read and written on the main thread
        val observation = viewModel?.observeState(key) { value ->
            if (main.looper.isCurrentThread) {
                if (isObserved) handler(value)
            } else {
                main.post { if (isObserved) handler(value) }
            }
        }
        return Cancellable {
            isObserved = false
            observation?.close()
        }
    }
}
