package com.abracode.actionui.addon.chat

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.JSONContentOrigin
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalJSONContentOrigin
import com.abracode.actionui.Common.LocalWindowModel
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.actionui.Helpers.LocalActionUIEnabled
import com.abracode.actionui.Helpers.LocalActionUIInputEnabled
import com.abracode.chatview.ChatHostEvent
import com.abracode.chatview.ChatTransportRegistry
import com.abracode.chatview.ui.ChatView
import java.net.URI
import java.net.URISyntaxException

/**
 * The ActionUI `Chat` add-on element for Android: a conversation with an agent or between people, drawn by the ChatView
 * library (`com.abracode.chatview`). The properties, the states and the events are those of the Apple add-on
 * `Add-ons/ActionUIChat`, whose `Chat.swift` and README describe them.
 *
 * Linking this module is all a client does: [ChatProvider] registers the element when the app starts. The transports
 * `local` and `local-p2p` are built in, `acp-remote` is in the module `addon-chat-acp` and `openai-sse` in
 * `addon-chat-openai`. An app can add its own with [ChatTransportRegistry.register].
 *
 * The transport is not in the JSON. The host sets it when the element is there, and the chat is inert until then:
 * ```
 * ActionUIModel.setElementState(windowUUID, 80, "config", """{ "protocol": "local", "transport": { "reply": "markdown" } }""")
 * ```
 *
 * The conversation lives as long as the element is composed. An activity that is made anew when the phone is turned
 * starts the chat anew, with what the states hold. Such an activity should handle `orientation|screenSize|...` itself
 * (`android:configChanges`), or store the entries (`entryActionID`) and set them as `content`.
 */
object ChatElement : ActionUIViewConstruction {

    /** Registers this object as the `Chat` element. Called by [ChatProvider] when the app starts. */
    fun register() {
        ChatTransportRegistry.shared.logger = ChatLoggerAdapter { ActionUIModel.logger }
        ActionUIRegistry.register("Chat", this)
    }

    override val fillsOfferedRoom get() = true

    /** "search" is there from the start, as text: the first value of a state fixes its type, and people type these. */
    override fun initialStates(element: ActionUIElement): Map<String, Any> = mapOf("search" to "")

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        val logger = LocalActionUILogger.current
        val origin = LocalJSONContentOrigin.current
        val windowModel = LocalWindowModel.current
        val viewModel = windowModel?.viewModels?.get(element.id)
        val chatLogger = remember(logger) { ChatLoggerAdapter { logger } }
        val properties by rememberUpdatedState(remember(element.properties, chatLogger) { ChatProperties(element.properties, chatLogger) })

        val allowsFile = remember(origin, logger) { { url: String -> readsFile(url, origin, logger) } }

        // Another model is another element, also when it is drawn at the same place: the chat starts anew.
        key(viewModel, windowModel, element.id) {
            val states = remember { ChatStates(viewModel, takesConfig = origin.trust == JSONContentOrigin.Trust.TRUSTED, chatLogger) }
            val windowUUID = windowModel?.windowUUID.orEmpty()
            ChatView(
                configuration = properties.configuration,
                logger = chatLogger,
                contentSource = states,
                hostEvents = { event ->
                    val actionID = properties.actionID(event)
                    if (actionID != null) {
                        ActionUIModel.actionHandler(actionID, windowUUID, element.id, context = event.json, origin = origin)
                    }
                },
                modifier = modifier.then(ChatSize(isShown = LocalActionUIInputEnabled.current)),
                enabled = LocalActionUIEnabled.current,
                remoteImageRule = properties.remoteImageRule,
                allowsLocalImage = allowsFile,
                allowsLocalAudio = allowsFile,
            )
        }
    }
}

/**
 * Whether a chat in content of [origin] may show the picture or play the voice message at [url], a file: or content: address:
 * a file when the trust policy lets the content read it. A content: address names no path the policy could judge, so only
 * trusted content may use it.
 */
internal fun readsFile(url: String, origin: JSONContentOrigin, logger: ActionUILogger): Boolean {
    if (origin.trust == JSONContentOrigin.Trust.TRUSTED) return true
    val path = try {
        URI(url).takeIf { it.scheme.equals("file", ignoreCase = true) }?.path
    } catch (e: URISyntaxException) {
        null
    }
    if (path == null) {
        logger.log("Chat not reading $url: less-trusted content reads only files the trust policy allows", LoggerLevel.warning)
        return false
    }
    return ActionUIModel.readsLocalFile(path, origin, logger)
}

/** What an event hands to the action's handler. */
private val ChatHostEvent.json: String?
    get() = when (this) {
        is ChatHostEvent.Entry -> json
        is ChatHostEvent.ResumeCheckpoint -> json
        else -> null
    }
