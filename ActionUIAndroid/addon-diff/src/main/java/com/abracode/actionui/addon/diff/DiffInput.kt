package com.abracode.actionui.addon.diff

import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.LoggerLevel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException

// How the Diff element reads its properties: each side's text or file, and the two integer settings. The rules and
// the messages are those of the Swift element (Add-ons/ActionUIDiff/Sources/ActionUIDiff/DiffInput.swift). No UI, so
// they are unit-tested without a view.

/** The largest file a side reads, and the longest text given inline, in bytes of UTF-8. */
internal const val MAX_DIFF_FILE_BYTES = 4_194_304

/** Where one side of the diff comes from. */
internal sealed interface DiffSource {
    data class Text(val text: String) : DiffSource
    data class FilePath(val path: String) : DiffSource
}

/** One side's text, or the path that could not be read, as the JSON names it (for text that is too long, its property). */
internal sealed interface DiffSide {
    data class Text(val text: String) : DiffSide
    data class Unreadable(val path: String) : DiffSide
}

/** The element's properties, checked. */
internal data class DiffConfig(
    val old: DiffSource,
    val new: DiffSource,
    val contextLines: Int,
    val maxRenderedLines: Int,
)

internal fun resolveDiffConfig(properties: JsonObject?, logger: ActionUILogger): DiffConfig {
    val props = properties ?: JsonObject(emptyMap())
    return DiffConfig(
        old = props.source("old", logger),
        new = props.source("new", logger),
        contextLines = props.integer("contextLines", default = 3, minimum = 0, logger),
        maxRenderedLines = props.integer("maxRenderedLines", default = 300, minimum = 1, logger),
    )
}

/** The text wins over the file; a side with neither is empty (a new-file or deleted-file diff). */
private fun JsonObject.source(side: String, logger: ActionUILogger): DiffSource {
    val text = string("${side}Text", logger)
    val file = string("${side}File", logger)
    if (text != null) {
        if (file != null) {
            logger.log("Diff $side: both text and file set; using text", LoggerLevel.warning)
        }
        return DiffSource.Text(text)
    }
    return if (file != null) DiffSource.FilePath(file) else DiffSource.Text("")
}

private fun JsonObject.string(key: String, logger: ActionUILogger): String? {
    val value = this[key]
    if (value == null || value is JsonNull) return null
    if (value is JsonPrimitive && value.isString) return value.content
    logger.log("Invalid type for Diff $key: expected String, ignoring", LoggerLevel.warning)
    return null
}

/** An integer, also when written as 3.0; one past Int's range is Int's largest or smallest. */
private fun JsonObject.integer(key: String, default: Int, minimum: Int, logger: ActionUILogger): Int {
    val raw = this[key]
    if (raw == null || raw is JsonNull) return default
    val number = (raw as? JsonPrimitive)?.takeIf { !it.isString }?.doubleOrNull
    if (number == null || !number.isFinite() || number % 1.0 != 0.0) {
        logger.log("Diff $key must be an integer; using $default", LoggerLevel.warning)
        return default
    }
    if (number < minimum) {
        logger.log("Diff $key must be >= $minimum; using $default", LoggerLevel.warning)
        return default
    }
    return number.toInt()
}

/**
 * The text of [source], read off the calling thread. [readsFile] is the trust policy's answer, asked on the calling
 * thread about the path the file really has: "..", "." and symbolic links are followed first, and that same path is
 * read. A blank path names no file, and nothing is asked about it. When the calling coroutine is canceled, nothing
 * more is asked or logged.
 */
internal suspend fun loadDiffSide(
    source: DiffSource,
    side: String,
    logger: ActionUILogger,
    readsFile: (String) -> Boolean,
): DiffSide {
    val path = when (source) {
        is DiffSource.Text -> {
            // The limit is on what is drawn, wherever it came from.
            if (!source.text.fitsInUTF8(MAX_DIFF_FILE_BYTES)) {
                logger.log("Diff $side: the text is over 4 MB; rendering a note", LoggerLevel.warning)
                return DiffSide.Unreadable("${side}Text (over 4 MB)")
            }
            return DiffSide.Text(source.text)
        }
        is DiffSource.FilePath -> source.path
    }
    val opened = if (path.isBlank()) null else withContext(Dispatchers.IO) { realPath(path) }
    if (opened != null && !readsFile(opened)) return DiffSide.Unreadable(path)   // the policy logs the refusal

    val contents = if (opened == null) FileContents.Missing else withContext(Dispatchers.IO) { readTextFile(opened) }
    return when (contents) {
        is FileContents.Text -> DiffSide.Text(contents.text)
        FileContents.Missing -> {
            logger.log(
                "Diff $side: cannot read '$path' (missing, not a regular file, or over 4 MB); rendering a note",
                LoggerLevel.warning,
            )
            DiffSide.Unreadable(path)
        }
        FileContents.NotText -> {
            logger.log("Diff $side: '$path' is not readable UTF-8; rendering a note", LoggerLevel.warning)
            DiffSide.Unreadable(path)
        }
    }
}

/** Whether the text is at most [maximumSize] bytes as UTF-8. Counted without encoding it; stops once it is past. */
internal fun String.fitsInUTF8(maximumSize: Int): Boolean {
    // A UTF-16 unit is at least one byte of UTF-8 and at most three.
    if (length > maximumSize) return false
    if (length <= maximumSize / 3) return true
    var bytes = 0L
    var index = 0
    while (index < length) {
        val unit = this[index]
        bytes += when {
            unit.code < 0x80 -> 1
            unit.code < 0x800 -> 2
            unit.isHighSurrogate() && index + 1 < length && this[index + 1].isLowSurrogate() -> {
                index += 1
                4
            }
            else -> 3   // also a surrogate without its pair, which is written as U+FFFD
        }
        if (bytes > maximumSize) return false
        index += 1
    }
    return true
}

/** The absolute path [path] leads to, or null when the system cannot tell. */
private fun realPath(path: String): String? =
    try {
        File(path).canonicalPath
    } catch (_: IOException) {
        null
    }

internal sealed interface FileContents {
    data class Text(val text: String) : FileContents
    /** Not there, not a regular file (reading a device or a pipe may never end), or too large. */
    data object Missing : FileContents
    /** Not UTF-8, or the read failed. */
    data object NotText : FileContents
}

internal fun readTextFile(path: String, maximumSize: Int = MAX_DIFF_FILE_BYTES): FileContents {
    val file = File(path)
    if (!file.isFile || file.length() > maximumSize) return FileContents.Missing
    return try {
        // The file may have grown since its size was read.
        val bytes = file.inputStream().use { it.readUpTo(maximumSize) } ?: return FileContents.Missing
        // A new decoder reports malformed input, where String(bytes) would replace it. Swift's drops a byte order mark.
        FileContents.Text(Charsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes)).toString().removePrefix(BYTE_ORDER_MARK))
    } catch (_: CharacterCodingException) {
        FileContents.NotText
    } catch (_: IOException) {
        FileContents.NotText
    }
}

private val BYTE_ORDER_MARK = 0xFEFF.toChar().toString()

/** All bytes of the stream, or null when there are more than [maximumSize]. */
private fun InputStream.readUpTo(maximumSize: Int): ByteArray? {
    val result = ByteArrayOutputStream()
    val buffer = ByteArray(64 * 1024)
    while (true) {
        val count = read(buffer)
        if (count < 0) return result.toByteArray()
        if (result.size() + count > maximumSize) return null
        result.write(buffer, 0, count)
    }
}
