package com.abracode.actionui.Helpers.Chart

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/*
 Reading a chart description's JSON as the Swift parser reads its [String: Any] (Core/Helpers/
 Dictionary+Numeric.swift's JSONNumber, PlainText's trimming, Swift's Double(String) and
 Int(String)), so both ports accept and refuse the same values. The description is kotlinx JSON
 here; a JSON number is any primitive that is not a string and not true, false or null.
*/

internal val JsonElement?.asString: String?
    get() = (this as? JsonPrimitive)?.takeIf { it.isString }?.content

internal val JsonElement?.asObject: JsonObject? get() = this as? JsonObject
internal val JsonElement?.asArray: JsonArray? get() = this as? JsonArray

/** A JSON true or false. */
internal val JsonElement?.asBoolean: Boolean?
    get() {
        val primitive = this as? JsonPrimitive ?: return null
        if (primitive.isString || primitive is JsonNull) return null
        return when (primitive.content) {
            "true" -> true
            "false" -> false
            else -> null
        }
    }

internal fun JsonElement?.isBoolean(): Boolean = asBoolean != null

/** JSONNumber.plain: the value as a Double when it is a number and not a boolean. */
internal val JsonElement?.plainNumber: Double?
    get() {
        val primitive = this as? JsonPrimitive ?: return null
        if (primitive.isString || primitive is JsonNull || primitive.isBoolean()) return null
        return primitive.content.toDoubleOrNull()
    }

/** JSONNumber.numberOrBoolean: a number, or a boolean as 1 or 0. */
internal val JsonElement?.numberOrBoolean: Double?
    get() = asBoolean?.let { if (it) 1.0 else 0.0 } ?: plainNumber

/** JSONNumber.double, as `[String: Any].double(forKey:)` reads: a number, or "inf"/"infinity" in any case. */
internal val JsonElement?.looseDouble: Double?
    get() {
        plainNumber?.let { return it }
        val text = asString?.lowercase() ?: return null
        return if (text == "inf" || text == "infinity") Double.POSITIVE_INFINITY else null
    }

/** A JSON number that is whole and in Int's range (Swift's `raw as? Int` on a parsed number). */
internal val JsonElement?.wholeNumber: Long?
    get() {
        val value = plainNumber ?: return null
        if (!value.isFinite() || value != Math.floor(value) || value < -9.223372036854776E18 || value >= 9.223372036854776E18) return null
        return value.toLong()
    }

internal fun JsonObject.has(key: String): Boolean = containsKey(key)

internal fun jsonOf(map: Map<String, JsonElement>): JsonObject = JsonObject(map)

internal fun jsonOf(list: List<JsonElement>): JsonArray = JsonArray(list)

internal fun jsonString(text: String): JsonPrimitive = JsonPrimitive(text)

internal object ChartText {
    // Swift's Character.isWhitespace on a scalar: Unicode White_Space.
    private fun isWhite(c: Int): Boolean = when (c) {
        0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x20, 0x85, 0xA0, 0x1680, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0x200B -> true
        else -> c in 0x2000..0x200A
    }

    // Foundation's .whitespaces: the space separators (Zs), a tab and U+200B.
    private fun isSpace(c: Int): Boolean = c == 0x09 || c == 0x200B || Character.getType(c) == Character.SPACE_SEPARATOR.toInt()

    /** PlainText.trimmed: white space and line breaks off both ends. */
    fun trimmed(text: String): String = trimming(text, ::isWhite)

    /** PlainText.trimmedSpaces: spaces and tabs off both ends; line breaks stay. */
    fun trimmedSpaces(text: String): String = trimming(text, ::isSpace)

    private fun trimming(text: String, drop: (Int) -> Boolean): String {
        var start = 0
        var end = text.length
        while (start < end) {
            val c = text.codePointAt(start)
            if (!drop(c)) break
            start += Character.charCount(c)
        }
        while (end > start) {
            val c = text.codePointBefore(end)
            if (!drop(c)) break
            end -= Character.charCount(c)
        }
        return text.substring(start, end)
    }

    private val decimal = Regex("[+-]?(?:[0-9]+\\.?[0-9]*|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?")
    private val hexadecimal = Regex("([+-]?)0[xX]([0-9a-fA-F]*)(?:\\.([0-9a-fA-F]*))?(?:[pP]([+-]?[0-9]+))?")

    /** Swift's Double(String): decimal and hexadecimal forms, "inf", "infinity" and "nan" in any case, nothing else. */
    fun parseDouble(text: String): Double? {
        val lower = text.lowercase()
        val unsigned = lower.removePrefix("+").removePrefix("-")
        val negative = lower.startsWith("-")
        if (lower.length - unsigned.length <= 1) {
            when (unsigned) {
                "inf", "infinity" -> return if (negative) Double.NEGATIVE_INFINITY else Double.POSITIVE_INFINITY
                "nan" -> return Double.NaN
            }
        }
        if (decimal.matches(text)) return text.toDoubleOrNull()
        val hex = hexadecimal.matchEntire(text) ?: return null
        val whole = hex.groupValues[2]
        val fraction = hex.groupValues[3]
        if (whole.isEmpty() && fraction.isEmpty()) return null
        var value = 0.0
        for (digit in whole) value = value * 16 + Character.digit(digit, 16)
        var scale = 1.0 / 16
        for (digit in fraction) {
            value += Character.digit(digit, 16) * scale
            scale /= 16
        }
        val exponent = hex.groupValues[4].takeIf { it.isNotEmpty() }?.toIntOrNull() ?: 0
        value *= Math.pow(2.0, exponent.toDouble())
        return if (hex.groupValues[1] == "-") -value else value
    }

    private val integer = Regex("[+-]?[0-9]+")

    /** Swift's Int(String): an optional sign and ASCII digits, in Int's range. */
    fun parseInt(text: String): Long? {
        if (!integer.matches(text)) return null
        return text.removePrefix("+").toLongOrNull()
    }

    /** Swift's String(Double) for the cells of inline data: the shortest text that reads back the same. */
    fun shortest(value: Double): String {
        if (value.isNaN()) return "nan"
        if (value.isInfinite()) return if (value > 0) "inf" else "-inf"
        if (value == 0.0) return if (1.0 / value < 0) "-0.0" else "0.0"
        // Kotlin finds the same shortest digits; Swift lays them out in exponent form below 1e-4
        // and from 1e16 ("1e-05", "1e+16"), plainly between ("12345678.5", "0.0001").
        val number = java.math.BigDecimal(value.toString()).stripTrailingZeros()
        val exponent = number.precision() - number.scale() - 1
        val sign = if (value < 0) "-" else ""
        if (exponent < -4 || exponent >= 16) {
            val digits = number.unscaledValue().abs().toString()
            val mantissa = if (digits.length > 1) digits[0] + "." + digits.substring(1) else digits
            val exponentSign = if (exponent < 0) "-" else "+"
            return "$sign${mantissa}e$exponentSign${kotlin.math.abs(exponent).toString().padStart(2, '0')}"
        }
        val plain = number.toPlainString()
        return if (plain.contains('.')) plain else "$plain.0"
    }

    fun isIdentifier(name: String): Boolean {
        if (name.isEmpty()) return false
        fun letter(c: Char) = c in 'a'..'z' || c in 'A'..'Z'
        if (!(name[0] == '_' || letter(name[0]))) return false
        return name.all { it == '_' || letter(it) || it in '0'..'9' }
    }
}
