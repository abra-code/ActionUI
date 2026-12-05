package com.abracode.actionui.Helpers

import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull

/**
 * Typed accessors for reading element `properties` out of a [JsonObject]. The
 * Android counterpart of Apple's `ActionUI/Helpers/Dictionary+Numeric.swift`
 * (`.double(forKey:)`, `.cgFloat(forKey:)`, ...) - leaf utilities that the
 * modifier pipeline and the element builders both lean on, so they live in
 * `Helpers`, not in the engine core.
 *
 * All return `null` for an absent key or a value of the wrong primitive kind, so
 * call sites can `?.let { ... }` an optional property uniformly.
 */

/**
 * This element as a JSON primitive, or null when it is an object or an array: a property of the wrong JSON type
 * reads as absent, as Apple's decoding ignores it, instead of stopping the renderer (kotlinx's jsonPrimitive throws
 * "is not a JsonPrimitive").
 */
internal val JsonElement.primitiveOrNull: JsonPrimitive?
    get() = this as? JsonPrimitive

internal fun JsonObject.numberProperty(key: String): Double? =
    get(key)?.primitiveOrNull?.doubleOrNull

internal fun JsonObject.stringProperty(key: String): String? =
    get(key)?.primitiveOrNull?.contentOrNull

/**
 * The longest length, in dp, a layout takes from the JSON. Far past any screen, and within what
 * Compose's Constraints can hold on both axes at once (32,767 px each) up to 4 px per dp, so that a larger length (a
 * Spacer's minLength of a million, a frame of 1e300) lays out, as in SwiftUI, instead of stopping the
 * renderer with "Can't represent a width ... in Constraints".
 */
internal const val MAX_LENGTH_DP = 8_000.0

/** [value] as a layout length: at most [MAX_LENGTH_DP] either way (an infinity included). */
internal fun clampLength(value: Double): Double = value.coerceIn(-MAX_LENGTH_DP, MAX_LENGTH_DP)

/** A number property read as a layout length ([clampLength]). */
internal fun JsonObject.lengthProperty(key: String): Double? = numberProperty(key)?.let(::clampLength)

/**
 * [value] as a frame's size: [clampLength], and 0 at least. SwiftUI warns of a negative frame dimension and lays it
 * out as 0 (measured on iOS and macOS, frame-negative-size); Compose threw "maxWidth must be >= minWidth". Padding
 * and spacing may be negative, so they keep [clampLength].
 */
internal fun clampFrameLength(value: Double): Double = clampLength(value).coerceAtLeast(0.0)

/** A number property read as a frame's size ([clampFrameLength]). */
internal fun JsonObject.frameLengthProperty(key: String): Double? = numberProperty(key)?.let(::clampFrameLength)

internal fun JsonObject.dpProperty(key: String): Dp? =
    lengthProperty(key)?.let { it.toFloat().dp }

internal fun JsonObject.floatProperty(key: String): Float? =
    numberProperty(key)?.toFloat()

internal fun JsonObject.booleanProperty(key: String): Boolean? =
    get(key)?.primitiveOrNull?.booleanOrNull

internal fun JsonObject.intProperty(key: String): Int? =
    get(key)?.primitiveOrNull?.intOrNull
