package com.abracode.actionui.Common

import java.util.Locale

/*
 A WebView saves no file by itself.

 A page can ask its WebView to save a file: a link with a download attribute, a reply sent as an
 attachment, a reply of a type the WebView cannot show. Android's WebView does not fetch such a
 file; it only says that the page asked. ActionUI passes that on to the host's handler
 (ActionUIModel.webViewDownloadHandler) and fetches nothing itself: the host fetches the file (with
 the system's DownloadManager, say) or does nothing. With no handler set there is only a
 warning in the log.

 This differs from the other platforms, where the web engine fetches the file and the handler
 answers with a path: here there is no answer and no word of how a download ended.

 The handler is told whether the WebView's content is trusted (the app's own) or less trusted
 (loaded from elsewhere). A page of either kind can ask without a tap, so a handler that fetches
 should ask the person, or at least choose the folder and the name itself.
 */

/** A file a WebView's page asks to save, as put to the host's [ActionUIWebViewDownloadHandler]. */
data class ActionUIWebViewDownload(
    /**
     * Where the file comes from, whole. Two kinds the host cannot fetch: a `data:` address, given
     * without the data itself ("data:text/plain;base64") and cut to 2048 characters, and a `blob:`
     * address, which names something only the page holds. It is the page's choice: a host that
     * fetches checks the scheme and the server first, as it would for any address it is handed.
     */
    val address: String,
    /**
     * The name the page or the server suggests, made safe to use as a file name in any folder:
     * one path component, no separators or control characters, never empty (see
     * [ActionUIWebViewDownloads.safeFilename]). It is still the page's choice, so a handler that
     * saves without asking should not let it decide the file's type by its extension.
     */
    val suggestedFilename: String,
    /** The media type the server gave, when it gave one. */
    val mimeType: String?,
    /** The length in bytes the server announced, when it announced one. A server can send more. */
    val expectedLength: Long?,
    /** The user agent the WebView sent, for a host that fetches the file as the WebView would. */
    val userAgent: String?,
    /** The window the WebView is in. */
    val windowUUID: String,
    /** The WebView element's id. */
    val viewID: Int,
    /** The origin of the WebView's content; null when none is recorded, which a handler treats as less trusted. */
    val origin: JSONContentOrigin?,
) {
    /** Whether the WebView's content is trusted (the host's own, or the app's resources). */
    val isTrusted: Boolean get() = origin?.trust == JSONContentOrigin.Trust.TRUSTED
}

/**
 * The host's say over the files WebViews' pages ask to save, set on
 * [ActionUIModel.webViewDownloadHandler]. One object serves every window. Called on the main thread.
 * ActionUI fetches nothing before or after the call.
 */
fun interface ActionUIWebViewDownloadHandler {
    fun webViewDownload(download: ActionUIWebViewDownload)
}

/** The rules every download report follows: the name and the address it carries. */
object ActionUIWebViewDownloads {
    /** The longest `data:` address reported, in characters. */
    const val maximumDataAddressLength = 2048

    /** The most of any address written to the log, in characters. */
    private const val maximumLoggedAddressLength = 2048

    /** The longest file name reported, in UTF-8 bytes (the limit of the common file systems). */
    const val maximumFilenameBytes = 255

    /** The name used when the suggested one has nothing usable in it. */
    const val fallbackFilename = "download"

    /** Device names Windows reserves, with or without an extension (a file can travel there). */
    private val reservedNames = setOf(
        "con", "prn", "aux", "nul", "conin$", "conout$",
        "com1", "com2", "com3", "com4", "com5", "com6", "com7", "com8", "com9",
        "lpt1", "lpt2", "lpt3", "lpt4", "lpt5", "lpt6", "lpt7", "lpt8", "lpt9",
        // Windows takes the superscript digits 1, 2 and 3 for the plain ones here.
        "com\u00B9", "com\u00B2", "com\u00B3", "lpt\u00B9", "lpt\u00B2", "lpt\u00B3",
    )

    private const val SPACE = ' '.code
    private const val DOT = '.'.code

    /**
     * Code points that are not kept in a file name: path separators, the characters Windows
     * refuses, control characters, half of a surrogate pair alone, line and paragraph separators,
     * and the marks that reorder text (a name could show another extension than the one it has).
     */
    private fun isRefused(point: Int): Boolean {
        if (point < 0x20 || point in 0x7F..0x9F) return true
        if (point in 0xD800..0xDFFF) return true
        if (point == 0x2028 || point == 0x2029) return true
        if (point in 0x202A..0x202E || point in 0x2066..0x2069) return true
        if (point == 0x200E || point == 0x200F || point == 0x061C) return true
        return point <= 0x7F && point.toChar() in "/\\:*?\"<>|"
    }

    private fun codePoints(text: String): List<Int> {
        val points = ArrayList<Int>(text.length)
        var index = 0
        while (index < text.length) {
            val point = text.codePointAt(index)
            points.add(point)
            index += Character.charCount(point)
        }
        return points
    }

    private fun text(points: List<Int>): String {
        val builder = StringBuilder(points.size)
        points.forEach { builder.appendCodePoint(it) }
        return builder.toString()
    }

    private fun utf8Length(points: List<Int>): Int {
        var bytes = 0
        for (point in points) {
            bytes += when {
                point < 0x80 -> 1
                point < 0x800 -> 2
                point < 0x10000 -> 3
                else -> 4
            }
        }
        return bytes
    }

    /**
     * [suggested] as one safe file name: the last path component, refused characters replaced by
     * "_", no spaces or dots at either end (so never hidden, never "." or ".."), a reserved
     * device name prefixed with "_", at most [maximumFilenameBytes] long with its extension kept,
     * and [fallbackFilename] when nothing is left.
     */
    fun safeFilename(suggested: String): String {
        // The last component by either separator, before anything is replaced.
        val all = codePoints(suggested)
        var end = all.size
        while (end > 0 && (all[end - 1] == '/'.code || all[end - 1] == '\\'.code)) end--
        var start = end
        while (start > 0 && all[start - 1] != '/'.code && all[start - 1] != '\\'.code) start--
        val component = all.subList(start, end).map { if (isRefused(it)) '_'.code else it }

        val first = component.indexOfFirst { it != SPACE && it != DOT }
        if (first < 0) return fallbackFilename
        val last = component.indexOfLast { it != SPACE && it != DOT }

        // Shortened first: a cut can leave a reserved name.
        val name = shortened(component.subList(first, last + 1))
        return text(if (isReserved(name)) shortened(listOf('_'.code) + name) else name)
    }

    /**
     * Whether Windows takes [name] for a device: a reserved name before the first dot, spaces
     * between the two ignored.
     */
    private fun isReserved(name: List<Int>): Boolean {
        val dot = name.indexOf(DOT)
        val stem = text(if (dot < 0) name else name.subList(0, dot)).trimEnd(' ')
        return stem.lowercase(Locale.ROOT) in reservedNames
    }

    /** [name] cut to [maximumFilenameBytes], between code points, keeping a short extension. */
    private fun shortened(name: List<Int>): List<Int> {
        if (utf8Length(name) <= maximumFilenameBytes) return name
        var stem = name
        var ending = emptyList<Int>()
        val dot = name.lastIndexOf(DOT)
        if (dot > 0) {
            val candidate = name.subList(dot, name.size)
            if (utf8Length(candidate) <= 32) {
                ending = candidate
                stem = name.subList(0, dot)
            }
        }
        var length = stem.size
        var bytes = utf8Length(stem) + utf8Length(ending)
        while (length > 0 && bytes > maximumFilenameBytes) {
            length--
            bytes -= utf8Length(stem.subList(length, length + 1))
        }
        while (length > 0 && (stem[length - 1] == SPACE || stem[length - 1] == DOT)) length--
        if (length == 0) return codePoints(fallbackFilename)
        return stem.subList(0, length) + ending
    }

    /**
     * The address reported for [address]: whole, except a `data:` address, which goes without its
     * data and cut to [maximumDataAddressLength]; empty for none.
     */
    fun reportedAddress(address: String?): String {
        if (address == null) return ""
        if (!address.regionMatches(0, "data:", 0, 5, ignoreCase = true)) return address
        val comma = address.indexOf(',')
        val head = if (comma < 0) address else address.substring(0, comma)
        return if (head.length > maximumDataAddressLength) head.substring(0, maximumDataAddressLength) else head
    }

    /**
     * Puts [download] to the host's handler; with none set, says so in the log and does nothing.
     * The WebView element calls this for every file a page asks to save, whatever the trust.
     */
    internal fun report(download: ActionUIWebViewDownload, logger: ActionUILogger) {
        val handler = ActionUIModel.webViewDownloadHandler
        if (handler == null) {
            // The page chooses the address, which can be megabytes long: the log gets only its start.
            val address = download.address.take(maximumLoggedAddressLength)
            logger.log("WebView not downloading $address: the host has set no download handler", LoggerLevel.warning)
            return
        }
        handler.webViewDownload(download)
    }
}
