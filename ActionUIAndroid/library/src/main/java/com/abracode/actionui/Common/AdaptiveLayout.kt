package com.abracode.actionui.Common

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.Transient
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.JsonTransformingSerializer
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull

/**
 * One of an `AdaptiveView`'s `layouts`: its name, the sizes it is for (`when`), and its view. Mirror of
 * `AdaptiveLayout` in `ActionUI/Core/Elements/AdaptiveView.swift`.
 *
 * What `when` holds is kept as JSON, so a value of a wrong type does not fail the whole load: a condition that
 * cannot be read in full never holds (what an older ActionUI does not know must not make a layout match more
 * sizes than its author meant), and [logIssues] says why.
 */
@Serializable
data class AdaptiveLayout(
    @SerialName("name") internal val nameJSON: JsonElement? = null,
    @SerialName("when") internal val whenJSON: JsonElement? = null,
    /** Null when the JSON gives none, or none for this platform: the layout then shows nothing. */
    val content: ActionUIElement? = null,
) {
    /** The value of the AdaptiveView while this layout is shown. */
    val name: String
        get() = (nameJSON as? JsonPrimitive)?.takeIf { it.isString }?.contentOrNull.orEmpty()

    /** One of them is enough. Null: the layout is for every size. */
    @Transient
    internal val conditions: List<AdaptiveCondition>? = when (whenJSON) {
        null, is JsonNull -> null
        is JsonObject -> listOfNotNull(AdaptiveCondition.of(whenJSON))
        is JsonArray -> whenJSON.mapNotNull { AdaptiveCondition.of(it) }
        else -> emptyList()
    }

    internal fun matches(width: Double, height: Double): Boolean =
        conditions?.any { it.holds(width, height) } ?: true

    /** Warns of what the JSON of this layout says that is not used. */
    internal fun logIssues(logger: ActionUILogger?) {
        fun warn(message: String) = logger?.log(message, LoggerLevel.warning)
        if (name.isEmpty()) warn("A layout of an AdaptiveView has no name")
        when (whenJSON) {
            null, is JsonNull -> Unit
            is JsonObject -> AdaptiveCondition.of(whenJSON, ::warn)
            is JsonArray -> whenJSON.forEach { AdaptiveCondition.of(it, ::warn) }
            else -> warn("Ignoring 'when' of an AdaptiveView's layout: it must be a condition or an array of them")
        }
    }

    companion object {
        /** The first layout for the size, or the last one when none is. Null when there are no layouts. */
        internal fun index(layouts: List<AdaptiveLayout>, width: Double, height: Double): Int? =
            layouts.indexOfFirst { it.matches(width, height) }.takeIf { it >= 0 } ?: layouts.indices.lastOrNull()
    }
}

/**
 * Reads `layouts`, which every element type's JSON goes through, so one of another shape does not fail the whole
 * load. An entry that is no object is left out, as an empty layout would be for every size.
 */
internal object AdaptiveLayoutsSerializer :
    JsonTransformingSerializer<List<AdaptiveLayout>>(ListSerializer(AdaptiveLayout.serializer())) {
    override fun transformDeserialize(element: JsonElement): JsonElement =
        JsonArray((element as? JsonArray).orEmpty().filterIsInstance<JsonObject>().map { layout ->
            JsonObject(layout.filter { (key, value) -> key != "content" || value is JsonObject })
        })
}

/** What must hold for a size, all of it. A limit counts as inside. */
internal data class AdaptiveCondition(
    val minWidth: Double? = null,
    val maxWidth: Double? = null,
    val minHeight: Double? = null,
    val maxHeight: Double? = null,
    val orientation: Orientation? = null,
) {
    enum class Orientation { landscape, portrait }

    fun holds(width: Double, height: Double): Boolean {
        if (minWidth != null && width < minWidth) return false
        if (maxWidth != null && width > maxWidth) return false
        if (minHeight != null && height < minHeight) return false
        if (maxHeight != null && height > maxHeight) return false
        return when (orientation) {
            Orientation.landscape -> width > height
            Orientation.portrait -> width <= height
            null -> true
        }
    }

    companion object {
        /** Null, with a warning, for JSON that cannot be read in full. */
        fun of(json: JsonElement, warn: (String) -> Unit = {}): AdaptiveCondition? {
            if (json !is JsonObject) {
                warn("Ignoring a condition of an AdaptiveView's layout: it is not an object")
                return null
            }
            var condition = AdaptiveCondition()
            for ((key, value) in json) {
                val primitive = value as? JsonPrimitive
                val number = primitive?.takeUnless { it.isString }?.doubleOrNull?.takeIf { it.isFinite() }
                val orientation = primitive?.takeIf { it.isString }?.content
                    ?.let { name -> Orientation.entries.firstOrNull { it.name == name } }
                condition = when {
                    key == "minWidth" && number != null -> condition.copy(minWidth = number)
                    key == "maxWidth" && number != null -> condition.copy(maxWidth = number)
                    key == "minHeight" && number != null -> condition.copy(minHeight = number)
                    key == "maxHeight" && number != null -> condition.copy(maxHeight = number)
                    key == "orientation" && orientation != null -> condition.copy(orientation = orientation)
                    else -> {
                        warn("Ignoring a condition of an AdaptiveView's layout: '$key' is not known or has a wrong value")
                        return null
                    }
                }
            }
            return condition
        }
    }
}

/** One step from an AdaptiveView into one of its layouts ([layout] is its place in `layouts`). */
internal data class LayoutStep(val adaptiveViewID: Int, val layout: Int)

/** The layouts an element is in, from the outermost AdaptiveView inward; empty for an element in none. */
internal typealias LayoutPath = List<LayoutStep>

/**
 * What the view model of an element in a layout keeps to move between layouts. The same id in two layouts is
 * one element drawn in two ways, so it has one view model, made when the JSON loads, whichever layout is
 * shown; [WindowModel.useLayout] exchanges what the JSON of the layout shown gives it. Mirror of
 * `ActionUI/Core/Common/LayoutPlacement.swift`; the properties the host set need no care here, as they are
 * apart from the authored ones ([ViewModel.propertyOverrides]).
 */
internal class LayoutPlacement(
    /** The layout whose JSON the view model describes now: the one shown, or the last one that had the
     *  element (the first one in the JSON before any was shown). */
    var path: LayoutPath,
) {
    /** Whether another layout has an element with this id too. */
    var isShared = false

    /** Whether the value is still the one the JSON gives, and so follows the layout shown. */
    var valueIsFromJSON = true

    /** The names of the properties the host set; the other overrides are the builder's own (Chart's description). */
    val hostProperties = mutableSetOf<String>()

    /** [ViewModel.dynamicSubviews] in each layout, for an element in several: an insertion or a removal changes
     *  the children in all of them. */
    val dynamicSubviews = mutableMapOf<LayoutPath, Map<String, Any>>()
}
