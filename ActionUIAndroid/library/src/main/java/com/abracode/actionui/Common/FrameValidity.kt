package com.abracode.actionui.Common

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull

/** The keys of a `frame`'s fixed form. */
private val FIXED_FRAME_FORM_KEYS = listOf("width", "height")

/** The keys of a `frame`'s flexible form. */
private val FLEXIBLE_FRAME_FORM_KEYS = listOf("minWidth", "idealWidth", "maxWidth", "minHeight", "idealHeight", "maxHeight")

/**
 * Why [frame] is ignored as a whole, or null when it is not. As on Apple (ModifierParsing.frame), a frame
 * that mixes keys of the fixed form (width, height) with keys of the flexible form (the minimum, ideal and
 * maximum sizes), or whose size key holds something other than a JSON number or "inf" / "infinity" (any
 * case), is ignored. A value that is not an object is not a frame: the readers skip it.
 */
internal fun invalidFrameReason(frame: JsonElement?): String? {
    val dict = frame as? JsonObject ?: return null
    if (FIXED_FRAME_FORM_KEYS.any { it in dict } && FLEXIBLE_FRAME_FORM_KEYS.any { it in dict }) {
        return "it mixes the fixed form (width, height) with the flexible form (minimum, ideal and maximum sizes)"
    }
    val wrongKey = (FIXED_FRAME_FORM_KEYS + FLEXIBLE_FRAME_FORM_KEYS).firstOrNull { key ->
        dict[key]?.let { !isFrameLength(it) } == true
    }
    return wrongKey?.let { "its \"$it\" is not a number or \"infinity\"" }
}

/** A JSON number, or the string "inf" or "infinity" in any case, as Apple's JSONNumber.double reads one. */
private fun isFrameLength(value: JsonElement): Boolean {
    val primitive = value as? JsonPrimitive ?: return false
    if (primitive is JsonNull) return false
    if (primitive.isString) return primitive.content.lowercase().let { it == "inf" || it == "infinity" }
    return primitive.doubleOrNull != null
}

/**
 * [frame] with every spelling of infinity ("Infinity", "INF", "inf", ...) written "infinity", the one the
 * readers compare against: Apple reads them all alike (measured on macOS and iOS, frame-infinity-any-case).
 * Anything else, a frame without such a spelling included, is returned as it is.
 */
internal fun normalizingInfinity(frame: JsonElement): JsonElement {
    val dict = frame as? JsonObject ?: return frame
    val spelled = (FIXED_FRAME_FORM_KEYS + FLEXIBLE_FRAME_FORM_KEYS).filter { key ->
        val primitive = dict[key] as? JsonPrimitive
        primitive != null && primitive.isString && primitive.content != "infinity" &&
            primitive.content.lowercase().let { it == "inf" || it == "infinity" }
    }
    if (spelled.isEmpty()) return frame
    return JsonObject(dict + spelled.associateWith { JsonPrimitive("infinity") })
}

/** The warning logged when an element's frame is ignored ([invalidFrameReason]). */
internal fun ignoredFrameMessage(type: String, id: Int, reason: String): String =
    "Ignoring the frame of $type${if (id > 0) " (id $id)" else ""}: $reason"
