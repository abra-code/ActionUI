package com.abracode.actionui.addon.chat

import com.abracode.actionui.Common.ActionUIConfiguration
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.chatview.ChatConfiguration
import com.abracode.chatview.ChatHostEvent
import com.abracode.chatview.ChatLogLevel
import com.abracode.chatview.ChatLogger
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/**
 * The element's properties: the action IDs, which are ActionUI's, and the rest, which ChatView reads. When the web
 * pictures load is decided with the host's [trust]: its default, its limit and its image origins.
 */
internal class ChatProperties(
    properties: JsonObject?,
    private val logger: ChatLogger,
    trust: ActionUIConfiguration.Trust = ActionUIConfiguration.current.trust,
) {
    private val values = properties ?: JsonObject(emptyMap())

    // A value that is none of the three names counts as "on-click", as ChatView reads it.
    private val askedImages: ActionUIConfiguration.Trust.RemoteImages? = values["remoteImages"]?.let { value ->
        ActionUIConfiguration.Trust.RemoteImages.fromWire((value as? JsonPrimitive)?.takeIf { it.isString }?.content)
            ?: ActionUIConfiguration.Trust.RemoteImages.ON_CLICK
    }

    private val send = string("sendActionID")
    private val stop = string("stopActionID")
    private val message = string("messageActionID")
    private val error = string("errorActionID")
    private val approveTool = string("approveToolActionID")
    private val entry = string("entryActionID")
    private val resumeCheckpoint = string("resumeCheckpointActionID")
    private val attach = string("attachActionID")

    /** ChatView offers a checkpoint only to a host that gets the entries, so `entryActionID` turns on both. */
    val configuration: ChatConfiguration = ChatConfiguration.fromJson(allowed(trust), logger).also {
        it.attachEnabled = attach != null
        it.emitsEntryEvents = entry != null
    }

    /**
     * The host's pass for the pictures of the servers it named: one of them loads at once where the chat holds pictures
     * for a click. Null where there is nothing to say: no origin is named, or the chat loads all pictures or none.
     */
    val remoteImageRule: ((String) -> ChatConfiguration.RemoteImages?)? =
        if (trust.remoteImageOrigins.isEmpty() || trust.remoteImages(askedImages) != ActionUIConfiguration.Trust.RemoteImages.ON_CLICK) {
            null
        } else {
            { url ->
                if (trust.remoteImages(askedImages, url) == ActionUIConfiguration.Trust.RemoteImages.AUTOMATIC) ChatConfiguration.RemoteImages.AUTOMATIC else null
            }
        }

    /**
     * The properties as ChatView reads them: "remoteImages" is the mode the host allows, with a warning from here for a
     * value that is no name; and a host that loads no web images at all loads no avatars either.
     */
    private fun allowed(trust: ActionUIConfiguration.Trust): JsonObject {
        val asked = values["remoteImages"]
        if (asked != null && ActionUIConfiguration.Trust.RemoteImages.fromWire((asked as? JsonPrimitive)?.takeIf { it.isString }?.content) == null) {
            val shown = (asked as? JsonPrimitive)?.content ?: asked.toString()
            logger.log("Chat remoteImages '$shown' is not automatic, on-click or never; using on-click", ChatLogLevel.WARNING)
        }
        val changed = values.toMutableMap()
        changed["remoteImages"] = JsonPrimitive(trust.remoteImages(askedImages).wire)
        if (trust.remoteImagesLimit == ActionUIConfiguration.Trust.RemoteImages.NEVER) changed["remoteAvatars"] = JsonPrimitive("never")
        return JsonObject(changed)
    }

    fun actionID(event: ChatHostEvent): String? = when (event) {
        ChatHostEvent.Send -> send
        ChatHostEvent.Stop -> stop
        ChatHostEvent.Attach -> attach
        ChatHostEvent.MessageFinalized -> message
        ChatHostEvent.Error -> error
        ChatHostEvent.ToolApprovalRequested -> approveTool
        is ChatHostEvent.Entry -> entry
        is ChatHostEvent.ResumeCheckpoint -> resumeCheckpoint
    }

    /** Null also for an empty string, which is no action. */
    private fun string(key: String): String? {
        val value = values[key]
        if (value == null || value is JsonNull) return null
        if (value is JsonPrimitive && value.isString) return value.content.ifEmpty { null }
        logger.log("Chat $key must be a String; ignoring", ChatLogLevel.WARNING)
        return null
    }
}

/** ActionUI's logger, asked for each time, as ChatView's. */
internal class ChatLoggerAdapter(private val logger: () -> ActionUILogger) : ChatLogger {
    override fun log(message: String, level: ChatLogLevel) = logger().log(
        message,
        when (level) {
            ChatLogLevel.ERROR -> LoggerLevel.error
            ChatLogLevel.WARNING -> LoggerLevel.warning
            ChatLogLevel.INFO -> LoggerLevel.info
            ChatLogLevel.DEBUG -> LoggerLevel.debug
            ChatLogLevel.VERBOSE -> LoggerLevel.verbose
        },
    )
}
