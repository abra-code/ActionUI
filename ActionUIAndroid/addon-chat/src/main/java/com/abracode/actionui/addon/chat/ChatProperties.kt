package com.abracode.actionui.addon.chat

import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.chatview.ChatConfiguration
import com.abracode.chatview.ChatHostEvent
import com.abracode.chatview.ChatLogLevel
import com.abracode.chatview.ChatLogger
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** The element's properties: the action IDs, which are ActionUI's, and the rest, which ChatView reads. */
internal class ChatProperties(properties: JsonObject?, private val logger: ChatLogger) {
    private val values = properties ?: JsonObject(emptyMap())

    private val send = string("sendActionID")
    private val stop = string("stopActionID")
    private val message = string("messageActionID")
    private val error = string("errorActionID")
    private val approveTool = string("approveToolActionID")
    private val entry = string("entryActionID")
    private val resumeCheckpoint = string("resumeCheckpointActionID")
    private val attach = string("attachActionID")

    /** ChatView offers a checkpoint only to a host that gets the entries, so `entryActionID` turns on both. */
    val configuration: ChatConfiguration = ChatConfiguration.fromJson(values, logger).also {
        it.attachEnabled = attach != null
        it.emitsEntryEvents = entry != null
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
