package com.abracode.actionui.addon.chat.openai

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.net.Uri
import com.abracode.chatview.openai.ChatViewOpenAI

/**
 * Registers the `openai-sse` transport when the app process starts, so an app only has to link this module. It is a
 * ContentProvider because the system makes those first. It serves no data.
 */
class ChatOpenAIProvider : ContentProvider() {
    override fun onCreate(): Boolean {
        ChatViewOpenAI.register()
        return true
    }

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor? = null

    override fun getType(uri: Uri): String? = null

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?,
    ): Int = 0
}
