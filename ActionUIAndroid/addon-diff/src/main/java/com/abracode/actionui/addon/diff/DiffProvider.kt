package com.abracode.actionui.addon.diff

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.net.Uri

/**
 * Self-registration hook: registers [DiffElement] as the `Diff` element when the app process starts, so a
 * client only has to LINK this module - no code, no manual `ActionUIRegistry.register` call.
 *
 * Kotlin has no auto-running static constructor, so this uses Android's canonical equivalent: a
 * manifest-declared [ContentProvider], merged into the app manifest, whose [onCreate] the system invokes at
 * process start - before `Application.onCreate`, and therefore before any JSON can reference a `Diff`.
 * The provider serves no data; every query method is a stub. This is the Android analog of the Apple add-on's
 * explicit `ActionUIDiff.register()` launch call. Mirrors `addon-cachedimage`'s `CachedImageProvider`.
 */
class DiffProvider : ContentProvider() {
    override fun onCreate(): Boolean {
        DiffElement.register()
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
